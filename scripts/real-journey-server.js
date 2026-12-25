/**
 * The compiled API on this computer, for scripts/real-journey.sh.
 *
 * Settings come from render.yaml (the test server), except what would need an
 * outside service: mail is captured in memory, media goes to a temporary folder,
 * push is simulated, and every secret is made up for this run.
 *
 *   node real-journey-server.js create|drop   make or remove the run's database
 *   node real-journey-server.js serve         start the API and a control port
 *
 * The control port listens on 127.0.0.1 only and is not part of the app: the
 * journey test reads captured codes, makes its two admins and clears waiting
 * times through it. It also writes one line per request with its time and query
 * count to RJ_REQUEST_LOG.
 */
'use strict';
const fs = require('fs');
const http = require('http');
const path = require('path');
const crypto = require('crypto');
const { AsyncLocalStorage } = require('async_hooks');

const root = path.resolve(__dirname, '..');
const api = path.join(root, 'services/api');
const fromApi = (name) => require(require.resolve(name, { paths: [api] }));
const need = (name) => {
  const value = process.env[name];
  if (!value) throw new Error(`${name} is not set`);
  return value;
};

const pgBase = () => ({
  host: need('DB_HOST'), port: Number(need('DB_PORT')),
  user: need('DB_USER'), password: need('DB_PASSWORD'),
});

/** Only a database this script made may be created or dropped. */
function runDatabase() {
  const name = need('DB_NAME');
  if (!/^kft_real_journey_[a-z0-9_]+$/.test(name)) throw new Error('Unexpected database name');
  return name;
}

async function maintain(action) {
  const { Client } = fromApi('pg');
  const client = new Client({ ...pgBase(), database: 'postgres' });
  await client.connect();
  try {
    const name = runDatabase();
    if (action === 'create') await client.query(`CREATE DATABASE ${name}`);
    else await client.query(`DROP DATABASE IF EXISTS ${name} WITH (FORCE)`);
  } finally {
    await client.end();
  }
}

/** The plain `value:` settings of the test server. Secrets have no value there. */
function renderSettings() {
  const yaml = fs.readFileSync(path.join(root, 'render.yaml'), 'utf8');
  const settings = {};
  for (const match of yaml.matchAll(/- key: (\w+)\n\s+value: (.+)/g)) {
    settings[match[1]] = match[2].trim().replace(/^"(.*)"$/, '$1');
  }
  return settings;
}

