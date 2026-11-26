import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/api_exception.dart';
import '../models/ai_role.dart';
import '../models/chat_message.dart';
import 'connectivity_provider.dart';
import 'pending_store.dart';
import 'settings_provider.dart';

const _uuid = Uuid();

/// Состояние экрана чата: сообщения, отправка, стриминг, ошибки, повтор.
class ChatProvider extends ChangeNotifier {
  ChatProvider({required this._api, required this._settings, required this._connectivity, required this._pending});

  final ApiClient _api;
  final SettingsProvider _settings;
  final ConnectivityProvider _connectivity;
  final PendingStore _pending;

  static String newConversationId() => 'conv_${_uuid.v4().replaceAll('-', '').substring(0, 20)}';

  String _conversationId = newConversationId();
  String? _title;
  AiRole _role = AiRole.assistant;
  final List<ChatMessage> _messages = [];

  bool _loading = false;
  ApiException? _loadError;
  bool _sending = false;
  bool _waitingFirstToken = false;
  ApiException? _pendingError;
  CancelToken? _cancelToken;
  int _session = 0; // увеличивается при смене диалога — ответы «старых» запросов игнорируются

  String get conversationId => _conversationId;
  String get title => _title ?? 'Новый чат';
  AiRole get role => _role;
  List<ChatMessage> get messages => List.unmodifiable(_messages);

  /// Loading: загрузка истории диалога.
  bool get isLoading => _loading;

  /// Error: диалог не удалось загрузить.
  ApiException? get loadError => _loadError;

  /// Empty: в диалоге пока нет сообщений.
  bool get isEmpty => _messages.isEmpty && !_loading && _loadError == null;

  /// Идёт обработка запроса — повторная отправка запрещена.
  bool get isSending => _sending;

  /// Индикатор «AI печатает…» — пока не пришёл первый фрагмент ответа.
  bool get showTyping => _sending && _waitingFirstToken;

  /// Ошибка последней отправки (показывается один раз в SnackBar).
  ApiException? takeError() {
    final e = _pendingError;
    _pendingError = null;
    return e;
  }

  void _abortCurrent() {
    _session++;
    _cancelToken?.cancel('conversation switched');
    _cancelToken = null;
    _sending = false;
    _waitingFirstToken = false;
  }

  /// Новый пустой чат.
  void newChat({AiRole? role}) {
    _abortCurrent();
    _conversationId = newConversationId();
    _title = null;
    _role = role ?? _role;
    _messages.clear();
    _loading = false;
    _loadError = null;
    notifyListeners();
  }

  /// Открыть сохранённый диалог (продолжить разговор).
  Future<void> openConversation(String id) async {
    _abortCurrent();
    final session = _session;
    _conversationId = id;
    _title = null;
    _messages.clear();
    _loading = true;
    _loadError = null;
    notifyListeners();

    final unsent = _pending.messagesFor(id);
    try {
      final conversation = await _api.getConversation(id);
      if (session != _session) return;
      _title = conversation.title;
      _role = AiRole.byId(conversation.role);
      _messages.addAll(conversation.messages);
    } on ApiException catch (e) {
      if (session != _session) return;
      final localInfo = _pending.conversations()[id];
      if (e.type == ApiErrorType.notFound && localInfo != null) {
        // Диалог ещё не создан на сервере: в нём только неотправленные сообщения.
        _title = localInfo.title;
        _role = AiRole.byId(localInfo.role);
      } else {
        _loadError = e;
      }
    }
    if (_loadError == null) _messages.addAll(unsent);
    _loading = false;
    notifyListeners();
  }

  Future<void> reload() => openConversation(_conversationId);

  /// Выбор роли AI. Применяется к следующему сообщению и сохраняется в диалоге.
  void setRole(AiRole role) {
    _role = role;
    notifyListeners();
  }

  /// Отправить новое сообщение. Возвращает true при успехе (тогда поле ввода очищается).
  Future<bool> send(String text, {String? imageDataUrl}) async {
    final trimmed = text.trim();
    if (_sending || (trimmed.isEmpty && imageDataUrl == null)) return false;
    // Если такое же сообщение уже висит как неотправленное — заменяем его, а не дублируем.
    final duplicates = _messages
        .where((m) => m.status == MessageStatus.failed && m.text == trimmed && m.imageDataUrl == imageDataUrl)
        .toList();
    for (final d in duplicates) {
      _messages.remove(d);
      await _pending.remove(_conversationId, d.id);
    }
    final message = ChatMessage(
      id: _uuid.v4(),
      sender: Sender.user,
      text: trimmed,
      createdAt: DateTime.now(),
      imageDataUrl: imageDataUrl,
      status: MessageStatus.sending,
    );
    _messages.add(message);
    return _deliver(message);
  }

