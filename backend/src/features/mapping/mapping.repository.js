const crypto = require('crypto');
const db = require('../../config/database');

function createHttpError(message, code, statusCode) {
  const err = new Error(message);
  err.code = code;
  err.statusCode = statusCode;
  return err;
}

/**
 * PostgreSQL-backed Repository for Creator Mapping (Buildings, Floors, Nodes, Edges).
 */
class MappingRepository {
  constructor(database = db) {
    this.db = database;
  }

  _formatBuilding(row) {
    return {
      id: row.id,
      name: row.name,
      address: row.address,
      category: row.category,
      latitude: Number(row.latitude),
      longitude: Number(row.longitude),
      ownerId: row.owner_id || null,
      isPublished: Boolean(row.is_published),
      isArchived: Boolean(row.is_archived),
      publicMapId: row.public_map_id || null,
      qrEnabled: Boolean(row.qr_enabled),
      qrFloorId: row.qr_floor_id || null,
      metadata: row.metadata || {},
      createdAt: row.created_at ? new Date(row.created_at).toISOString() : undefined,
      updatedAt: row.updated_at ? new Date(row.updated_at).toISOString() : undefined
    };
  }

  _formatFloor(row) {
    return {
      id: row.id,
      buildingId: row.building_id,
      floorNumber: row.floor_number,
      name: row.name,
      elevation: Number(row.elevation ?? 0.0),
      metadata: row.metadata || {},
      createdAt: row.created_at ? new Date(row.created_at).toISOString() : undefined,
      updatedAt: row.updated_at ? new Date(row.updated_at).toISOString() : undefined
    };
  }

  _formatNode(row) {
    return {
      id: row.id,
      name: row.name,
      category: row.category,
      floorId: row.floor_id,
      x: Number(row.x),
      y: Number(row.y),
      accessible: Boolean(row.accessible),
      metadata: row.metadata || {}
    };
  }

  _formatEdge(row) {
    return {
      id: row.id,
      startNodeId: row.start_node_id,
      endNodeId: row.end_node_id,
      distance: Number(row.distance),
      bearing: Number(row.bearing),
      accessible: Boolean(row.accessible),
      blocked: Boolean(row.blocked),
      metadata: row.metadata || {}
    };
  }

  _formatMetadata(row) {
    return {
      id: row.id,
      entityId: row.entity_id,
      entityType: row.entity_type,
      tags: row.tags || [],
      aliases: row.aliases || [],
      description: row.description,
      department: row.department,
      operationalHours: row.operational_hours,
      capacity: row.capacity,
      customAttributes: row.custom_attributes || {}
    };
  }

  async getBuildings(viewer = null) {
    if (viewer?.role === 'admin') {
      const res = await this.db.query(
        `SELECT * FROM buildings
         WHERE COALESCE(is_archived, FALSE) = FALSE
         ORDER BY created_at DESC, name ASC`
      );
      return res.rows.map((r) => this._formatBuilding(r));
    }

    if (viewer?.role === 'creator' && viewer.id) {
      const res = await this.db.query(
        `SELECT b.* FROM buildings b
         WHERE COALESCE(b.is_archived, FALSE) = FALSE
           AND (
             b.owner_id = $1
             OR COALESCE(b.is_published, FALSE) = TRUE
           )
         ORDER BY b.created_at DESC, b.name ASC`,
        [viewer.id]
      );
      return res.rows.map((r) => this._formatBuilding(r));
    }

    const res = await this.db.query(
      `SELECT b.* FROM buildings b
       WHERE COALESCE(b.is_archived, FALSE) = FALSE
         AND COALESCE(b.is_published, FALSE) = TRUE
       ORDER BY b.created_at DESC, b.name ASC`
    );
    return res.rows.map((r) => this._formatBuilding(r));
  }

