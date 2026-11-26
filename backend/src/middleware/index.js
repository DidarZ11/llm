import { timingSafeEqual } from 'node:crypto';
import { rateLimit, ipKeyGenerator } from 'express-rate-limit';
import { z } from 'zod';
import { AppError } from '../errors.js';

const CLIENT_ID_RE = /^[A-Za-z0-9_-]{8,64}$/;

/**
 * Анонимный идентификатор устройства (генерируется приложением при первом запуске).
 * Нужен, чтобы у каждого пользователя была своя история и для статистики активности.
 */
export function clientId(req, _res, next) {
  const header = req.get('X-Client-Id');
  if (header === undefined || header === '') {
    req.clientId = 'anonymous';
    return next();
  }
  if (!CLIENT_ID_RE.test(header)) {
    return next(new AppError(400, 'VALIDATION_ERROR', 'Некорректный заголовок X-Client-Id'));
  }
  req.clientId = header;
  next();
}

/** Проверка входящих данных по zod-схеме. Результат кладётся в req.valid. */
export const validate = (schema, source = 'body') => (req, _res, next) => {
  const parsed = schema.safeParse(req[source] ?? {});
  if (!parsed.success) {
    const issues = parsed.error.issues.map((i) => ({ field: i.path.join('.') || source, message: i.message }));
    return next(new AppError(400, 'VALIDATION_ERROR', issues[0].message, issues));
  }
  req.valid = { ...(req.valid ?? {}), [source]: parsed.data };
  next();
};

/** Журнал запросов: файл/консоль + таблица request_logs (для панели администратора). */
export function requestLog({ store, logger }) {
  return (req, res, next) => {
    const start = process.hrtime.bigint();
    res.on('close', () => {
      const durationMs = Number(process.hrtime.bigint() - start) / 1e6;
      const entry = {
        clientId: req.clientId ?? null,
        method: req.method,
        path: req.originalUrl.split('?')[0],
        status: res.locals.errorStatus ?? res.statusCode,
        durationMs,
        ip: req.ip,
        errorCode: res.locals.errorCode ?? null,
      };
      logger.info('request', { ...entry, durationMs: Math.round(durationMs) });
      if (entry.path.startsWith('/api/') && entry.path !== '/api/health') {
        store.logRequest(entry).catch((err) => logger.error('failed to write request log', { error: err.message }));
      }
    });
    next();
  };
}

const rateLimitHandler = (_req, _res, next, options) =>
  next(new AppError(options.statusCode, 'RATE_LIMITED', 'Слишком много запросов. Подождите немного и попробуйте снова'));

const keyByClient = (req) => (req.clientId && req.clientId !== 'anonymous' ? `c:${req.clientId}` : `ip:${ipKeyGenerator(req.ip)}`);

/** Ограничение количества запросов: общее и отдельное (строже) для обращений к AI. */
export function rateLimiters({ windowMs, aiMax, globalMax }) {
  const common = { windowMs, standardHeaders: 'draft-8', legacyHeaders: false, handler: rateLimitHandler };
  return {
    global: rateLimit({ ...common, limit: globalMax, keyGenerator: (req) => `ip:${ipKeyGenerator(req.ip)}` }),
    ai: rateLimit({ ...common, limit: aiMax, keyGenerator: keyByClient }),
  };
}

export function requireAdmin(adminToken) {
  const expected = Buffer.from(adminToken || '');
  return (req, _res, next) => {
    if (!adminToken) return next(new AppError(503, 'ADMIN_DISABLED', 'Панель администратора отключена (не задан ADMIN_TOKEN)'));
    const given = Buffer.from(req.get('X-Admin-Token') || '');
    if (given.length !== expected.length || !timingSafeEqual(given, expected)) {
      return next(new AppError(401, 'UNAUTHORIZED', 'Неверный токен администратора'));
    }
    next();
  };
}

/** Единый формат ошибок: { success: false, error: { code, message } }. */
export function errorHandler({ logger }) {
  // eslint-disable-next-line no-unused-vars
  return (err, req, res, _next) => {
    let error = err;
    if (err?.type === 'entity.parse.failed') error = new AppError(400, 'INVALID_JSON', 'Тело запроса не является корректным JSON');
    else if (err?.type === 'entity.too.large' || err?.code === 'LIMIT_FILE_SIZE') {
      error = new AppError(413, 'PAYLOAD_TOO_LARGE', 'Слишком большой размер данных');
    } else if (err?.name === 'MulterError') error = new AppError(400, 'VALIDATION_ERROR', 'Некорректная загрузка файла');
    else if (err instanceof z.ZodError) error = new AppError(400, 'VALIDATION_ERROR', err.issues[0]?.message ?? 'Некорректные данные');

    if (!(error instanceof AppError)) {
      logger.error('unhandled error', { path: req.originalUrl, error: err?.message, stack: err?.stack });
      error = new AppError(500, 'INTERNAL_ERROR', 'Внутренняя ошибка сервера. Попробуйте позже');
    }

    res.locals.errorCode = error.code;
    if (res.headersSent) return res.end();
    const body = { success: false, error: { code: error.code, message: error.message } };
    if (error.details) body.error.details = error.details;
    res.status(error.status).json(body);
  };
}

export const notFoundHandler = (req, _res, next) =>
  next(new AppError(404, 'NOT_FOUND', `Маршрут ${req.method} ${req.path} не найден`));
