import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../models/conversation.dart';
import 'api_exception.dart';

/// Результат обычного (не потокового) запроса к AI.
class ChatReply {
  ChatReply({
    required this.reply,
    required this.conversationId,
    required this.title,
    this.userMessageId,
    this.assistantMessageId,
  });
  final String reply;
  final String conversationId;
  final String? title;
  final String? userMessageId;
  final String? assistantMessageId;

  factory ChatReply.fromJson(Map<String, dynamic> json) {
    final conversation = json['conversation'] as Map<String, dynamic>?;
    return ChatReply(
      reply: json['reply'] as String,
      conversationId: json['conversationId'] as String,
      title: conversation?['title'] as String?,
      userMessageId: (json['userMessage'] as Map?)?['id'] as String?,
      assistantMessageId: (json['assistantMessage'] as Map?)?['id'] as String?,
    );
  }
}

/// События потокового ответа (Server-Sent Events от /api/chat/stream).
sealed class StreamEvent {}

class StreamStart extends StreamEvent {
  StreamStart(this.conversationId);
  final String conversationId;
}

class StreamDelta extends StreamEvent {
  StreamDelta(this.text);
  final String text;
}

class StreamDone extends StreamEvent {
  StreamDone(this.result);
  final ChatReply result;
}

class ServerHealth {
  ServerHealth({required this.ai, required this.voice, required this.model, required this.db});
  final bool ai;
  final bool voice;
  final String model;
  final String db;
}

/// HTTP-клиент backend-сервера. В приложении нет и не может быть ключа Anthropic:
/// все запросы к AI идут только через наш сервер.
class ApiClient {
  ApiClient({required String baseUrl, required String clientId})
    : _dio = Dio(
        BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 10),
          sendTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(seconds: 120), // Claude с размышлением может отвечать дольше
          headers: {'X-Client-Id': clientId},
          contentType: Headers.jsonContentType,
        ),
      );

  final Dio _dio;

  String get baseUrl => _dio.options.baseUrl;
  set baseUrl(String value) => _dio.options.baseUrl = value;

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Map<String, dynamic> _chatBody(String message, String? conversationId, String role, String? image) => {
    'message': message,
    'conversationId': ?conversationId,
    'role': role,
    'image': ?image,
  };

  Future<ServerHealth> health() => _guard(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/health',
      options: Options(receiveTimeout: const Duration(seconds: 8)),
    );
    final d = res.data!;
    return ServerHealth(
      ai: d['ai'] == true,
      voice: d['voice'] == true,
      model: d['model'] as String? ?? '',
      db: d['db'] as String? ?? '',
    );
  });

  /// POST /api/chat — ответ целиком.
  Future<ChatReply> sendMessage({
    required String message,
    required String role,
    String? conversationId,
    String? image,
    CancelToken? cancelToken,
  }) => _guard(() async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/chat',
      data: _chatBody(message, conversationId, role, image),
      cancelToken: cancelToken,
    );
    return ChatReply.fromJson(res.data!);
  });

  /// POST /api/chat/stream — ответ по частям (SSE).
  Stream<StreamEvent> streamMessage({
    required String message,
    required String role,
    String? conversationId,
    String? image,
    CancelToken? cancelToken,
  }) async* {
    Response<ResponseBody> res;
    try {
      res = await _dio.post<ResponseBody>(
        '/api/chat/stream',
        data: _chatBody(message, conversationId, role, image),
        cancelToken: cancelToken,
        options: Options(responseType: ResponseType.stream, headers: {'Accept': 'text/event-stream'}),
      );
    } on DioException catch (e) {
      // Ошибка до начала стрима приходит обычным JSON — дочитываем тело ответа.
      final body = e.response?.data;
      if (body is ResponseBody) {
        final text = await utf8.decodeStream(body.stream);
        throw ApiException.fromDio(
          DioException(
            requestOptions: e.requestOptions,
            response: Response(requestOptions: e.requestOptions, statusCode: e.response?.statusCode, data: text),
            type: e.type,
          ),
        );
      }
      throw ApiException.fromDio(e);
    }

    String? event;
    final data = StringBuffer();
    try {
      final lines = res.data!.stream.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter());
      await for (final line in lines) {
        if (line.isEmpty) {
          if (event != null && data.isNotEmpty) {
            final payload = jsonDecode(data.toString()) as Map<String, dynamic>;
            switch (event) {
              case 'start':
                yield StreamStart(payload['conversationId'] as String);
              case 'delta':
                yield StreamDelta(payload['text'] as String);
              case 'done':
                yield StreamDone(ChatReply.fromJson(payload));
              case 'error':
                final err = payload['error'] as Map<String, dynamic>?;
                throw ApiException.fromServer(err?['code'] as String?, err?['message'] as String?);
            }
          }
          event = null;
          data.clear();
        } else if (line.startsWith('event:')) {
          event = line.substring(6).trim();
        } else if (line.startsWith('data:')) {
          data.write(line.substring(5).trimLeft());
        }
      }
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<List<Conversation>> listConversations() => _guard(() async {
    final res = await _dio.get<Map<String, dynamic>>('/api/conversations');
    return (res.data!['conversations'] as List<dynamic>)
        .map((c) => Conversation.fromServer(c as Map<String, dynamic>))
        .toList();
  });

  Future<Conversation> getConversation(String id) => _guard(() async {
    final res = await _dio.get<Map<String, dynamic>>('/api/conversations/${Uri.encodeComponent(id)}');
    return Conversation.fromServer(res.data!['conversation'] as Map<String, dynamic>);
  });

  Future<void> deleteConversation(String id) =>
      _guard(() => _dio.delete<void>('/api/conversations/${Uri.encodeComponent(id)}'));

  /// Голосовой ввод: отправка аудиозаписи на распознавание.
  Future<String> transcribe(Uint8List bytes, {required String filename, String? mimeType, String language = 'ru'}) =>
      _guard(() async {
        final form = FormData.fromMap({
          'language': language,
          'audio': MultipartFile.fromBytes(
            bytes,
            filename: filename,
            contentType: mimeType == null ? null : DioMediaType.parse(mimeType),
          ),
        });
        final res = await _dio.post<Map<String, dynamic>>('/api/voice/transcribe', data: form);
        return res.data!['text'] as String;
      });

  /// Панель администратора.
  Future<Map<String, dynamic>> adminStats(String token) => _guard(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/admin/stats',
      options: Options(headers: {'X-Admin-Token': token}),
    );
    return res.data!['stats'] as Map<String, dynamic>;
  });
}
