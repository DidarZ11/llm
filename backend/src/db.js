import fs from 'node:fs';
import path from 'node:path';

/**
 * Слой доступа к БД. Поддерживаются два драйвера с одинаковой схемой:
 *  - PostgreSQL (если задан DATABASE_URL) — основной вариант для продакшена;
 *  - встроенный SQLite из Node.js (node:sqlite) — для локального запуска без установки СУБД.
 * SQL пишется в стиле PostgreSQL ($1, $2, ...); для SQLite плейсхолдеры переводятся в ?1, ?2.
 */
const SCHEMA = [
  `CREATE TABLE IF NOT EXISTS conversations (
     id TEXT PRIMARY KEY,
     client_id TEXT NOT NULL,
     title TEXT NOT NULL,
     role TEXT NOT NULL,
     created_at BIGINT NOT NULL,
     updated_at BIGINT NOT NULL
   )`,
  `CREATE INDEX IF NOT EXISTS idx_conversations_client ON conversations (client_id, updated_at)`,
  `CREATE TABLE IF NOT EXISTS messages (
     id TEXT PRIMARY KEY,
     conversation_id TEXT NOT NULL REFERENCES conversations (id) ON DELETE CASCADE,
     sender TEXT NOT NULL,
     content TEXT NOT NULL,
     image TEXT,
     created_at BIGINT NOT NULL
   )`,
  `CREATE INDEX IF NOT EXISTS idx_messages_conversation ON messages (conversation_id, created_at)`,
  `CREATE TABLE IF NOT EXISTS usage_events (
     id TEXT PRIMARY KEY,
     client_id TEXT NOT NULL,
     conversation_id TEXT,
     kind TEXT NOT NULL,
     model TEXT,
     prompt_tokens INTEGER NOT NULL DEFAULT 0,
     completion_tokens INTEGER NOT NULL DEFAULT 0,
     cost_usd DOUBLE PRECISION NOT NULL DEFAULT 0,
     created_at BIGINT NOT NULL
   )`,
  `CREATE INDEX IF NOT EXISTS idx_usage_created ON usage_events (created_at)`,
  `CREATE TABLE IF NOT EXISTS request_logs (
     id TEXT PRIMARY KEY,
     client_id TEXT,
     method TEXT NOT NULL,
     path TEXT NOT NULL,
     status INTEGER NOT NULL,
     duration_ms INTEGER NOT NULL,
     ip TEXT,
     error_code TEXT,
     created_at BIGINT NOT NULL
   )`,
  `CREATE INDEX IF NOT EXISTS idx_request_logs_created ON request_logs (created_at)`,
];

export async function openDatabase({ url, sqlitePath }) {
  const db = url ? await openPostgres(url) : await openSqlite(sqlitePath);
  for (const statement of SCHEMA) await db.exec(statement);
  return db;
}

async function openPostgres(url) {
  const { default: pg } = await import('pg');
  pg.types.setTypeParser(20, Number); // BIGINT -> number (метки времени в мс, COUNT)
  const pool = new pg.Pool({ connectionString: url, max: 10 });

  const wrap = (runner) => ({
    all: async (sql, params = []) => (await runner.query(sql, params)).rows,
    get: async (sql, params = []) => (await runner.query(sql, params)).rows[0],
    run: async (sql, params = []) => ({ changes: (await runner.query(sql, params)).rowCount }),
  });

  return {
    kind: 'postgres',
    ...wrap(pool),
    exec: (sql) => pool.query(sql),
    async transaction(fn) {
      const client = await pool.connect();
      try {
        await client.query('BEGIN');
        const result = await fn(wrap(client));
        await client.query('COMMIT');
        return result;
      } catch (err) {
        await client.query('ROLLBACK').catch(() => {});
        throw err;
      } finally {
        client.release();
      }
    },
    close: () => pool.end(),
  };
}

async function openSqlite(file) {
  const { DatabaseSync } = await import('node:sqlite');
  if (file !== ':memory:') fs.mkdirSync(path.dirname(path.resolve(file)), { recursive: true });
  const sqlite = new DatabaseSync(file);
  sqlite.exec('PRAGMA foreign_keys = ON; PRAGMA journal_mode = WAL;');

  const toSqlite = (sql) => sql.replace(/\$(\d+)/g, '?$1');
  const cache = new Map();
  const prepare = (sql) => {
    let stmt = cache.get(sql);
    if (!stmt) {
      stmt = sqlite.prepare(toSqlite(sql));
      cache.set(sql, stmt);
    }
    return stmt;
  };

  const runner = {
    all: async (sql, params = []) => prepare(sql).all(...params),
    get: async (sql, params = []) => prepare(sql).get(...params),
    run: async (sql, params = []) => ({ changes: Number(prepare(sql).run(...params).changes) }),
  };

  // SQLite однопоточный: транзакции выполняем строго по очереди.
  let queue = Promise.resolve();

  return {
    kind: 'sqlite',
    ...runner,
    exec: async (sql) => sqlite.exec(sql),
    transaction(fn) {
      const task = queue.then(async () => {
        sqlite.exec('BEGIN');
        try {
          const result = await fn(runner);
          sqlite.exec('COMMIT');
          return result;
        } catch (err) {
          sqlite.exec('ROLLBACK');
          throw err;
        }
      });
      queue = task.catch(() => {});
      return task;
    },
    close: async () => sqlite.close(),
  };
}
