const express = require('express');
const cors = require('cors');
const helmet = require('helmet');
const config = require('./config/env');
const db = require('./config/database');
const requestLogger = require('./middleware/request_logger');
const errorHandler = require('./middleware/error_handler');

// Feature Routers
const authRouter = require('./features/auth/auth.router');
const mappingRouter = require('./features/mapping/mapping.router');
const mappingController = require('./features/mapping/mapping.controller');
const navigationRouter = require('./features/navigation/navigation.router');
const aiRouter = require('./features/ai/ai.router');
const versioningRouter = require('./features/versioning/versioning.router');

const app = express();

// Global Middleware
app.use(helmet());
const allowedOrigins = config.parseAllowedOrigins
  ? config.parseAllowedOrigins(config.corsOrigin)
  : [config.corsOrigin || '*'];
app.use(
  cors({
    origin: (origin, callback) => {
      if (!origin) return callback(null, true);
      if (config.env !== 'production' && allowedOrigins.includes('*')) {
        return callback(null, true);
      }
      if (allowedOrigins.includes(origin)) {
        return callback(null, true);
      }
      return callback(new Error('Origin not allowed by CORS'));
    },
    methods: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS'],
    allowedHeaders: ['Content-Type', 'Authorization', 'Accept']
  })
);
app.use(express.json());
app.use(requestLogger);

// Health Check Endpoint (Required by spec)
app.get('/health', (req, res) => {
  res.status(200).json({
    service: 'mapless-backend',
    status: 'ok'
  });
});

// Database Health Check Endpoint
app.get('/health/db', async (req, res) => {
  const status = await db.healthCheck();
  if (status.connected) {
    return res.status(200).json({
      service: 'mapless-backend',
      database: 'connected'
    });
  }
  return res.status(503).json({
    service: 'mapless-backend',
    database: 'disconnected',
    error: status.error || 'Database unavailable'
  });
});

// Public QR Map Discovery & Browser Fallback Landing Route
app.get('/api/v1/public/maps/:publicMapId', mappingController.resolvePublicMap);
app.get('/map/:publicMapId', mappingController.renderPublicMapPage);

// Established API Route Namespaces
app.use('/api/v1/auth', authRouter);
app.use('/api/v1/mapping', mappingRouter);
app.use('/api/v1/navigation', navigationRouter);
app.use('/api/v1/ai', aiRouter);
app.use('/api/v1/versioning', versioningRouter);

// 404 Handler
app.use((req, res, next) => {
  res.status(404).json({
    error: {
      code: 'NOT_FOUND',
      message: `Route not found: ${req.method} ${req.originalUrl}`,
      timestamp: new Date().toISOString()
    }
  });
});

// Centralized Error Handling Middleware
app.use(errorHandler);

module.exports = app;