  async _assertBuildingReadable(buildingId, viewer = null) {
    const building = await this.getBuildingById(buildingId);
    if (!building) {
      throw createHttpError(`Building '${buildingId}' not found`, 'BUILDING_NOT_FOUND', 404);
    }
    if (viewer?.role === 'admin') {
      return building;
    }
    if (viewer?.role === 'creator' && viewer.id && building.ownerId === viewer.id) {
      return building;
    }
    if (!building.isPublished) {
      throw createHttpError(`Building '${buildingId}' not found`, 'BUILDING_NOT_FOUND', 404);
    }
    return building;
  }

  async getBuildingById(buildingId) {
    const res = await this.db.query(
      'SELECT * FROM buildings WHERE id = $1 AND COALESCE(is_archived, FALSE) = FALSE',
      [buildingId]
    );
    if (res.rowCount === 0) return null;
    return this._formatBuilding(res.rows[0]);
  }

  async createBuilding(building, ownerId = null) {
    try {
      const res = await this.db.query(
        `INSERT INTO buildings (id, name, address, category, latitude, longitude, metadata, owner_id)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
         RETURNING *`,
        [
          building.id,
          building.name,
          building.address,
          building.category,
          building.latitude,
          building.longitude,
          JSON.stringify(building.metadata || {}),
          ownerId
        ]
      );
      return this._formatBuilding(res.rows[0]);
    } catch (err) {
      if (err.code === '23505') {
        throw createHttpError(`Building '${building.id}' already exists`, 'BUILDING_EXISTS', 409);
      }
      throw err;
    }
  }

  async updateBuilding(buildingId, updates) {
    const res = await this.db.query(
      `UPDATE buildings
       SET name = COALESCE($2, name),
           address = COALESCE($3, address),
           category = COALESCE($4, category),
           latitude = COALESCE($5, latitude),
           longitude = COALESCE($6, longitude),
           metadata = COALESCE($7, metadata),
           updated_at = CURRENT_TIMESTAMP
       WHERE id = $1
         AND COALESCE(is_archived, FALSE) = FALSE
       RETURNING *`,
      [
        buildingId,
        updates.name ?? null,
        updates.address ?? null,
        updates.category ?? null,
        updates.latitude ?? null,
        updates.longitude ?? null,
        updates.metadata !== undefined ? JSON.stringify(updates.metadata) : null
      ]
    );
    if (res.rowCount === 0) {
      throw createHttpError(`Building '${buildingId}' not found`, 'BUILDING_NOT_FOUND', 404);
    }
    return this._formatBuilding(res.rows[0]);
  }

  async deleteBuilding(buildingId, actorId = null) {
    const res = await this.db.query(
      `UPDATE buildings
       SET is_archived = TRUE,
           is_published = FALSE,
           qr_enabled = FALSE,
           archived_at = CURRENT_TIMESTAMP,
           archived_by = $2,
           updated_at = CURRENT_TIMESTAMP
       WHERE id = $1
         AND COALESCE(is_archived, FALSE) = FALSE
       RETURNING id`,
      [buildingId, actorId]
    );
    if (res.rowCount === 0) {
      throw createHttpError(`Building '${buildingId}' not found`, 'BUILDING_NOT_FOUND', 404);
    }
    return { deleted: true, archived: true, id: res.rows[0].id };
  }

  async unpublishBuilding(buildingId) {
    const res = await this.db.query(
      `UPDATE buildings
       SET is_published = FALSE,
           qr_enabled = FALSE,
           updated_at = CURRENT_TIMESTAMP
       WHERE id = $1
         AND COALESCE(is_archived, FALSE) = FALSE
       RETURNING *`,
      [buildingId]
    );
    if (res.rowCount === 0) {
      throw createHttpError(`Building '${buildingId}' not found`, 'BUILDING_NOT_FOUND', 404);
    }
    return this._formatBuilding(res.rows[0]);
  }

