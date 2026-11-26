import Anthropic from '@anthropic-ai/sdk';
import { AppError } from '../errors.js';
import { ROLES, buildSystemPrompt } from '../roles.js';

const FALLBACK_BETA = 'server-side-fallback-2026-07-01';

/**
 * Интеграция с Claude (Anthropic Messages API).
 * Ключ берётся только из .env сервера; мобильное приложение его никогда не видит.
 */
export function createAiService(cfg, { logger }) {
  const client = cfg.apiKey
    ? new Anthropic({
        apiKey: cfg.apiKey,
        baseURL: cfg.baseURL,
        timeout: cfg.timeoutMs,
        maxRetries: cfg.maxRetries,
      })
    : null;

  // Серверный fallback: если классификатор безопасности отклонит запрос,
  // Anthropic сам повторит его на рекомендованной модели. У Haiku fallback нет.
  const useFallbacks = cfg.fallbacks && !cfg.model.startsWith('claude-haiku');

  const ensureClient = () => {
    if (!client) {
      throw new AppError(503, 'AI_NOT_CONFIGURED', 'AI-сервис не настроен: на сервере не задан ANTHROPIC_API_KEY');
    }
    return client;
  };

  const params = (roleId, { system, messages }) => ({
    model: cfg.model,
    max_tokens: cfg.maxTokens,
    system,
    messages,
    // Глубина размышлений модели: для обычного чата хватает low, для кода — medium.
    output_config: { effort: ROLES[roleId]?.effort ?? 'low' },
    cache_control: { type: 'ephemeral' }, // кэширование истории диалога — дешевле длинные чаты
    ...(useFallbacks ? { betas: [FALLBACK_BETA], fallbacks: 'default' } : {}),
  });

  const cost = (usage) => {
    if (!usage) return { promptTokens: 0, completionTokens: 0, costUsd: 0 };
    const cacheRead = usage.cache_read_input_tokens ?? 0;
    const cacheWrite = usage.cache_creation_input_tokens ?? 0;
    const promptTokens = (usage.input_tokens ?? 0) + cacheRead + cacheWrite;
    const completionTokens = usage.output_tokens ?? 0;
    const inPrice = cfg.priceInputPer1M / 1_000_000;
    const costUsd =
      (usage.input_tokens ?? 0) * inPrice +
      cacheRead * inPrice * 0.1 +
      cacheWrite * inPrice * 1.25 +
      completionTokens * (cfg.priceOutputPer1M / 1_000_000);
    return { promptTokens, completionTokens, costUsd };
  };

  const textOf = (message) =>
    message.content
      .filter((b) => b.type === 'text')
      .map((b) => b.text)
      .join('')
      .trim();

  const checkRefusal = (message) => {
    if (message.stop_reason === 'refusal') {
      logger.warn('claude refusal', { category: message.stop_details?.category ?? null });
      throw new AppError(422, 'AI_REFUSED', 'AI не может ответить на этот запрос. Попробуйте переформулировать вопрос');
    }
  };

  /** Переводит ошибки Anthropic SDK в понятные клиенту коды и сообщения. */
  function mapError(err) {
    if (err instanceof AppError) return err;
    // Порядок важен: TimeoutError ⊂ ConnectionError ⊂ APIError.
    if (err instanceof Anthropic.APIUserAbortError) {
      return new AppError(499, 'CLIENT_CLOSED', 'Запрос отменён клиентом');
    }
    if (err instanceof Anthropic.APIConnectionTimeoutError) {
      return new AppError(504, 'AI_TIMEOUT', 'AI не ответил вовремя. Попробуйте ещё раз');
    }
    if (err instanceof Anthropic.APIConnectionError) {
      return new AppError(502, 'AI_UNAVAILABLE', 'Не удалось связаться с AI-сервисом');
    }
    if (err instanceof Anthropic.AuthenticationError || err instanceof Anthropic.PermissionDeniedError) {
      logger.error('anthropic auth error — проверьте ANTHROPIC_API_KEY', { status: err.status });
      return new AppError(503, 'AI_NOT_CONFIGURED', 'AI-сервис временно недоступен (ошибка конфигурации сервера)');
    }
    if (err instanceof Anthropic.RateLimitError) {
      return new AppError(503, 'AI_RATE_LIMITED', 'AI-сервис перегружен. Повторите через минуту');
    }
    if (err instanceof Anthropic.APIError && (err.status === 402 || err.type === 'billing_error')) {
      logger.error('anthropic billing error — пополните баланс', { status: err.status });
      return new AppError(503, 'AI_QUOTA_EXCEEDED', 'Исчерпан лимит AI-сервиса. Обратитесь к администратору');
    }
    if (err instanceof Anthropic.BadRequestError) {
      logger.warn('anthropic bad request', { error: err.message });
      return new AppError(400, 'AI_BAD_REQUEST', 'AI не смог обработать запрос. Измените сообщение или изображение');
    }
    if (err instanceof Anthropic.APIError && (err.status === 529 || err.type === 'overloaded_error')) {
      return new AppError(503, 'AI_RATE_LIMITED', 'AI-сервис перегружен. Повторите через минуту');
    }
    if (err instanceof Anthropic.APIError) {
      logger.error('anthropic api error', { status: err.status, error: err.message });
      return new AppError(502, 'AI_ERROR', 'Ошибка AI-сервиса. Попробуйте позже');
    }
    return err;
  }

  const api = () => (useFallbacks ? ensureClient().beta.messages : ensureClient().messages);

  return {
    model: cfg.model,
    cost,
    mapError,

    /** Обычный (не потоковый) запрос. */
    async complete(context, roleId, signal) {
      try {
        const message = await api().create(params(roleId, context), { signal });
        checkRefusal(message);
        const text = textOf(message);
        if (!text) throw new AppError(502, 'AI_EMPTY_REPLY', 'AI вернул пустой ответ. Попробуйте переформулировать вопрос');
        return { text, usage: cost(message.usage) };
      } catch (err) {
        throw mapError(err);
      }
    },

    /**
     * Потоковый запрос. Ошибки до начала ответа выбрасываются сразу (чтобы вернуть клиенту JSON);
     * дальше `result.chunks` отдаёт кусочки текста, а `result.usage` заполняется в конце.
     */
    async stream(context, roleId, signal) {
      let stream;
      let iterator;
      let first;
      try {
        stream = api().stream(params(roleId, context), { signal });
        iterator = stream[Symbol.asyncIterator]();
        first = await iterator.next(); // message_start — либо ошибка API
      } catch (err) {
        throw mapError(err);
      }

      const result = { usage: cost(null) };
      result.chunks = (async function* () {
        try {
          for (let step = first; !step.done; step = await iterator.next()) {
            const event = step.value;
            if (event.type === 'content_block_delta' && event.delta.type === 'text_delta') {
              yield event.delta.text;
            }
          }
          const final = await stream.finalMessage();
          checkRefusal(final);
          result.usage = cost(final.usage);
        } catch (err) {
          throw mapError(err);
        }
      })();
      return result;
    },
  };
}

