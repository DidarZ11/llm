import 'package:flutter/material.dart';

import 'chat_screen.dart';

/// Приветственный экран: логотип, название, возможности и кнопка «Начать общение».
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  static const _features = <(IconData, String, String)>[
    (Icons.bolt_rounded, 'Ответы в реальном времени', 'Текст ответа появляется по мере генерации'),
    (Icons.history_rounded, 'История диалогов', 'Продолжайте любой прошлый разговор'),
    (Icons.psychology_alt_rounded, 'Роли помощника', 'Преподаватель, программист, переводчик, консультант'),
    (Icons.mic_rounded, 'Голосовой ввод', 'Скажите вопрос вместо того, чтобы печатать'),
    (Icons.image_search_rounded, 'Анализ изображений', 'Спросите AI о содержимом фотографии'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [scheme.primaryContainer, scheme.surface, scheme.tertiaryContainer.withValues(alpha: 0.6)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(24, 40, 24, 16),
                      children: [
                        Center(
                          child: Hero(
                            tag: 'app-logo',
                            child: Container(
                              width: 104,
                              height: 104,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: LinearGradient(colors: [scheme.primary, scheme.tertiary]),
                                boxShadow: [
                                  BoxShadow(
                                    color: scheme.primary.withValues(alpha: 0.35),
                                    blurRadius: 24,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: Icon(Icons.auto_awesome, size: 52, color: scheme.onPrimary),
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        Text(
                          'Мой AI-помощник',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Задавайте вопросы искусственному интеллекту и получайте ответы за секунды',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 32),
                        for (final (icon, title, subtitle) in _features)
                          Card(
                            elevation: 0,
                            color: scheme.surface.withValues(alpha: 0.85),
                            margin: const EdgeInsets.only(bottom: 10),
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: scheme.primaryContainer,
                                child: Icon(icon, color: scheme.onPrimaryContainer),
                              ),
                              title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                              subtitle: Text(subtitle),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // Кнопка закреплена внизу — всегда видна без прокрутки.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(56),
                        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                      ),
                      onPressed: () =>
                          Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const ChatScreen())),
                      icon: const Icon(Icons.chat_bubble_outline_rounded),
                      label: const Text('Начать общение'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
