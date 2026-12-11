const { Pool } = require('pg');
const config = require('./env');

/**
 * PostgreSQL Connection Pool Manager.
 * Reads configuration strictly from environment variables (DATABASE_URL or DB_*).
 */
class Database {
  constructor() {
    this.pool = null;
    this.isConnected = false;
  }

  _buildPoolConfig(overrides = {}) {
    const connString = overrides.connectionString ?? config.databaseUrl;
    if (connString && connString.trim().length > 0) {
      return {
        connectionString: connString.trim(),
        ssl: config.db.ssl,
        max: config.db.max,
        idleTimeoutMillis: config.db.idleTimeoutMillis,
        connectionTimeoutMillis: config.db.connectionTimeoutMillis
      };
    }

    return {
      host: overrides.host || config.db.host,
      port: overrides.port || config.db.port,
      database: overrides.database || config.db.database,
      user: overrides.user || config.db.user,
      password: overrides.password !== undefined ? overrides.password : config.db.password,
      ssl: config.db.ssl,
      max: config.db.max,
      idleTimeoutMillis: config.db.idleTimeoutMillis,
      connectionTimeoutMillis: config.db.connectionTimeoutMillis
    };
  }

  async connect(overrides = {}) {
    if (this.pool && this.isConnected) {
      return true;
    }

    const poolConfig = this._buildPoolConfig(overrides);
    this.pool = new Pool(poolConfig);

    this.pool.on('error', (err) => {
      console.error('[DB] Unexpected PostgreSQL idle client error:', err.message);
      this.isConnected = false;
    });

    const client = await this.pool.connect();
    try {
      await client.query('SELECT 1');
      this.isConnected = true;
      return true;
    } catch (err) {
      this.isConnected = false;
      await this.close();
      throw err;
    } finally {
      client.release();
    }
  }

  async query(text, params = []) {
    if (!this.pool || !this.isConnected) {
      await this.connect();
    }
    return this.pool.query(text, params);
  }

  async getClient() {
    if (!this.pool || !this.isConnected) {
      await this.connect();
    }
    return this.pool.connect();
  }

  async healthCheck() {
    try {
      if (!this.pool) {
        return { connected: false, error: 'Database pool not initialized' };
      }
      await this.pool.query('SELECT 1');
      this.isConnected = true;
      return { connected: true };
    } catch (err) {
      this.isConnected = false;
      return { connected: false, error: err.message };
    }
  }

  async close() {
    if (this.pool) {
      const poolToClose = this.pool;
      this.pool = null;
      this.isConnected = false;
      await poolToClose.end();
    } else {
      this.isConnected = false;
    }
  }
}

const db = new Database();
module.exports = db;
