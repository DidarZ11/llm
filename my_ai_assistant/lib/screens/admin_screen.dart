import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/api_exception.dart';
import '../providers/settings_provider.dart';
import '../widgets/state_views.dart';

/// Панель администратора: статистика запросов, активность пользователей, расходы на API.
/// Доступ — по токену ADMIN_TOKEN из backend/.env.
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key});

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  final _token = TextEditingController();
  Map<String, dynamic>? _stats;
  ApiException? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (context.read<SettingsProvider>().adminToken != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final settings = context.read<SettingsProvider>();
    final token = settings.adminToken;
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final stats = await context.read<ApiClient>().adminStats(token);
      setState(() => _stats = stats);
    } on ApiException catch (e) {
      if (e.statusCode == 401) await settings.setAdminToken(null);
      setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _login() async {
    final token = _token.text.trim();
    if (token.isEmpty) return;
    await context.read<SettingsProvider>().setAdminToken(token);
    _token.clear();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final hasToken = context.watch<SettingsProvider>().adminToken != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Панель администратора'),
        actions: [
          if (hasToken) ...[
            IconButton(tooltip: 'Обновить', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
            IconButton(
              tooltip: 'Выйти',
              onPressed: () {
                context.read<SettingsProvider>().setAdminToken(null);
                setState(() => _stats = null);
              },
              icon: const Icon(Icons.logout),
            ),
          ],
        ],
      ),
      body: Center(
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 900), child: _body(hasToken)),
      ),
    );
  }

  Widget _body(bool hasToken) {
    if (!hasToken) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Icon(Icons.admin_panel_settings_outlined, size: 64),
          const SizedBox(height: 16),
          Text('Вход для администратора', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!.message,
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 16),
          TextField(
            controller: _token,
            obscureText: true,
            onSubmitted: (_) => _login(),
            decoration: const InputDecoration(
              labelText: 'Токен администратора',
              helperText: 'Значение ADMIN_TOKEN из backend/.env',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: _login, child: const Text('Войти')),
        ],
      );
    }
    if (_loading && _stats == null) return const Center(child: CircularProgressIndicator());
    if (_error != null && _stats == null) return StateView.error(_error!, onRetry: _load);
    if (_stats == null) return const SizedBox.shrink();
    return RefreshIndicator(
      onRefresh: _load,
      child: _StatsView(stats: _stats!),
    );
  }
}

class _StatsView extends StatelessWidget {
  const _StatsView({required this.stats});

  final Map<String, dynamic> stats;

  static final _dateTime = DateFormat('dd.MM HH:mm', 'ru');
  static final _num = NumberFormat.decimalPattern('ru');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totals = stats['totals'] as Map<String, dynamic>;
    final daily = (stats['daily'] as List).cast<Map<String, dynamic>>();
    final topUsers = (stats['topUsers'] as List).cast<Map<String, dynamic>>();
    final errors = (stats['recentErrors'] as List).cast<Map<String, dynamic>>();
    int n(String k) => (totals[k] as num).toInt();

    final cards = <(IconData, String, String)>[
      (Icons.people_outline, 'Пользователи', '${n('users')} (активных за 24ч: ${n('activeUsers24h')})'),
      (Icons.forum_outlined, 'Диалоги', _num.format(n('conversations'))),
      (Icons.chat_outlined, 'Сообщения', _num.format(n('messages'))),
      (Icons.swap_vert, 'Запросы за 24ч', _num.format(n('requests24h'))),
      (Icons.error_outline, 'Ошибки за 24ч', _num.format(n('errors24h'))),
      (Icons.timer_outlined, 'Среднее время ответа', '${n('avgChatLatencyMs')} мс'),
      (Icons.auto_awesome, 'Запросы к AI', _num.format(n('aiCalls'))),
      (Icons.mic_none, 'Голосовые запросы', _num.format(n('voiceCalls'))),
      (
        Icons.token_outlined,
        'Токены (вход / выход)',
        '${_num.format(n('promptTokens'))} / ${_num.format(n('completionTokens'))}',
      ),
      (Icons.attach_money, 'Расходы на API', '\$${(totals['costUsd'] as num).toStringAsFixed(4)}'),
    ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        LayoutBuilder(
          builder: (context, c) {
            final columns = c.maxWidth > 700 ? 3 : 2;
            final width = (c.maxWidth - (columns - 1) * 10) / columns;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final (icon, label, value) in cards)
                  SizedBox(
                    width: width,
                    child: Card(
                      elevation: 0,
                      color: theme.colorScheme.surfaceContainerLow,
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(icon, color: theme.colorScheme.primary),
                            const SizedBox(height: 8),
                            Text(label, style: theme.textTheme.bodySmall),
                            const SizedBox(height: 2),
                            Text(value, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 24),
        Text('Запросы по дням', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        _DailyChart(daily: daily),
        const SizedBox(height: 24),
        Text('Активность пользователей', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        if (topUsers.isEmpty) const Text('Пока нет данных'),
        for (final u in topUsers)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const CircleAvatar(child: Icon(Icons.person_outline)),
            title: Text(_shortId(u['clientId'] as String)),
            subtitle: Text(
              'Диалогов: ${u['conversations']} · сообщений: ${u['messages']} · '
              'последняя активность: ${_dateTime.format(DateTime.fromMillisecondsSinceEpoch((u['lastActive'] as num).toInt()))}',
            ),
            trailing: Text('\$${(u['costUsd'] as num).toStringAsFixed(4)}'),
          ),
        const SizedBox(height: 24),
        Text('Последние ошибки', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        if (errors.isEmpty) const Text('Ошибок нет 🎉'),
        for (final e in errors)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Text(
              '${e['status']}',
              style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.bold),
            ),
            title: Text('${e['method']} ${e['path']}'),
            subtitle: Text('${e['errorCode'] ?? '—'} · ${e['durationMs']} мс'),
            trailing: Text(_dateTime.format(DateTime.fromMillisecondsSinceEpoch((e['createdAt'] as num).toInt()))),
          ),
      ],
    );
  }

  static String _shortId(String id) => id.length > 13 ? '${id.substring(0, 8)}…${id.substring(id.length - 4)}' : id;
}

/// Простая столбчатая диаграмма запросов за последние дни (без сторонних библиотек).
class _DailyChart extends StatelessWidget {
  const _DailyChart({required this.daily});

  final List<Map<String, dynamic>> daily;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final maxValue = daily.fold<int>(
      1,
      (m, d) => (d['requests'] as num).toInt() > m ? (d['requests'] as num).toInt() : m,
    );
    return SizedBox(
      height: 170,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final d in daily)
            Expanded(
              child: Tooltip(
                message:
                    '${d['date']}: запросов ${d['requests']}, ошибок ${d['errors']}, '
                    'AI ${d['aiCalls']}, \$${(d['costUsd'] as num).toStringAsFixed(4)}',
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text('${d['requests']}', style: const TextStyle(fontSize: 11)),
                      const SizedBox(height: 4),
                      Container(
                        height: 120 * (d['requests'] as num) / maxValue + 2,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        (d['date'] as String).substring(5).split('-').reversed.join('.'),
                        style: const TextStyle(fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
