import { Router } from 'express';
import { z } from 'zod';
import { buildContext } from '../services/ai.js';
import { DEFAULT_ROLE, ROLE_IDS } from '../roles.js';
import { DEFAULT_TITLE, makeTitle } from '../repositories/store.js';
import { validate } from '../middleware/index.js';
import { AppError } from '../errors.js';

export const ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
const IMAGE_RE = /^data:image\/(png|jpe?g|webp|gif);base64,[A-Za-z0-9+/]+={0,2}$/;
const DEFAULT_IMAGE_QUESTION = 'Что изображено на этой картинке? Опиши подробно.';

export const chatSchema = ({ messageMaxChars, imageMaxBytes }) =>
  z
    .object({
      message: z
        .string({ error: 'Поле message обязательно и должно быть строкой' })
        .trim()
        .max(messageMaxChars, `Сообщение не должно быть длиннее ${messageMaxChars} символов`),
      conversationId: z.string().regex(ID_RE, 'Некорректный conversationId').nullish(),
      role: z.enum(ROLE_IDS, { error: `Неизвестная роль. Допустимые: ${ROLE_IDS.join(', ')}` }).optional(),
      image: z
        .string()
        .max(Math.ceil((imageMaxBytes * 4) / 3) + 64, `Изображение больше ${Math.round(imageMaxBytes / 1048576)} МБ`)
        .regex(IMAGE_RE, 'Изображение должно быть в формате data:image/(png|jpeg|webp|gif);base64')
        .nullish(),
    })
    .refine((d) => d.message.length > 0 || d.image, { message: 'Сообщение не может быть пустым', path: ['message'] });

export function chatRouter({ config, store, ai, limiters, logger }) {
  const router = Router();
  const schema = chatSchema(config.limits);

  /** Общая подготовка: диалог, роль, контекст для модели. */
  async function prepare(req) {
    const { message, conversationId, role, image } = req.valid.body;
    const { conversation, created } = await store.getOrCreateConversation(
      req.clientId,
      conversationId ?? undefined,
      role ?? DEFAULT_ROLE,
    );
    if (role && role !== conversation.role) {
      await store.setConversationRole(conversation.id, role);
      conversation.role = role;
    }
    const userText = message || DEFAULT_IMAGE_QUESTION;
    const history = created ? [] : await store.getRecentMessages(conversation.id, config.context.maxMessages);
    const context = buildContext({
      roleId: conversation.role,
      history,
      userText,
      image: image ?? null,
      maxChars: config.context.maxChars,
    });
    return { conversation, created, userText, image: image ?? null, context };
  }

  /** Сохранение результата: история + учёт расходов. */
  async function persist(req, ctx, replyText, usage) {
    const saved = await store.saveExchange(ctx.conversation.id, { userText: ctx.userText, image: ctx.image, replyText });
    await store.recordUsage({
      clientId: req.clientId,
      conversationId: ctx.conversation.id,
      kind: 'chat',
      model: ai.model,
      ...usage,
    });
    const title = ctx.conversation.title === DEFAULT_TITLE ? makeTitle(ctx.userText) : ctx.conversation.title;
    const strip = ({ image, ...m }) => ({ ...m, hasImage: Boolean(image) });
    return {
      conversation: { id: ctx.conversation.id, title, role: ctx.conversation.role, createdAt: ctx.conversation.createdAt },
      userMessage: strip(saved.userMessage),
      assistantMessage: strip(saved.assistantMessage),
    };
  }

  /** Если AI не ответил, не оставляем пустой только что созданный диалог. */
  async function rollback(req, ctx) {
    if (ctx.created) await store.deleteConversation(req.clientId, ctx.conversation.id).catch(() => {});
  }

  const abortOnDisconnect = (res) => {
    const controller = new AbortController();
    res.on('close', () => {
      if (!res.writableEnded) controller.abort();
    });
    return controller.signal;
  };

  // POST /api/chat — обязательный endpoint: вопрос → ответ целиком.
  router.post('/chat', limiters.ai, validate(schema), async (req, res) => {
    const ctx = await prepare(req);
    const signal = abortOnDisconnect(res);
    let reply;
    try {
      reply = await ai.complete(ctx.context, ctx.conversation.role, signal);
    } catch (err) {
      await rollback(req, ctx);
      throw err;
    }
    const result = await persist(req, ctx, reply.text, reply.usage);
    res.json({ success: true, reply: reply.text, conversationId: ctx.conversation.id, ...result });
  });

  // POST /api/chat/stream — тот же запрос, но ответ приходит по частям (Server-Sent Events).
  router.post('/chat/stream', limiters.ai, validate(schema), async (req, res) => {
    const ctx = await prepare(req);
    const signal = abortOnDisconnect(res);

    let stream;
    try {
      stream = await ai.stream(ctx.context, ctx.conversation.role, signal);
    } catch (err) {
      await rollback(req, ctx);
      throw err; // заголовки ещё не отправлены — вернётся обычная JSON-ошибка
    }

    res.writeHead(200, {
      'Content-Type': 'text/event-stream; charset=utf-8',
      'Cache-Control': 'no-cache, no-transform',
      Connection: 'keep-alive',
      'X-Accel-Buffering': 'no',
    });
    res.flushHeaders?.();
    const send = (event, data) => res.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`);

    send('start', { conversationId: ctx.conversation.id });
    let text = '';
    try {
      for await (const delta of stream.chunks) {
        text += delta;
        send('delta', { text: delta });
      }
      text = text.trim();
      if (!text) throw new AppError(502, 'AI_EMPTY_REPLY', 'AI вернул пустой ответ. Попробуйте ещё раз');
      const result = await persist(req, ctx, text, stream.usage);
      send('done', { success: true, reply: text, conversationId: ctx.conversation.id, ...result });
    } catch (err) {
      const mapped = ai.mapError(err);
      const code = mapped instanceof AppError ? mapped.code : 'AI_ERROR';
      res.locals.errorCode = code;
      res.locals.errorStatus = mapped instanceof AppError ? mapped.status : 502;
      if (code !== 'CLIENT_CLOSED') {
        logger.warn('stream failed', { code, error: err.message });
        send('error', {
          success: false,
          error: {
            code,
            message: mapped instanceof AppError ? mapped.message : 'Ошибка AI-сервиса. Попробуйте ещё раз',
          },
        });
      }
      await rollback(req, ctx);
    } finally {
      res.end();
    }
  });

  return router;
}
