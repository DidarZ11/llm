import 'dart:typed_data';

enum Sender { user, assistant }

/// Состояние отдельного сообщения в ленте чата.
enum MessageStatus { sending, streaming, sent, failed }

class ChatMessage {
  ChatMessage({
    required this.id,
    required this.sender,
    required this.text,
    required this.createdAt,
    this.imageDataUrl,
    this.status = MessageStatus.sent,
    this.error,
  });

  final String id;
  final Sender sender;
  String text;
  DateTime createdAt;

  /// Изображение в формате data:image/...;base64,... (так же хранится на сервере).
  final String? imageDataUrl;
  MessageStatus status;
  String? error;

  Uint8List? _imageBytes;
  Uint8List? get imageBytes {
    if (imageDataUrl == null) return null;
    return _imageBytes ??= UriData.parse(imageDataUrl!).contentAsBytes();
  }

  bool get isUser => sender == Sender.user;

  factory ChatMessage.fromServer(Map<String, dynamic> json) => ChatMessage(
    id: json['id'] as String,
    sender: json['sender'] == 'assistant' ? Sender.assistant : Sender.user,
    text: json['content'] as String? ?? '',
    createdAt: DateTime.fromMillisecondsSinceEpoch((json['createdAt'] as num).toInt()),
    imageDataUrl: json['image'] as String?,
  );

  /// Для локального сохранения неотправленных сообщений.
  Map<String, dynamic> toJson() => {
    'id': id,
    'sender': sender.name,
    'text': text,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'image': imageDataUrl,
    'error': error,
  };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
    id: json['id'] as String,
    sender: Sender.values.byName(json['sender'] as String),
    text: json['text'] as String,
    createdAt: DateTime.fromMillisecondsSinceEpoch(json['createdAt'] as int),
    imageDataUrl: json['image'] as String?,
    status: MessageStatus.failed,
    error: json['error'] as String?,
  );
}
