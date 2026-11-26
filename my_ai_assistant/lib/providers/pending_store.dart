import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/chat_message.dart';

/// Локальное хранилище сообщений, которые не удалось отправить
/// (нет интернета, таймаут, временная ошибка сервера).
/// Сообщение не теряется даже после перезапуска приложения, и его можно повторить.
class PendingStore {
  PendingStore(this._prefs);

  final SharedPreferences _prefs;
  static const _key = 'pending_messages_v1';

  Map<String, dynamic> _read() {
    final raw = _prefs.getString(_key);
    if (raw == null) return {};
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  Future<void> _write(Map<String, dynamic> data) => _prefs.setString(_key, jsonEncode(data));

  /// conversationId -> { role, title, messages: [...] }
  List<ChatMessage> messagesFor(String conversationId) {
    final entry = _read()[conversationId] as Map<String, dynamic>?;
    return (entry?['messages'] as List<dynamic>? ?? [])
        .map((m) => ChatMessage.fromJson(m as Map<String, dynamic>))
        .toList();
  }

  Map<String, ({String role, String title, DateTime createdAt})> conversations() {
    return _read().map((id, value) {
      final v = value as Map<String, dynamic>;
      return MapEntry(id, (
        role: v['role'] as String? ?? 'assistant',
        title: v['title'] as String? ?? 'Новый чат',
        createdAt: DateTime.fromMillisecondsSinceEpoch(v['createdAt'] as int? ?? 0),
      ));
    });
  }

  Future<void> save(String conversationId, String role, ChatMessage message) async {
    final data = _read();
    final entry =
        (data[conversationId] as Map<String, dynamic>?) ??
        {
          'role': role,
          'title': message.text.isEmpty ? 'Изображение' : message.text,
          'createdAt': message.createdAt.millisecondsSinceEpoch,
          'messages': [],
        };
    final messages = (entry['messages'] as List<dynamic>).where((m) => (m as Map)['id'] != message.id).toList()
      ..add(message.toJson());
    entry['messages'] = messages;
    entry['role'] = role;
    data[conversationId] = entry;
    await _write(data);
  }

  Future<void> remove(String conversationId, String messageId) async {
    final data = _read();
    final entry = data[conversationId] as Map<String, dynamic>?;
    if (entry == null) return;
    final messages = (entry['messages'] as List<dynamic>).where((m) => (m as Map)['id'] != messageId).toList();
    if (messages.isEmpty) {
      data.remove(conversationId);
    } else {
      entry['messages'] = messages;
    }
    await _write(data);
  }

  Future<void> removeConversation(String conversationId) async {
    final data = _read()..remove(conversationId);
    await _write(data);
  }
}
