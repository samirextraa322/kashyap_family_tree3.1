import { ValidationPipe } from '@nestjs/common';
import { randomUUID } from 'crypto';
import { Client } from 'pg';
import { hashPassword } from '../src/modules/auth/email/password.crypto';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

/**
 * How many times the everyday requests go to the database. The live database is about 33 ms
 * away, so each round trip in a row is felt. PERF_LATENCY_MS adds that wait and prints times.
 * Fictional people only.
 */
const latency = Number(process.env.PERF_LATENCY_MS ?? 0);
const original = Client.prototype.query;
let counting = false;
let count = 0;
/** Longest chain of statements that had to wait for one another: the round trips a member feels. */
let rounds = 0;
let finished = 0;
const statements: string[] = [];
const queued = new WeakMap<object, Promise<unknown>>();

/** Counts statements and, like a real connection, waits for one before sending the next. */
function instrument() {
  (Client.prototype as unknown as { query: unknown }).query = function (this: Client, ...args: unknown[]) {
    if (!counting) return (original as any).apply(this, args);
    count++;
    const first = args[0] as string | { text: string };
    statements.push((typeof first === 'string' ? first : first.text).replace(/\s+/g, ' ').slice(0, 90));
    const callback = typeof args[args.length - 1] === 'function' ? (args.pop() as (e: unknown, r?: unknown) => void) : null;
    const before = queued.get(this) ?? Promise.resolve();
    let depth = 0;
    const run = before.then(() => {
      depth = finished + 1;
      rounds = Math.max(rounds, depth);
      return new Promise((resolve) => setTimeout(resolve, latency || 15));
    }).then(() => (original as any).apply(this, args))
      .finally(() => { finished = Math.max(finished, depth); });
    queued.set(this, run.catch(() => undefined));
    if (!callback) return run;
    run.then((result) => callback(undefined, result), (error) => callback(error));
    return undefined;
  };
}

describe('Everyday requests: database round trips (PostgreSQL)', () => {
  let f: FamilyFixture;
  let base: string;
  let me: Member;
  let token: string;
  const email = `fictional-${randomUUID()}@example.org`;
  const secret = 'courtyard-lantern-42';
  const results: Record<string, { queries: number; rounds: number; ms: number }> = {};

  beforeAll(async () => {
    process.env.EMAIL_OTP_HASH_KEY = 'isolated-email-test-key-at-least-32-characters';
    process.env.BIRTHDAY_NOTIFICATIONS_ENABLED = 'true';
    f = await familyFixture('first_minutes_queries');
    f.app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true }));
    await f.app.listen(0);
    base = `http://127.0.0.1:${f.app.getHttpServer().address().port}`;

    me = await f.member('Me Fictional');
    await f.db.query(
      'INSERT INTO account_email_identities (user_id, email, verified_at, password_hash, password_set_at) VALUES ($1, $2, NOW(), $3, NOW())',
      [me.userId, email, await hashPassword(secret)]);
    // A small family: 12 members, with a birthday in the next days, a chat and a post from each.
    const soon = new Date(Date.now() + 5 * 86400000).toISOString().slice(5, 10);
    let parent = me.personId;
    for (let i = 0; i < 12; i++) {
      const other = await f.member(`Relative${String.fromCharCode(65 + i)} Fictional`, { birth: `19${70 + i}-${soon}` });
      await f.parent(parent, other.personId);
      if (i % 3 === 2) parent = other.personId;
      const chat = (await f.db.query(
        `INSERT INTO chat_conversations (conversation_type, is_group, created_by) VALUES ('DIRECT', FALSE, $1) RETURNING id`,
        [me.userId])).rows[0].id;
      await f.db.query('INSERT INTO chat_participants (conversation_id, user_id) VALUES ($1, $2), ($1, $3)',
        [chat, me.userId, other.userId]);
      await f.db.query(
        `INSERT INTO chat_messages (conversation_id, sender_id, message_text, sequence, client_message_id) VALUES ($1, $2, 'Fictional hello', 1, gen_random_uuid())`,
        [chat, other.userId]);
      await f.db.query(
        `INSERT INTO community_posts (author_user_id, title, content, category, status) VALUES ($1, 'Fictional news', 'Fictional text', 'DISCUSSION', 'PUBLISHED')`,
        [other.userId]);
    }
    instrument();
  }, 180000);

  afterAll(async () => {
    (Client.prototype as unknown as { query: unknown }).query = original;
    if (latency) {
      process.stdout.write(`PERF ${JSON.stringify(results)}\n`);
    }
    if (f) await f.close();
  });

  const measure = async (name: string, path: string, init?: RequestInit) => {
    count = rounds = finished = 0;
    statements.length = 0;
    counting = true;
    const started = Date.now();
    const response = await fetch(base + path, init);
    const body = await response.json();
    const ms = Date.now() - started;
    // Anything still running after the answer is not waited for by the member.
    counting = false;
    results[name] = { queries: count, rounds, ms };
    if (process.env.PERF_STATEMENTS) process.stdout.write(`== ${name} ${count}\n${statements.join('\n')}\n`);
    expect(response.status).toBe(200);
    return body as any;
  };
  const get = (name: string, path: string) => measure(name, path, { headers: { authorization: `Bearer ${token}` } });

  it('password login', async () => {
    const body = await measure('login', '/auth/email/password/login', {
      method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ email, password: secret }),
    });
    token = body.accessToken;
    expect(token).toBeTruthy();
    // The writes and the audit chain keep their order; only independent reads moved.
    expect(results.login.rounds).toBeLessThanOrEqual(18);
  });

  it('my profile', async () => {
    const body = await get('profile', '/profile/me');
    expect(body.personId).toBe(me.personId);
    expect(results.profile.rounds).toBeLessThanOrEqual(4);
  });

  it('conversations', async () => {
    const body = await get('conversations', '/chat/conversations');
    expect(body).toHaveLength(12);
    expect(body[0].lastMessage.text).toBe('Fictional hello');
    expect(results.conversations.rounds).toBeLessThanOrEqual(5);
  });

  it('upcoming birthdays', async () => {
    const body = await get('birthdays', '/life/birthdays/upcoming');
    expect(body.items.length).toBeGreaterThan(0);
    expect(results.birthdays.rounds).toBeLessThanOrEqual(8); // for the whole page: place the viewer in the family, the faces, who can be messaged
  });

  it('notifications', async () => {
    const body = await get('notifications', '/notifications');
    expect(body.unreadCount).toBe(0);
    expect(results.notifications.rounds).toBeLessThanOrEqual(4);
  });

  it('community posts', async () => {
    const body = await get('posts', '/community/posts');
    expect(body).toHaveLength(12);
    expect(results.posts.rounds).toBeLessThanOrEqual(8); // three more to decide whose name may be shown
  });

  it('the newest audit entry is found by index, not by sorting the log', async () => {
    const index = await f.db.query("SELECT 1 FROM pg_indexes WHERE indexname = 'idx_audit_logs_chain_head'");
    expect(index.rowCount).toBe(1);
  });
});
