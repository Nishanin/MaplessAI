const crypto = require('crypto');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const config = require('../../config/env');
const authRepository = require('./auth.repository');
const {
  createAuthError,
  normalizeEmail,
  validateUuidParam,
  validateRegisterPayload,
  validateLoginPayload,
  validateRoleUpdatePayload,
  validateStatusUpdatePayload
} = require('./auth.validation');

// Precomputed dummy hash matching environment work factor to reduce login timing differences.
const DUMMY_PASSWORD_HASH = bcrypt.hashSync(
  'mapless-dummy-timing-check',
  config.env === 'test' ? 6 : 12
);

function toSafeUser(row) {
  if (!row) return null;
  return {
    id: row.id,
    name: row.name,
    email: row.email,
    role: row.role,
    isActive: row.is_active !== false,
    lastLoginAt: row.last_login_at || null,
    createdAt: row.created_at || null,
    updatedAt: row.updated_at || null
  };
}

function hashRefreshToken(rawToken) {
  return crypto.createHash('sha256').update(String(rawToken)).digest('hex');
}

function parseDurationMs(spec, fallbackMs) {
  if (typeof spec === 'number' && Number.isFinite(spec)) {
    return spec * 1000;
  }
  const match = /^(\d+)([smhd])$/i.exec(String(spec || '').trim());
  if (!match) return fallbackMs;
  const value = parseInt(match[1], 10);
  const unit = match[2].toLowerCase();
  const multipliers = {
    s: 1000,
    m: 60 * 1000,
    h: 60 * 60 * 1000,
    d: 24 * 60 * 60 * 1000
  };
  return value * (multipliers[unit] || 1000);
}

class AuthService {
  constructor(repo = authRepository) {
    this.repo = repo;
  }

  _getJwtSecret() {
    const secret = config.jwt?.secret;
    if (!secret) {
      throw createAuthError(
        500,
        'AUTH_MISCONFIGURED',
        'JWT_SECRET is not configured on the server'
      );
    }
    return secret;
  }

  _getSaltRounds() {
    return config.env === 'test' ? 6 : 12;
  }

  _signAccessToken(user) {
    return jwt.sign(
      {
        sub: user.id,
        email: user.email,
        role: user.role,
        type: 'access'
      },
      this._getJwtSecret(),
      {
        algorithm: config.jwt?.algorithm || 'HS256',
        issuer: config.jwt?.issuer || 'mapless-api',
        audience: config.jwt?.audience || 'mapless-mobile',
        expiresIn: config.jwt?.expiresIn || '15m'
      }
    );
  }

  async _issueTokens(user) {
    const accessToken = this._signAccessToken(user);
    const refreshToken = crypto.randomBytes(48).toString('hex');
    const tokenHash = hashRefreshToken(refreshToken);
    const refreshMs = parseDurationMs(
      config.jwt?.refreshExpiresIn || '7d',
      7 * 24 * 60 * 60 * 1000
    );
    const expiresAt = new Date(Date.now() + refreshMs);

    await this.repo.createRefreshToken({
      userId: user.id,
      tokenHash,
      expiresAt
    });

    return {
      accessToken,
      refreshToken,
      expiresIn: config.jwt?.expiresIn || '15m'
    };
  }

  async register(payload) {
    const { name, email, password, role } = validateRegisterPayload(payload);
    const existing = await this.repo.findByEmail(email);
    if (existing) {
      throw createAuthError(409, 'EMAIL_ALREADY_EXISTS', 'An account with this email already exists');
    }

    const passwordHash = await bcrypt.hash(password, this._getSaltRounds());
    const created = await this.repo.createUser({
      name,
      email,
      passwordHash,
      role
    });
    const safeUser = toSafeUser(created);
    const tokens = await this._issueTokens(safeUser);

    return {
      user: safeUser,
      ...tokens
    };
  }

  async login(payload) {
    const { email, password } = validateLoginPayload(payload);
    const userRow = await this.repo.findByEmail(email);

    if (!userRow) {
      await bcrypt.compare(password, DUMMY_PASSWORD_HASH);
      throw createAuthError(401, 'INVALID_CREDENTIALS', 'Invalid email or password');
    }

    const passwordValid = await bcrypt.compare(password, userRow.password_hash);
    if (!passwordValid) {
      throw createAuthError(401, 'INVALID_CREDENTIALS', 'Invalid email or password');
    }

    if (userRow.is_active === false) {
      throw createAuthError(
        403,
        'ACCOUNT_DISABLED',
        'This account has been disabled by an administrator'
      );
    }

    await this.repo.updateLastLogin(userRow.id);
    const refreshedRow = await this.repo.findById(userRow.id);
    const safeUser = toSafeUser(refreshedRow || userRow);
    const tokens = await this._issueTokens(safeUser);

    return {
      user: safeUser,
      ...tokens
    };
  }

  async getCurrentUser(userId) {
    const userRow = await this.repo.findById(userId);
    if (!userRow) {
      throw createAuthError(401, 'UNAUTHENTICATED', 'User account not found');
    }
    if (userRow.is_active === false) {
      throw createAuthError(403, 'ACCOUNT_DISABLED', 'This account has been disabled');
    }
    return toSafeUser(userRow);
  }