  /// Повторить неудачную отправку.
  Future<bool> retry(String messageId) async {
    if (_sending) return false;
    final index = _messages.indexWhere((m) => m.id == messageId && m.status == MessageStatus.failed);
    if (index < 0) return false;
    // Повторяемое сообщение переносим в конец ленты — ответ появится сразу после него.
    final message = _messages.removeAt(index)
      ..status = MessageStatus.sending
      ..error = null
      ..createdAt = DateTime.now();
    _messages.add(message);
    return _deliver(message);
  }

  /// Удалить неотправленное сообщение.
  Future<void> discard(String messageId) async {
    _messages.removeWhere((m) => m.id == messageId && m.status == MessageStatus.failed);
    await _pending.remove(_conversationId, messageId);
    notifyListeners();
  }

  /// Остановить генерацию ответа.
  void cancelSending() => _cancelToken?.cancel('user cancelled');

  Future<bool> _deliver(ChatMessage message) async {
    final session = _session;
    final conversationId = _conversationId;
    final role = _role;
    _sending = true;
    _waitingFirstToken = true;
    notifyListeners();

    if (!_connectivity.isOnline) {
      await _fail(message, ApiException.offline(), conversationId, role, session);
      return false;
    }

    final cancelToken = _cancelToken = CancelToken();
    ChatMessage? reply;
    try {
      if (_settings.streaming) {
        await for (final event in _api.streamMessage(
          message: message.text,
          role: role.id,
          conversationId: conversationId,
          image: message.imageDataUrl,
          cancelToken: cancelToken,
        )) {
          if (session != _session) return false;
          switch (event) {
            case StreamStart():
              break;
            case StreamDelta(:final text):
              if (reply == null) {
                reply = ChatMessage(
                  id: _uuid.v4(),
                  sender: Sender.assistant,
                  text: '',
                  createdAt: DateTime.now(),
                  status: MessageStatus.streaming,
                );
                _messages.add(reply);
                _waitingFirstToken = false;
              }
              reply.text += text;
              notifyListeners();
            case StreamDone(:final result):
              _title = result.title ?? _title;
              reply ??= ChatMessage(id: _uuid.v4(), sender: Sender.assistant, text: '', createdAt: DateTime.now());
              if (!_messages.contains(reply)) _messages.add(reply);
              reply
                ..text = result.reply
                ..status = MessageStatus.sent;
          }
        }
        if (reply == null || reply.status != MessageStatus.sent) {
          throw const ApiException(
            ApiErrorType.network,
            'Соединение прервалось до завершения ответа. Попробуйте ещё раз.',
          );
        }
      } else {
        final result = await _api.sendMessage(
          message: message.text,
          role: role.id,
          conversationId: conversationId,
          image: message.imageDataUrl,
          cancelToken: cancelToken,
        );
        if (session != _session) return false;
        _title = result.title ?? _title;
        _messages.add(
          ChatMessage(
            id: result.assistantMessageId ?? _uuid.v4(),
            sender: Sender.assistant,
            text: result.reply,
            createdAt: DateTime.now(),
          ),
        );
      }

      message.status = MessageStatus.sent;
      await _pending.remove(conversationId, message.id);
      _sending = false;
      _waitingFirstToken = false;
      _cancelToken = null;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      if (reply != null) _messages.remove(reply); // неполный ответ не показываем
      final error = e.type == ApiErrorType.cancelled
          ? const ApiException(ApiErrorType.cancelled, 'Генерация ответа остановлена')
          : e;
      await _fail(message, error, conversationId, role, session);
      return false;
    }
  }

  Future<void> _fail(ChatMessage message, ApiException error, String conversationId, AiRole role, int session) async {
    message
      ..status = MessageStatus.failed
      ..error = error.message;
    // Сообщение сохраняется локально — его можно повторить даже после перезапуска.
    await _pending.save(conversationId, role.id, message);
    if (session != _session) return;
    _sending = false;
    _waitingFirstToken = false;
    _cancelToken = null;
    if (error.type != ApiErrorType.cancelled) _pendingError = error;
    notifyListeners();
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }
}
