const { Router } = require('express');
const { rateLimit } = require('express-rate-limit');
const controller = require('./auth.controller');
const { authenticateToken, authorizeRoles } = require('./auth.middleware');

const isTest = process.env.NODE_ENV === 'test';

const authRateLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  max: isTest ? 200 : 25,
  standardHeaders: true,
  legacyHeaders: false,
  message: {
    error: {
      code: 'RATE_LIMITED',
      message: 'Too many authentication attempts. Please try again later.'
    }
  }
});

const refreshRateLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  max: isTest ? 200 : 60,
  standardHeaders: true,
  legacyHeaders: false,
  message: {
    error: {
      code: 'RATE_LIMITED',
      message: 'Too many token refresh attempts. Please try again later.'
    }
  }
});

const router = Router();

router.post('/register', authRateLimiter, controller.register);
router.post('/login', authRateLimiter, controller.login);
router.post('/refresh', refreshRateLimiter, controller.refresh);
router.post('/logout', controller.logout);
router.get('/me', authenticateToken, controller.me);

// Admin-only user and RBAC management
router.get('/users', authenticateToken, authorizeRoles('admin'), controller.listUsers);
router.patch(
  '/users/:userId/role',
  authenticateToken,
  authorizeRoles('admin'),
  controller.updateUserRole
);
router.patch(
  '/users/:userId/status',
  authenticateToken,
  authorizeRoles('admin'),
  controller.updateUserStatus
);

module.exports = router;