  async generateQrForBuilding(buildingId, { floorId = null, regenerate = false } = {}) {
    const building = await this.getBuildingById(buildingId);
    if (!building) {
      throw createHttpError(`Building '${buildingId}' not found`, 'BUILDING_NOT_FOUND', 404);
    }
    if (!building.isPublished) {
      throw createHttpError(
        'Building must be published before generating a QR code.',
        'MAP_NOT_PUBLISHED',
        400
      );
    }
    if (floorId) {
      await this._assertFloorInBuilding(buildingId, floorId);
    }
    const publicMapId = !building.publicMapId || regenerate
      ? `map-${crypto.randomBytes(6).toString('hex')}`
      : building.publicMapId;

    const res = await this.db.query(
      `UPDATE buildings
       SET public_map_id = $2,
           qr_enabled = TRUE,
           qr_floor_id = COALESCE($3, qr_floor_id),
           updated_at = CURRENT_TIMESTAMP
       WHERE id = $1
         AND COALESCE(is_archived, FALSE) = FALSE
       RETURNING *`,
      [buildingId, publicMapId, floorId]
    );
    return this._formatBuilding(res.rows[0]);
  }

  async revokeQrForBuilding(buildingId) {
    const res = await this.db.query(
      `UPDATE buildings
       SET qr_enabled = FALSE,
           updated_at = CURRENT_TIMESTAMP
       WHERE id = $1
         AND COALESCE(is_archived, FALSE) = FALSE
       RETURNING *`,
      [buildingId]
    );
    if (res.rowCount === 0) {
      throw createHttpError(`Building '${buildingId}' not found`, 'BUILDING_NOT_FOUND', 404);
    }
    return this._formatBuilding(res.rows[0]);
  }

  async resolvePublicMap(publicMapId) {
    if (!publicMapId || typeof publicMapId !== 'string') {
      throw createHttpError('Invalid public map identifier', 'INVALID_PUBLIC_MAP_ID', 400);
    }
    const res = await this.db.query(
      'SELECT * FROM buildings WHERE public_map_id = $1',
      [publicMapId.trim()]
    );
    if (res.rowCount === 0) {
      throw createHttpError('Public map not found', 'MAP_NOT_FOUND', 404);
    }
    const row = res.rows[0];
    if (row.is_archived) {
      throw createHttpError('This building map has been deleted or archived.', 'MAP_DELETED', 410);
    }
    if (!row.is_published) {
      throw createHttpError('This map is currently unpublished.', 'MAP_UNPUBLISHED', 403);
    }
    if (!row.qr_enabled) {
      throw createHttpError('This QR code has been revoked by the creator.', 'QR_REVOKED', 410);
    }

    const graph = await this.getBuildingGraph(row.id, { role: 'admin' });
    if (!graph.floors || graph.floors.length === 0) {
      throw createHttpError('No published floors available for this map.', 'FLOOR_NOT_FOUND', 404);
    }

    const verRes = await this.db.query(
      `SELECT version_number, version_tag, created_at
       FROM map_versions
       WHERE building_id = $1 AND COALESCE(is_deleted, FALSE) = FALSE
       ORDER BY version_number DESC
       LIMIT 1`,
      [row.id]
    );
    const latestVersion = verRes.rows[0] || null;
    const defaultFloorId = row.qr_floor_id && graph.floors.some((f) => f.id === row.qr_floor_id)
      ? row.qr_floor_id
      : graph.floors[0].id;

    // Strip internal ownerId from public payload
    const publicBuilding = { ...graph.building };
    delete publicBuilding.ownerId;

    return {
      publicMapId: row.public_map_id,
      building: publicBuilding,
      floors: graph.floors,
      defaultFloorId,
      nodes: graph.nodes,
      edges: graph.edges,
      semanticMetadata: graph.semanticMetadata,
      publishedVersion: latestVersion
        ? {
            versionNumber: latestVersion.version_number,
            versionTag: latestVersion.version_tag,
            publishedAt: latestVersion.created_at
          }
        : null
    };
  }

