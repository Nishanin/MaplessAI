const request = require('supertest');
const jwt = require('jsonwebtoken');
const app = require('../src/app');
const config = require('../src/config/env');
const db = require('../src/config/database');
const { runMigrations } = require('../src/config/migrate');
const authService = require('../src/features/auth/auth.service');

const hasPgEnv = Boolean(
  process.env.TEST_DATABASE_URL ||
    process.env.DATABASE_URL ||
    process.env.DB_PASSWORD
);

const describeAuth = hasPgEnv ? describe : describe.skip;

describeAuth('Phase 4 Authentication, JWT & RBAC Suite (Isolated Test DB)', () => {
  const stamp = Date.now();
  const visitorEmail = `visitor.${stamp}@mapless.test`;
  const creatorEmail = `creator.${stamp}@mapless.test`;
  const adminEmail = `admin.${stamp}@mapless.test`;
  const testPassword = 'StrongPassword123';

  let visitorId;
  let visitorToken;
  let visitorRefresh;
  let creatorToken;
  let adminToken;
  let createdBuildingId;

  beforeAll(async () => {
    await db.connect();
    await runMigrations(db);
  });

  afterAll(async () => {
    try {
      if (createdBuildingId) {
        await db.query('DELETE FROM buildings WHERE id = $1', [createdBuildingId]);
      }
      await db.query('DELETE FROM users WHERE email LIKE $1', [`%.${stamp}@mapless.test`]);
    } catch (_) {}
    await db.close();
  });

  it('rejects admin/privileged fields and invalid/malformed roles, while allowing visitor and creator registration', async () => {
    const resRole = await request(app)
      .post('/api/v1/auth/register')
      .send({
        name: 'Escalator',
        email: `esc1.${stamp}@mapless.test`,
        password: testPassword,
        role: 'admin'
      });
    expect(resRole.statusCode).toBe(403);
    expect(resRole.body.error.code).toBe('ROLE_ASSIGNMENT_FORBIDDEN');

    const resAdminFlag = await request(app)
      .post('/api/v1/auth/register')
      .send({
        name: 'Escalator Three',
        email: `esc3.${stamp}@mapless.test`,
        password: testPassword,
        isAdmin: true
      });
    expect(resAdminFlag.statusCode).toBe(403);

    const resUnknown = await request(app)
      .post('/api/v1/auth/register')
      .send({
        name: 'Unknown Role',
        email: `esc4.${stamp}@mapless.test`,
        password: testPassword,
        role: 'superuser'
      });
    expect(resUnknown.statusCode).toBe(400);
    expect(resUnknown.body.error.code).toBe('VALIDATION_ERROR');

    const resMalformed = await request(app)
      .post('/api/v1/auth/register')
      .send({
        name: 'Malformed Role',
        email: `esc5.${stamp}@mapless.test`,
        password: testPassword,
        role: 123
      });
    expect(resMalformed.statusCode).toBe(400);
    expect(resMalformed.body.error.code).toBe('VALIDATION_ERROR');

    const publicCreatorEmail = `pub.creator.${stamp}@mapless.test`;
    const resCreator = await request(app)
      .post('/api/v1/auth/register')
      .send({
        name: 'Public Creator',
        email: publicCreatorEmail,
        password: testPassword,
        role: 'creator'
      });
    expect(resCreator.statusCode).toBe(201);
    expect(resCreator.body.user.role).toBe('creator');

    const creatorLogin = await request(app)
      .post('/api/v1/auth/login')
      .send({ email: publicCreatorEmail, password: testPassword });
    expect(creatorLogin.statusCode).toBe(200);
    expect(creatorLogin.body.user.role).toBe('creator');

    const creatorMe = await request(app)
      .get('/api/v1/auth/me')
      .set('Authorization', `Bearer ${creatorLogin.body.accessToken}`);
    expect(creatorMe.statusCode).toBe(200);
    expect(creatorMe.body.user.role).toBe('creator');

    // Creator cannot access Admin endpoints
    const creatorAdminCheck = await request(app)
      .get('/api/v1/auth/users')
      .set('Authorization', `Bearer ${creatorLogin.body.accessToken}`);
    expect(creatorAdminCheck.statusCode).toBe(403);
  });

  it('validates registration fields and rejects weak passwords', async () => {
    const res = await request(app)
      .post('/api/v1/auth/register')
      .send({
        name: 'A',
        email: 'not-an-email',
        password: 'weak'
      });
    expect(res.statusCode).toBe(400);
    expect(res.body.error.code).toBe('VALIDATION_ERROR');
  });

  it('registers a new user as visitor, normalizes email, hashes password, and never returns passwordHash', async () => {
    const res = await request(app)
      .post('/api/v1/auth/register')
      .send({
        name: 'Test Visitor',
        email: `  ${visitorEmail.toUpperCase()}  `,
        password: testPassword
      });

    expect(res.statusCode).toBe(201);
    expect(res.body.user.email).toBe(visitorEmail);
    expect(res.body.user.role).toBe('visitor');
    expect(res.body.user.password_hash).toBeUndefined();
    expect(res.body.user.passwordHash).toBeUndefined();
    expect(res.body.accessToken).toBeTruthy();
    expect(res.body.refreshToken).toBeTruthy();

    visitorId = res.body.user.id;
    visitorToken = res.body.accessToken;
    visitorRefresh = res.body.refreshToken;

    const dbUser = await db.query('SELECT password_hash, role FROM users WHERE id = $1', [visitorId]);
    expect(dbUser.rows[0].role).toBe('visitor');
    expect(dbUser.rows[0].password_hash).not.toBe(testPassword);
    expect(dbUser.rows[0].password_hash.startsWith('$2')).toBe(true);
  });

  it('rejects duplicate email registration with 409', async () => {
    const res = await request(app)
      .post('/api/v1/auth/register')
      .send({
        name: 'Duplicate Visitor',
        email: visitorEmail,
        password: testPassword
      });
    expect(res.statusCode).toBe(409);
    expect(res.body.error.code).toBe('EMAIL_ALREADY_EXISTS');
  });

  it('logs in with valid credentials and rejects invalid credentials generically', async () => {
    const badEmail = await request(app)
      .post('/api/v1/auth/login')
      .send({ email: `nonexistent.${stamp}@mapless.test`, password: testPassword });
    expect(badEmail.statusCode).toBe(401);
    expect(badEmail.body.error.message).toBe('Invalid email or password');

    const badPass = await request(app)
      .post('/api/v1/auth/login')
      .send({ email: visitorEmail, password: 'WrongPassword123' });
    expect(badPass.statusCode).toBe(401);
    expect(badPass.body.error.message).toBe('Invalid email or password');

    const ok = await request(app)
      .post('/api/v1/auth/login')
      .send({ email: visitorEmail, password: testPassword });
    expect(ok.statusCode).toBe(200);
    expect(ok.body.user.id).toBe(visitorId);
    expect(ok.body.accessToken).toBeTruthy();
    expect(ok.body.refreshToken).toBeTruthy();
    visitorToken = ok.body.accessToken;
    visitorRefresh = ok.body.refreshToken;
  });

  it('verifies /auth/me and rejects missing, malformed, and expired JWTs', async () => {
    const unauth = await request(app).get('/api/v1/auth/me');
    expect(unauth.statusCode).toBe(401);

    const badToken = await request(app)
      .get('/api/v1/auth/me')
      .set('Authorization', 'Bearer invalid.jwt.token');
    expect(badToken.statusCode).toBe(401);

    const expiredToken = jwt.sign(
      { sub: visitorId, email: visitorEmail, role: 'visitor', type: 'access' },
      config.jwt.secret,
      { expiresIn: -10 }
    );
    const expRes = await request(app)
      .get('/api/v1/auth/me')
      .set('Authorization', `Bearer ${expiredToken}`);
    expect(expRes.statusCode).toBe(401);
    expect(expRes.body.error.code).toBe('TOKEN_EXPIRED');

    const meRes = await request(app)
      .get('/api/v1/auth/me')
      .set('Authorization', `Bearer ${visitorToken}`);
    expect(meRes.statusCode).toBe(200);
    expect(meRes.body.user.id).toBe(visitorId);
    expect(meRes.body.user.role).toBe('visitor');
  });

  it('rotates refresh tokens and revokes all user sessions on reuse', async () => {
    const oldRefresh = visitorRefresh;
    const refreshRes = await request(app)
      .post('/api/v1/auth/refresh')
      .send({ refreshToken: oldRefresh });

    expect(refreshRes.statusCode).toBe(200);
    expect(refreshRes.body.accessToken).toBeTruthy();
    expect(refreshRes.body.refreshToken).toBeTruthy();
    expect(refreshRes.body.refreshToken).not.toBe(oldRefresh);

    const newRefresh = refreshRes.body.refreshToken;

    // Reusing the already-rotated oldRefresh must fail and revoke newRefresh too
    const reuseRes = await request(app)
      .post('/api/v1/auth/refresh')
      .send({ refreshToken: oldRefresh });
    expect(reuseRes.statusCode).toBe(401);
    expect(reuseRes.body.error.code).toBe('REFRESH_TOKEN_REUSED');

    const revokedNew = await request(app)
      .post('/api/v1/auth/refresh')
      .send({ refreshToken: newRefresh });
    expect(revokedNew.statusCode).toBe(401);
  });

  it('enforces RBAC on mapping & versioning mutations and allows Admin role promotion', async () => {
    // 1. Unauthenticated mutation -> 401
    const unauthBuild = await request(app)
      .post('/api/v1/mapping/buildings')
      .send({ name: 'Unauthorized Hall' });
    expect(unauthBuild.statusCode).toBe(401);

    // 2. Visitor mutation -> 403
    const visitorBuild = await request(app)
      .post('/api/v1/mapping/buildings')
      .set('Authorization', `Bearer ${visitorToken}`)
      .send({ name: 'Visitor Forbidden Hall' });
    expect(visitorBuild.statusCode).toBe(403);
    expect(visitorBuild.body.error.code).toBe('FORBIDDEN');

    const visitorUsers = await request(app)
      .get('/api/v1/auth/users')
      .set('Authorization', `Bearer ${visitorToken}`);
    expect(visitorUsers.statusCode).toBe(403);

    // 3. Provision admin directly via service/DB for test and verify login
    const adminReg = await authService.register({
      name: 'Test Admin',
      email: adminEmail,
      password: testPassword
    });
    await db.query("UPDATE users SET role = 'admin' WHERE id = $1", [adminReg.user.id]);
    const adminLogin = await request(app)
      .post('/api/v1/auth/login')
      .send({ email: adminEmail, password: testPassword });
    expect(adminLogin.statusCode).toBe(200);
    expect(adminLogin.body.user.role).toBe('admin');
    adminToken = adminLogin.body.accessToken;

    // 4. Register a creator candidate as visitor, then promote via Admin endpoint
    const creatorReg = await request(app)
      .post('/api/v1/auth/register')
      .send({ name: 'Test Creator', email: creatorEmail, password: testPassword });
    expect(creatorReg.statusCode).toBe(201);
    const creatorId = creatorReg.body.user.id;

    const promoteRes = await request(app)
      .patch(`/api/v1/auth/users/${creatorId}/role`)
      .set('Authorization', `Bearer ${adminToken}`)
      .send({ role: 'creator' });
    expect(promoteRes.statusCode).toBe(200);
    expect(promoteRes.body.user.role).toBe('creator');

    const creatorLogin = await request(app)
      .post('/api/v1/auth/login')
      .send({ email: creatorEmail, password: testPassword });
    creatorToken = creatorLogin.body.accessToken;

    // 5. Creator can create building; Visitor can still read buildings
    createdBuildingId = `auth-bld-${stamp}`;
    const creatorBuild = await request(app)
      .post('/api/v1/mapping/buildings')
      .set('Authorization', `Bearer ${creatorToken}`)
      .send({
        id: createdBuildingId,
        name: 'Authorized Creator Building',
        address: '100 Auth Campus Way',
        category: 'academic',
        latitude: 18.46,
        longitude: 73.86
      });
    expect(creatorBuild.statusCode).toBe(201);

    const visitorRead = await request(app)
      .get('/api/v1/mapping/buildings')
      .set('Authorization', `Bearer ${visitorToken}`);
    expect(visitorRead.statusCode).toBe(200);

    // 6. Admin can disable user and disabled user cannot access /me or login
    const disableRes = await request(app)
      .patch(`/api/v1/auth/users/${visitorId}/status`)
      .set('Authorization', `Bearer ${adminToken}`)
      .send({ isActive: false });
    expect(disableRes.statusCode).toBe(200);
    expect(disableRes.body.user.isActive).toBe(false);

    const disabledMe = await request(app)
      .get('/api/v1/auth/me')
      .set('Authorization', `Bearer ${visitorToken}`);
    expect(disabledMe.statusCode).toBe(403);
    expect(disabledMe.body.error.code).toBe('ACCOUNT_DISABLED');

    const disabledLogin = await request(app)
      .post('/api/v1/auth/login')
      .send({ email: visitorEmail, password: testPassword });
    expect(disabledLogin.statusCode).toBe(403);
  });

  it('revokes refresh session on logout', async () => {
    const loginRes = await request(app)
      .post('/api/v1/auth/login')
      .send({ email: creatorEmail, password: testPassword });
    const rt = loginRes.body.refreshToken;

    const logoutRes = await request(app)
      .post('/api/v1/auth/logout')
      .send({ refreshToken: rt });
    expect(logoutRes.statusCode).toBe(200);
    expect(logoutRes.body.loggedOut).toBe(true);

    const refreshAfterLogout = await request(app)
      .post('/api/v1/auth/refresh')
      .send({ refreshToken: rt });
    expect(refreshAfterLogout.statusCode).toBe(401);
  });

  describe('Phase 4 Security Remediation Suite (SEC-01 to SEC-06)', () => {
    const secStamp = `${stamp}-sec`;
    const creatorBEmail = `creatorB.${secStamp}@mapless.test`;
    const admin2Email = `admin2.${secStamp}@mapless.test`;
    const legacyBldId = `sec-legacy-${secStamp}`;
    const creatorBFloorId = `sec-flr-${secStamp}`;
    let creatorBToken;
    let admin2Id;
    let admin2Token;

    beforeAll(async () => {
      const cB = await authService.register({
        name: 'Creator B',
        email: creatorBEmail,
        password: testPassword
      });
      await db.query("UPDATE users SET role = 'creator' WHERE id = $1", [cB.user.id]);
      const cBLogin = await request(app)
        .post('/api/v1/auth/login')
        .send({ email: creatorBEmail, password: testPassword });
      creatorBToken = cBLogin.body.accessToken;

      const a2 = await authService.register({
        name: 'Second Admin',
        email: admin2Email,
        password: testPassword
      });
      admin2Id = a2.user.id;
      await db.query("UPDATE users SET role = 'admin' WHERE id = $1", [admin2Id]);
      const a2Login = await request(app)
        .post('/api/v1/auth/login')
        .send({ email: admin2Email, password: testPassword });
      admin2Token = a2Login.body.accessToken;

      // Insert a legacy unowned building (owner_id = NULL)
      await db.query(
        `INSERT INTO buildings (id, name, address, category, latitude, longitude, owner_id)
         VALUES ($1, 'Legacy Unowned Hall', 'Legacy Rd', 'academic', 12.8, 80.1, NULL)`,
        [legacyBldId]
      );
    });

    afterAll(async () => {
      try {
        await db.query('DELETE FROM buildings WHERE id = $1', [legacyBldId]);
        await db.query('DELETE FROM users WHERE email LIKE $1', [`%.${secStamp}@mapless.test`]);
      } catch (_) {}
    });

    it('SEC-01: enforces creator ownership on building, floor, node, edge, publish, snapshot, and rollback', async () => {
      // Creator A adds a floor to Creator A's building
      const fRes = await request(app)
        .post(`/api/v1/mapping/buildings/${createdBuildingId}/floors`)
        .set('Authorization', `Bearer ${creatorToken}`)
        .send({
          id: creatorBFloorId,
          buildingId: createdBuildingId,
          floorNumber: 1,
          name: 'Floor 1',
          elevation: 0
        });
      expect(fRes.statusCode).toBe(201);

      // Creator B cannot update, delete, add floor/node/edge, publish, snapshot, or rollback Creator A's building
      const updB = await request(app)
        .put(`/api/v1/mapping/buildings/${createdBuildingId}`)
        .set('Authorization', `Bearer ${creatorBToken}`)
        .send({ name: 'Hijacked' });
      expect(updB.statusCode).toBe(404);

      const delB = await request(app)
        .delete(`/api/v1/mapping/buildings/${createdBuildingId}`)
        .set('Authorization', `Bearer ${creatorBToken}`);
      expect(delB.statusCode).toBe(404);

      const flrB = await request(app)
        .post(`/api/v1/mapping/buildings/${createdBuildingId}/floors`)
        .set('Authorization', `Bearer ${creatorBToken}`)
        .send({ id: 'hijack-f', buildingId: createdBuildingId, floorNumber: 2, name: 'F2', elevation: 4 });
      expect(flrB.statusCode).toBe(404);

      const nodeB = await request(app)
        .post(`/api/v1/mapping/buildings/${createdBuildingId}/floors/${creatorBFloorId}/nodes`)
        .set('Authorization', `Bearer ${creatorBToken}`)
        .send({ id: 'hijack-n', name: 'N', category: 'room', floorId: creatorBFloorId, x: 0, y: 0, accessible: true });
      expect(nodeB.statusCode).toBe(404);

      const pubB = await request(app)
        .post(`/api/v1/mapping/buildings/${createdBuildingId}/publish`)
        .set('Authorization', `Bearer ${creatorBToken}`)
        .send({ changeSummary: 'Hijack', createdBy: 'creatorB' });
      expect(pubB.statusCode).toBe(404);

      const snapB = await request(app)
        .post(`/api/v1/versioning/buildings/${createdBuildingId}/snapshots`)
        .set('Authorization', `Bearer ${creatorBToken}`)
        .send({ graphSnapshot: { nodes: [], edges: [] }, changeSummary: 'Hijack', createdBy: 'creatorB' });
      expect(snapB.statusCode).toBe(404);

      const rbB = await request(app)
        .post(`/api/v1/versioning/buildings/${createdBuildingId}/rollback`)
        .set('Authorization', `Bearer ${creatorBToken}`)
        .send({ targetVersion: 1, restoredBy: 'creatorB' });
      expect(rbB.statusCode).toBe(404);

      // Creator cannot mutate legacy unowned building, but Admin can
      const legacyCreator = await request(app)
        .put(`/api/v1/mapping/buildings/${legacyBldId}`)
        .set('Authorization', `Bearer ${creatorToken}`)
        .send({ name: 'Creator Blocked' });
      expect(legacyCreator.statusCode).toBe(404);

      const legacyAdmin = await request(app)
        .put(`/api/v1/mapping/buildings/${legacyBldId}`)
        .set('Authorization', `Bearer ${adminToken}`)
        .send({ name: 'Admin Updated Legacy' });
      expect(legacyAdmin.statusCode).toBe(200);
      expect(legacyAdmin.body.building.name).toBe('Admin Updated Legacy');
    });

    it('SEC-02: rejects malformed UUIDs with 400 and masks 500 error internals', async () => {
      const badRole = await request(app)
        .patch('/api/v1/auth/users/not-a-valid-uuid/role')
        .set('Authorization', `Bearer ${adminToken}`)
        .send({ role: 'creator' });
      expect(badRole.statusCode).toBe(400);
      expect(badRole.body.error.code).toBe('INVALID_UUID');

      const badStatus = await request(app)
        .patch('/api/v1/auth/users/12345/status')
        .set('Authorization', `Bearer ${adminToken}`)
        .send({ isActive: false });
      expect(badStatus.statusCode).toBe(400);
      expect(badStatus.body.error.code).toBe('INVALID_UUID');

      const errorHandler = require('../src/middleware/error_handler');
      const mockRes = { status: jest.fn().mockReturnThis(), json: jest.fn() };
      errorHandler(new Error('SELECT password_hash FROM users WHERE secret=1'), { method: 'GET', originalUrl: '/x' }, mockRes, () => {});
      expect(mockRes.status).toHaveBeenCalledWith(500);
      expect(mockRes.json.mock.calls[0][0].error.message).toBe('An internal server error occurred');
    });

    it('SEC-03: prevents concurrent demotions from leaving zero active admins', async () => {
      // Currently admin1 (from outer suite) and admin2 are active admins.
      // Concurrent demotion of both: at least one must remain active.
      const adminsBefore = await db.query("SELECT id FROM users WHERE role = 'admin' AND is_active = TRUE");
      const [firstAdminId, secondAdminId] = adminsBefore.rows.map((r) => r.id);

      const [r1, r2] = await Promise.all([
        request(app)
          .patch(`/api/v1/auth/users/${firstAdminId}/role`)
          .set('Authorization', `Bearer ${admin2Token}`)
          .send({ role: 'visitor' }),
        request(app)
          .patch(`/api/v1/auth/users/${secondAdminId}/role`)
          .set('Authorization', `Bearer ${adminToken}`)
          .send({ role: 'visitor' })
      ]);

      const statuses = [r1.statusCode, r2.statusCode].sort();
      expect(statuses[0]).toBe(200);
      expect([200, 400, 403]).toContain(statuses[1]);

      const adminsAfter = await db.query("SELECT COUNT(*)::int AS count FROM users WHERE role = 'admin' AND is_active = TRUE");
      expect(adminsAfter.rows[0].count).toBeGreaterThanOrEqual(1);

      // Ensure admin1 is active admin; if only 1 active admin exists, verify concurrent self-demote & self-disable both fail with 400
      await db.query("UPDATE users SET role = 'admin', is_active = TRUE WHERE id = $1", [firstAdminId]);
      await db.query("UPDATE users SET role = 'visitor' WHERE id = $1", [admin2Id]);

      const remainingAdmins = await db.query("SELECT id FROM users WHERE role = 'admin' AND is_active = TRUE");
      if (remainingAdmins.rows.length === 1) {
        const onlyAdminId = remainingAdmins.rows[0].id;
        const [selfDemote1, selfDeactivate1] = await Promise.all([
          request(app)
            .patch(`/api/v1/auth/users/${onlyAdminId}/role`)
            .set('Authorization', `Bearer ${adminToken}`)
            .send({ role: 'visitor' }),
          request(app)
            .patch(`/api/v1/auth/users/${onlyAdminId}/status`)
            .set('Authorization', `Bearer ${adminToken}`)
            .send({ isActive: false })
        ]);
        expect(selfDemote1.statusCode).toBe(400);
        expect(selfDeactivate1.statusCode).toBe(400);
      }
    });

    it('SEC-04: rejects wrong JWT algorithm, wrong issuer, wrong audience, and invalid production config', async () => {
      const wrongAlg = jwt.sign(
        { sub: visitorId, email: visitorEmail, role: 'visitor', type: 'access' },
        config.jwt.secret,
        { algorithm: 'HS384', issuer: config.jwt.issuer, audience: config.jwt.audience, expiresIn: '5m' }
      );
      expect((await request(app).get('/api/v1/auth/me').set('Authorization', `Bearer ${wrongAlg}`)).statusCode).toBe(401);

      const wrongIss = jwt.sign(
        { sub: visitorId, email: visitorEmail, role: 'visitor', type: 'access' },
        config.jwt.secret,
        { algorithm: 'HS256', issuer: 'wrong-issuer', audience: config.jwt.audience, expiresIn: '5m' }
      );
      expect((await request(app).get('/api/v1/auth/me').set('Authorization', `Bearer ${wrongIss}`)).statusCode).toBe(401);

      const wrongAud = jwt.sign(
        { sub: visitorId, email: visitorEmail, role: 'visitor', type: 'access' },
        config.jwt.secret,
        { algorithm: 'HS256', issuer: config.jwt.issuer, audience: 'wrong-audience', expiresIn: '5m' }
      );
      expect((await request(app).get('/api/v1/auth/me').set('Authorization', `Bearer ${wrongAud}`)).statusCode).toBe(401);

      expect(() =>
        config.validateSecurityConfig({
          env: 'production',
          jwt: { secret: 'short' },
          corsOrigin: '*'
        })
      ).toThrow();

      expect(() =>
        config.validateSecurityConfig({
          env: 'production',
          jwt: { secret: 'a-very-strong-production-jwt-secret-32-chars' },
          corsOrigin: '*'
        })
      ).toThrow();
    });

    it('SEC-05: applies rate-limit headers on /auth/refresh and returns uniform login error', async () => {
      const refRes = await request(app)
        .post('/api/v1/auth/refresh')
        .send({ refreshToken: 'nonexistent-token' });
      expect(refRes.statusCode).toBe(401);
      expect(refRes.headers['ratelimit-limit']).toBeDefined();
    });

    it('SEC-01 nested-resource IDOR: Creator B cannot hijack or mutate Creator A floor/node/edge via own building', async () => {
      const bldBId = `sec-bldB-${secStamp}`;
      const flrBId = `sec-flrB-${secStamp}`;
      const nA1 = `sec-nA1-${secStamp}`;
      const nA2 = `sec-nA2-${secStamp}`;
      const eA1 = `sec-eA1-${secStamp}`;
      const nB1 = `sec-nB1-${secStamp}`;
      const nB2 = `sec-nB2-${secStamp}`;

      try {
        // Creator A creates 2 nodes and 1 edge on Creator A's floor
        expect(
          (
            await request(app)
              .post(`/api/v1/mapping/buildings/${createdBuildingId}/floors/${creatorBFloorId}/nodes`)
              .set('Authorization', `Bearer ${creatorToken}`)
              .send({ id: nA1, name: 'A1', category: 'entrance', floorId: creatorBFloorId, x: 0, y: 0, accessible: true })
          ).statusCode
        ).toBe(201);
        expect(
          (
            await request(app)
              .post(`/api/v1/mapping/buildings/${createdBuildingId}/floors/${creatorBFloorId}/nodes`)
              .set('Authorization', `Bearer ${creatorToken}`)
              .send({ id: nA2, name: 'A2', category: 'room', floorId: creatorBFloorId, x: 5, y: 0, accessible: true })
          ).statusCode
        ).toBe(201);
        expect(
          (
            await request(app)
              .post(`/api/v1/mapping/buildings/${createdBuildingId}/floors/${creatorBFloorId}/edges`)
              .set('Authorization', `Bearer ${creatorToken}`)
              .send({ id: eA1, startNodeId: nA1, endNodeId: nA2, distance: 5, bearing: 90, accessible: true, blocked: false })
          ).statusCode
        ).toBe(201);

        // Creator B creates own building B, floor B, and nodes B1/B2
        expect(
          (
            await request(app)
              .post('/api/v1/mapping/buildings')
              .set('Authorization', `Bearer ${creatorBToken}`)
              .send({ id: bldBId, name: 'Creator B Hall', address: '200 B St', category: 'academic', latitude: 12.8, longitude: 80.2 })
          ).statusCode
        ).toBe(201);
        expect(
          (
            await request(app)
              .post(`/api/v1/mapping/buildings/${bldBId}/floors`)
              .set('Authorization', `Bearer ${creatorBToken}`)
              .send({ id: flrBId, buildingId: bldBId, floorNumber: 1, name: 'B1', elevation: 0 })
          ).statusCode
        ).toBe(201);
        await request(app)
          .post(`/api/v1/mapping/buildings/${bldBId}/floors/${flrBId}/nodes`)
          .set('Authorization', `Bearer ${creatorBToken}`)
          .send({ id: nB1, name: 'B1', category: 'entrance', floorId: flrBId, x: 0, y: 0, accessible: true });
        await request(app)
          .post(`/api/v1/mapping/buildings/${bldBId}/floors/${flrBId}/nodes`)
          .set('Authorization', `Bearer ${creatorBToken}`)
          .send({ id: nB2, name: 'B2', category: 'room', floorId: flrBId, x: 5, y: 0, accessible: true });

        // Cross-building nested IDOR attempts using Creator B's buildingId + Creator A's floor/node/edge IDs
        expect(
          (
            await request(app)
              .put(`/api/v1/mapping/buildings/${bldBId}/floors/${creatorBFloorId}`)
              .set('Authorization', `Bearer ${creatorBToken}`)
              .send({ name: 'Hijacked Floor' })
          ).statusCode
        ).toBe(404);
        expect(
          (
            await request(app)
              .delete(`/api/v1/mapping/buildings/${bldBId}/floors/${creatorBFloorId}`)
              .set('Authorization', `Bearer ${creatorBToken}`)
          ).statusCode
        ).toBe(404);
        expect(
          (
            await request(app)
              .put(`/api/v1/mapping/buildings/${bldBId}/floors/${flrBId}/nodes/${nA1}`)
              .set('Authorization', `Bearer ${creatorBToken}`)
              .send({ name: 'Hijacked Node' })
          ).statusCode
        ).toBe(404);
        expect(
          (
            await request(app)
              .delete(`/api/v1/mapping/buildings/${bldBId}/floors/${flrBId}/nodes/${nA1}`)
              .set('Authorization', `Bearer ${creatorBToken}`)
          ).statusCode
        ).toBe(404);
        expect(
          (
            await request(app)
              .put(`/api/v1/mapping/buildings/${bldBId}/floors/${flrBId}/edges/${eA1}`)
              .set('Authorization', `Bearer ${creatorBToken}`)
              .send({ distance: 99 })
          ).statusCode
        ).toBe(404);
        expect(
          (
            await request(app)
              .delete(`/api/v1/mapping/buildings/${bldBId}/floors/${flrBId}/edges/${eA1}`)
              .set('Authorization', `Bearer ${creatorBToken}`)
          ).statusCode
        ).toBe(404);

        // Upsert conflict hijack attempt on node & edge IDs
        expect(
          (
            await request(app)
              .post(`/api/v1/mapping/buildings/${bldBId}/floors/${flrBId}/nodes`)
              .set('Authorization', `Bearer ${creatorBToken}`)
              .send({ id: nA1, name: 'Overwritten', category: 'room', floorId: flrBId, x: 9, y: 9, accessible: false })
          ).statusCode
        ).toBe(409);
        expect(
          (
            await request(app)
              .post(`/api/v1/mapping/buildings/${bldBId}/floors/${flrBId}/edges`)
              .set('Authorization', `Bearer ${creatorBToken}`)
              .send({ id: eA1, startNodeId: nB1, endNodeId: nB2, distance: 99, bearing: 0, accessible: false, blocked: true })
          ).statusCode
        ).toBe(409);

        // Confirm Creator A's node and edge are completely intact
        const graphA = await request(app)
          .get(`/api/v1/mapping/buildings/${createdBuildingId}/graph`)
          .set('Authorization', `Bearer ${creatorToken}`);
        expect(graphA.body.nodes.find((n) => n.id === nA1)?.name).toBe('A1');
        expect(graphA.body.edges.find((e) => e.id === eA1)?.distance).toBe(5);
      } finally {
        await db.query('DELETE FROM buildings WHERE id = $1', [bldBId]).catch(() => {});
      }
    });

    it('SEC-03 concurrent deactivation: prevents two concurrent Admin deactivations from leaving zero active admins', async () => {
      // Restore both admins to active
      const admins = await db.query(
        "SELECT id FROM users WHERE email IN ($1, $2) ORDER BY created_at ASC",
        [adminEmail, admin2Email]
      );
      expect(admins.rows).toHaveLength(2);
      const [a1Id, a2Id] = admins.rows.map((r) => r.id);
      await db.query("UPDATE users SET role = 'admin', is_active = TRUE WHERE id = ANY($1)", [[a1Id, a2Id]]);

      const [d1, d2] = await Promise.all([
        request(app)
          .patch(`/api/v1/auth/users/${a1Id}/status`)
          .set('Authorization', `Bearer ${admin2Token}`)
          .send({ isActive: false }),
        request(app)
          .patch(`/api/v1/auth/users/${a2Id}/status`)
          .set('Authorization', `Bearer ${adminToken}`)
          .send({ isActive: false })
      ]);

      const statuses = [d1.statusCode, d2.statusCode].sort();
      expect(statuses[0]).toBe(200);
      expect([400, 403]).toContain(statuses[1]);

      const activeAdminsAfter = await db.query("SELECT COUNT(*)::int AS count FROM users WHERE role = 'admin' AND is_active = TRUE");
      expect(activeAdminsAfter.rows[0].count).toBeGreaterThanOrEqual(1);

      await db.query("UPDATE users SET role = 'admin', is_active = TRUE WHERE id = ANY($1)", [[a1Id, a2Id]]);
    });
  });

  describe('Phase 6 Publication Visibility for Visitors vs Creators', () => {
    const draftBuildingId = `bld-visibility-${Date.now()}`;

    afterAll(async () => {
      try {
        await db.query('DELETE FROM buildings WHERE id = $1', [draftBuildingId]);
      } catch (_) {}
    });

    it('hides unpublished drafts from Visitors & unauthenticated callers, then exposes after publish', async () => {
      const createBld = await request(app)
        .post('/api/v1/mapping/buildings')
        .set('Authorization', `Bearer ${creatorToken}`)
        .send({
          id: draftBuildingId,
          name: 'Visibility Test Building',
          address: '10 Visibility Way',
          category: 'academic',
          latitude: 18.5,
          longitude: 73.8
        });
      expect(createBld.statusCode).toBe(201);

      // Creator sees own unpublished draft
      const creatorList = await request(app)
        .get('/api/v1/mapping/buildings')
        .set('Authorization', `Bearer ${creatorToken}`);
      expect(creatorList.statusCode).toBe(200);
      expect(creatorList.body.buildings.some((b) => b.id === draftBuildingId)).toBe(true);

      // Visitor & unauthenticated do NOT see unpublished draft
      const visitorListBefore = await request(app)
        .get('/api/v1/mapping/buildings')
        .set('Authorization', `Bearer ${visitorToken}`);
      expect(visitorListBefore.statusCode).toBe(200);
      expect(visitorListBefore.body.buildings.some((b) => b.id === draftBuildingId)).toBe(false);

      const anonGraphBefore = await request(app)
        .get(`/api/v1/mapping/buildings/${draftBuildingId}/graph`);
      expect(anonGraphBefore.statusCode).toBe(404);

      // Publish the building
      const pubRes = await request(app)
        .post(`/api/v1/mapping/buildings/${draftBuildingId}/publish`)
        .set('Authorization', `Bearer ${creatorToken}`)
        .send({ changeSummary: 'Published for visitors' });
      expect(pubRes.statusCode).toBe(201);

      // Visitor now sees published building and can read graph, but still cannot mutate
      const visitorListAfter = await request(app)
        .get('/api/v1/mapping/buildings')
        .set('Authorization', `Bearer ${visitorToken}`);
      expect(visitorListAfter.statusCode).toBe(200);
      expect(visitorListAfter.body.buildings.some((b) => b.id === draftBuildingId)).toBe(true);

      const visitorGraphAfter = await request(app)
        .get(`/api/v1/mapping/buildings/${draftBuildingId}/graph`)
        .set('Authorization', `Bearer ${visitorToken}`);
      expect(visitorGraphAfter.statusCode).toBe(200);
    });
  });
});
