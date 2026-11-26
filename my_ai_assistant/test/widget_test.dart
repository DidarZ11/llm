import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:my_ai_assistant/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Welcome → Chat: приветствие, кнопка «Начать общение», пустой чат', (tester) async {
    await initializeDateFormatting('ru');
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.binding.setSurfaceSize(const Size(420, 900));

    await tester.pumpWidget(MyAiAssistantApp(prefs: prefs));
    await tester.pumpAndSettle();

    expect(find.text('Мой AI-помощник'), findsOneWidget);
    expect(find.text('Голосовой ввод'), findsOneWidget);
    await tester.tap(find.text('Начать общение'));
    await tester.pumpAndSettle();

    // Empty-состояние и элементы экрана чата
    expect(find.text('Начните диалог'), findsOneWidget);
    expect(find.text('Новый чат'), findsOneWidget);
    expect(find.byTooltip('Голосовой ввод'), findsOneWidget);
    expect(find.byTooltip('Прикрепить изображение'), findsOneWidget);

    // При вводе текста микрофон сменяется кнопкой отправки
    await tester.enterText(find.byType(TextField), 'Привет');
    await tester.pump();
    expect(find.byTooltip('Отправить'), findsOneWidget);

    // Выбор роли
    await tester.tap(find.byTooltip('Роль помощника'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Переводчик'));
    await tester.pumpAndSettle();
    expect(find.text('Переводчик'), findsOneWidget); // подзаголовок в AppBar
  });
}