  async getFloors(buildingId, viewer = null) {
    await this._assertBuildingReadable(buildingId, viewer);
    const res = await this.db.query(
      'SELECT * FROM floors WHERE building_id = $1 ORDER BY floor_number ASC',
      [buildingId]
    );
    return res.rows.map((r) => this._formatFloor(r));
  }

  async createFloor(buildingId, floor) {
    const bld = await this.getBuildingById(buildingId);
    if (!bld) {
      throw createHttpError(`Building '${buildingId}' not found`, 'BUILDING_NOT_FOUND', 404);
    }
    try {
      const res = await this.db.query(
        `INSERT INTO floors (id, building_id, floor_number, name, elevation, metadata)
         VALUES ($1, $2, $3, $4, $5, $6)
         RETURNING *`,
        [
          floor.id,
          buildingId,
          floor.floorNumber,
          floor.name,
          floor.elevation ?? 0.0,
          JSON.stringify(floor.metadata || {})
        ]
      );
      return this._formatFloor(res.rows[0]);
    } catch (err) {
      if (err.code === '23505') {
        throw createHttpError(
          `Floor '${floor.id}' or floorNumber ${floor.floorNumber} already exists in building '${buildingId}'`,
          'FLOOR_EXISTS',
          409
        );
      }
      throw err;
    }
  }

  async updateFloor(buildingId, floorId, updates) {
    const res = await this.db.query(
      `UPDATE floors
       SET floor_number = COALESCE($3, floor_number),
           name = COALESCE($4, name),
           elevation = COALESCE($5, elevation),
           metadata = COALESCE($6, metadata),
           updated_at = CURRENT_TIMESTAMP
       WHERE id = $1 AND building_id = $2
       RETURNING *`,
      [
        floorId,
        buildingId,
        updates.floorNumber ?? null,
        updates.name ?? null,
        updates.elevation ?? null,
        updates.metadata !== undefined ? JSON.stringify(updates.metadata) : null
      ]
    );
    if (res.rowCount === 0) {
      throw createHttpError(
        `Floor '${floorId}' not found in building '${buildingId}'`,
        'FLOOR_NOT_FOUND',
        404
      );
    }
    return this._formatFloor(res.rows[0]);
  }

  async deleteFloor(buildingId, floorId) {
    const client = await this.db.pool.connect();
    try {
      await client.query('BEGIN');
      await this._assertFloorInBuilding(buildingId, floorId, client);
      const nodesRes = await client.query(
        'SELECT id FROM nodes WHERE floor_id = $1',
        [floorId]
      );
      const nodeIds = nodesRes.rows.map((r) => r.id);
      let edgeIds = [];
      if (nodeIds.length > 0) {
        const edgesRes = await client.query(
          'SELECT id FROM edges WHERE start_node_id = ANY($1) OR end_node_id = ANY($1)',
          [nodeIds]
        );
        edgeIds = edgesRes.rows.map((r) => r.id);
      }

      const entityIds = [floorId, ...nodeIds, ...edgeIds];
      if (entityIds.length > 0) {
        await client.query(
          'DELETE FROM semantic_metadata WHERE entity_id = ANY($1)',
          [entityIds]
        );
      }
      if (edgeIds.length > 0) {
        await client.query(
          'DELETE FROM edges WHERE id = ANY($1)',
          [edgeIds]
        );
      }
      if (nodeIds.length > 0) {
        await client.query(
          'DELETE FROM nodes WHERE floor_id = $1',
          [floorId]
        );
      }
      const delRes = await client.query(
        'DELETE FROM floors WHERE id = $1 AND building_id = $2 RETURNING id',
        [floorId, buildingId]
      );
      const remFloors = await client.query(
        'SELECT COUNT(*)::int AS cnt FROM floors WHERE building_id = $1',
        [buildingId]
      );
      const remainingFloorCount = remFloors.rows[0]?.cnt ?? 0;
      await client.query(
        `UPDATE buildings
         SET qr_floor_id = CASE WHEN qr_floor_id = $2 THEN NULL ELSE qr_floor_id END,
             qr_enabled = CASE WHEN $3 = 0 THEN FALSE ELSE qr_enabled END,
             is_published = CASE WHEN $3 = 0 THEN FALSE ELSE is_published END,
             updated_at = CURRENT_TIMESTAMP
         WHERE id = $1`,
        [buildingId, floorId, remainingFloorCount]
      );
      await client.query('COMMIT');
      return {
        deleted: true,
        id: delRes.rows[0].id,
        deletedNodes: nodeIds.length,
        deletedEdges: edgeIds.length,
        remainingFloors: remainingFloorCount
      };
    } catch (err) {
      await client.query('ROLLBACK');
      throw err;
    } finally {
      client.release();
    }
  }

