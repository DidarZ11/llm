import { AppError } from '../errors.js';

/** Распознавание речи (Speech-to-Text) через ElevenLabs Scribe. */
export function createSpeechService(cfg, { logger }) {
  const url = `${cfg.baseURL.replace(/\/+$/, '')}/v1/speech-to-text`;

  return {
    async transcribe({ buffer, mimeType, filename, language }) {
      if (!cfg.apiKey) {
        throw new AppError(503, 'STT_NOT_CONFIGURED', 'Распознавание речи не настроено: не задан ELEVENLABS_API_KEY');
      }
      const form = new FormData();
      form.append('model_id', cfg.sttModel);
      if (language) form.append('language_code', language);
      form.append('tag_audio_events', 'false');
      form.append('file', new Blob([buffer], { type: mimeType || 'application/octet-stream' }), filename || 'audio.m4a');

      let res;
      try {
        res = await fetch(url, {
          method: 'POST',
          headers: { 'xi-api-key': cfg.apiKey },
          body: form,
          signal: AbortSignal.timeout(cfg.timeoutMs),
        });
      } catch (err) {
        if (err.name === 'TimeoutError') throw new AppError(504, 'STT_TIMEOUT', 'Сервис распознавания речи не ответил вовремя');
        throw new AppError(502, 'STT_UNAVAILABLE', 'Сервис распознавания речи недоступен');
      }

      if (!res.ok) {
        const body = await res.text().catch(() => '');
        logger.warn('elevenlabs stt error', { status: res.status, body: body.slice(0, 300) });
        if (res.status === 401 || res.status === 403) {
          throw new AppError(503, 'STT_NOT_CONFIGURED', 'Сервис распознавания речи временно недоступен');
        }
        if (res.status === 429) throw new AppError(503, 'STT_RATE_LIMITED', 'Сервис распознавания речи перегружен, повторите позже');
        if (res.status === 400 || res.status === 422) throw new AppError(400, 'STT_BAD_AUDIO', 'Не удалось распознать аудиозапись');
        throw new AppError(502, 'STT_ERROR', 'Ошибка сервиса распознавания речи');
      }

      const data = await res.json();
      const words = Array.isArray(data.words) ? data.words : [];
      const durationSec = words.length ? Number(words[words.length - 1].end ?? 0) : 0;
      return {
        provider: 'elevenlabs',
        model: cfg.sttModel,
        text: (data.text ?? '').trim(),
        language: data.language_code ?? null,
        costUsd: (durationSec / 3600) * cfg.pricePerHour,
      };
    },
  };
}
