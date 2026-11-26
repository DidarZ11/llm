import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:intl/intl.dart';

import '../models/ai_role.dart';
import '../models/chat_message.dart';

/// Пузырь сообщения: текст (Markdown для AI), изображение, время и статус отправки.
class MessageBubble extends StatelessWidget {
  const MessageBubble({super.key, required this.message, required this.role, this.onRetry, this.onDiscard});

  final ChatMessage message;
  final AiRole role;
  final VoidCallback? onRetry;
  final VoidCallback? onDiscard;

  static final _time = DateFormat.Hm('ru');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isUser = message.isUser;
    final failed = message.status == MessageStatus.failed;
    final background = isUser ? (failed ? scheme.errorContainer : scheme.primary) : scheme.surfaceContainerHighest;
    final foreground = isUser ? (failed ? scheme.onErrorContainer : scheme.onPrimary) : scheme.onSurface;
    final maxWidth = MediaQuery.sizeOf(context).width * (isUser ? 0.78 : 0.82);

    final bubble = GestureDetector(
      onLongPress: message.text.isEmpty ? null : () => _copy(context),
      child: Container(
        constraints: BoxConstraints(maxWidth: maxWidth.clamp(0, 640)),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(isUser ? 18 : 4),
            topRight: Radius.circular(isUser ? 4 : 18),
            bottomLeft: const Radius.circular(18),
            bottomRight: const Radius.circular(18),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (message.imageBytes != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(message.imageBytes!, width: 220, fit: BoxFit.cover, gaplessPlayback: true),
                ),
              ),
            if (message.text.isNotEmpty)
              isUser
                  ? SelectableText(message.text, style: TextStyle(color: foreground, fontSize: 15.5, height: 1.35))
                  : MarkdownBody(
                      data: message.text + (message.status == MessageStatus.streaming ? ' ▍' : ''),
                      selectable: true,
                      styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
                        p: theme.textTheme.bodyLarge?.copyWith(fontSize: 15.5, height: 1.4, color: foreground),
                        code: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 13.5,
                          backgroundColor: scheme.surfaceContainerLow,
                          color: scheme.onSurface,
                        ),
                        codeblockDecoration: BoxDecoration(
                          color: scheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _time.format(message.createdAt),
                  style: TextStyle(fontSize: 11, color: foreground.withValues(alpha: 0.7)),
                ),
                if (isUser) ...[
                  const SizedBox(width: 4),
                  Icon(_statusIcon, size: 14, color: foreground.withValues(alpha: 0.8)),
                ],
              ],
            ),
          ],
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!isUser) ...[
                CircleAvatar(
                  radius: 16,
                  backgroundColor: role.color.withValues(alpha: 0.15),
                  child: Icon(role.icon, size: 18, color: role.color),
                ),
                const SizedBox(width: 8),
              ],
              Flexible(child: bubble),
            ],
          ),
          if (failed) _FailedActions(error: message.error, onRetry: onRetry, onDiscard: onDiscard),
        ],
      ),
    );
  }

  IconData get _statusIcon => switch (message.status) {
    MessageStatus.sending => Icons.schedule,
    MessageStatus.failed => Icons.error_outline,
    _ => Icons.done_all,
  };

  void _copy(BuildContext context) {
    Clipboard.setData(ClipboardData(text: message.text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Текст скопирован'),
        duration: Duration(seconds: 1),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

class _FailedActions extends StatelessWidget {
  const _FailedActions({this.error, this.onRetry, this.onDiscard});

  final String? error;
  final VoidCallback? onRetry;
  final VoidCallback? onDiscard;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            'Не отправлено${error == null ? '' : ': $error'}',
            textAlign: TextAlign.end,
            style: TextStyle(fontSize: 12, color: scheme.error),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton.icon(
                onPressed: onDiscard,
                icon: const Icon(Icons.delete_outline, size: 18),
                label: const Text('Удалить'),
              ),
              FilledButton.tonalIcon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Повторить'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
