const db = require('../config/database');
const { runMigrations } = require('../config/migrate');
const authService = require('../features/auth/auth.service');

async function main() {
  try {
    await db.connect();
    await runMigrations(db);
    const result = await authService.bootstrapAdmin();
    if (result.created) {
      console.log(`Admin user bootstrapped successfully: ${result.user.email}`);
    } else {
      console.log(`Admin bootstrap skipped: ${result.reason}`);
    }
  } catch (error) {
    console.error('Admin bootstrap failed:', error.message);
    process.exitCode = 1;
  } finally {
    await db.close();
  }
}

if (require.main === module) {
  main();
}

module.exports = { main };
