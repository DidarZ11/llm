// Интеграционные тесты API. Вместо настоящих Anthropic и ElevenLabs поднимается локальный
// HTTP-сервер, совместимый по протоколу (ANTHROPIC_BASE_URL / ELEVENLABS_BASE_URL), — так
// проверяются контекст, стриминг, таймауты и ошибки API без расхода токенов.
// Сам код бэкенда при этом не меняется.
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { loadConfig } from '../src/config.js';
import { openDatabase } from '../src/db.js';
import { silentLogger } from '../src/logger.js';
import { createApp } from '../src/app.js';

const REPLY = 'Flutter — это UI-фреймворк от Google.';
const fake = { mode: 'ok', requests: [], reply: REPLY };
let fakeServer, appServer, base, db;

const sendJson = (res, status, body) => {
  res.writeHead(status, { 'content-type': 'application/json' });
  res.end(JSON.stringify(body));
};
const apiError = (res, status, type) => sendJson(res, status, { type: 'error', error: { type, message: type } });

function startFakeServer() {
  return new Promise((resolve) => {
    fakeServer = http.createServer((req, res) => {
      let raw = '';
      req.on('data', (c) => (raw += c));
      req.on('end', () => {
        if (req.url === '/v1/speech-to-text') {
          fake.requests.push({ url: req.url, raw, key: req.headers['xi-api-key'] });
          return sendJson(res, 200, { text: 'Привет, что такое Flutter?', language_code: 'rus', words: [{ text: 'x', end: 2.5 }] });
        }
        const body = JSON.parse(raw);
        const key = req.headers['x-api-key'] ?? req.headers.authorization?.replace(/^Bearer /, '');
        fake.requests.push({ body, key, beta: req.headers['anthropic-beta'] });
        const usage = { input_tokens: 100, output_tokens: 20 };
        switch (fake.mode) {
          case 'slow': return setTimeout(() => res.end('{}'), 2000);
          case 'auth': return apiError(res, 401, 'authentication_error');
          case 'billing': return apiError(res, 402, 'billing_error');
          case 'overloaded': return apiError(res, 529, 'overloaded_error');
        }
        const stopReason = fake.mode === 'refusal' ? 'refusal' : 'end_turn';
        const text = fake.mode === 'refusal' ? '' : fake.reply;
        if (body.stream) {
          res.writeHead(200, { 'content-type': 'text/event-stream' });
          const ev = (type, data) => res.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...data })}\n\n`);
          ev('message_start', {
            message: { id: 'msg_1', type: 'message', role: 'assistant', model: body.model, content: [], stop_reason: null, usage: { input_tokens: 100, output_tokens: 1 } },
          });
          ev('content_block_start', { index: 0, content_block: { type: 'text', text: '' } });
          for (const part of text.match(/.{1,6}/gsu) ?? []) ev('content_block_delta', { index: 0, delta: { type: 'text_delta', text: part } });
          ev('content_block_stop', { index: 0 });
          ev('message_delta', { delta: { stop_reason: stopReason, stop_sequence: null }, usage: { output_tokens: 20 } });
          ev('message_stop', {});
          return res.end();
        }
        sendJson(res, 200, {
          id: 'msg_1', type: 'message', role: 'assistant', model: body.model,
          content: text ? [{ type: 'text', text }] : [],
          stop_reason: stopReason,
          stop_details: stopReason === 'refusal' ? { type: 'refusal', category: 'cyber', explanation: null } : null,
          usage,
        });
      });
    });
    fakeServer.listen(0, '127.0.0.1', () => resolve(fakeServer.address().port));
  });
}

before(async () => {
  const port = await startFakeServer();
  const config = loadConfig({
    ANTHROPIC_API_KEY: 'sk-ant-test',
    ANTHROPIC_BASE_URL: `http://127.0.0.1:${port}`,
    ANTHROPIC_TIMEOUT_MS: '500',
    ANTHROPIC_MAX_RETRIES: '0',
    ELEVENLABS_API_KEY: 'xi-test',
    ELEVENLABS_BASE_URL: `http://127.0.0.1:${port}`,
    SQLITE_PATH: ':memory:',
    LOG_FILE: '',
    ADMIN_TOKEN: 'admin-secret',
    RATE_LIMIT_AI_MAX: '1000',
    CONTEXT_MAX_MESSAGES: '4',
  });
  db = await openDatabase(config.db);
  const app = createApp({ config, db, logger: silentLogger });
  await new Promise((r) => (appServer = app.listen(0, '127.0.0.1', r)));
  base = `http://127.0.0.1:${appServer.address().port}`;
});

after(async () => {
  appServer.closeAllConnections();
  appServer.close();
  fakeServer.closeAllConnections();
  fakeServer.close();
  await db.close();
});

beforeEach(() => {
  fake.mode = 'ok';
  fake.requests = [];
  fake.reply = REPLY;
});

const CLIENT = 'test-client-0001';
const api = async (method, path, body, headers = {}) => {
  const res = await fetch(base + path, {
    method,
    headers: { 'content-type': 'application/json', 'x-client-id': CLIENT, ...headers },
    body: body === undefined ? undefined : typeof body === 'string' ? body : JSON.stringify(body),
  });
  const text = await res.text();
  let json;
  try { json = JSON.parse(text); } catch { json = text; }
  return { status: res.status, body: json };
};

test('POST /api/chat — ответ в формате из задания и сохранение истории', async () => {
  const r = await api('POST', '/api/chat', { message: 'Что такое Flutter?', conversationId: 'conv_001' });
  assert.equal(r.status, 200);
  assert.equal(r.body.success, true);
  assert.equal(r.body.reply, fake.reply);
  assert.equal(r.body.conversationId, 'conv_001');
  assert.equal(r.body.conversation.title, 'Что такое Flutter?');

  // ключ уходит только с сервера; system prompt, модель, effort и fallback заданы
  const sent = fake.requests[0];
  assert.equal(sent.key, 'sk-ant-test');
  assert.equal(sent.body.model, 'claude-opus-5-5');
  assert.match(sent.body.system, /Мой AI-помощник/);
  assert.equal(sent.body.output_config.effort, 'low');
  assert.equal(sent.body.temperature, undefined);
  assert.equal(sent.body.fallbacks, 'default');
  assert.match(sent.beta, /server-side-fallback-2026-07-01/);

  const conv = await api('GET', '/api/conversations/conv_001');
  assert.equal(conv.body.conversation.messages.length, 2);
  assert.deepEqual(conv.body.conversation.messages.map((m) => m.sender), ['user', 'assistant']);
});

test('контекст диалога: предыдущие сообщения отправляются в Claude и обрезаются по лимиту', async () => {
  const id = 'conv_ctx';
  for (const q of ['Вопрос 1', 'Вопрос 2', 'Вопрос 3']) {
    assert.equal((await api('POST', '/api/chat', { message: q, conversationId: id })).status, 200);
  }
  const last = fake.requests.at(-1).body.messages;
  // 4 последних сообщения истории (CONTEXT_MAX_MESSAGES=4) + текущее
  assert.equal(last.length, 5);
  assert.deepEqual(last.map((m) => m.role), ['user', 'assistant', 'user', 'assistant', 'user']);
  assert.equal(last[0].content, 'Вопрос 1');
  assert.equal(last.at(-1).content, 'Вопрос 3');
});

test('роль AI меняет system prompt и effort и сохраняется в диалоге', async () => {
  const r = await api('POST', '/api/chat', { message: 'напиши функцию', role: 'programmer' });
  assert.equal(r.status, 200);
  assert.equal(r.body.conversation.role, 'programmer');
  assert.match(fake.requests[0].body.system, /senior-разработчик/);
  assert.equal(fake.requests[0].body.output_config.effort, 'medium');
});

test('изображение передаётся Claude как image-блок base64', async () => {
  const image = 'data:image/png;base64,iVBORw0KGgo=';
  const r = await api('POST', '/api/chat', { message: '', image });
  assert.equal(r.status, 200);
  const content = fake.requests[0].body.messages.at(-1).content;
  assert.deepEqual(content[0], { type: 'image', source: { type: 'base64', media_type: 'image/png', data: 'iVBORw0KGgo=' } });
  assert.equal(content[1].type, 'text');
  const conv = await api('GET', `/api/conversations/${r.body.conversationId}`);
  assert.equal(conv.body.conversation.messages[0].image, image);
});

test('валидация входящих данных', async () => {
  const cases = [
    [{}, 'VALIDATION_ERROR'],
    [{ message: '   ' }, 'VALIDATION_ERROR'],
    [{ message: 123 }, 'VALIDATION_ERROR'],
    [{ message: 'x'.repeat(4001) }, 'VALIDATION_ERROR'],
    [{ message: 'hi', conversationId: '../../etc' }, 'VALIDATION_ERROR'],
    [{ message: 'hi', role: 'hacker' }, 'VALIDATION_ERROR'],
    [{ message: 'hi', image: 'javascript:alert(1)' }, 'VALIDATION_ERROR'],
    ['{bad json', 'INVALID_JSON'],
  ];
  for (const [body, code] of cases) {
    const r = await api('POST', '/api/chat', body);
    assert.equal(r.status, 400, JSON.stringify(body));
    assert.equal(r.body.success, false);
    assert.equal(r.body.error.code, code);
  }
  assert.equal(fake.requests.length, 0, 'невалидные запросы не доходят до Claude');
  const badClient = await api('GET', '/api/conversations', undefined, { 'x-client-id': 'bad id!' });
  assert.equal(badClient.status, 400);
});

test('ошибки Claude API: таймаут, ключ, баланс, перегрузка, отказ — без сохранения сообщения', async () => {
  const expectError = async (mode, status, code) => {
    fake.mode = mode;
    const r = await api('POST', '/api/chat', { message: mode, conversationId: 'conv_err' });
    assert.equal(r.status, status, mode);
    assert.equal(r.body.error.code, code, mode);
    assert.doesNotMatch(JSON.stringify(r.body), /sk-ant-test/);
  };
  await expectError('slow', 504, 'AI_TIMEOUT');
  await expectError('auth', 503, 'AI_NOT_CONFIGURED');
  await expectError('billing', 503, 'AI_QUOTA_EXCEEDED');
  await expectError('overloaded', 503, 'AI_RATE_LIMITED');
  await expectError('refusal', 422, 'AI_REFUSED');

  // неудачные попытки не оставляют ни сообщений, ни пустого диалога → повтор безопасен
  assert.equal((await api('GET', '/api/conversations/conv_err')).status, 404);
  fake.mode = 'ok';
  assert.equal((await api('POST', '/api/chat', { message: 'повтор', conversationId: 'conv_err' })).status, 200);
  const r = await api('GET', '/api/conversations/conv_err');
  assert.equal(r.body.conversation.messages.length, 2);
});

const readSse = async (res) =>
  (await res.text()).trim().split('\n\n').map((block) => ({
    event: block.match(/^event: (.+)$/m)[1],
    data: JSON.parse(block.match(/^data: (.+)$/m)[1]),
  }));

test('POST /api/chat/stream — ответ приходит по частям (SSE) и сохраняется', async () => {
  const res = await fetch(base + '/api/chat/stream', {
    method: 'POST',
    headers: { 'content-type': 'application/json', 'x-client-id': CLIENT },
    body: JSON.stringify({ message: 'Стрим', conversationId: 'conv_stream' }),
  });
  assert.equal(res.status, 200);
  assert.match(res.headers.get('content-type'), /text\/event-stream/);
  const events = await readSse(res);
  assert.equal(events[0].event, 'start');
  const deltas = events.filter((e) => e.event === 'delta');
  assert.ok(deltas.length > 1);
  assert.equal(deltas.map((d) => d.data.text).join(''), fake.reply);
  const done = events.at(-1);
  assert.equal(done.event, 'done');
  assert.equal(done.data.reply, fake.reply);
  assert.equal(fake.requests[0].body.stream, true);
  const conv = await api('GET', '/api/conversations/conv_stream');
  assert.equal(conv.body.conversation.messages[1].content, fake.reply);
});

test('стрим: ошибка до начала ответа — JSON; отказ модели — событие error и откат', async () => {
  fake.mode = 'billing';
  const r = await api('POST', '/api/chat/stream', { message: 'x' });
  assert.equal(r.status, 503);
  assert.equal(r.body.error.code, 'AI_QUOTA_EXCEEDED');

  fake.mode = 'refusal';
  const res = await fetch(base + '/api/chat/stream', {
    method: 'POST',
    headers: { 'content-type': 'application/json', 'x-client-id': CLIENT },
    body: JSON.stringify({ message: 'опасный запрос', conversationId: 'conv_refused' }),
  });
  const events = await readSse(res);
  assert.equal(events.at(-1).event, 'error');
  assert.equal(events.at(-1).data.error.code, 'AI_REFUSED');
  assert.equal((await api('GET', '/api/conversations/conv_refused')).status, 404);
});

test('история диалогов: список, создание, изоляция пользователей, удаление', async () => {
  const created = await api('POST', '/api/conversations', { role: 'programmer' });
  assert.equal(created.status, 201);
  const id = created.body.conversation.id;

  const list = await api('GET', '/api/conversations');
  const item = list.body.conversations.find((c) => c.id === id);
  assert.ok(item);
  assert.equal(item.role, 'programmer');
  assert.equal(typeof item.createdAt, 'number');

  // другой клиент не видит и не может удалить чужой диалог
  const other = { 'x-client-id': 'another-client-01' };
  assert.equal((await api('GET', `/api/conversations/${id}`, undefined, other)).status, 404);
  assert.equal((await api('DELETE', `/api/conversations/${id}`, undefined, other)).status, 404);
  assert.equal((await api('POST', '/api/chat', { message: 'hi', conversationId: id }, other)).status, 404);

  assert.equal((await api('DELETE', `/api/conversations/${id}`)).status, 200);
  assert.equal((await api('GET', `/api/conversations/${id}`)).status, 404);
});

test('панель администратора: доступ по токену и статистика', async () => {
  assert.equal((await api('GET', '/api/admin/stats')).status, 401);
  assert.equal((await api('GET', '/api/admin/stats', undefined, { 'x-admin-token': 'wrong' })).status, 401);
  await new Promise((r) => setTimeout(r, 50)); // дать журналу запросов записаться
  const r = await api('GET', '/api/admin/stats', undefined, { 'x-admin-token': 'admin-secret' });
  assert.equal(r.status, 200);
  const { totals, daily, topUsers, recentErrors } = r.body.stats;
  assert.ok(totals.conversations >= 1);
  assert.ok(totals.aiCalls >= 1);
  // 100 вход × $4/1M + 20 выход × $20/1M = $0.0008 за запрос
  assert.ok(totals.costUsd >= 0.0008);
  assert.ok(totals.requests24h > 0);
  assert.equal(daily.length, 7);
  assert.ok(topUsers.some((u) => u.clientId === CLIENT));
  assert.ok(recentErrors.length > 0);
});

test('голосовой ввод: без файла → 400; аудио → текст через ElevenLabs', async () => {
  let res = await fetch(base + '/api/voice/transcribe', { method: 'POST', headers: { 'x-client-id': CLIENT } });
  assert.equal(res.status, 400);
  const form = new FormData();
  form.append('language', 'ru');
  form.append('audio', new Blob([new Uint8Array(100)], { type: 'audio/mp4' }), 'a.m4a');
  res = await fetch(base + '/api/voice/transcribe', { method: 'POST', headers: { 'x-client-id': CLIENT }, body: form });
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.text, 'Привет, что такое Flutter?');
  assert.equal(fake.requests[0].key, 'xi-test');
  assert.match(fake.requests[0].raw, /scribe_v1/);
});

test('неизвестный маршрут → 404 в едином формате', async () => {
  const r = await api('GET', '/api/nope');
  assert.equal(r.status, 404);
  assert.deepEqual(Object.keys(r.body), ['success', 'error']);
});
