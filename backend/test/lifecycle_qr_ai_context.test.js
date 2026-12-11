const request = require('supertest');
const app = require('../src/app');
const db = require('../src/config/database');
const { runMigrations } = require('../src/config/migrate');

const hasPgEnv = Boolean(
  process.env.TEST_DATABASE_URL ||
    process.env.DATABASE_URL ||
    process.env.DB_PASSWORD
);

const describeIfPg = hasPgEnv ? describe : describe.skip;

describeIfPg('Phase 1-10 Backend Readiness: AI Building/Floor Context, Local QR Sharing & Map Lifecycle', () => {
  const stamp = Date.now();
  const creatorAEmail = `creator.a.${stamp}@mapless.test`;
  const creatorBEmail = `creator.b.${stamp}@mapless.test`;
  const visitorEmail = `visitor.qr.${stamp}@mapless.test`;
  const password = 'StrongPassword123';

  const bldA = `bld-life-a-${stamp}`;
  const bldB = `bld-life-b-${stamp}`;
  const flrA1 = `flr-a1-${stamp}`;
  const flrA2 = `flr-a2-${stamp}`;
  const flrB1 = `flr-b1-${stamp}`;
  const nodeKitchen = `node-kitchen-${stamp}`;
  const nodeRoom = `node-room-${stamp}`;
  const nodeUpstairs = `node-up-${stamp}`;
  const nodeLibB = `node-lib-b-${stamp}`;
  const edgeKR = `edge-kr-${stamp}`;

  let creatorAToken;
  let creatorBToken;
  let visitorToken;
  let publicMapId;

  beforeAll(async () => {
    await db.connect();
    await runMigrations(db);

    const regA = await request(app).post('/api/v1/auth/register').send({
      name: 'Creator A',
      email: creatorAEmail,
      password,
      role: 'creator'
    });
    creatorAToken = regA.body.accessToken;

    const regB = await request(app).post('/api/v1/auth/register').send({
      name: 'Creator B',
      email: creatorBEmail,
      password,
      role: 'creator'
    });
    creatorBToken = regB.body.accessToken;

    const regV = await request(app).post('/api/v1/auth/register').send({
      name: 'Visitor QR',
      email: visitorEmail,
      password,
      role: 'visitor'
    });
    visitorToken = regV.body.accessToken;

    // Seed Building A (2 floors) and Building B (1 floor)
    await request(app)
      .post('/api/v1/mapping/buildings')
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({
        id: bldA,
        name: 'Chaitanya Apartments',
        address: 'Bibvewadi',
        category: 'residential',
        latitude: 18.46,
        longitude: 73.86
      });
    await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/floors`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ id: flrA1, floorNumber: 1, name: 'Ground Floor', elevation: 0 });
    await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/floors`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ id: flrA2, floorNumber: 2, name: 'First Floor', elevation: 4 });
    await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/floors/${flrA1}/nodes`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ id: nodeKitchen, floorId: flrA1, name: 'Kitchen', category: 'room', x: 0, y: 0, accessible: true });
    await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/floors/${flrA1}/nodes`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ id: nodeRoom, floorId: flrA1, name: 'Study Room', category: 'room', x: 3, y: 0, accessible: true });
    await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/floors/${flrA2}/nodes`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ id: nodeUpstairs, floorId: flrA2, name: 'Terrace Lounge', category: 'room', x: 0, y: 0, accessible: true });
    await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/floors/${flrA1}/edges`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ id: edgeKR, startNodeId: nodeKitchen, endNodeId: nodeRoom, distance: 3, bearing: 90, accessible: true, blocked: false });

    await request(app)
      .post('/api/v1/mapping/buildings')
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({
        id: bldB,
        name: 'Library Annex',
        address: 'Campus North',
        category: 'academic',
        latitude: 18.47,
        longitude: 73.87
      });
    await request(app)
      .post(`/api/v1/mapping/buildings/${bldB}/floors`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ id: flrB1, floorNumber: 1, name: 'Reading Hall', elevation: 0 });
    await request(app)
      .post(`/api/v1/mapping/buildings/${bldB}/floors/${flrB1}/nodes`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ id: nodeLibB, floorId: flrB1, name: 'Central Archive', category: 'library', x: 1, y: 1, accessible: true });
  });

  afterAll(async () => {
    try {
      await db.query('DELETE FROM buildings WHERE id = ANY($1)', [[bldA, bldB]]);
      await db.query('DELETE FROM users WHERE email = ANY($1)', [[creatorAEmail, creatorBEmail, visitorEmail]]);
    } catch (_) {}
    await db.close();
  });

  it('1. AI status is deterministic and AI queries reject unpublished buildings and cross-building floor mismatches', async () => {
    const statusRes = await request(app).get('/api/v1/ai/status');
    expect(statusRes.statusCode).toBe(200);
    expect(statusRes.body.provider).toBe('deterministic');
    expect(statusRes.body.mode).toBe('deterministic');
    expect(statusRes.body.model).toBe('MockSlmProvider');
    expect(statusRes.body.available).toBe(true);

    // Unpublished Building A rejected for Visitor
    const unpubVisitorRes = await request(app)
      .post('/api/v1/ai/query')
      .set('Authorization', `Bearer ${visitorToken}`)
      .send({ text: 'Take me to Kitchen', buildingId: bldA });
    expect(unpubVisitorRes.statusCode).toBe(404);

    // Cross-building floor mismatch rejected
    const mismatchRes = await request(app)
      .post('/api/v1/ai/query')
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ text: 'Take me to Kitchen', buildingId: bldB, userContext: { currentFloorId: flrA1 } });
    expect(mismatchRes.statusCode).toBe(404);
    expect(mismatchRes.body.error.code).toBe('FLOOR_NOT_FOUND');

    // Creator querying Building A + Floor 1 resolves Kitchen (never VIT static graph)
    const kitchenRes = await request(app)
      .post('/api/v1/ai/query')
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ text: 'Take me to Kitchen', buildingId: bldA, userContext: { currentFloorId: flrA1 } });
    expect(kitchenRes.statusCode).toBe(200);
    expect(kitchenRes.body.targetNodeId).toBe(nodeKitchen);
  });

  it('2. QR generation requires published state, uses local network URL, resolves publicly, and handles invalid/revoked states', async () => {
    // Generating QR before publishing fails cleanly
    const prePubQr = await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/qr`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ floorId: flrA1 });
    expect(prePubQr.statusCode).toBe(400);
    expect(prePubQr.body.error.code).toBe('MAP_NOT_PUBLISHED');

    // Publish Building A
    const pubRes = await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/publish`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ changeSummary: 'Published Chaitanya Apartments' });
    expect(pubRes.statusCode).toBe(201);

    // Visitor can now query AI for Building A
    const visitorAiRes = await request(app)
      .post('/api/v1/ai/query')
      .set('Authorization', `Bearer ${visitorToken}`)
      .send({ text: 'Take me to Kitchen', buildingId: bldA, userContext: { currentFloorId: flrA1 } });
    expect(visitorAiRes.statusCode).toBe(200);
    expect(visitorAiRes.body.targetNodeId).toBe(nodeKitchen);

    // Unauthorized Creator B cannot generate QR for Creator A's building
    const unauthQr = await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/qr`)
      .set('Authorization', `Bearer ${creatorBToken}`)
      .send({ floorId: flrA1 });
    expect([403, 404]).toContain(unauthQr.statusCode);

    // Creator A generates QR
    const qrRes = await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/qr`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ floorId: flrA1 });
    expect(qrRes.statusCode).toBe(200);
    expect(qrRes.body.publicMapId).toMatch(/^map-[a-f0-9]+$/);
    expect(qrRes.body.shareUrl).toBe(`http://10.215.58.176:3000/map/${qrRes.body.publicMapId}`);
    publicMapId = qrRes.body.publicMapId;

    // Public JSON resolution works without Creator auth & strips ownerId
    const pubResolve = await request(app).get(`/api/v1/public/maps/${publicMapId}`);
    expect(pubResolve.statusCode).toBe(200);
    expect(pubResolve.body.building.id).toBe(bldA);
    expect(pubResolve.body.building.ownerId).toBeUndefined();
    expect(pubResolve.body.defaultFloorId).toBe(flrA1);
    expect(pubResolve.body.edges).toHaveLength(1);

    // HTML landing fallback works
    const htmlRes = await request(app).get(`/map/${publicMapId}`);
    expect(htmlRes.statusCode).toBe(200);
    expect(htmlRes.text).toContain('Chaitanya Apartments');
    expect(htmlRes.text).toContain(`mapless://map/${publicMapId}`);

    // Invalid QR returns 404
    const invalidQr = await request(app).get('/api/v1/public/maps/map-doesnotexist');
    expect(invalidQr.statusCode).toBe(404);

    // Revoke QR -> returns 410 QR_REVOKED, then re-enabling restores
    const revokeRes = await request(app)
      .delete(`/api/v1/mapping/buildings/${bldA}/qr`)
      .set('Authorization', `Bearer ${creatorAToken}`);
    expect(revokeRes.statusCode).toBe(200);
    const revokedCheck = await request(app).get(`/api/v1/public/maps/${publicMapId}`);
    expect(revokedCheck.statusCode).toBe(410);
    expect(revokedCheck.body.error.code).toBe('QR_REVOKED');

    // Re-enable QR with same stable publicMapId
    const reEnableRes = await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/qr`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ floorId: flrA1 });
    expect(reEnableRes.statusCode).toBe(200);
    expect(reEnableRes.body.publicMapId).toBe(publicMapId);
  });

  it('3. Map Lifecycle: DB-verified unpublish, republish, floor deletion, transaction rollback, and archive', async () => {
    // Unauthorized unpublish / deleteFloor / deleteBuilding rejected (Creator B & Visitor)
    const unauthUnpub = await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/unpublish`)
      .set('Authorization', `Bearer ${creatorBToken}`);
    expect([403, 404]).toContain(unauthUnpub.statusCode);

    const visitorUnpub = await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/unpublish`)
      .set('Authorization', `Bearer ${visitorToken}`);
    expect(visitorUnpub.statusCode).toBe(403);

    const unauthDelFloor = await request(app)
      .delete(`/api/v1/mapping/buildings/${bldA}/floors/${flrA2}`)
      .set('Authorization', `Bearer ${creatorBToken}`);
    expect([403, 404]).toContain(unauthDelFloor.statusCode);

    const unauthDelBld = await request(app)
      .delete(`/api/v1/mapping/buildings/${bldA}`)
      .set('Authorization', `Bearer ${creatorBToken}`);
    expect([403, 404]).toContain(unauthDelBld.statusCode);

    // Unpublish succeeds and revokes both is_published and qr_enabled in PostgreSQL
    const unpubRes = await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/unpublish`)
      .set('Authorization', `Bearer ${creatorAToken}`);
    expect(unpubRes.statusCode).toBe(200);
    expect(unpubRes.body.building.isPublished).toBe(false);
    expect(unpubRes.body.building.qrEnabled).toBe(false);

    const dbAfterUnpub = await db.query(
      'SELECT is_published, is_archived, qr_enabled, public_map_id FROM buildings WHERE id = $1',
      [bldA]
    );
    expect(dbAfterUnpub.rows[0].is_published).toBe(false);
    expect(dbAfterUnpub.rows[0].is_archived).toBe(false);
    expect(dbAfterUnpub.rows[0].qr_enabled).toBe(false);
    expect(dbAfterUnpub.rows[0].public_map_id).toBe(publicMapId);

    // Unpublish preserves building, floors, nodes, and edges in PostgreSQL
    const floorsPreserved = await db.query('SELECT COUNT(*)::int AS cnt FROM floors WHERE building_id = $1', [bldA]);
    const nodesPreserved = await db.query(
      'SELECT COUNT(*)::int AS cnt FROM nodes WHERE floor_id IN (SELECT id FROM floors WHERE building_id = $1)',
      [bldA]
    );
    const edgesPreserved = await db.query('SELECT COUNT(*)::int AS cnt FROM edges WHERE id = $1', [edgeKR]);
    expect(floorsPreserved.rows[0].cnt).toBe(2);
    expect(nodesPreserved.rows[0].cnt).toBe(3);
    expect(edgesPreserved.rows[0].cnt).toBe(1);

    // Hidden from Visitor discovery & QR resolution
    const visList = await request(app)
      .get('/api/v1/mapping/buildings')
      .set('Authorization', `Bearer ${visitorToken}`);
    expect(visList.body.buildings.some((b) => b.id === bldA)).toBe(false);

    const qrUnpub = await request(app).get(`/api/v1/public/maps/${publicMapId}`);
    expect(qrUnpub.statusCode).toBe(403);
    expect(qrUnpub.body.error.code).toBe('MAP_UNPUBLISHED');

    // Snapshots preserved in PostgreSQL
    const verBefore = await db.query('SELECT COUNT(*)::int AS cnt FROM map_versions WHERE building_id = $1', [bldA]);
    expect(verBefore.rows[0].cnt).toBeGreaterThanOrEqual(1);

    // Republish restores is_published & Visitor discovery, and re-enabling QR restores public QR access
    const repubRes = await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/publish`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ changeSummary: 'Republished map' });
    expect(repubRes.statusCode).toBe(201);

    const dbAfterRepub = await db.query('SELECT is_published FROM buildings WHERE id = $1', [bldA]);
    expect(dbAfterRepub.rows[0].is_published).toBe(true);

    const visListRestored = await request(app)
      .get('/api/v1/mapping/buildings')
      .set('Authorization', `Bearer ${visitorToken}`);
    expect(visListRestored.body.buildings.some((b) => b.id === bldA)).toBe(true);

    // Old QR remains disabled after unpublish until Creator explicitly re-enables QR
    const qrStillRevoked = await request(app).get(`/api/v1/public/maps/${publicMapId}`);
    expect(qrStillRevoked.statusCode).toBe(410);
    expect(qrStillRevoked.body.error.code).toBe('QR_REVOKED');

    const reEnableAfterRepub = await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/qr`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ floorId: flrA1 });
    expect(reEnableAfterRepub.statusCode).toBe(200);

    const qrRestored = await request(app).get(`/api/v1/public/maps/${publicMapId}`);
    expect(qrRestored.statusCode).toBe(200);

    // Seed an extra node + edge + semantic metadata on flrA2 to test transactional rollback & full cascade cleanup
    const nodeUp2 = `node-up2-${stamp}`;
    const edgeUp = `edge-up-${stamp}`;
    await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/floors/${flrA2}/nodes`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ id: nodeUp2, floorId: flrA2, name: 'Roof Access', category: 'room', x: 2, y: 2, accessible: true });
    await request(app)
      .post(`/api/v1/mapping/buildings/${bldA}/floors/${flrA2}/edges`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ id: edgeUp, startNodeId: nodeUpstairs, endNodeId: nodeUp2, distance: 2, bearing: 45, accessible: true, blocked: false });
    await db.query(
      `INSERT INTO semantic_metadata (entity_id, entity_type, tags) VALUES ($1, 'edge', ARRAY['roof']) ON CONFLICT DO NOTHING`,
      [edgeUp]
    );

    // Test 12: Transaction rollback when DELETE FROM floors fails inside deleteFloor
    const { MappingRepository } = require('../src/features/mapping/mapping.repository');
    const failingRepo = new MappingRepository({
      query: (...args) => db.query(...args),
      pool: {
        connect: async () => {
          const realClient = await db.pool.connect();
          return {
            query: (sql, params) => {
              if (typeof sql === 'string' && sql.includes('DELETE FROM floors')) {
                return Promise.reject(new Error('SIMULATED_FLOOR_DELETE_FAILURE'));
              }
              return realClient.query(sql, params);
            },
            release: () => realClient.release()
          };
        }
      }
    });
    await expect(failingRepo.deleteFloor(bldA, flrA2)).rejects.toThrow('SIMULATED_FLOOR_DELETE_FAILURE');

    // Verify rollback preserved flrA2, its nodes, its edge, and edge semantic_metadata
    const flrA2StillThere = await db.query('SELECT COUNT(*)::int AS cnt FROM floors WHERE id = $1', [flrA2]);
    const flrA2NodesAfterRb = await db.query('SELECT COUNT(*)::int AS cnt FROM nodes WHERE floor_id = $1', [flrA2]);
    const flrA2EdgeAfterRb = await db.query('SELECT COUNT(*)::int AS cnt FROM edges WHERE id = $1', [edgeUp]);
    const flrA2MetaAfterRb = await db.query('SELECT COUNT(*)::int AS cnt FROM semantic_metadata WHERE entity_id = $1', [edgeUp]);
    expect(flrA2StillThere.rows[0].cnt).toBe(1);
    expect(flrA2NodesAfterRb.rows[0].cnt).toBe(2);
    expect(flrA2EdgeAfterRb.rows[0].cnt).toBe(1);
    expect(flrA2MetaAfterRb.rows[0].cnt).toBe(1);

    // Real Floor deletion deletes ONLY flrA2, its nodes, its edges, and its semantic_metadata; flrA1 remains intact
    const delFloorRes = await request(app)
      .delete(`/api/v1/mapping/buildings/${bldA}/floors/${flrA2}`)
      .set('Authorization', `Bearer ${creatorAToken}`);
    expect(delFloorRes.statusCode).toBe(200);

    const flrA2Gone = await db.query('SELECT COUNT(*)::int AS cnt FROM floors WHERE id = $1', [flrA2]);
    const flrA2NodesGone = await db.query('SELECT COUNT(*)::int AS cnt FROM nodes WHERE floor_id = $1', [flrA2]);
    const flrA2EdgeGone = await db.query('SELECT COUNT(*)::int AS cnt FROM edges WHERE id = $1', [edgeUp]);
    const flrA2MetaGone = await db.query('SELECT COUNT(*)::int AS cnt FROM semantic_metadata WHERE entity_id = $1', [edgeUp]);
    expect(flrA2Gone.rows[0].cnt).toBe(0);
    expect(flrA2NodesGone.rows[0].cnt).toBe(0);
    expect(flrA2EdgeGone.rows[0].cnt).toBe(0);
    expect(flrA2MetaGone.rows[0].cnt).toBe(0);

    const flrA1Intact = await db.query('SELECT COUNT(*)::int AS cnt FROM floors WHERE id = $1', [flrA1]);
    const flrA1NodesIntact = await db.query('SELECT COUNT(*)::int AS cnt FROM nodes WHERE floor_id = $1', [flrA1]);
    const flrA1EdgeIntact = await db.query('SELECT COUNT(*)::int AS cnt FROM edges WHERE id = $1', [edgeKR]);
    expect(flrA1Intact.rows[0].cnt).toBe(1);
    expect(flrA1NodesIntact.rows[0].cnt).toBe(2);
    expect(flrA1EdgeIntact.rows[0].cnt).toBe(1);

    // Building archive sets explicit archived state in PostgreSQL, blocks mutations/discovery/QR, and preserves snapshots
    const delBldRes = await request(app)
      .delete(`/api/v1/mapping/buildings/${bldA}`)
      .set('Authorization', `Bearer ${creatorAToken}`);
    expect(delBldRes.statusCode).toBe(200);
    expect(delBldRes.body.archived).toBe(true);

    const dbArchived = await db.query(
      'SELECT is_archived, is_published, qr_enabled, archived_at, archived_by FROM buildings WHERE id = $1',
      [bldA]
    );
    expect(dbArchived.rows[0].is_archived).toBe(true);
    expect(dbArchived.rows[0].is_published).toBe(false);
    expect(dbArchived.rows[0].qr_enabled).toBe(false);
    expect(dbArchived.rows[0].archived_at).not.toBeNull();
    expect(dbArchived.rows[0].archived_by).not.toBeNull();

    // Archived building cannot be mutated or accessed via Visitor/Creator/QR endpoints
    const mutArchived = await request(app)
      .put(`/api/v1/mapping/buildings/${bldA}`)
      .set('Authorization', `Bearer ${creatorAToken}`)
      .send({ name: 'Should Fail' });
    expect(mutArchived.statusCode).toBe(404);

    const qrDeleted = await request(app).get(`/api/v1/public/maps/${publicMapId}`);
    expect(qrDeleted.statusCode).toBe(410);
    expect(qrDeleted.body.error.code).toBe('MAP_DELETED');

    const creatorListAfter = await request(app)
      .get('/api/v1/mapping/buildings')
      .set('Authorization', `Bearer ${creatorAToken}`);
    expect(creatorListAfter.body.buildings.some((b) => b.id === bldA)).toBe(false);

    // Historical snapshots preserved in PostgreSQL
    const verAfter = await db.query('SELECT COUNT(*)::int AS cnt FROM map_versions WHERE building_id = $1', [bldA]);
    expect(verAfter.rows[0].cnt).toBeGreaterThanOrEqual(2);
  }, 20000);
});
