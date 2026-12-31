// Separate process for real session-lock/crash regression. Connection details use
// private IPC only, never command arguments, files, logs or test reports.
const { Client } = require('pg');
process.on('message', async (url) => {
  const client = new Client({ connectionString: url });
  try {
    await client.connect();
    await client.query('SELECT pg_advisory_lock(2027010174)');
    process.send('locked');
  } catch {
    process.send('failed');
    await client.end();
    process.exit(1);
  }
});
