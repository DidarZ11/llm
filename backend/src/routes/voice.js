import { Router } from 'express';
import multer from 'multer';
import { AppError } from '../errors.js';

const LANG_RE = /^[a-z]{2,3}$/;

/** Голосовой ввод: аудио из приложения → текст (ElevenLabs Speech-to-Text). */
export function voiceRouter({ config, store, speech, limiters }) {
  const router = Router();
  const upload = multer({ storage: multer.memoryStorage(), limits: { fileSize: config.limits.audioMaxBytes, files: 1 } });

  router.post('/voice/transcribe', limiters.ai, upload.single('audio'), async (req, res) => {
    if (!req.file?.buffer?.length) {
      throw new AppError(400, 'VALIDATION_ERROR', 'Прикрепите аудиофайл в поле "audio"');
    }
    const mime = req.file.mimetype || '';
    if (mime && !/^(audio|video)\/|application\/octet-stream/.test(mime)) {
      throw new AppError(400, 'VALIDATION_ERROR', 'Файл должен быть аудиозаписью');
    }
    const language = typeof req.body?.language === 'string' && LANG_RE.test(req.body.language) ? req.body.language : undefined;

    const result = await speech.transcribe({
      buffer: req.file.buffer,
      mimeType: mime,
      filename: req.file.originalname,
      language,
    });
    await store.recordUsage({ clientId: req.clientId, kind: 'stt', model: `${result.provider}:${result.model}`, costUsd: result.costUsd });

    if (!result.text) throw new AppError(422, 'STT_EMPTY', 'Речь не распознана. Попробуйте сказать громче и чётче');
    res.json({ success: true, text: result.text, language: result.language, provider: result.provider });
  });

  return router;
}
