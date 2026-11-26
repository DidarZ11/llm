import dotenv from 'dotenv';

dotenv.config({ quiet: true });

const num = (value, fallback) => {
  if (value === undefined || value === '') return fallback;
  const n = Number(value);
  return Number.isFinite(n) ? n : fallback;
};

/**
 * Собирает конфигурацию из переменных окружения (.env).
 * Все секреты (ключи Anthropic / ElevenLabs, токен администратора) живут только здесь,
 * на сервере, и никогда не передаются в мобильное приложение.
 */
export function loadConfig(env = process.env) {
  return {
    port: num(env.PORT, 3000),
    host: env.HOST || '0.0.0.0',
    corsOrigin: env.CORS_ORIGIN || '*',
    logFile: env.LOG_FILE ?? './logs/requests.log',

    ai: {
      apiKey: env.ANTHROPIC_API_KEY || '',
      baseURL: env.ANTHROPIC_BASE_URL || undefined,
      model: env.ANTHROPIC_MODEL || 'claude-opus-5-5',
      maxTokens: num(env.ANTHROPIC_MAX_TOKENS, 16000),
      timeoutMs: num(env.ANTHROPIC_TIMEOUT_MS, 120000),
      maxRetries: num(env.ANTHROPIC_MAX_RETRIES, 2),
      // Серверный fallback при отказе классификатора безопасности (false — отключить).
      fallbacks: (env.ANTHROPIC_FALLBACKS ?? 'true') !== 'false',
      // Цены в USD за 1 млн токенов — для подсчёта расходов в панели администратора.
      priceInputPer1M: num(env.ANTHROPIC_PRICE_INPUT_PER_1M, 4),
      priceOutputPer1M: num(env.ANTHROPIC_PRICE_OUTPUT_PER_1M, 20),
    },

    elevenlabs: {
      apiKey: env.ELEVENLABS_API_KEY || '',
      baseURL: env.ELEVENLABS_BASE_URL || 'https://api.elevenlabs.io',
      sttModel: env.ELEVENLABS_STT_MODEL || 'scribe_v1',
      timeoutMs: num(env.ELEVENLABS_TIMEOUT_MS, 60000),
      pricePerHour: num(env.ELEVENLABS_STT_PRICE_PER_HOUR, 0.4),
    },

    db: {
      url: env.DATABASE_URL || '',
      sqlitePath: env.SQLITE_PATH || './data/assistant.db',
    },

    context: {
      // Сколько последних сообщений диалога отправлять в Claude как контекст.
      maxMessages: num(env.CONTEXT_MAX_MESSAGES, 20),
      // Ограничение суммарной длины контекста в символах (защита от переполнения окна).
      maxChars: num(env.CONTEXT_MAX_CHARS, 24000),
    },

    limits: {
      messageMaxChars: num(env.MESSAGE_MAX_CHARS, 4000),
      imageMaxBytes: num(env.IMAGE_MAX_BYTES, 4 * 1024 * 1024),
      audioMaxBytes: num(env.AUDIO_MAX_BYTES, 10 * 1024 * 1024),
    },

    rateLimit: {
      windowMs: num(env.RATE_LIMIT_WINDOW_MS, 60_000),
      aiMax: num(env.RATE_LIMIT_AI_MAX, 20),
      globalMax: num(env.RATE_LIMIT_GLOBAL_MAX, 300),
    },

    adminToken: env.ADMIN_TOKEN || '',
  };
}