  async _assertFloorInBuilding(buildingId, floorId, client = this.db) {
    const res = await client.query(
      `SELECT f.*
       FROM floors f
       INNER JOIN buildings b ON b.id = f.building_id
       WHERE f.id = $1
         AND f.building_id = $2
         AND COALESCE(b.is_archived, FALSE) = FALSE`,
      [floorId, buildingId]
    );
    if (res.rowCount === 0) {
      throw createHttpError(
        `Floor '${floorId}' not found in building '${buildingId}'`,
        'FLOOR_NOT_FOUND',
        404
      );
    }
    return this._formatFloor(res.rows[0]);
  }

  async getFloorGraph(buildingId, floorId, viewer = null) {
    await this._assertBuildingReadable(buildingId, viewer);
    const floor = await this._assertFloorInBuilding(buildingId, floorId);
    const nodesRes = await this.db.query(
      'SELECT * FROM nodes WHERE floor_id = $1 ORDER BY created_at ASC, id ASC',
      [floorId]
    );
    const nodes = nodesRes.rows.map((r) => this._formatNode(r));
    const nodeIds = nodes.map((n) => n.id);

    let edges = [];
    let semanticMetadata = [];
    if (nodeIds.length > 0) {
      const edgesRes = await this.db.query(
        'SELECT * FROM edges WHERE start_node_id = ANY($1) OR end_node_id = ANY($1) ORDER BY created_at ASC, id ASC',
        [nodeIds]
      );
      edges = edgesRes.rows.map((r) => this._formatEdge(r));
    }

    const entityIds = [...nodeIds, floorId, buildingId];
    const metaRes = await this.db.query(
      'SELECT * FROM semantic_metadata WHERE entity_id = ANY($1)',
      [entityIds]
    );
    semanticMetadata = metaRes.rows.map((r) => this._formatMetadata(r));

    return {
      buildingId,
      floorId,
      floor,
      nodes,
      edges,
      semanticMetadata
    };
  }

  async getBuildingGraph(buildingId, viewer = null) {
    const building = await this._assertBuildingReadable(buildingId, viewer);

    const floorsRes = await this.db.query(
      'SELECT * FROM floors WHERE building_id = $1 ORDER BY floor_number ASC',
      [buildingId]
    );
    const floors = floorsRes.rows.map((r) => this._formatFloor(r));
    const floorIds = floors.map((f) => f.id);

    let nodes = [];
    let edges = [];
    if (floorIds.length > 0) {
      const nodesRes = await this.db.query(
        'SELECT * FROM nodes WHERE floor_id = ANY($1) ORDER BY created_at ASC, id ASC',
        [floorIds]
      );
      nodes = nodesRes.rows.map((r) => this._formatNode(r));
      const nodeIds = nodes.map((n) => n.id);

      if (nodeIds.length > 0) {
        const edgesRes = await this.db.query(
          'SELECT * FROM edges WHERE start_node_id = ANY($1) OR end_node_id = ANY($1) ORDER BY created_at ASC, id ASC',
          [nodeIds]
        );
        edges = edgesRes.rows.map((r) => this._formatEdge(r));
      }
    }

    const entityIds = [...nodes.map((n) => n.id), ...floorIds, buildingId];
    const metaRes = await this.db.query(
      'SELECT * FROM semantic_metadata WHERE entity_id = ANY($1)',
      [entityIds]
    );
    const semanticMetadata = metaRes.rows.map((r) => this._formatMetadata(r));

    return {
      buildingId,
      building,
      floors,
      nodes,
      edges,
      semanticMetadata
    };
  }

