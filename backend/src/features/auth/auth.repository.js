const db = require('../../config/database');
const { createAuthError } = require('./auth.validation');

const SAFE_USER_COLUMNS =
  'id, name, email, role, is_active, last_login_at, created_at, updated_at';

class AuthRepository {
  async createUser({ name, email, passwordHash, role = 'visitor' }) {
    const { rows } = await db.query(
      `INSERT INTO users (name, email, password_hash, role, is_active)
       VALUES ($1, $2, $3, $4, TRUE)
       RETURNING ${SAFE_USER_COLUMNS}`,
      [name, email, passwordHash, role]
    );
    return rows[0];
  }

  async findByEmail(email) {
    const { rows } = await db.query(
      `SELECT ${SAFE_USER_COLUMNS}, password_hash
       FROM users
       WHERE LOWER(email) = LOWER($1)
       LIMIT 1`,
      [email]
    );
    return rows[0] || null;
  }

  async findById(id) {
    const { rows } = await db.query(
      `SELECT ${SAFE_USER_COLUMNS}
       FROM users
       WHERE id = $1
       LIMIT 1`,
      [id]
    );
    return rows[0] || null;
  }

  async updateLastLogin(id) {
    await db.query(
      `UPDATE users
       SET last_login_at = NOW(), updated_at = NOW()
       WHERE id = $1`,
      [id]
    );
  }

  async listUsers() {
    const { rows } = await db.query(
      `SELECT ${SAFE_USER_COLUMNS}
       FROM users
       ORDER BY created_at DESC`
    );
    return rows;
  }

  async updateUserRole(userId, role) {
    const { rows } = await db.query(
      `UPDATE users
       SET role = $2, updated_at = NOW()
       WHERE id = $1
       RETURNING ${SAFE_USER_COLUMNS}`,
      [userId, role]
    );
    return rows[0] || null;
  }

  async updateUserStatus(userId, isActive) {
    const { rows } = await db.query(
      `UPDATE users
       SET is_active = $2, updated_at = NOW()
       WHERE id = $1
       RETURNING ${SAFE_USER_COLUMNS}`,
      [userId, isActive]
    );
    return rows[0] || null;
  }

  async countAdmins() {
    const { rows } = await db.query(
      `SELECT COUNT(*)::int AS count
       FROM users
       WHERE role = 'admin' AND is_active = TRUE`
    );
    return rows[0]?.count || 0;
  }

  async assignUserRoleTransactional(actorUserId, targetUserId, role) {
    const client = await db.getClient();
    try {
      await client.query('BEGIN');
      // Serialize all admin role/status mutations to prevent deadlocks and last-admin races.
      await client.query("SELECT pg_advisory_xact_lock(hashtext('mapless_admin_role_mutation'))");
      const targetRes = await client.query(
        `SELECT ${SAFE_USER_COLUMNS}
         FROM users
         WHERE id = $1
         FOR UPDATE`,
        [targetUserId]
      );
      const existing = targetRes.rows[0];
      if (!existing) {
        throw createAuthError(404, 'USER_NOT_FOUND', 'Target user not found');
      }

      if (existing.role === 'admin' && role !== 'admin' && existing.is_active !== false) {
        const adminsRes = await client.query(
          `SELECT id
           FROM users
           WHERE role = 'admin' AND is_active = TRUE
           ORDER BY id
           FOR UPDATE`
        );
        if (adminsRes.rows.length <= 1 && adminsRes.rows.some((r) => r.id === targetUserId)) {
          throw createAuthError(
            400,
            'LAST_ADMIN_PROTECTED',
            'Cannot demote the last active administrator'
          );
        }
      }

      const updatedRes = await client.query(
        `UPDATE users
         SET role = $2, updated_at = NOW()
         WHERE id = $1
         RETURNING ${SAFE_USER_COLUMNS}`,
        [targetUserId, role]
      );
      await client.query('COMMIT');
      return updatedRes.rows[0];
    } catch (error) {
      await client.query('ROLLBACK').catch(() => {});
      throw error;
    } finally {
      client.release();
    }
  }

