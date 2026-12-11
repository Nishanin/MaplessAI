const { Router } = require('express');
const controller = require('./ai.controller');
const { optionalAuthenticateToken } = require('../auth/auth.middleware');

const router = Router();

// AI & Semantic Query routes (Owner: Surabhi)
router.get('/status', optionalAuthenticateToken, controller.getStatus);
router.post('/query', optionalAuthenticateToken, controller.processQuery);

module.exports = router;
