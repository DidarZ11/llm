import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ai_assistant/core/api_client.dart';
import 'package:my_ai_assistant/core/api_exception.dart';
import 'package:my_ai_assistant/models/ai_role.dart';
import 'package:my_ai_assistant/models/chat_message.dart';
import 'package:my_ai_assistant/providers/chat_provider.dart';
import 'package:my_ai_assistant/providers/connectivity_provider.dart';
import 'package:my_ai_assistant/providers/pending_store.dart';
import 'package:my_ai_assistant/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeConnectivity extends ConnectivityProvider {
  bool online = true;
  @override
  bool get isOnline => online;
}

/// Подменный API: позволяет управлять ответами сервера в тестах.
class FakeApi extends ApiClient {
  FakeApi() : super(baseUrl: 'http://test', clientId: 'test-client-1');

  int calls = 0;
  ApiException? nextError;
  Completer<void>? gate;
  String reply = 'Flutter — это UI-фреймворк.';
  final sentRoles = <String>[];

  @override
  Future<ChatReply> sendMessage({
    required String message,
    required String role,
    String? conversationId,
    String? image,
    CancelToken? cancelToken,
  }) async {
    calls++;
    sentRoles.add(role);
    if (gate != null) await gate!.future;
    final error = nextError;
    if (error != null) {
      nextError = null;
      throw error;
    }
    return ChatReply(reply: reply, conversationId: conversationId!, title: message);
  }

  @override
  Stream<StreamEvent> streamMessage({
    required String message,
    required String role,
    String? conversationId,
    String? image,
    CancelToken? cancelToken,
  }) async* {
    calls++;
    yield StreamStart(conversationId!);
    for (final part in ['Flu', 'tter ', 'супер']) {
      yield StreamDelta(part);
    }
    yield StreamDone(ChatReply(reply: 'Flutter супер', conversationId: conversationId, title: message));
  }
}

void main() {
  late FakeApi api;
  late FakeConnectivity connectivity;
  late PendingStore pending;
  late SettingsProvider settings;
  late ChatProvider chat;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'streaming': false});
    final prefs = await SharedPreferences.getInstance();
    api = FakeApi();
    connectivity = FakeConnectivity();
    pending = PendingStore(prefs);
    settings = SettingsProvider(prefs);
    chat = ChatProvider(api: api, settings: settings, connectivity: connectivity, pending: pending);
  });

  test('Success: сообщение отправляется, ответ AI добавляется, заголовок обновляется', () async {
    expect(chat.isEmpty, isTrue);
    final ok = await chat.send('Что такое Flutter?');
    expect(ok, isTrue);
    expect(chat.messages.map((m) => m.sender), [Sender.user, Sender.assistant]);
    expect(chat.messages.first.status, MessageStatus.sent);
    expect(chat.messages.last.text, api.reply);
    expect(chat.title, 'Что такое Flutter?');
    expect(chat.isSending, isFalse);
  });

  test('Loading: во время запроса повторная отправка запрещена, виден индикатор набора', () async {
    api.gate = Completer<void>();
    final first = chat.send('Первый');
    expect(chat.isSending, isTrue);
    expect(chat.showTyping, isTrue);
    expect(await chat.send('Второй'), isFalse);
    api.gate!.complete();
    expect(await first, isTrue);
    expect(api.calls, 1);
  });

  test('Offline: сообщение не теряется, сохраняется локально и отправляется повторно', () async {
    connectivity.online = false;
    final ok = await chat.send('Привет без сети');
    expect(ok, isFalse);
    expect(api.calls, 0);
    final failed = chat.messages.single;
    expect(failed.status, MessageStatus.failed);
    expect(pending.messagesFor(chat.conversationId).single.text, 'Привет без сети');
    expect(chat.takeError()?.type, ApiErrorType.offline);

    connectivity.online = true;
    expect(await chat.retry(failed.id), isTrue);
    expect(chat.messages.length, 2);
    expect(chat.messages.first.status, MessageStatus.sent);
    expect(pending.messagesFor(chat.conversationId), isEmpty);
  });

  test('Timeout / ошибка сервера: сообщение помечается как неудачное, повтор работает', () async {
    api.nextError = const ApiException(ApiErrorType.timeout, 'Превышено время ожидания');
    expect(await chat.send('Долгий вопрос'), isFalse);
    expect(chat.takeError()?.type, ApiErrorType.timeout);
    expect(chat.messages.single.status, MessageStatus.failed);

    // повторная отправка того же текста из поля ввода не создаёт дубликат
    expect(await chat.send('Долгий вопрос'), isTrue);
    expect(chat.messages.where((m) => m.isUser).length, 1);
  });

  test('Streaming: ответ собирается из фрагментов', () async {
    await settings.setStreaming(true);
    final snapshots = <String>[];
    chat.addListener(() {
      final ai = chat.messages.where((m) => !m.isUser);
      if (ai.isNotEmpty) snapshots.add(ai.last.text);
    });
    expect(await chat.send('Стрим'), isTrue);
    expect(snapshots, containsAllInOrder(['Flu', 'Flutter ', 'Flutter супер']));
    expect(chat.messages.last.status, MessageStatus.sent);
  });

  test('Роль AI передаётся на сервер, новый чат очищает ленту', () async {
    chat.setRole(AiRole.byId('programmer'));
    await chat.send('код');
    expect(api.sentRoles.single, 'programmer');
    final oldId = chat.conversationId;
    chat.newChat();
    expect(chat.isEmpty, isTrue);
    expect(chat.conversationId, isNot(oldId));
    expect(chat.role.id, 'programmer');
  });

  test('ApiException.fromServer распознаёт типы ошибок', () {
    expect(ApiException.fromServer('AI_TIMEOUT', 'x').type, ApiErrorType.timeout);
    expect(ApiException.fromServer('RATE_LIMITED', 'x').type, ApiErrorType.rateLimit);
    expect(ApiException.fromServer('VALIDATION_ERROR', 'x').isRetryable, isFalse);
    expect(ApiException.fromServer('AI_NOT_CONFIGURED', 'x').type, ApiErrorType.server);
  });
}