async function serve() {
  runDatabase();
  const secret = () => crypto.randomBytes(32).toString('base64');
  Object.assign(process.env, renderSettings(), {
    // Not production: that needs S3 and a real mail service.
    NODE_ENV: 'development',
    EMAIL_PROVIDER: 'capture',
    MEDIA_STORAGE_BACKEND: 'local',
    STORAGE_PATH: need('RJ_MEDIA_DIR'),
    ALLOW_SIMULATED_NOTIFICATIONS: 'true',
    // Seven people share one address here, and the test should not wait five seconds per notice.
    THROTTLE_LIMIT: '100000',
    // Off on the test server until it is decided; on here so that it is tried.
    BIRTHDAY_NOTIFICATIONS_ENABLED: 'true',
    // For trying something this computer's settings leave off, e.g. {"IMPORT_PROMOTION_ENABLED":"true"}.
    ...JSON.parse(process.env.RJ_EXTRA_ENV || '{}'),
    NOTIFICATION_IDLE_INTERVAL_MS: '1000',
    JWT_SECRET: secret(), EMAIL_OTP_HASH_KEY: secret(), ACCESS_INVITE_HASH_KEY: secret(),
    MEDIA_HMAC_SECRET: secret(), MFA_ENCRYPTION_KEY: secret(),
  });
  delete process.env.DATABASE_URL;

  // Count the queries made while answering each request.
  const current = new AsyncLocalStorage();
  const { Client } = fromApi('pg');
  const query = Client.prototype.query;
  Client.prototype.query = function counted(...args) {
    const request = current.getStore();
    if (request) request.queries += 1;
    return query.apply(this, args);
  };
  const log = fs.createWriteStream(need('RJ_REQUEST_LOG'), { flags: 'a' });
  const port = Number(need('PORT'));
  const emit = http.Server.prototype.emit;
  http.Server.prototype.emit = function timed(event, req, res) {
    if (event !== 'request' || req.socket.localPort !== port) return emit.apply(this, arguments);
    const request = { queries: 0 };
    const started = process.hrtime.bigint();
    res.on('finish', () => {
      log.write(JSON.stringify({
        method: req.method,
        path: req.url.replace(/[0-9a-f]{8}-[0-9a-f-]{27}/gi, ':id').replace(/\?.*$/, ''),
        status: res.statusCode,
        ms: Number(process.hrtime.bigint() - started) / 1e6,
        queries: request.queries,
      }) + '\n');
    });
    return current.run(request, () => emit.apply(this, arguments));
  };

  // The hourly job that finishes account deletions, so the test can run it.
  let deletions;
  const { AccountDeletionService } = require(path.join(api, 'dist/modules/profile/account-deletion.service.js'));
  const started = AccountDeletionService.prototype.onModuleInit;
  AccountDeletionService.prototype.onModuleInit = function kept() {
    deletions = this;
    return started.call(this);
  };

  const codes = new Map();
  const { CaptureEmailProvider } = require(path.join(api, 'dist/modules/auth/email/email-provider.js'));
  CaptureEmailProvider.prototype.sendCode = async function capture(email, code) {
    codes.set(email, code);
  };

  const { Pool } = fromApi('pg');
  const db = new Pool({ ...pgBase(), database: runDatabase(), max: 2 });
  const Redis = fromApi('ioredis');
  const redis = new Redis(need('REDIS_URL'), { lazyConnect: true });
  await redis.connect();

  const control = http.createServer(async (req, res) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    const email = url.searchParams.get('email');
    const answer = (status, body) => {
      res.writeHead(status, { 'content-type': 'application/json' });
      res.end(JSON.stringify(body));
    };
    try {
      if (url.pathname === '/code') {
        const code = codes.get(email);
        if (!code) return answer(404, {});
        codes.delete(email);
        return answer(200, { code });
      }
      if (url.pathname === '/waited') {
        // As if a minute had passed: the wait before another code.
        const keys = await redis.keys('email:cooldown:*');
        if (keys.length) await redis.del(...keys);
        await db.query(`UPDATE auth_challenges SET created_at = created_at - INTERVAL '2 minutes'
                         WHERE action = 'ACCOUNT_DELETION'`);
        return answer(200, {});
      }
      if (url.pathname === '/role') {
        const done = await db.query(
          `INSERT INTO user_roles (user_id, role, branch_id)
           SELECT e.user_id, $2, b.id FROM account_email_identities e, branches b
            WHERE e.email = $1 AND b.code = 'KASKI'`,
          [email, url.searchParams.get('role')]);
        return answer(done.rowCount ? 200 : 404, {});
      }
      if (url.pathname === '/limits-over') {
        // Every account comes from this one computer: start the per-address limits again.
        const keys = await redis.keys('otp:ratelimit:*');
        if (keys.length) await redis.del(...keys);
        return answer(200, {});
      }
      if (url.pathname === '/sign-in-old') {
        // As if this sign-in (the oldest, or every one) had been made over an hour ago.
        const which = url.searchParams.get('which') === 'oldest' ? 'ORDER BY s.created_at LIMIT 1' : '';
        const done = await db.query(
          `UPDATE user_sessions SET authenticated_at = NOW() - INTERVAL '61 minutes'
            WHERE id IN (SELECT s.id FROM user_sessions s JOIN account_email_identities e ON e.user_id = s.user_id
              WHERE e.email = $1 AND s.revoked_at IS NULL ${which})`, [email]);
        return answer(done.rowCount ? 200 : 404, {});
      }
      if (url.pathname === '/grace-over') {
        await db.query(
          `UPDATE user_accounts a SET deletion_effective_at = NOW() - INTERVAL '1 second'
             FROM account_email_identities e
            WHERE e.user_id = a.id AND e.email = $1 AND a.deletion_effective_at IS NOT NULL`, [email]);
        return answer(200, await deletions.runDue());
      }
      if (url.pathname === '/branch') {
        return answer(200, (await db.query("SELECT id FROM branches WHERE code = 'KASKI'")).rows[0]);
      }
      return answer(404, {});
    } catch (error) {
      return answer(500, { error: error.message });
    }
  });
  control.listen(Number(need('RJ_CONTROL_PORT')), '127.0.0.1');

  process.chdir(api);
  require(path.join(api, 'dist/main.js'));
}

const action = process.argv[2];
(action === 'serve' ? serve() : maintain(action)).catch((error) => {
  console.error(error.message);
  process.exit(1);
});
