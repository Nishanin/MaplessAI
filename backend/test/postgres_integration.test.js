const request = require('supertest');
const bcrypt = require('bcryptjs');
const app = require('../src/app');
const db = require('../src/config/database');
const { runMigrations } = require('../src/config/migrate');
const authService = require('../src/features/auth/auth.service');
const versioningService = require('../src/features/versioning/versioning.service');
const versioningRepo = require('../src/features/versioning/versioning.repository');

const hasPgEnv = Boolean(
  process.env.TEST_DATABASE_URL ||
    process.env.DATABASE_URL ||
    process.env.DB_PASSWORD
);

const describePg = hasPgEnv ? describe : describe.skip;

describePg('PostgreSQL Integration & Persistence Suite (Isolated Test DB)', () => {
  const testBuildingId = `pg-bld-${Date.now()}`;
  const testFloorId = `pg-flr-${Date.now()}`;
  const node1Id = `pg-n1-${Date.now()}`;
  const node2Id = `pg-n2-${Date.now()}`;
  const edge1Id = `pg-e1-${Date.now()}`;
  const creatorEmail = `pg.creator.${Date.now()}@mapless.test`;
  let creatorToken;

  beforeAll(async () => {
    await db.connect();
    await runMigrations(db);
    const hash = await bcrypt.hash('StrongPassword123', 6);
    await db.query(
      `INSERT INTO users (name, email, password_hash, role, is_active)
       VALUES ($1, $2, $3, 'creator', TRUE)`,
      ['PG Creator', creatorEmail, hash]
    );
    const loginRes = await authService.login({
      email: creatorEmail,
      password: 'StrongPassword123'
    });
    creatorToken = loginRes.accessToken;
  });

  afterAll(async () => {
    try {
      await db.query('DELETE FROM buildings WHERE id LIKE $1', ['pg-bld-%']);
      await db.query('DELETE FROM users WHERE email = $1', [creatorEmail]);
    } catch (_) {}
    await db.close();
  });

  it('1 & 2. connects to PostgreSQL, passes /health/db, and applies migrations', async () => {
    const health = await db.healthCheck();
    expect(health.connected).toBe(true);

    const res = await request(app).get('/health/db');
    expect(res.statusCode).toBe(200);
    expect(res.body.database).toBe('connected');

    const migRes = await db.query('SELECT filename FROM schema_migrations ORDER BY filename ASC');
    const filenames = migRes.rows.map((r) => r.filename);
    expect(filenames).toContain('001_initial_schema.sql');
    expect(filenames).toContain('002_versioning_audit_and_indexes.sql');
    expect(filenames).toContain('003_users_and_version_snapshots.sql');
  });

  it('3. performs Building CRUD against PostgreSQL', async () => {
    const createRes = await request(app)
      .post('/api/v1/mapping/buildings')
      .set('Authorization', `Bearer ${creatorToken}`)
      .send({
        id: testBuildingId,
        name: 'PG Test Engineering Hall',
        address: '100 Test Campus Rd',
        category: 'academic',
        latitude: 18.46,
        longitude: 73.86
      });
    expect(createRes.statusCode).toBe(201);
    expect(createRes.body.building.id).toBe(testBuildingId);

    const listRes = await request(app)
      .get('/api/v1/mapping/buildings')
      .set('Authorization', `Bearer ${creatorToken}`);
    expect(listRes.statusCode).toBe(200);
    expect(listRes.body.buildings.some((b) => b.id === testBuildingId)).toBe(true);

    const updateRes = await request(app)
      .put(`/api/v1/mapping/buildings/${testBuildingId}`)
      .set('Authorization', `Bearer ${creatorToken}`)
      .send({ name: 'PG Test Hall Updated' });
    expect(updateRes.statusCode).toBe(200);
    expect(updateRes.body.building.name).toBe('PG Test Hall Updated');
  });

  it('4. performs Floor CRUD against PostgreSQL', async () => {
    const createRes = await request(app)
      .post(`/api/v1/mapping/buildings/${testBuildingId}/floors`)
      .set('Authorization', `Bearer ${creatorToken}`)
      .send({
        id: testFloorId,
        buildingId: testBuildingId,
        floorNumber: 1,
        name: 'Ground Floor',
        elevation: 0.0
      });
    expect(createRes.statusCode).toBe(201);
    expect(createRes.body.floor.id).toBe(testFloorId);

    const listRes = await request(app)
      .get(`/api/v1/mapping/buildings/${testBuildingId}/floors`)
      .set('Authorization', `Bearer ${creatorToken}`);
    expect(listRes.statusCode).toBe(200);
    expect(listRes.body.floors.some((f) => f.id === testFloorId)).toBe(true);

    const updateRes = await request(app)
      .put(`/api/v1/mapping/buildings/${testBuildingId}/floors/${testFloorId}`)
      .set('Authorization', `Bearer ${creatorToken}`)
      .send({ name: 'First Floor' });
    expect(updateRes.statusCode).toBe(200);
    expect(updateRes.body.floor.name).toBe('First Floor');
  });

  it('5 & 6 & 7. performs Node CRUD, Edge CRUD, and complete graph retrieval', async () => {
    const n1Res = await request(app)
      .post(`/api/v1/mapping/buildings/${testBuildingId}/floors/${testFloorId}/nodes`)
      .set('Authorization', `Bearer ${creatorToken}`)
      .send({
        id: node1Id,
        name: 'Main Entrance',
        category: 'entrance',
        floorId: testFloorId,
        x: 0,
        y: 0,
        accessible: true
      });
    expect(n1Res.statusCode).toBe(201);

    const n2Res = await request(app)
      .post(`/api/v1/mapping/buildings/${testBuildingId}/floors/${testFloorId}/nodes`)
      .set('Authorization', `Bearer ${creatorToken}`)
      .send({
        id: node2Id,
        name: 'Robotics Lab',
        category: 'laboratory',
        floorId: testFloorId,
        x: 12,
        y: 0,
        accessible: true
      });
    expect(n2Res.statusCode).toBe(201);

    const updNode = await request(app)
      .put(`/api/v1/mapping/buildings/${testBuildingId}/floors/${testFloorId}/nodes/${node2Id}`)
      .set('Authorization', `Bearer ${creatorToken}`)
      .send({ name: 'AI & Robotics Lab' });
    expect(updNode.statusCode).toBe(200);
    expect(updNode.body.node.name).toBe('AI & Robotics Lab');

    const e1Res = await request(app)
      .post(`/api/v1/mapping/buildings/${testBuildingId}/floors/${testFloorId}/edges`)
      .set('Authorization', `Bearer ${creatorToken}`)
      .send({
        id: edge1Id,
        startNodeId: node1Id,
        endNodeId: node2Id,
        distance: 12.0,
        bearing: 90.0,
        accessible: true,
        blocked: false
      });
    expect(e1Res.statusCode).toBe(201);

    const updEdge = await request(app)
      .put(`/api/v1/mapping/buildings/${testBuildingId}/floors/${testFloorId}/edges/${edge1Id}`)
      .set('Authorization', `Bearer ${creatorToken}`)
      .send({ distance: 12.5 });
    expect(updEdge.statusCode).toBe(200);
    expect(updEdge.body.edge.distance).toBe(12.5);

    const floorGraph = await request(app)
      .get(`/api/v1/mapping/buildings/${testBuildingId}/floors/${testFloorId}/graph`)
      .set('Authorization', `Bearer ${creatorToken}`);
    expect(floorGraph.statusCode).toBe(200);
    expect(floorGraph.body.nodes).toHaveLength(2);
    expect(floorGraph.body.edges).toHaveLength(1);

    const bldGraph = await request(app)
      .get(`/api/v1/mapping/buildings/${testBuildingId}/graph`)
      .set('Authorization', `Bearer ${creatorToken}`);
    expect(bldGraph.statusCode).toBe(200);
    expect(bldGraph.body.floors).toHaveLength(1);
    expect(bldGraph.body.nodes).toHaveLength(2);
  });

  it('8, 9, 10, 11, 12. publishes map, creates snapshots, compares versions, and rolls back atomically', async () => {
    expect(versioningRepo.isLivePostgres()).toBe(true);

    // v1 snapshot from current active DB state
    const pub1 = await request(app)
      .post(`/api/v1/mapping/buildings/${testBuildingId}/publish`)
      .set('Authorization', `Bearer ${creatorToken}`)
      .send({
        changeSummary: 'Initial published v1',
        createdBy: 'pg-tester'
      });
    expect(pub1.statusCode).toBe(201);
    expect(pub1.body.version.versionNumber).toBe(1);
    expect(pub1.body.version.graphSnapshot.nodes).toHaveLength(2);

    // Verify version_snapshots row was created
    const snapRow = await db.query(
      'SELECT node_count, edge_count, floor_count FROM version_snapshots WHERE version_id = $1',
      [pub1.body.version.id]
    );
    expect(snapRow.rowCount).toBe(1);
    expect(snapRow.rows[0].node_count).toBe(2);
    expect(snapRow.rows[0].edge_count).toBe(1);

    // v2 snapshot adding a 3rd node
    const node3Id = `pg-n3-${Date.now()}`;
    const snap2 = await request(app)
      .post(`/api/v1/versioning/buildings/${testBuildingId}/snapshots`)
      .set('Authorization', `Bearer ${creatorToken}`)
      .send({
        graphSnapshot: {
          floors: [{ id: testFloorId, buildingId: testBuildingId, floorNumber: 1, name: 'First Floor', elevation: 0 }],
          nodes: [
            { id: node1Id, name: 'Main Entrance', category: 'entrance', floorId: testFloorId, x: 0, y: 0, accessible: true },
            { id: node2Id, name: 'AI & Robotics Lab', category: 'laboratory', floorId: testFloorId, x: 12, y: 0, accessible: true },
            { id: node3Id, name: 'Seminar Hall', category: 'room', floorId: testFloorId, x: 20, y: 0, accessible: true }
          ],
          edges: [
            { id: edge1Id, startNodeId: node1Id, endNodeId: node2Id, distance: 12.5, bearing: 90, accessible: true, blocked: false }
          ]
        },
        changeSummary: 'Added Seminar Hall',
        createdBy: 'pg-tester'
      });
    expect(snap2.statusCode).toBe(201);
    expect(snap2.body.version.versionNumber).toBe(2);

    const histRes = await request(app).get(`/api/v1/versioning/buildings/${testBuildingId}/history`);
    expect(histRes.statusCode).toBe(200);
    expect(histRes.body.count).toBe(2);

    const cmpRes = await request(app)
      .post(`/api/v1/versioning/buildings/${testBuildingId}/compare`)
      .send({ baseVersion: 1, targetVersion: 2 });
    expect(cmpRes.statusCode).toBe(200);
    expect(cmpRes.body.diff.nodesAdded.map((n) => n.id)).toEqual([node3Id]);

    const rbRes = await request(app)
      .post(`/api/v1/versioning/buildings/${testBuildingId}/rollback`)
      .set('Authorization', `Bearer ${creatorToken}`)
      .send({ targetVersion: 1, restoredBy: 'pg-tester' });
    expect(rbRes.statusCode).toBe(200);
    expect(rbRes.body.newVersion.versionNumber).toBe(3);

    // Active DB graph should be restored to v1 (2 nodes, not 3)
    const activeGraph = await request(app).get(`/api/v1/mapping/buildings/${testBuildingId}/graph`);
    expect(activeGraph.statusCode).toBe(200);
    expect(activeGraph.body.nodes.map((n) => n.id)).not.toContain(node3Id);
    expect(activeGraph.body.nodes).toHaveLength(2);
  });

  it('13. rolls back transaction on failure without corrupting DB state', async () => {
    const tx = await versioningRepo.beginTransaction(testBuildingId);
    try {
      await tx.client.query(
        'UPDATE buildings SET name = $1 WHERE id = $2',
        ['SHOULD_ROLL_BACK', testBuildingId]
      );
      throw new Error('Simulated failure inside transaction');
    } catch (_) {
      await versioningRepo.rollbackTransaction(tx);
    }

    const bld = await db.query('SELECT name FROM buildings WHERE id = $1', [testBuildingId]);
    expect(bld.rows[0].name).toBe('PG Test Hall Updated');
  });

  it('14. persists buildings, graph, and versions after pool close/reconnect (simulated restart)', async () => {
    await db.close();
    await db.connect();

    const bldGraph = await request(app).get(`/api/v1/mapping/buildings/${testBuildingId}/graph`);
    expect(bldGraph.statusCode).toBe(200);
    expect(bldGraph.body.nodes).toHaveLength(2);

    const histRes = await request(app).get(`/api/v1/versioning/buildings/${testBuildingId}/history`);
    expect(histRes.statusCode).toBe(200);
    expect(histRes.body.count).toBe(3);

    // Cleanup node, edge, floor, building CRUD delete paths
    const delEdge = await request(app)
      .delete(`/api/v1/mapping/buildings/${testBuildingId}/floors/${testFloorId}/edges/${edge1Id}`)
      .set('Authorization', `Bearer ${creatorToken}`);
    expect(delEdge.statusCode).toBe(200);

    const delNode = await request(app)
      .delete(`/api/v1/mapping/buildings/${testBuildingId}/floors/${testFloorId}/nodes/${node2Id}`)
      .set('Authorization', `Bearer ${creatorToken}`);
    expect(delNode.statusCode).toBe(200);

    const delFloor = await request(app)
      .delete(`/api/v1/mapping/buildings/${testBuildingId}/floors/${testFloorId}`)
      .set('Authorization', `Bearer ${creatorToken}`);
    expect(delFloor.statusCode).toBe(200);

    const delBld = await request(app)
      .delete(`/api/v1/mapping/buildings/${testBuildingId}`)
      .set('Authorization', `Bearer ${creatorToken}`);
    expect(delBld.statusCode).toBe(200);
  });
});
