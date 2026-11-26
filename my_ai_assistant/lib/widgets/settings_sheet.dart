import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/api_exception.dart';
import '../providers/settings_provider.dart';

Future<void> showSettingsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _SettingsSheet(),
  );
}

class _SettingsSheet extends StatefulWidget {
  const _SettingsSheet();

  @override
  State<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<_SettingsSheet> {
  late final _url = TextEditingController(text: context.read<SettingsProvider>().baseUrl);
  bool _checking = false;
  String? _status;
  bool _statusOk = false;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _saveAndCheck() async {
    final settings = context.read<SettingsProvider>();
    final api = context.read<ApiClient>();
    final url = _url.text.trim();
    if (Uri.tryParse(url)?.hasScheme != true) {
      setState(() {
        _status = 'Введите адрес вида http://192.168.1.10:3000';
        _statusOk = false;
      });
      return;
    }
    await settings.setBaseUrl(url);
    setState(() {
      _checking = true;
      _status = null;
    });
    try {
      final h = await api.health();
      setState(() {
        _statusOk = h.ai;
        _status =
            'Сервер доступен · модель ${h.model} · БД ${h.db}\n'
            'AI: ${h.ai ? 'подключён' : 'НЕ настроен (нет ANTHROPIC_API_KEY)'} · '
            'Голос: ${h.voice ? 'доступен' : 'не настроен'}';
      });
    } on ApiException catch (e) {
      setState(() {
        _statusOk = false;
        _status = e.message;
      });
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Настройки', style: theme.textTheme.titleLarge),
            const SizedBox(height: 16),
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: 'Адрес сервера (backend)',
                helperText: 'По умолчанию: ${SettingsProvider.defaultBaseUrl}',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: 'Сбросить',
                  icon: const Icon(Icons.restart_alt),
                  onPressed: () => _url.text = SettingsProvider.defaultBaseUrl,
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: _checking ? null : _saveAndCheck,
              icon: _checking
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.wifi_tethering),
              label: const Text('Сохранить и проверить соединение'),
            ),
            if (_status != null) ...[
              const SizedBox(height: 8),
              Text(_status!, style: TextStyle(color: _statusOk ? Colors.green.shade700 : theme.colorScheme.error)),
            ],
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Потоковый ответ (Streaming)'),
              subtitle: const Text('Показывать ответ AI по мере генерации'),
              value: settings.streaming,
              onChanged: settings.setStreaming,
            ),
            const Divider(),
            Text('ID устройства: ${settings.clientId}', style: theme.textTheme.bodySmall),
            const SizedBox(height: 4),
            Text(
              'API-ключи хранятся только на сервере. Приложение обращается к AI исключительно через backend.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
            ),
          ],
        ),
      ),
    );
  }
}
