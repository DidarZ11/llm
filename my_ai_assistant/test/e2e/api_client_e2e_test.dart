// Сквозной тест клиента против запущенного backend-сервера.
// Запуск:  flutter test test/e2e --dart-define=E2E_BASE_URL=http://localhost:3000 --dart-define=E2E_ADMIN_TOKEN=...
// Без E2E_BASE_URL тест пропускается.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_ai_assistant/core/api_client.dart';
import 'package:my_ai_assistant/core/api_exception.dart';
import 'package:my_ai_assistant/providers/chat_provider.dart';

const baseUrl = String.fromEnvironment('E2E_BASE_URL');
const adminToken = String.fromEnvironment('E2E_ADMIN_TOKEN');

void main() {
  final skip = baseUrl.isEmpty ? 'E2E_BASE_URL не задан' : null;
  final api = ApiClient(baseUrl: baseUrl, clientId: 'e2e-client-${DateTime.now().millisecondsSinceEpoch}');

  test('health', () async {
    final h = await api.health();
    expect(h.ai, isTrue);
  }, skip: skip);

  test('полный сценарий: чат → стрим → история → удаление', () async {
    final id = ChatProvider.newConversationId();

    final first = await api.sendMessage(message: 'Что такое Flutter?', role: 'teacher', conversationId: id);
    expect(first.conversationId, id);
    expect(first.reply, isNotEmpty);
    expect(first.title, 'Что такое Flutter?');

    final events = await api.streamMessage(message: 'А Dart?', role: 'teacher', conversationId: id).toList();
    expect(events.first, isA<StreamStart>());
    final deltas = events.whereType<StreamDelta>().map((e) => e.text).join();
    final done = events.whereType<StreamDone>().single;
    expect(deltas, done.result.reply);
    expect(events.whereType<StreamDelta>().length, greaterThan(1));

    final list = await api.listConversations();
    final item = list.firstWhere((c) => c.id == id);
    expect(item.messageCount, 4);
    expect(item.role, 'teacher');

    final conv = await api.getConversation(id);
    expect(conv.messages.map((m) => m.text).toList()[0], 'Что такое Flutter?');
    expect(conv.messages.length, 4);

    await api.deleteConversation(id);
    await expectLater(api.getConversation(id), throwsA(isA<ApiException>().having((e) => e.type, 'type', ApiErrorType.notFound)));
  }, skip: skip);

  test('ошибки валидации приходят как ApiException(validation)', () async {
    await expectLater(
      api.sendMessage(message: '   ', role: 'assistant'),
      throwsA(isA<ApiException>().having((e) => e.type, 'type', ApiErrorType.validation)),
    );
    await expectLater(
      api.streamMessage(message: 'x', role: 'hacker').toList(),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'VALIDATION_ERROR')),
    );
  }, skip: skip);

  test('голос: загрузка аудио multipart', () async {
    final text = await api.transcribe(Uint8List.fromList(List.filled(2000, 1)), filename: 'voice.m4a', mimeType: 'audio/mp4');
    expect(text, isNotEmpty);
  }, skip: skip);

  test('изображение: отправка data URL', () async {
    const png = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
    final r = await api.sendMessage(message: '', role: 'assistant', image: png);
    expect(r.reply, isNotEmpty);
    final conv = await api.getConversation(r.conversationId);
    expect(conv.messages.first.imageBytes, isNotNull);
    await api.deleteConversation(r.conversationId);
  }, skip: skip);

  test('админ-панель', () async {
    await expectLater(api.adminStats('wrong-token'), throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)));
    final stats = await api.adminStats(adminToken);
    expect((stats['totals'] as Map)['aiCalls'], greaterThan(0));
  }, skip: baseUrl.isEmpty || adminToken.isEmpty ? 'E2E_ADMIN_TOKEN не задан' : null);

  test('недоступный сервер → ApiException(network)', () async {
    final offline = ApiClient(baseUrl: 'http://127.0.0.1:9', clientId: 'e2e-client-x');
    await expectLater(offline.health(), throwsA(isA<ApiException>().having((e) => e.type, 'type', ApiErrorType.network)));
  }, skip: skip);
}