  async upsertNode(buildingId, floorId, node) {
    await this._assertFloorInBuilding(buildingId, floorId);
    if (node.floorId && node.floorId !== floorId) {
      throw createHttpError(
        `Node floorId '${node.floorId}' does not match route floorId '${floorId}'`,
        'FLOOR_MISMATCH',
        400
      );
    }

    const res = await this.db.query(
      `INSERT INTO nodes (id, name, category, floor_id, x, y, accessible, metadata)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
       ON CONFLICT (id) DO UPDATE SET
         name = EXCLUDED.name,
         category = EXCLUDED.category,
         x = EXCLUDED.x,
         y = EXCLUDED.y,
         accessible = EXCLUDED.accessible,
         metadata = EXCLUDED.metadata,
         updated_at = CURRENT_TIMESTAMP
       WHERE nodes.floor_id = $4
       RETURNING *`,
      [
        node.id,
        node.name,
        node.category,
        floorId,
        node.x,
        node.y,
        node.accessible ?? true,
        JSON.stringify(node.metadata || {})
      ]
    );
    if (res.rowCount === 0) {
      throw createHttpError(
        `Node '${node.id}' cannot be modified on floor '${floorId}'`,
        'NODE_CONFLICT',
        409
      );
    }
    return this._formatNode(res.rows[0]);
  }

  async updateNode(buildingId, floorId, nodeId, updates) {
    await this._assertFloorInBuilding(buildingId, floorId);
    const res = await this.db.query(
      `UPDATE nodes
       SET name = COALESCE($3, name),
           category = COALESCE($4, category),
           x = COALESCE($5, x),
           y = COALESCE($6, y),
           accessible = COALESCE($7, accessible),
           metadata = COALESCE($8, metadata),
           updated_at = CURRENT_TIMESTAMP
       WHERE id = $1 AND floor_id = $2
       RETURNING *`,
      [
        nodeId,
        floorId,
        updates.name ?? null,
        updates.category ?? null,
        updates.x ?? null,
        updates.y ?? null,
        updates.accessible ?? null,
        updates.metadata !== undefined ? JSON.stringify(updates.metadata) : null
      ]
    );
    if (res.rowCount === 0) {
      throw createHttpError(`Node '${nodeId}' not found on floor '${floorId}'`, 'NODE_NOT_FOUND', 404);
    }
    return this._formatNode(res.rows[0]);
  }

  async deleteNode(buildingId, floorId, nodeId) {
    await this._assertFloorInBuilding(buildingId, floorId);
    const res = await this.db.query(
      'DELETE FROM nodes WHERE id = $1 AND floor_id = $2 RETURNING id',
      [nodeId, floorId]
    );
    if (res.rowCount === 0) {
      throw createHttpError(`Node '${nodeId}' not found on floor '${floorId}'`, 'NODE_NOT_FOUND', 404);
    }
    return { deleted: true, id: res.rows[0].id };
  }

