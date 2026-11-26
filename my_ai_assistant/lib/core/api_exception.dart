import 'dart:convert';

import 'package:dio/dio.dart';

/// Типы ошибок, которые по-разному показываются в интерфейсе.
enum ApiErrorType { offline, network, timeout, rateLimit, validation, notFound, server, cancelled, unknown }

class ApiException implements Exception {
  const ApiException(this.type, this.message, {this.code, this.statusCode});

  final ApiErrorType type;
  final String message;
  final String? code;
  final int? statusCode;

  /// Можно ли предложить пользователю «Повторить».
  bool get isRetryable => type != ApiErrorType.validation && type != ApiErrorType.cancelled;

  factory ApiException.offline() => const ApiException(
    ApiErrorType.offline,
    'Нет подключения к интернету. Сообщение сохранено — отправьте его, когда связь появится.',
    code: 'OFFLINE',
  );

  /// Ошибка, пришедшая от сервера в формате { success: false, error: { code, message } }.
  factory ApiException.fromServer(String? code, String? message, {int? statusCode}) {
    final type = switch (code) {
      'AI_TIMEOUT' || 'STT_TIMEOUT' => ApiErrorType.timeout,
      'RATE_LIMITED' || 'AI_RATE_LIMITED' || 'STT_RATE_LIMITED' => ApiErrorType.rateLimit,
      'VALIDATION_ERROR' ||
      'INVALID_JSON' ||
      'PAYLOAD_TOO_LARGE' ||
      'AI_BAD_REQUEST' ||
      'STT_BAD_AUDIO' ||
      'STT_EMPTY' => ApiErrorType.validation,
      'NOT_FOUND' => ApiErrorType.notFound,
      _ => ApiErrorType.server,
    };
    return ApiException(type, message ?? 'Ошибка сервера', code: code, statusCode: statusCode);
  }

  factory ApiException.fromDio(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return const ApiException(
          ApiErrorType.timeout,
          'Превышено время ожидания ответа. Попробуйте ещё раз.',
          code: 'TIMEOUT',
        );
      case DioExceptionType.connectionError:
        return const ApiException(
          ApiErrorType.network,
          'Не удалось подключиться к серверу. Проверьте интернет и адрес сервера в настройках.',
          code: 'NETWORK',
        );
      case DioExceptionType.cancel:
        return const ApiException(ApiErrorType.cancelled, 'Запрос отменён', code: 'CANCELLED');
      case DioExceptionType.badResponse:
        final res = e.response;
        final parsed = _parseErrorBody(res?.data);
        if (parsed != null) return ApiException.fromServer(parsed.$1, parsed.$2, statusCode: res?.statusCode);
        return ApiException(
          ApiErrorType.server,
          'Сервер вернул ошибку ${res?.statusCode ?? ''}'.trim(),
          statusCode: res?.statusCode,
        );
      default:
        return ApiException(ApiErrorType.unknown, 'Непредвиденная ошибка: ${e.message ?? e.type.name}');
    }
  }

  static (String?, String?)? _parseErrorBody(dynamic data) {
    try {
      final map = data is String ? jsonDecode(data) : data;
      if (map is Map && map['error'] is Map) {
        final err = map['error'] as Map;
        return (err['code'] as String?, err['message'] as String?);
      }
    } catch (_) {}
    return null;
  }

  @override
  String toString() => 'ApiException($type, $code): $message';
}