  async setUserStatusTransactional(actorUserId, targetUserId, isActive) {
    const client = await db.getClient();
    try {
      await client.query('BEGIN');
      // Serialize all admin role/status mutations to prevent deadlocks and last-admin races.
      await client.query("SELECT pg_advisory_xact_lock(hashtext('mapless_admin_role_mutation'))");
      const targetRes = await client.query(
        `SELECT ${SAFE_USER_COLUMNS}
         FROM users
         WHERE id = $1
         FOR UPDATE`,
        [targetUserId]
      );
      const existing = targetRes.rows[0];
      if (!existing) {
        throw createAuthError(404, 'USER_NOT_FOUND', 'Target user not found');
      }

      if (actorUserId === targetUserId && !isActive) {
        throw createAuthError(
          400,
          'SELF_DISABLE_FORBIDDEN',
          'Administrators cannot disable their own account'
        );
      }

      if (existing.role === 'admin' && existing.is_active !== false && !isActive) {
        const adminsRes = await client.query(
          `SELECT id
           FROM users
           WHERE role = 'admin' AND is_active = TRUE
           ORDER BY id
           FOR UPDATE`
        );
        if (adminsRes.rows.length <= 1 && adminsRes.rows.some((r) => r.id === targetUserId)) {
          throw createAuthError(
            400,
            'LAST_ADMIN_PROTECTED',
            'Cannot deactivate the last active administrator'
          );
        }
      }

      const updatedRes = await client.query(
        `UPDATE users
         SET is_active = $2, updated_at = NOW()
         WHERE id = $1
         RETURNING ${SAFE_USER_COLUMNS}`,
        [targetUserId, isActive]
      );
      if (!isActive) {
        await client.query(
          `UPDATE refresh_tokens
           SET revoked_at = NOW()
           WHERE user_id = $1 AND revoked_at IS NULL`,
          [targetUserId]
        );
      }
      await client.query('COMMIT');
      return updatedRes.rows[0];
    } catch (error) {
      await client.query('ROLLBACK').catch(() => {});
      throw error;
    } finally {
      client.release();
    }
  }

  async createRefreshToken({ userId, tokenHash, expiresAt }) {
    const { rows } = await db.query(
      `INSERT INTO refresh_tokens (user_id, token_hash, expires_at)
       VALUES ($1, $2, $3)
       RETURNING id, user_id, expires_at, revoked_at, created_at`,
      [userId, tokenHash, expiresAt]
    );
    return rows[0];
  }

  async findRefreshTokenByHash(tokenHash) {
    const { rows } = await db.query(
      `SELECT id, user_id, token_hash, expires_at, revoked_at, replaced_by_token_hash, created_at
       FROM refresh_tokens
       WHERE token_hash = $1
       LIMIT 1`,
      [tokenHash]
    );
    return rows[0] || null;
  }

  async revokeRefreshTokenByHash(tokenHash) {
    const { rowCount } = await db.query(
      `UPDATE refresh_tokens
       SET revoked_at = NOW()
       WHERE token_hash = $1 AND revoked_at IS NULL`,
      [tokenHash]
    );
    return rowCount > 0;
  }

  async revokeAllUserRefreshTokens(userId) {
    await db.query(
      `UPDATE refresh_tokens
       SET revoked_at = NOW()
       WHERE user_id = $1 AND revoked_at IS NULL`,
      [userId]
    );
  }

  async rotateRefreshToken({ oldTokenHash, newTokenHash, userId, expiresAt }) {
    const client = await db.getClient();
    try {
      await client.query('BEGIN');
      await client.query(
        `UPDATE refresh_tokens
         SET revoked_at = NOW(), replaced_by_token_hash = $2
         WHERE token_hash = $1 AND revoked_at IS NULL`,
        [oldTokenHash, newTokenHash]
      );
      const { rows } = await client.query(
        `INSERT INTO refresh_tokens (user_id, token_hash, expires_at)
         VALUES ($1, $2, $3)
         RETURNING id, user_id, expires_at, revoked_at, created_at`,
        [userId, newTokenHash, expiresAt]
      );
      await client.query('COMMIT');
      return rows[0];
    } catch (error) {
      await client.query('ROLLBACK');
      throw error;
    } finally {
      client.release();
    }
  }
}

module.exports = new AuthRepository();
module.exports.AuthRepository = AuthRepository;