const DATA_URL_RE = /^data:(image\/(?:png|jpe?g|webp|gif));base64,(.+)$/s;

/**
 * Управление контекстом диалога: system prompt роли + последние N сообщений,
 * урезанные по суммарной длине; изображение отправляется только для текущего вопроса.
 */
export function buildContext({ roleId, history, userText, image, maxChars }) {
  const historyMessages = history.map((m) => ({
    role: m.sender === 'assistant' ? 'assistant' : 'user',
    content: m.image ? `[пользователь прикрепил изображение] ${m.content}` : m.content,
  }));

  let total = userText.length;
  const kept = [];
  for (let i = historyMessages.length - 1; i >= 0; i--) {
    total += historyMessages[i].content.length;
    if (total > maxChars) break;
    kept.unshift(historyMessages[i]);
  }
  // Диалог для Claude должен начинаться с сообщения пользователя.
  while (kept.length && kept[0].role === 'assistant') kept.shift();

  let current = { role: 'user', content: userText };
  const match = image ? DATA_URL_RE.exec(image) : null;
  if (match) {
    const mediaType = match[1] === 'image/jpg' ? 'image/jpeg' : match[1];
    current = {
      role: 'user',
      content: [
        { type: 'image', source: { type: 'base64', media_type: mediaType, data: match[2] } },
        { type: 'text', text: userText },
      ],
    };
  }

  return { system: buildSystemPrompt(roleId), messages: [...kept, current] };
}
