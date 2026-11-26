import { Router } from 'express';
import { z } from 'zod';
import { DEFAULT_ROLE, ROLE_IDS } from '../roles.js';
import { validate } from '../middleware/index.js';
import { ID_RE } from './chat.js';

const idParams = z.object({ id: z.string().regex(ID_RE, 'Некорректный идентификатор диалога') });
const createSchema = z.object({
  role: z.enum(ROLE_IDS, { error: `Неизвестная роль. Допустимые: ${ROLE_IDS.join(', ')}` }).optional(),
});

/** История переписки: список, просмотр, создание и удаление диалогов. */
export function conversationsRouter({ store }) {
  const router = Router();

  router.get('/conversations', async (req, res) => {
    res.json({ success: true, conversations: await store.listConversations(req.clientId) });
  });

  router.post('/conversations', validate(createSchema), async (req, res) => {
    const conversation = await store.createConversation(req.clientId, { role: req.valid.body.role ?? DEFAULT_ROLE });
    res.status(201).json({ success: true, conversation });
  });

  router.get('/conversations/:id', validate(idParams, 'params'), async (req, res) => {
    const conversation = await store.getConversationWithMessages(req.clientId, req.valid.params.id);
    res.json({ success: true, conversation });
  });

  router.patch('/conversations/:id', validate(idParams, 'params'), validate(createSchema), async (req, res) => {
    const { id } = req.valid.params;
    await store.getConversationWithMessages(req.clientId, id); // проверка доступа
    if (req.valid.body.role) await store.setConversationRole(id, req.valid.body.role);
    res.json({ success: true });
  });

  router.delete('/conversations/:id', validate(idParams, 'params'), async (req, res) => {
    await store.deleteConversation(req.clientId, req.valid.params.id);
    res.json({ success: true });
  });

  return router;
}
