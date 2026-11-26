# Мой AI-помощник

Мобильное приложение на Flutter — аналог ChatGPT. Ответы генерирует **Claude (Anthropic API)** через собственный backend на **Node.js + Express**.

```
┌──────────────────────┐   HTTP/JSON, SSE    ┌───────────────────────────┐   HTTPS   ┌──────────────────┐
│ Flutter-приложение   │ ──────────────────► │ Backend (Express)         │ ────────► │ Anthropic Claude │
│ my_ai_assistant/     │                     │ backend/                  │           └──────────────────┘
│ Provider + Dio       │ ◄────────────────── │ валидация, лимиты, журнал │ ────────► ┌──────────────────┐
│ ключей НЕТ           │                     │ история (SQLite/Postgres) │           │ ElevenLabs (STT) │
└──────────────────────┘                     │ ключи только в .env       │           └──────────────────┘
                                             └───────────────────────────┘
```

## Быстрый старт

### 1. Backend

```bash
cd backend
npm install
# откройте backend/.env и впишите ключ Anthropic: ANTHROPIC_API_KEY=sk-ant-api03-...
npm start            # http://localhost:3000
npm test             # 12 интеграционных тестов
```

Проверка: `curl http://localhost:3000/api/health` → `"ai": true`.

### 2. Flutter-приложение

```bash
cd my_ai_assistant
flutter pub get
flutter run                 # Android-эмулятор / iOS-симулятор / Chrome
flutter test                # unit- и widget-тесты
```

Адрес сервера выбирается автоматически: Android-эмулятор → `http://10.0.2.2:3000`, остальные платформы → `http://localhost:3000`. Для **реального телефона** укажите IP компьютера в `my_ai_assistant/.env` (`API_BASE_URL=http://192.168.x.x:3000`) или в приложении: меню ⋮ → Настройки.

> Сборка под Windows-desktop требует включённого режима разработчика Windows (`start ms-settings:developers`). На Android/iOS/Web это не влияет.

## Переменные окружения (`backend/.env`)

| Переменная | Назначение |
|---|---|
| `ANTHROPIC_API_KEY` | Ключ Claude API (`sk-ant-…`). **Только на сервере** |
| `ANTHROPIC_MODEL` | Модель, по умолчанию `claude-opus-5-5` |
| `ANTHROPIC_FALLBACKS` | Серверный fallback на другую модель при отказе фильтра безопасности |
| `ELEVENLABS_API_KEY` | Ключ ElevenLabs для распознавания речи (нужно разрешение **Speech to Text**) |
| `DATABASE_URL` | PostgreSQL. Если пусто — встроенный SQLite (`SQLITE_PATH`) |
| `CONTEXT_MAX_MESSAGES`, `CONTEXT_MAX_CHARS` | Сколько истории передавать модели |
| `RATE_LIMIT_*` | Ограничение количества запросов |
| `ADMIN_TOKEN` | Токен для панели администратора |

## API

| Метод | Путь | Описание |
|---|---|---|
| `POST` | `/api/chat` | Обязательный endpoint: `{message, conversationId?, role?, image?}` → `{success, reply, conversationId}` |
| `POST` | `/api/chat/stream` | То же, ответ по частям (Server-Sent Events: `start`, `delta`, `done`, `error`) |
| `GET` | `/api/conversations` | Список диалогов пользователя |
| `POST` | `/api/conversations` | Создать диалог |
| `GET` | `/api/conversations/:id` | Диалог с сообщениями |
| `PATCH` | `/api/conversations/:id` | Сменить роль |
| `DELETE` | `/api/conversations/:id` | Удалить диалог |
| `POST` | `/api/voice/transcribe` | Аудио (multipart `audio`) → текст |
| `GET` | `/api/admin/stats` | Статистика (заголовок `X-Admin-Token`) |
| `GET` | `/api/health`, `/api/roles` | Состояние сервера, список ролей |

Пример:

```bash
curl -X POST http://localhost:3000/api/chat -H "Content-Type: application/json" \
  -d '{"message":"Что такое Flutter?","conversationId":"conv_001"}'
# {"success":true,"reply":"Flutter — это UI-фреймворк...","conversationId":"conv_001", ...}
```

Ошибки всегда в одном формате: `{"success": false, "error": {"code": "AI_TIMEOUT", "message": "..."}}`.

## Соответствие заданию

**Модуль 1 — экраны.** Welcome (`screens/welcome_screen.dart`), Chat (`screens/chat_screen.dart`: сообщения, время, индикатор набора, прокрутка), History (`screens/history_screen.dart`: дата создания, открытие, удаление свайпом/кнопкой, новый чат).

**Модуль 2 — backend.** Приём и проверка данных (zod), запрос к AI, обработка ошибок, журнал запросов (файл + таблица `request_logs`), хранение истории (`conversations`, `messages`).

**Модуль 3 — AI.** Ключ только в `backend/.env`; System Prompt для каждой роли (`backend/src/roles.js`); контекст — последние N сообщений с ограничением длины (`buildContext` в `services/ai.js`); поведение настраивается ролью и `effort`; ошибки API переводятся в понятные коды; rate limit — общий и отдельный для AI.

**Модуль 4 — состояния.** Loading (загрузка диалога, индикатор набора), Success, Error (SnackBar + «Повторить»), Empty (подсказки для роли), Offline (баннер, `connectivity_plus`), Timeout (отдельное сообщение). Повторная отправка во время запроса заблокирована; неудачное сообщение остаётся в ленте с кнопкой «Повторить» и сохраняется локально даже после перезапуска; поле ввода очищается только после успешной отправки.

**Advanced (все 5).** Голосовой ввод (record → ElevenLabs STT → отправка), анализ изображений (камера/галерея → Claude vision), выбор роли (5 ролей), Streaming Response (SSE), панель администратора (запросы, пользователи, токены, расходы $, ошибки, график по дням).

## Безопасность

- Ключи Anthropic и ElevenLabs есть только в `backend/.env` (в `.gitignore`); приложение их не содержит.
- Валидация всех входных данных, ограничение размеров (текст 4000 символов, фото 4 МБ, аудио 10 МБ).
- Rate limiting, `helmet`, единый обработчик ошибок без утечки внутренних деталей.
- История изолирована по анонимному ID устройства: чужие диалоги недоступны.
- Админ-панель — по токену с проверкой за постоянное время.

## Структура

```
backend/
  src/  config.js  db.js  roles.js  app.js  server.js
        services/ai.js (Claude)  services/speech.js (ElevenLabs)
        repositories/store.js  routes/  middleware/
  test/api.test.js
my_ai_assistant/
  lib/  main.dart
        core/ (api_client, api_exception, voice_recorder)
        models/  providers/ (chat, history, settings, connectivity, pending_store)
        screens/ (welcome, chat, history, admin)  widgets/
  test/ chat_provider_test.dart  widget_test.dart  e2e/api_client_e2e_test.dart
```
