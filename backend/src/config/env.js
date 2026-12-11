const dotenv = require('dotenv');
const path = require('path');

// Load environment variables from backend/.env if present
dotenv.config({ path: path.resolve(__dirname, '../../.env') });

const isTest = process.env.NODE_ENV === 'test';
if (isTest) {
  process.env.SLM_PROVIDER = 'deterministic';
}

const config = {
  env: process.env.NODE_ENV || 'development',
  port: parseInt(process.env.PORT, 10) || 3000,
  mapPublicBaseUrl: (process.env.MAP_PUBLIC_BASE_URL || `http://10.215.58.176:${parseInt(process.env.PORT, 10) || 3000}`).replace(/\/+$/, ''),
  databaseUrl: isTest
    ? (process.env.TEST_DATABASE_URL || '')
    : (process.env.DATABASE_URL || ''),
  db: {
    host: process.env.DB_HOST || 'localhost',
    port: parseInt(process.env.DB_PORT, 10) || 5432,
    database: isTest
      ? (process.env.DB_TEST_NAME || 'mapless_test_db')
      : (process.env.DB_NAME || 'mapless_db'),
    user: process.env.DB_USER || 'postgres',
    password: process.env.DB_PASSWORD || '',
    ssl: process.env.DB_SSL === 'true' ? { rejectUnauthorized: false } : false,
    max: parseInt(process.env.DB_POOL_MAX, 10) || 10,
    idleTimeoutMillis: 30000,
    connectionTimeoutMillis: 5000
  },
  corsOrigin: process.env.CORS_ORIGIN || (process.env.NODE_ENV === 'production' ? '' : '*'),
  jwt: {
    secret: process.env.JWT_SECRET || (isTest ? 'mapless-test-jwt-secret-only-for-jest' : ''),
    algorithm: 'HS256',
    issuer: process.env.JWT_ISSUER || 'mapless-api',
    audience: process.env.JWT_AUDIENCE || 'mapless-mobile',
    expiresIn: process.env.JWT_EXPIRES_IN || '15m',
    refreshExpiresIn: process.env.JWT_REFRESH_EXPIRES_IN || '7d'
  },
  adminBootstrap: {
    name: process.env.ADMIN_BOOTSTRAP_NAME || 'MapLess Admin',
    email: process.env.ADMIN_BOOTSTRAP_EMAIL || '',
    password: process.env.ADMIN_BOOTSTRAP_PASSWORD || ''
  },
  slm: {
    provider: (process.env.SLM_PROVIDER || 'deterministic').toLowerCase().trim(),
    geminiApiKey: process.env.GEMINI_API_KEY || '',
    geminiModel: process.env.GEMINI_MODEL || 'gemini-2.5-flash',
    geminiTimeoutMs: parseInt(process.env.GEMINI_TIMEOUT_MS || process.env.SLM_TIMEOUT_MS, 10) || 10000,
    ollamaBaseUrl: process.env.OLLAMA_BASE_URL || process.env.SLM_BASE_URL || 'http://localhost:11434',
    ollamaModel: process.env.OLLAMA_MODEL || process.env.SLM_MODEL || 'llama3.2',
    ollamaTimeoutMs: parseInt(process.env.OLLAMA_TIMEOUT_MS || process.env.SLM_TIMEOUT_MS, 10) || 10000
  }
};

function parseAllowedOrigins(originConfig) {
  if (!originConfig || typeof originConfig !== 'string') return [];
  return originConfig
    .split(',')
    .map((o) => o.trim())
    .filter(Boolean);
}

function validateSecurityConfig(cfg = config) {
  if (!cfg.jwt?.secret) {
    throw new Error('Fatal security configuration: JWT_SECRET must be set.');
  }
  if (cfg.env === 'production') {
    if (cfg.jwt.secret.length < 32) {
      throw new Error('Fatal security configuration: JWT_SECRET must be at least 32 characters in production.');
    }
    const origins = parseAllowedOrigins(cfg.corsOrigin);
    if (origins.length === 0 || origins.includes('*')) {
      throw new Error('Fatal security configuration: CORS_ORIGIN cannot be empty or "*" in production.');
    }
  }
}

config.parseAllowedOrigins = parseAllowedOrigins;
config.validateSecurityConfig = validateSecurityConfig;

module.exports = config;

module.exports = config;
