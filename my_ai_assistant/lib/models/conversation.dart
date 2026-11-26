import 'chat_message.dart';

class Conversation {
  Conversation({
    required this.id,
    required this.title,
    required this.role,
    required this.createdAt,
    required this.updatedAt,
    this.messageCount = 0,
    this.lastMessage,
    this.messages = const [],
    this.hasUnsent = false,
  });

  final String id;
  final String title;
  final String role;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int messageCount;
  final String? lastMessage;
  final List<ChatMessage> messages;

  /// Есть сообщения, которые не удалось отправить (хранятся локально).
  final bool hasUnsent;

  factory Conversation.fromServer(Map<String, dynamic> json) {
    DateTime date(String key) => DateTime.fromMillisecondsSinceEpoch((json[key] as num).toInt());
    return Conversation(
      id: json['id'] as String,
      title: json['title'] as String? ?? 'Новый чат',
      role: json['role'] as String? ?? 'assistant',
      createdAt: date('createdAt'),
      updatedAt: json['updatedAt'] == null ? date('createdAt') : date('updatedAt'),
      messageCount: (json['messageCount'] as num?)?.toInt() ?? 0,
      lastMessage: json['lastMessage'] as String?,
      messages: (json['messages'] as List<dynamic>? ?? [])
          .map((m) => ChatMessage.fromServer(m as Map<String, dynamic>))
          .toList(),
    );
  }

  Conversation copyWith({bool? hasUnsent}) => Conversation(
    id: id,
    title: title,
    role: role,
    createdAt: createdAt,
    updatedAt: updatedAt,
    messageCount: messageCount,
    lastMessage: lastMessage,
    messages: messages,
    hasUnsent: hasUnsent ?? this.hasUnsent,
  );
}
