import express from 'express';
import cors from 'cors';
import helmet from 'helmet';
import { chatRouter } from './routes/chat.js';
import { conversationsRouter } from './routes/conversations.js';
import { voiceRouter } from './routes/voice.js';
import { createStore } from './repositories/store.js';
import { createAiService } from './services/ai.js';
import { createSpeechService } from './services/speech.js';
import { publicRoles } from './roles.js';
import {
  clientId,
  errorHandler,
  notFoundHandler,
  rateLimiters,
  requestLog,
  requireAdmin,
} from './middleware/index.js';

/** Собирает Express-приложение. Зависимости передаются явно — это упрощает тестирование. */
export function createApp({ config, db, logger, ai, speech }) {
  const store = createStore(db);
  ai ??= createAiService(config.ai, { logger });
  speech ??= createSpeechService(config.elevenlabs, { logger });
  const limiters = rateLimiters(config.rateLimit);

  const app = express();
  app.disable('x-powered-by');
  app.set('trust proxy', 'loopback');
  app.use(helmet());
  app.use(cors({ origin: config.corsOrigin === '*' ? true : config.corsOrigin.split(',') }));
  app.use(clientId);
  app.use(requestLog({ store, logger }));
  app.use('/api', limiters.global);
  app.use(express.json({ limit: Math.ceil(config.limits.imageMaxBytes * 1.4) + 64 * 1024 }));

  app.get('/api/health', (_req, res) => {
    res.json({
      success: true,
      status: 'ok',
      ai: Boolean(config.ai.apiKey),
      voice: Boolean(config.elevenlabs.apiKey),
      model: config.ai.model,
      db: db.kind,
    });
  });
  app.get('/api/roles', (_req, res) => res.json({ success: true, roles: publicRoles() }));

  const deps = { config, store, ai, speech, limiters, logger };
  app.use('/api', chatRouter(deps));
  app.use('/api', conversationsRouter(deps));
  app.use('/api', voiceRouter(deps));
  app.get('/api/admin/stats', requireAdmin(config.adminToken), async (req, res) => {
    const days = Math.min(Math.max(Number(req.query.days) || 7, 1), 30);
    res.json({ success: true, stats: await store.getStats({ days }) });
  });

  app.use(notFoundHandler);
  app.use(errorHandler({ logger }));
  return app;
}
