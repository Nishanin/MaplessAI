const fs = require('fs');
const path = require('path');
const db = require('./database');

/**
 * Reproducible SQL Migration Runner.
 * Applies backend/sql/*.sql in lexical order and tracks applied files in schema_migrations.
 */
async function runMigrations(database = db) {
  const sqlDir = path.resolve(__dirname, '../../sql');
  const files = fs
    .readdirSync(sqlDir)
    .filter((f) => f.endsWith('.sql'))
    .sort();

  await database.connect();
  const client = await database.getClient();

  try {
    await client.query(`
      CREATE TABLE IF NOT EXISTS schema_migrations (
        filename TEXT PRIMARY KEY,
        applied_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
      );
    `);

    const appliedRes = await client.query('SELECT filename FROM schema_migrations');
    const applied = new Set(appliedRes.rows.map((r) => r.filename));
    const newlyApplied = [];

    for (const file of files) {
      if (applied.has(file)) {
        continue;
      }

      const sql = fs.readFileSync(path.join(sqlDir, file), 'utf8');
      await client.query('BEGIN');
      try {
        await client.query(sql);
        await client.query('INSERT INTO schema_migrations (filename) VALUES ($1)', [file]);
        await client.query('COMMIT');
        newlyApplied.push(file);
      } catch (err) {
        await client.query('ROLLBACK');
        throw new Error(`Migration ${file} failed: ${err.message}`);
      }
    }

    return newlyApplied;
  } finally {
    client.release();
  }
}

if (require.main === module) {
  runMigrations()
    .then((applied) => {
      console.log('Applied migrations:', applied.length > 0 ? applied.join(', ') : 'none (up to date)');
      return db.close();
    })
    .catch(async (err) => {
      console.error('Migration error:', err);
      await db.close().catch(() => {});
      process.exit(1);
    });
}

module.exports = { runMigrations };