  async refreshSession(rawRefreshToken) {
    if (!rawRefreshToken || typeof rawRefreshToken !== 'string') {
      throw createAuthError(401, 'INVALID_REFRESH_TOKEN', 'Refresh token is required');
    }

    const tokenHash = hashRefreshToken(rawRefreshToken);
    const stored = await this.repo.findRefreshTokenByHash(tokenHash);
    if (!stored) {
      throw createAuthError(401, 'INVALID_REFRESH_TOKEN', 'Invalid refresh token');
    }

    if (stored.revoked_at) {
      // Refresh token reuse detected — revoke all active refresh sessions for this user.
      await this.repo.revokeAllUserRefreshTokens(stored.user_id);
      throw createAuthError(
        401,
        'REFRESH_TOKEN_REUSED',
        'Refresh token has already been used or revoked'
      );
    }

    if (new Date(stored.expires_at).getTime() <= Date.now()) {
      await this.repo.revokeRefreshTokenByHash(tokenHash);
      throw createAuthError(401, 'REFRESH_TOKEN_EXPIRED', 'Refresh token has expired');
    }

    const userRow = await this.repo.findById(stored.user_id);
    if (!userRow || userRow.is_active === false) {
      await this.repo.revokeAllUserRefreshTokens(stored.user_id);
      throw createAuthError(401, 'UNAUTHENTICATED', 'User account is unavailable');
    }

    const safeUser = toSafeUser(userRow);
    const nextRefreshToken = crypto.randomBytes(48).toString('hex');
    const nextTokenHash = hashRefreshToken(nextRefreshToken);
    const refreshMs = parseDurationMs(
      config.jwt?.refreshExpiresIn || '7d',
      7 * 24 * 60 * 60 * 1000
    );

    await this.repo.rotateRefreshToken({
      oldTokenHash: tokenHash,
      newTokenHash: nextTokenHash,
      userId: safeUser.id,
      expiresAt: new Date(Date.now() + refreshMs)
    });

    const accessToken = this._signAccessToken(safeUser);
    return {
      user: safeUser,
      accessToken,
      refreshToken: nextRefreshToken,
      expiresIn: config.jwt?.expiresIn || '15m'
    };
  }

  async logout(rawRefreshToken) {
    if (rawRefreshToken && typeof rawRefreshToken === 'string') {
      await this.repo.revokeRefreshTokenByHash(hashRefreshToken(rawRefreshToken));
    }
    return {
      loggedOut: true,
      sessionNote:
        'Refresh session revoked. Client must discard the short-lived access token locally.'
    };
  }

  async listUsers() {
    const rows = await this.repo.listUsers();
    return rows.map(toSafeUser);
  }

  async assignUserRole(actorUserId, targetUserId, payload) {
    const validTargetId = validateUuidParam(targetUserId, 'userId');
    const { role } = validateRoleUpdatePayload(payload);
    const updated = await this.repo.assignUserRoleTransactional(actorUserId, validTargetId, role);
    return toSafeUser(updated);
  }

  async setUserStatus(actorUserId, targetUserId, payload) {
    const validTargetId = validateUuidParam(targetUserId, 'userId');
    const { isActive } = validateStatusUpdatePayload(payload);
    const updated = await this.repo.setUserStatusTransactional(actorUserId, validTargetId, isActive);
    return toSafeUser(updated);
  }

  async bootstrapAdmin({ name, email, password } = {}) {
    const normalizedEmail = normalizeEmail(email || config.adminBootstrap?.email);
    const rawPassword = password || config.adminBootstrap?.password || '';
    const adminName = (name || config.adminBootstrap?.name || 'MapLess Admin').trim();

    if (!normalizedEmail || !rawPassword) {
      return { created: false, reason: 'missing_credentials' };
    }

    const existingAdmins = await this.repo.countAdmins();
    if (existingAdmins > 0) {
      return { created: false, reason: 'admin_already_exists' };
    }

    const existingEmail = await this.repo.findByEmail(normalizedEmail);
    if (existingEmail) {
      return { created: false, reason: 'email_already_exists' };
    }

    const passwordHash = await bcrypt.hash(rawPassword, this._getSaltRounds());
    const created = await this.repo.createUser({
      name: adminName,
      email: normalizedEmail,
      passwordHash,
      role: 'admin'
    });
    return {
      created: true,
      user: toSafeUser(created)
    };
  }

  verifyAccessToken(token) {
    try {
      const decoded = jwt.verify(token, this._getJwtSecret(), {
        algorithms: [config.jwt?.algorithm || 'HS256'],
        issuer: config.jwt?.issuer || 'mapless-api',
        audience: config.jwt?.audience || 'mapless-mobile'
      });
      if (!decoded || decoded.type !== 'access' || !decoded.sub) {
        throw createAuthError(401, 'INVALID_TOKEN', 'Invalid access token');
      }
      return decoded;
    } catch (err) {
      if (err.statusCode) throw err;
      if (err.name === 'TokenExpiredError') {
        throw createAuthError(401, 'TOKEN_EXPIRED', 'Access token has expired');
      }
      throw createAuthError(401, 'INVALID_TOKEN', 'Invalid or malformed access token');
    }
  }
}

module.exports = new AuthService();
module.exports.AuthService = AuthService;
module.exports.toSafeUser = toSafeUser;
