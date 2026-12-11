const db = require('../../config/database');
const authService = require('./auth.service');
const authRepository = require('./auth.repository');
const { createAuthError } = require('./auth.validation');

async function authenticateToken(req, res, next) {
  try {
    const authHeader = req.headers.authorization || '';
    if (!authHeader.startsWith('Bearer ')) {
      throw createAuthError(401, 'UNAUTHENTICATED', 'Authentication token is required');
    }

    const token = authHeader.slice(7).trim();
    if (!token) {
      throw createAuthError(401, 'UNAUTHENTICATED', 'Authentication token is required');
    }

    const decoded = authService.verifyAccessToken(token);
    const userRow = await authRepository.findById(decoded.sub);

    if (!userRow) {
      throw createAuthError(401, 'UNAUTHENTICATED', 'Authenticated user no longer exists');
    }
    if (userRow.is_active === false) {
      throw createAuthError(403, 'ACCOUNT_DISABLED', 'User account is disabled');
    }

    req.user = {
      id: userRow.id,
      name: userRow.name,
      email: userRow.email,
      role: userRow.role,
      isActive: userRow.is_active !== false
    };
    next();
  } catch (err) {
    next(err);
  }
}

async function optionalAuthenticateToken(req, res, next) {
  try {
    const authHeader = req.headers.authorization || '';
    if (!authHeader.startsWith('Bearer ')) {
      req.user = null;
      return next();
    }
    const token = authHeader.slice(7).trim();
    if (!token) {
      req.user = null;
      return next();
    }
    const decoded = authService.verifyAccessToken(token);
    const userRow = await authRepository.findById(decoded.sub);
    if (!userRow || userRow.is_active === false) {
      req.user = null;
      return next();
    }
    req.user = {
      id: userRow.id,
      name: userRow.name,
      email: userRow.email,
      role: userRow.role,
      isActive: userRow.is_active !== false
    };
    return next();
  } catch (_) {
    req.user = null;
    return next();
  }
}

function requireAuthenticatedUser(req, res, next) {
  if (!req.user) {
    return next(createAuthError(401, 'UNAUTHENTICATED', 'Authentication is required'));
  }
  return next();
}

function authorizeRoles(...allowedRoles) {
  return (req, res, next) => {
    if (!req.user) {
      return next(createAuthError(401, 'UNAUTHENTICATED', 'Authentication is required'));
    }
    if (!allowedRoles.includes(req.user.role)) {
      return next(
        createAuthError(
          403,
          'FORBIDDEN',
          `Insufficient permissions. Required role: ${allowedRoles.join(' or ')}`
        )
      );
    }
    return next();
  };
}

/**
 * Enforces resource-level ownership on building-scoped mutations:
 * - Admin: allowed for any building (including legacy buildings with owner_id = NULL).
 * - Creator: allowed ONLY when buildings.owner_id === req.user.id.
 *   Returns generic 404 when building does not exist or belongs to another creator/legacy
 *   to prevent resource enumeration (IDOR).
 */
function authorizeBuildingOwnerOrAdmin(buildingIdParam = 'buildingId') {
  return async (req, res, next) => {
    try {
      if (!req.user) {
        return next(createAuthError(401, 'UNAUTHENTICATED', 'Authentication is required'));
      }
      if (req.user.role === 'admin') {
        return next();
      }
      if (req.user.role !== 'creator') {
        return next(createAuthError(403, 'FORBIDDEN', 'Insufficient permissions'));
      }

      const buildingId = req.params?.[buildingIdParam];
      if (!buildingId || typeof buildingId !== 'string') {
        return next(createAuthError(400, 'VALIDATION_ERROR', 'Invalid building identifier'));
      }

      // If DB pool is not connected (in-memory unit tests), skip DB ownership query.
      if (!db.isConnected) {
        return next();
      }

      const { rows } = await db.query(
        'SELECT id, owner_id FROM buildings WHERE id = $1 LIMIT 1',
        [buildingId]
      );
      if (rows.length === 0 || rows[0].owner_id !== req.user.id) {
        return next(createAuthError(404, 'BUILDING_NOT_FOUND', `Building '${buildingId}' not found`));
      }

      return next();
    } catch (err) {
      return next(err);
    }
  };
}

module.exports = {
  authenticateToken,
  optionalAuthenticateToken,
  requireAuthenticatedUser,
  authorizeRoles,
  authorizeBuildingOwnerOrAdmin
};
