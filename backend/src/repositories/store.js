import { randomUUID } from 'node:crypto';
import { AppError, notFound } from '../errors.js';

export const DEFAULT_TITLE = 'Новый чат';
const DAY_MS = 24 * 60 * 60 * 1000;

export const makeTitle = (text) => {
  const clean = text.replace(/\s+/g, ' ').trim();
  if (!clean) return 'Изображение';
  return clean.length > 60 ? clean.slice(0, 57).trimEnd() + '…' : clean;
};

const toMessage = (row) => ({
  id: row.id,
  sender: row.sender,
  content: row.content,
  image: row.image ?? null,
  createdAt: row.created_at,
});

const toConversation = (row) => ({
  id: row.id,
  title: row.title,
  role: row.role,
  createdAt: row.created_at,
  updatedAt: row.updated_at,
  messageCount: row.message_count ?? undefined,
  lastMessage: row.last_message ?? null,
});

/** Репозиторий: история переписки, учёт расходов на API и журнал запросов. */
export function createStore(db) {
  async function findConversation(clientId, id) {
    const row = await db.get('SELECT * FROM conversations WHERE id = $1', [id]);
    if (!row) return null;
    // Диалог другого пользователя считаем несуществующим (не раскрываем факт его наличия).
    if (row.client_id !== clientId) return null;
    return toConversation(row);
  }

  return {
    newConversationId: () => `conv_${randomUUID().replace(/-/g, '').slice(0, 20)}`,

    async createConversation(clientId, { id, role, title = DEFAULT_TITLE }) {
      const now = Date.now();
      const conversationId = id ?? this.newConversationId();
      const taken = await db.get('SELECT client_id FROM conversations WHERE id = $1', [conversationId]);
      if (taken) throw new AppError(409, 'CONFLICT', 'Диалог с таким идентификатором уже существует');
      await db.run(
        `INSERT INTO conversations (id, client_id, title, role, created_at, updated_at)
         VALUES ($1, $2, $3, $4, $5, $5)`,
        [conversationId, clientId, title, role, now],
      );
      return { id: conversationId, title, role, createdAt: now, updatedAt: now, messageCount: 0, lastMessage: null };
    },

    /** Возвращает существующий диалог пользователя или создаёт новый (в т.ч. с id от клиента). */
    async getOrCreateConversation(clientId, id, role) {
      if (id) {
        const existing = await findConversation(clientId, id);
        if (existing) return { conversation: existing, created: false };
        const foreign = await db.get('SELECT 1 AS x FROM conversations WHERE id = $1', [id]);
        if (foreign) throw notFound('Диалог');
      }
      return { conversation: await this.createConversation(clientId, { id, role }), created: true };
    },

    async setConversationRole(id, role) {
      await db.run('UPDATE conversations SET role = $1 WHERE id = $2', [role, id]);
    },

    async listConversations(clientId) {
      const rows = await db.all(
        `SELECT c.*,
                (SELECT COUNT(*) FROM messages m WHERE m.conversation_id = c.id) AS message_count,
                (SELECT m.content FROM messages m WHERE m.conversation_id = c.id
                  ORDER BY m.created_at DESC LIMIT 1) AS last_message
           FROM conversations c
          WHERE c.client_id = $1
          ORDER BY c.updated_at DESC
          LIMIT 200`,
        [clientId],
      );
      return rows.map(toConversation);
    },

    async getConversationWithMessages(clientId, id) {
      const conversation = await findConversation(clientId, id);
      if (!conversation) throw notFound('Диалог');
      const rows = await db.all(
        'SELECT * FROM messages WHERE conversation_id = $1 ORDER BY created_at ASC, sender DESC',
        [id],
      );
      return { ...conversation, messageCount: rows.length, messages: rows.map(toMessage) };
    },

    async deleteConversation(clientId, id) {
      const conversation = await findConversation(clientId, id);
      if (!conversation) throw notFound('Диалог');
      await db.transaction(async (tx) => {
        await tx.run('DELETE FROM messages WHERE conversation_id = $1', [id]);
        await tx.run('DELETE FROM conversations WHERE id = $1', [id]);
      });
    },

    /** Последние сообщения диалога (в хронологическом порядке) — контекст для Claude. */
    async getRecentMessages(conversationId, limit) {
      const rows = await db.all(
        `SELECT * FROM messages WHERE conversation_id = $1
          ORDER BY created_at DESC, sender ASC LIMIT $2`,
        [conversationId, limit],
      );
      return rows.reverse().map(toMessage);
    },

    /**
     * Сохраняет пару «вопрос пользователя — ответ AI» атомарно и только после успешного ответа.
     * Благодаря этому повтор неудачного запроса не создаёт дубликатов в истории.
     */
    async saveExchange(conversationId, { userText, image, replyText }) {
      const userMessage = { id: randomUUID(), sender: 'user', content: userText, image: image ?? null };
      const assistantMessage = { id: randomUUID(), sender: 'assistant', content: replyText, image: null };
      await db.transaction(async (tx) => {
        // Время строго возрастает внутри диалога — порядок сообщений всегда однозначен.
        const last = await tx.get('SELECT MAX(created_at) AS t FROM messages WHERE conversation_id = $1', [conversationId]);
        const userAt = Math.max(Date.now(), Number(last?.t ?? 0) + 1);
        const replyAt = userAt + 1;
        userMessage.createdAt = userAt;
        assistantMessage.createdAt = replyAt;
        const insert = `INSERT INTO messages (id, conversation_id, sender, content, image, created_at)
                        VALUES ($1, $2, $3, $4, $5, $6)`;
        await tx.run(insert, [userMessage.id, conversationId, 'user', userText, userMessage.image, userAt]);
        await tx.run(insert, [assistantMessage.id, conversationId, 'assistant', replyText, null, replyAt]);
        await tx.run(
          `UPDATE conversations
              SET updated_at = $1,
                  title = CASE WHEN title = $2 THEN $3 ELSE title END
            WHERE id = $4`,
          [replyAt, DEFAULT_TITLE, makeTitle(userText), conversationId],
        );
      });
      return { userMessage, assistantMessage };
    },

    async recordUsage({ clientId, conversationId = null, kind, model = null, promptTokens = 0, completionTokens = 0, costUsd = 0 }) {
      await db.run(
        `INSERT INTO usage_events (id, client_id, conversation_id, kind, model, prompt_tokens, completion_tokens, cost_usd, created_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)`,
        [randomUUID(), clientId, conversationId, kind, model, promptTokens, completionTokens, costUsd, Date.now()],
      );
    },

    async logRequest({ clientId, method, path, status, durationMs, ip, errorCode }) {
      await db.run(
        `INSERT INTO request_logs (id, client_id, method, path, status, duration_ms, ip, error_code, created_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)`,
        [randomUUID(), clientId ?? null, method, path, status, Math.round(durationMs), ip ?? null, errorCode ?? null, Date.now()],
      );
    },

    /** Статистика для панели администратора. */
    async getStats({ days = 7 } = {}) {
      const now = Date.now();
      const dayAgo = now - DAY_MS;
      const since = now - days * DAY_MS;
      const num = (v) => Number(v ?? 0);

      const totals = await db.get(
        `SELECT (SELECT COUNT(*) FROM conversations) AS conversations,
                (SELECT COUNT(*) FROM messages) AS messages,
                (SELECT COUNT(DISTINCT client_id) FROM conversations) AS users,
                (SELECT COUNT(DISTINCT client_id) FROM request_logs WHERE created_at >= $1 AND client_id IS NOT NULL) AS active_users_24h,
                (SELECT COUNT(*) FROM request_logs WHERE created_at >= $1) AS requests_24h,
                (SELECT COUNT(*) FROM request_logs WHERE created_at >= $1 AND status >= 400) AS errors_24h,
                (SELECT CAST(COALESCE(AVG(duration_ms), 0) AS DOUBLE PRECISION) FROM request_logs
                  WHERE created_at >= $1 AND path LIKE '/api/chat%') AS avg_chat_latency_ms,
                (SELECT CAST(COALESCE(SUM(prompt_tokens), 0) AS DOUBLE PRECISION) FROM usage_events) AS prompt_tokens,
                (SELECT CAST(COALESCE(SUM(completion_tokens), 0) AS DOUBLE PRECISION) FROM usage_events) AS completion_tokens,
                (SELECT CAST(COALESCE(SUM(cost_usd), 0) AS DOUBLE PRECISION) FROM usage_events) AS cost_usd,
                (SELECT COUNT(*) FROM usage_events WHERE kind = 'chat') AS ai_calls,
                (SELECT COUNT(*) FROM usage_events WHERE kind = 'stt') AS voice_calls`,
        [dayAgo],
      );

      // Группировку по дням делаем в JS — так запрос одинаков для PostgreSQL и SQLite.
      const dailyMap = new Map();
      for (let i = days - 1; i >= 0; i--) {
        const date = new Date(now - i * DAY_MS).toISOString().slice(0, 10);
        dailyMap.set(date, { date, requests: 0, errors: 0, aiCalls: 0, costUsd: 0 });
      }
      const dayOf = (ms) => dailyMap.get(new Date(ms).toISOString().slice(0, 10));
      for (const r of await db.all('SELECT status, created_at FROM request_logs WHERE created_at >= $1', [since])) {
        const d = dayOf(r.created_at);
        if (!d) continue;
        d.requests++;
        if (r.status >= 400) d.errors++;
      }
      for (const u of await db.all('SELECT kind, cost_usd, created_at FROM usage_events WHERE created_at >= $1', [since])) {
        const d = dayOf(u.created_at);
        if (!d) continue;
        if (u.kind === 'chat') d.aiCalls++;
        d.costUsd += num(u.cost_usd);
      }

      const topUsers = await db.all(
        `SELECT c.client_id,
                COUNT(DISTINCT c.id) AS conversations,
                (SELECT COUNT(*) FROM messages m JOIN conversations c2 ON c2.id = m.conversation_id
                  WHERE c2.client_id = c.client_id AND m.sender = 'user') AS messages,
                (SELECT CAST(COALESCE(SUM(u.cost_usd), 0) AS DOUBLE PRECISION) FROM usage_events u
                  WHERE u.client_id = c.client_id) AS cost_usd,
                MAX(c.updated_at) AS last_active
           FROM conversations c
          GROUP BY c.client_id
          ORDER BY last_active DESC
          LIMIT 10`,
      );

      const recentErrors = await db.all(
        `SELECT method, path, status, error_code, duration_ms, created_at
           FROM request_logs WHERE status >= 400
          ORDER BY created_at DESC LIMIT 15`,
      );

      return {
        totals: {
          users: num(totals.users),
          activeUsers24h: num(totals.active_users_24h),
          conversations: num(totals.conversations),
          messages: num(totals.messages),
          requests24h: num(totals.requests_24h),
          errors24h: num(totals.errors_24h),
          avgChatLatencyMs: Math.round(num(totals.avg_chat_latency_ms)),
          aiCalls: num(totals.ai_calls),
          voiceCalls: num(totals.voice_calls),
          promptTokens: num(totals.prompt_tokens),
          completionTokens: num(totals.completion_tokens),
          costUsd: Number(num(totals.cost_usd).toFixed(6)),
        },
        daily: [...dailyMap.values()].map((d) => ({ ...d, costUsd: Number(d.costUsd.toFixed(6)) })),
        topUsers: topUsers.map((u) => ({
          clientId: u.client_id,
          conversations: num(u.conversations),
          messages: num(u.messages),
          costUsd: Number(num(u.cost_usd).toFixed(6)),
          lastActive: num(u.last_active),
        })),
        recentErrors: recentErrors.map((e) => ({
          method: e.method,
          path: e.path,
          status: num(e.status),
          errorCode: e.error_code,
          durationMs: num(e.duration_ms),
          createdAt: num(e.created_at),
        })),
      };
    },
  };
}
