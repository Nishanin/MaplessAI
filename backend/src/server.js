const app = require('./app');
const config = require('./config/env');
const db = require('./config/database');
const { runMigrations } = require('./config/migrate');
const authService = require('./features/auth/auth.service');

async function startServer() {
  try {
    config.validateSecurityConfig();
    // Initialize PostgreSQL connection pool and ensure schema migrations are applied
    await db.connect();
    await runMigrations(db);
    await authService.bootstrapAdmin();

    const server = app.listen(config.port, '0.0.0.0', () => {
      console.log(`=========================================`);
      console.log(`  MapLess AI Backend Service`);
      console.log(`  Environment: ${config.env}`);
      console.log(`  Host:        0.0.0.0`);
      console.log(`  Port:        ${config.port}`);
      console.log(`  Health:      http://localhost:${config.port}/health`);
      console.log(`  DB Health:   http://localhost:${config.port}/health/db`);
      console.log(`=========================================`);
    });

    const shutdown = async (signal) => {
      console.log(`[SERVER] Received ${signal}. Closing HTTP server and DB pool...`);
      server.close(async () => {
        await db.close();
        process.exit(0);
      });
    };

    process.on('SIGINT', () => shutdown('SIGINT'));
    process.on('SIGTERM', () => shutdown('SIGTERM'));

    return server;
  } catch (error) {
    console.error('Fatal: Failed to start MapLess AI backend server:', error);
    await db.close().catch(() => {});
    process.exit(1);
  }
}

if (require.main === module) {
  startServer();
}

module.exports = { startServer };
