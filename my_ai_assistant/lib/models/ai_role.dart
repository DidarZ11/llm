import 'package:flutter/material.dart';

/// Роль AI-помощника. Сам System Prompt хранится на сервере —
/// приложение передаёт только идентификатор роли.
class AiRole {
  const AiRole({
    required this.id,
    required this.name,
    required this.description,
    required this.icon,
    required this.color,
    required this.suggestions,
  });

  final String id;
  final String name;
  final String description;
  final IconData icon;
  final Color color;
  final List<String> suggestions;

  static const assistant = AiRole(
    id: 'assistant',
    name: 'Универсальный помощник',
    description: 'Отвечает на любые вопросы',
    icon: Icons.auto_awesome,
    color: Color(0xFF6750A4),
    suggestions: ['Что такое Flutter?', 'Придумай план на выходные', 'Объясни, как работает интернет'],
  );

  static const all = <AiRole>[
    assistant,
    AiRole(
      id: 'teacher',
      name: 'Преподаватель',
      description: 'Объясняет темы простым языком',
      icon: Icons.school_outlined,
      color: Color(0xFF2E7D32),
      suggestions: ['Объясни теорему Пифагора', 'Что такое фотосинтез?', 'Как учить английские слова?'],
    ),
    AiRole(
      id: 'programmer',
      name: 'Программист',
      description: 'Пишет и разбирает код',
      icon: Icons.code,
      color: Color(0xFF1565C0),
      suggestions: [
        'Чем StatelessWidget отличается от StatefulWidget?',
        'Напиши функцию сортировки на Dart',
        'Что такое REST API?',
      ],
    ),
    AiRole(
      id: 'translator',
      name: 'Переводчик',
      description: 'Переводит тексты между языками',
      icon: Icons.translate,
      color: Color(0xFFEF6C00),
      suggestions: [
        'Доброе утро! Как у тебя дела?',
        'Переведи на немецкий: я люблю программировать',
        'The early bird catches the worm',
      ],
    ),
    AiRole(
      id: 'consultant',
      name: 'Консультант',
      description: 'Помогает принимать решения',
      icon: Icons.business_center_outlined,
      color: Color(0xFFAD1457),
      suggestions: ['Как начать свой бизнес?', 'Помоги составить план проекта', 'Ноутбук или ПК для учёбы?'],
    ),
  ];

  static AiRole byId(String? id) => all.firstWhere((r) => r.id == id, orElse: () => assistant);
}
