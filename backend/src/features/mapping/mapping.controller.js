const { validateContract } = require('../../utils/schema_validator');
const config = require('../../config/env');
const mappingRepo = require('./mapping.repository');
const versioningService = require('../versioning/versioning.service');

function escapeHtml(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

/**
 * Mapping Feature Controller (Owner: Nishant)
 * Handles PostgreSQL-backed indoor map creation, building/floor/node/edge CRUD,
 * graph retrieval, and transactional map publication.
 */
class MappingController {
  constructor(repo = mappingRepo, verService = versioningService) {
    this.repo = repo;
    this.versioningService = verService;

    this.getBuildings = this.getBuildings.bind(this);
    this.createBuilding = this.createBuilding.bind(this);
    this.updateBuilding = this.updateBuilding.bind(this);
    this.deleteBuilding = this.deleteBuilding.bind(this);
    this.getFloors = this.getFloors.bind(this);
    this.createFloor = this.createFloor.bind(this);
    this.updateFloor = this.updateFloor.bind(this);
    this.deleteFloor = this.deleteFloor.bind(this);
    this.getFloorGraph = this.getFloorGraph.bind(this);
    this.getBuildingGraph = this.getBuildingGraph.bind(this);
    this.createNode = this.createNode.bind(this);
    this.updateNode = this.updateNode.bind(this);
    this.deleteNode = this.deleteNode.bind(this);
    this.createEdge = this.createEdge.bind(this);
    this.updateEdge = this.updateEdge.bind(this);
    this.deleteEdge = this.deleteEdge.bind(this);
    this.publishBuildingMap = this.publishBuildingMap.bind(this);
    this.unpublishBuilding = this.unpublishBuilding.bind(this);
    this.generateQr = this.generateQr.bind(this);
    this.revokeQr = this.revokeQr.bind(this);
    this.resolvePublicMap = this.resolvePublicMap.bind(this);
    this.renderPublicMapPage = this.renderPublicMapPage.bind(this);
  }

  async getBuildings(req, res, next) {
    try {
      const buildings = await this.repo.getBuildings(req.user || null);
      res.status(200).json({ buildings });
    } catch (error) {
      next(error);
    }
  }

  async createBuilding(req, res, next) {
    try {
      const validation = validateContract('building', req.body);
      if (!validation.valid) {
        return res.status(400).json({
          error: {
            code: 'VALIDATION_FAILED',
            message: 'Invalid Building schema',
            details: validation.errors
          }
        });
      }
      const ownerId = req.user?.id || null;
      if (req.user?.role === 'creator' && !ownerId) {
        return res.status(401).json({
          error: {
            code: 'UNAUTHENTICATED',
            message: 'Authenticated creator identity is required'
          }
        });
      }
      const building = await this.repo.createBuilding(req.body, ownerId);
      res.status(201).json({
        success: true,
        building,
        message: 'Building created successfully'
      });
    } catch (error) {
      next(error);
    }
  }

  async updateBuilding(req, res, next) {
    try {
      const { buildingId } = req.params;
      const building = await this.repo.updateBuilding(buildingId, req.body);
      res.status(200).json({
        success: true,
        building,
        message: 'Building updated successfully'
      });
    } catch (error) {
      next(error);
    }
  }

  async deleteBuilding(req, res, next) {
    try {
      const { buildingId } = req.params;
      const result = await this.repo.deleteBuilding(buildingId, req.user?.id || null);
      res.status(200).json({
        success: true,
        ...result,
        message: 'Building archived and removed from visitor discovery'
      });
    } catch (error) {
      next(error);
    }
  }

  async unpublishBuilding(req, res, next) {
    try {
      const { buildingId } = req.params;
      const building = await this.repo.unpublishBuilding(buildingId);
      res.status(200).json({
        success: true,
        building,
        message: 'Building map unpublished successfully'
      });
    } catch (error) {
      next(error);
    }
  }

  async generateQr(req, res, next) {
    try {
      const { buildingId } = req.params;
      const { floorId = null, regenerate = false } = req.body || {};
      const building = await this.repo.generateQrForBuilding(buildingId, {
        floorId,
        regenerate: Boolean(regenerate)
      });
      const baseUrl = config.mapPublicBaseUrl;
      const shareUrl = `${baseUrl}/map/${building.publicMapId}`;
      res.status(200).json({
        success: true,
        buildingId: building.id,
        publicMapId: building.publicMapId,
        qrEnabled: building.qrEnabled,
        qrFloorId: building.qrFloorId,
        shareUrl,
        deepLink: `mapless://map/${building.publicMapId}`,
        building
      });
    } catch (error) {
      next(error);
    }
  }

  async revokeQr(req, res, next) {
    try {
      const { buildingId } = req.params;
      const building = await this.repo.revokeQrForBuilding(buildingId);
      res.status(200).json({
        success: true,
        buildingId: building.id,
        publicMapId: building.publicMapId,
        qrEnabled: building.qrEnabled,
        building,
        message: 'QR code access revoked'
      });
    } catch (error) {
      next(error);
    }
  }

  async resolvePublicMap(req, res, next) {
    try {
      const { publicMapId } = req.params;
      const resolved = await this.repo.resolvePublicMap(publicMapId);
      res.status(200).json({
        success: true,
        ...resolved,
        shareUrl: `${config.mapPublicBaseUrl}/map/${resolved.publicMapId}`
      });
    } catch (error) {
      next(error);
    }
  }

  async renderPublicMapPage(req, res) {
    const { publicMapId } = req.params;
    try {
      const resolved = await this.repo.resolvePublicMap(publicMapId);
      const buildingName = escapeHtml(resolved.building.name);
      const address = escapeHtml(resolved.building.address);
      const defaultFloor = resolved.floors.find((f) => f.id === resolved.defaultFloorId) || resolved.floors[0];
      const floorName = escapeHtml(defaultFloor?.name || 'Ground Floor');
      const deepLink = `mapless://map/${encodeURIComponent(resolved.publicMapId)}`;

      return res.status(200).type('html').send(`<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>${buildingName} — MapLess Indoor Map</title>
  <style>
    body { font-family: system-ui, -apple-system, sans-serif; margin: 0; padding: 24px; background: #f5f7fa; color: #1e293b; }
    .card { max-width: 480px; margin: 32px auto; background: #fff; border-radius: 14px; padding: 24px; box-shadow: 0 4px 18px rgba(0,0,0,0.08); }
    h1 { margin: 0 0 8px; font-size: 22px; color: #0f172a; }
    .meta { color: #475569; font-size: 14px; margin-bottom: 16px; }
    .btn { display: inline-block; background: #2563eb; color: #fff; text-decoration: none; padding: 12px 18px; border-radius: 8px; font-weight: 600; }
    .note { margin-top: 16px; font-size: 13px; color: #64748b; line-height: 1.5; }
  </style>
</head>
<body>
  <div class="card">
    <h1>${buildingName}</h1>
    <div class="meta">${address}<br/>Landing Floor: <strong>${floorName}</strong></div>
    <a class="btn" href="${deepLink}">Open in MapLess App</a>
    <p class="note">If the app does not open automatically, launch <strong>MapLess AI</strong> on your phone and tap <strong>Scan QR</strong> to load this indoor map.</p>
  </div>
</body>
</html>`);
    } catch (error) {
      const status = error.statusCode || 404;
      const msg = escapeHtml(error.message || 'This indoor map is unavailable.');
      return res.status(status).type('html').send(`<!doctype html>
<html lang="en">
<head><meta charset="utf-8" /><meta name="viewport" content="width=device-width, initial-scale=1" /><title>MapLess — Map Unavailable</title></head>
<body style="font-family:system-ui,sans-serif;padding:24px;background:#f5f7fa;">
  <div style="max-width:460px;margin:32px auto;background:#fff;border-radius:12px;padding:24px;">
    <h2>Indoor Map Unavailable</h2>
    <p>${msg}</p>
  </div>
</body>
</html>`);
    }
  }

  async getFloors(req, res, next) {
    try {
      const { buildingId } = req.params;
      const floors = await this.repo.getFloors(buildingId, req.user || null);
      res.status(200).json({ buildingId, floors });
    } catch (error) {
      next(error);
    }
  }

  async createFloor(req, res, next) {
    try {
      const { buildingId } = req.params;
      const payload = { ...req.body, buildingId };
      const validation = validateContract('floor', payload);
      if (!validation.valid) {
        return res.status(400).json({
          error: {
            code: 'VALIDATION_FAILED',
            message: 'Invalid Floor schema',
            details: validation.errors
          }
        });
      }
      const floor = await this.repo.createFloor(buildingId, payload);
      res.status(201).json({
        success: true,
        floor,
        message: 'Floor created successfully'
      });
    } catch (error) {
      next(error);
    }
  }

  async updateFloor(req, res, next) {
    try {
      const { buildingId, floorId } = req.params;
      const floor = await this.repo.updateFloor(buildingId, floorId, req.body);
      res.status(200).json({
        success: true,
        floor,
        message: 'Floor updated successfully'
      });
    } catch (error) {
      next(error);
    }
  }

  async deleteFloor(req, res, next) {
    try {
      const { buildingId, floorId } = req.params;
      const result = await this.repo.deleteFloor(buildingId, floorId);
      res.status(200).json({
        success: true,
        ...result,
        message: 'Floor deleted successfully'
      });
    } catch (error) {
      next(error);
    }
  }

  async getFloorGraph(req, res, next) {
    try {
      const { buildingId, floorId } = req.params;
      const graph = await this.repo.getFloorGraph(buildingId, floorId, req.user || null);
      res.status(200).json(graph);
    } catch (error) {
      next(error);
    }
  }

  async getBuildingGraph(req, res, next) {
    try {
      const { buildingId } = req.params;
      const graph = await this.repo.getBuildingGraph(buildingId, req.user || null);
      res.status(200).json(graph);
    } catch (error) {
      next(error);
    }
  }

  async createNode(req, res, next) {
    try {
      const { buildingId, floorId } = req.params;
      const payload = { ...req.body, floorId: req.body.floorId || floorId };
      const validation = validateContract('node', payload);
      if (!validation.valid) {
        return res.status(400).json({
          error: {
            code: 'VALIDATION_FAILED',
            message: 'Invalid Node schema',
            details: validation.errors
          }
        });
      }
      const node = await this.repo.upsertNode(buildingId, floorId, payload);
      res.status(201).json({
        success: true,
        node,
        message: 'Node saved successfully'
      });
    } catch (error) {
      next(error);
    }
  }

  async updateNode(req, res, next) {
    try {
      const { buildingId, floorId, nodeId } = req.params;
      const node = await this.repo.updateNode(buildingId, floorId, nodeId, req.body);
      res.status(200).json({
        success: true,
        node,
        message: 'Node updated successfully'
      });
    } catch (error) {
      next(error);
    }
  }

  async deleteNode(req, res, next) {
    try {
      const { buildingId, floorId, nodeId } = req.params;
      const result = await this.repo.deleteNode(buildingId, floorId, nodeId);
      res.status(200).json({
        success: true,
        ...result,
        message: 'Node deleted successfully'
      });
    } catch (error) {
      next(error);
    }
  }

  async createEdge(req, res, next) {
    try {
      const { buildingId, floorId } = req.params;
      const validation = validateContract('edge', req.body);
      if (!validation.valid) {
        return res.status(400).json({
          error: {
            code: 'VALIDATION_FAILED',
            message: 'Invalid Edge schema',
            details: validation.errors
          }
        });
      }
      const edge = await this.repo.upsertEdge(buildingId, floorId, req.body);
      res.status(201).json({
        success: true,
        edge,
        message: 'Edge saved successfully'
      });
    } catch (error) {
      next(error);
    }
  }

  async updateEdge(req, res, next) {
    try {
      const { buildingId, floorId, edgeId } = req.params;
      const edge = await this.repo.updateEdge(buildingId, floorId, edgeId, req.body);
      res.status(200).json({
        success: true,
        edge,
        message: 'Edge updated successfully'
      });
    } catch (error) {
      next(error);
    }
  }

  async deleteEdge(req, res, next) {
    try {
      const { buildingId, floorId, edgeId } = req.params;
      const result = await this.repo.deleteEdge(buildingId, floorId, edgeId);
      res.status(200).json({
        success: true,
        ...result,
        message: 'Edge deleted successfully'
      });
    } catch (error) {
      next(error);
    }
  }

  async publishBuildingMap(req, res, next) {
    try {
      const { buildingId } = req.params;
      const {
        snapshotData,
        graphSnapshot,
        changeSummary = 'Published building map',
        createdBy = 'creator',
        versionTag
      } = req.body;

      const resolvedActor = req.user?.email || req.user?.id || createdBy;
      const resolvedSnapshot = snapshotData || graphSnapshot || req.body;
      const version = await this.versioningService.createVersion(
        buildingId,
        resolvedSnapshot,
        changeSummary,
        resolvedActor,
        { versionTag }
      );

      res.status(201).json({
        success: true,
        version,
        message: `Map published as ${version.versionTag}`
      });
    } catch (error) {
      next(error);
    }
  }
}

module.exports = new MappingController();
module.exports.MappingController = MappingController;
