import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_exception.dart';
import '../models/ai_role.dart';
import '../models/conversation.dart';
import '../providers/chat_provider.dart';
import '../providers/connectivity_provider.dart';
import '../providers/history_provider.dart';
import '../widgets/state_views.dart';

/// Список предыдущих диалогов: открыть, удалить, создать новый.
/// Возвращает id выбранного диалога или [newChatResult].
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, required this.currentConversationId});

  static const newChatResult = '__new_chat__';
  final String currentConversationId;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  static final _dateFormat = DateFormat('dd.MM.yyyy, HH:mm', 'ru');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => context.read<HistoryProvider>().load());
  }

  Future<bool> _confirmDelete(Conversation c) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            icon: const Icon(Icons.delete_outline),
            title: const Text('Удалить диалог?'),
            content: Text('«${c.title}» будет удалён без возможности восстановления.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Удалить')),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _delete(Conversation c) async {
    final history = context.read<HistoryProvider>();
    final chat = context.read<ChatProvider>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await history.delete(c.id);
      if (c.id == widget.currentConversationId) chat.newChat();
      messenger.showSnackBar(const SnackBar(content: Text('Диалог удалён'), behavior: SnackBarBehavior.floating));
    } on ApiException catch (e) {
      if (mounted) showErrorSnackBar(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryProvider>();
    final online = context.watch<ConnectivityProvider>().isOnline;

    return Scaffold(
      appBar: AppBar(
        title: const Text('История чатов'),
        actions: [IconButton(tooltip: 'Обновить', onPressed: history.load, icon: const Icon(Icons.refresh))],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.pop(context, HistoryScreen.newChatResult),
        icon: const Icon(Icons.add_comment_outlined),
        label: const Text('Новый чат'),
      ),
      body: Column(
        children: [
          if (!online) const OfflineBanner(),
          Expanded(
            child: Center(
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 860), child: _body(history, online)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(HistoryProvider history, bool online) {
    if (history.isLoading && history.items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (history.error != null && history.items.isEmpty) {
      final error = online ? history.error! : ApiException.offline();
      return StateView.error(error, onRetry: history.load);
    }
    if (history.isEmpty) {
      return StateView(
        icon: Icons.forum_outlined,
        title: 'Пока нет диалогов',
        message: 'Начните новый чат — он появится здесь',
        actionLabel: 'Новый чат',
        onAction: () => Navigator.pop(context, HistoryScreen.newChatResult),
      );
    }

    return RefreshIndicator(
      onRefresh: history.load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
        itemCount: history.items.length + (history.error != null ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (context, index) {
          if (history.error != null && index == 0) {
            return Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: ListTile(
                leading: const Icon(Icons.cloud_off_rounded),
                title: Text(history.error!.message),
                subtitle: const Text('Показаны только локально сохранённые диалоги'),
              ),
            );
          }
          final c = history.items[index - (history.error != null ? 1 : 0)];
          return Dismissible(
            key: ValueKey(c.id),
            direction: DismissDirection.endToStart,
            confirmDismiss: (_) => _confirmDelete(c),
            onDismissed: (_) => _delete(c),
            background: Container(
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: 24),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.error,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.onError),
            ),
            child: _ConversationTile(
              conversation: c,
              isCurrent: c.id == widget.currentConversationId,
              dateText: _dateFormat.format(c.createdAt),
              onTap: () => Navigator.pop(context, c.id),
              onDelete: () async {
                if (await _confirmDelete(c)) await _delete(c);
              },
            ),
          );
        },
      ),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({
    required this.conversation,
    required this.isCurrent,
    required this.dateText,
    required this.onTap,
    required this.onDelete,
  });

  final Conversation conversation;
  final bool isCurrent;
  final String dateText;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final role = AiRole.byId(conversation.role);
    final subtitle =
        conversation.lastMessage ?? (conversation.hasUnsent ? 'Есть неотправленные сообщения' : 'Пустой диалог');

    return Card(
      elevation: 0,
      color: isCurrent ? theme.colorScheme.secondaryContainer : theme.colorScheme.surfaceContainerLow,
      margin: EdgeInsets.zero,
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        onTap: onTap,
        leading: CircleAvatar(
          backgroundColor: role.color.withValues(alpha: 0.15),
          child: Icon(role.icon, color: role.color),
        ),
        title: Text(
          conversation.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(Icons.schedule, size: 13, color: theme.colorScheme.outline),
                const SizedBox(width: 4),
                Text('Создан: $dateText', style: theme.textTheme.bodySmall),
                if (conversation.messageCount > 0) ...[
                  const SizedBox(width: 10),
                  Text('· ${conversation.messageCount} сообщ.', style: theme.textTheme.bodySmall),
                ],
                if (conversation.hasUnsent) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.error_outline, size: 14, color: theme.colorScheme.error),
                ],
              ],
            ),
          ],
        ),
        trailing: IconButton(tooltip: 'Удалить', onPressed: onDelete, icon: const Icon(Icons.delete_outline)),
      ),
    );
  }
}
