import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/api_client.dart';
import 'providers/chat_provider.dart';
import 'providers/connectivity_provider.dart';
import 'providers/history_provider.dart';
import 'providers/pending_store.dart';
import 'providers/settings_provider.dart';
import 'screens/welcome_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await dotenv.load(fileName: '.env', isOptional: true);
  await initializeDateFormatting('ru');
  final prefs = await SharedPreferences.getInstance();
  runApp(MyAiAssistantApp(prefs: prefs));
}

class MyAiAssistantApp extends StatelessWidget {
  const MyAiAssistantApp({super.key, required this.prefs});

  final SharedPreferences prefs;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => SettingsProvider(prefs)),
        ChangeNotifierProvider(create: (_) => ConnectivityProvider()),
        Provider(create: (_) => PendingStore(prefs)),
        // ApiClient следует за адресом сервера из настроек.
        ProxyProvider<SettingsProvider, ApiClient>(
          update: (_, settings, previous) {
            final api = previous ?? ApiClient(baseUrl: settings.baseUrl, clientId: settings.clientId);
            api.baseUrl = settings.baseUrl;
            return api;
          },
        ),
        ChangeNotifierProvider(
          create: (context) => ChatProvider(
            api: context.read<ApiClient>(),
            settings: context.read<SettingsProvider>(),
            connectivity: context.read<ConnectivityProvider>(),
            pending: context.read<PendingStore>(),
          ),
        ),
        ChangeNotifierProvider(
          create: (context) => HistoryProvider(api: context.read<ApiClient>(), pending: context.read<PendingStore>()),
        ),
      ],
      child: MaterialApp(
        title: 'Мой AI-помощник',
        debugShowCheckedModeBanner: false,
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        home: const WelcomeScreen(),
      ),
    );
  }

  ThemeData _theme(Brightness brightness) => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF6750A4), brightness: brightness),
    appBarTheme: const AppBarTheme(centerTitle: false, scrolledUnderElevation: 1),
  );
}