  async upsertEdge(buildingId, floorId, edge) {
    await this._assertFloorInBuilding(buildingId, floorId);
    const nodesRes = await this.db.query(
      `SELECT n.id, n.floor_id, f.building_id
       FROM nodes n
       JOIN floors f ON f.id = n.floor_id
       WHERE n.id = ANY($1)`,
      [[edge.startNodeId, edge.endNodeId]]
    );
    if (nodesRes.rowCount < 2) {
      throw createHttpError(
        `Both startNodeId ('${edge.startNodeId}') and endNodeId ('${edge.endNodeId}') must exist`,
        'NODE_NOT_FOUND',
        404
      );
    }
    const invalidBuilding = nodesRes.rows.some((r) => r.building_id !== buildingId);
    if (invalidBuilding) {
      throw createHttpError(
        `Edge endpoints must belong to building '${buildingId}'`,
        'BUILDING_MISMATCH',
        400
      );
    }

    const res = await this.db.query(
      `INSERT INTO edges (id, start_node_id, end_node_id, distance, bearing, accessible, blocked, metadata)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
       ON CONFLICT (id) DO UPDATE SET
         start_node_id = EXCLUDED.start_node_id,
         end_node_id = EXCLUDED.end_node_id,
         distance = EXCLUDED.distance,
         bearing = EXCLUDED.bearing,
         accessible = EXCLUDED.accessible,
         blocked = EXCLUDED.blocked,
         metadata = EXCLUDED.metadata,
         updated_at = CURRENT_TIMESTAMP
       WHERE EXISTS (
         SELECT 1 FROM nodes n
         JOIN floors f ON f.id = n.floor_id
         WHERE n.id = edges.start_node_id AND f.building_id = $9
       )
       RETURNING *`,
      [
        edge.id,
        edge.startNodeId,
        edge.endNodeId,
        edge.distance,
        edge.bearing,
        edge.accessible ?? true,
        edge.blocked ?? false,
        JSON.stringify(edge.metadata || {}),
        buildingId
      ]
    );
    if (res.rowCount === 0) {
      throw createHttpError(
        `Edge '${edge.id}' cannot be modified in building '${buildingId}'`,
        'EDGE_CONFLICT',
        409
      );
    }
    return this._formatEdge(res.rows[0]);
  }

  async updateEdge(buildingId, floorId, edgeId, updates) {
    await this._assertFloorInBuilding(buildingId, floorId);
    const res = await this.db.query(
      `UPDATE edges
       SET distance = COALESCE($2, distance),
           bearing = COALESCE($3, bearing),
           accessible = COALESCE($4, accessible),
           blocked = COALESCE($5, blocked),
           metadata = COALESCE($6, metadata),
           updated_at = CURRENT_TIMESTAMP
       WHERE id = $1
         AND (
           start_node_id IN (SELECT id FROM nodes WHERE floor_id = $7)
           OR end_node_id IN (SELECT id FROM nodes WHERE floor_id = $7)
         )
       RETURNING *`,
      [
        edgeId,
        updates.distance ?? null,
        updates.bearing ?? null,
        updates.accessible ?? null,
        updates.blocked ?? null,
        updates.metadata !== undefined ? JSON.stringify(updates.metadata) : null,
        floorId
      ]
    );
    if (res.rowCount === 0) {
      throw createHttpError(`Edge '${edgeId}' not found on floor '${floorId}'`, 'EDGE_NOT_FOUND', 404);
    }
    return this._formatEdge(res.rows[0]);
  }

  async deleteEdge(buildingId, floorId, edgeId) {
    await this._assertFloorInBuilding(buildingId, floorId);
    const res = await this.db.query(
      `DELETE FROM edges
       WHERE id = $1
         AND (
           start_node_id IN (SELECT id FROM nodes WHERE floor_id = $2)
           OR end_node_id IN (SELECT id FROM nodes WHERE floor_id = $2)
         )
       RETURNING id`,
      [edgeId, floorId]
    );
    if (res.rowCount === 0) {
      throw createHttpError(`Edge '${edgeId}' not found on floor '${floorId}'`, 'EDGE_NOT_FOUND', 404);
    }
    return { deleted: true, id: res.rows[0].id };
  }
}

module.exports = new MappingRepository();
module.exports.MappingRepository = MappingRepository;
