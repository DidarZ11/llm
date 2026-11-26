import 'package:flutter/material.dart';

import '../core/api_exception.dart';

/// Универсальный экран состояния (Empty / Error / Offline / Timeout).
class StateView extends StatelessWidget {
  const StateView({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.color,
  });

  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Color? color;

  factory StateView.error(ApiException error, {VoidCallback? onRetry}) {
    final (icon, title) = switch (error.type) {
      ApiErrorType.offline => (Icons.wifi_off_rounded, 'Нет подключения к интернету'),
      ApiErrorType.timeout => (Icons.hourglass_disabled_rounded, 'Превышено время ожидания'),
      ApiErrorType.network => (Icons.cloud_off_rounded, 'Сервер недоступен'),
      ApiErrorType.rateLimit => (Icons.speed_rounded, 'Слишком много запросов'),
      ApiErrorType.notFound => (Icons.search_off_rounded, 'Не найдено'),
      _ => (Icons.error_outline_rounded, 'Что-то пошло не так'),
    };
    return StateView(
      icon: icon,
      title: title,
      message: error.message,
      actionLabel: onRetry == null ? null : 'Повторить',
      onAction: onRetry,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: color ?? theme.colorScheme.outline),
            const SizedBox(height: 16),
            Text(title, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            if (message != null) ...[
              const SizedBox(height: 8),
              Text(
                message!,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],
            if (onAction != null) ...[
              const SizedBox(height: 20),
              FilledButton.tonalIcon(onPressed: onAction, icon: const Icon(Icons.refresh), label: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Полоса-уведомление об отсутствии интернета.
class OfflineBanner extends StatelessWidget {
  const OfflineBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(Icons.wifi_off_rounded, size: 18, color: scheme.onErrorContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Нет подключения к интернету. Сообщения будут сохранены.',
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Показ ошибки отправки в SnackBar с кнопкой «Повторить».
void showErrorSnackBar(BuildContext context, ApiException error, {VoidCallback? onRetry}) {
  final icon = switch (error.type) {
    ApiErrorType.offline => Icons.wifi_off_rounded,
    ApiErrorType.timeout => Icons.hourglass_disabled_rounded,
    _ => Icons.error_outline_rounded,
  };
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
        content: Row(
          children: [
            Icon(icon, color: Colors.white),
            const SizedBox(width: 12),
            Expanded(child: Text(error.message)),
          ],
        ),
        action: onRetry != null && error.isRetryable ? SnackBarAction(label: 'Повторить', onPressed: onRetry) : null,
      ),
    );
}
