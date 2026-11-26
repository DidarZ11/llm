import { loadConfig } from './config.js';
import { openDatabase } from './db.js';
import { createLogger } from './logger.js';
import { createApp } from './app.js';

const config = loadConfig();
const logger = createLogger({ file: config.logFile });
const db = await openDatabase(config.db);
const app = createApp({ config, db, logger });

if (!config.ai.apiKey) logger.warn('ANTHROPIC_API_KEY не задан — /api/chat будет возвращать AI_NOT_CONFIGURED');
if (!config.elevenlabs.apiKey) logger.warn('ELEVENLABS_API_KEY не задан — голосовой ввод отключён');
if (!config.adminToken) logger.warn('ADMIN_TOKEN не задан — панель администратора отключена');

const server = app.listen(config.port, config.host, () => {
  logger.info('server started', { url: `http://localhost:${config.port}`, db: db.kind, model: config.ai.model });
});

const shutdown = (signal) => {
  logger.info('shutting down', { signal });
  server.close(async () => {
    await db.close();
    logger.close();
    process.exit(0);
  });
  setTimeout(() => process.exit(1), 10_000).unref();
};
process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);
process.on('unhandledRejection', (err) => logger.error('unhandled rejection', { error: String(err) }));
