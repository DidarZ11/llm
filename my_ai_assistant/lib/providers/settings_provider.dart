import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Настройки приложения (shared_preferences + значения по умолчанию из .env).
class SettingsProvider extends ChangeNotifier {
  SettingsProvider(this._prefs) {
    _clientId = _prefs.getString(_kClientId) ?? const Uuid().v4();
    _prefs.setString(_kClientId, _clientId);
  }

  final SharedPreferences _prefs;
  late final String _clientId;

  static const _kClientId = 'client_id';
  static const _kBaseUrl = 'base_url';
  static const _kStreaming = 'streaming';
  static const _kAdminToken = 'admin_token';

  /// Анонимный идентификатор устройства — по нему сервер разделяет истории пользователей.
  String get clientId => _clientId;

  static String get defaultBaseUrl {
    final fromEnv = dotenv.isInitialized ? dotenv.maybeGet('API_BASE_URL')?.trim() : null;
    if (fromEnv != null && fromEnv.isNotEmpty) return fromEnv;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) return 'http://10.0.2.2:3000';
    return 'http://localhost:3000';
  }

  String get baseUrl => _prefs.getString(_kBaseUrl) ?? defaultBaseUrl;
  bool get isCustomBaseUrl => _prefs.containsKey(_kBaseUrl);

  Future<void> setBaseUrl(String? url) async {
    final value = url?.trim().replaceAll(RegExp(r'/+$'), '');
    if (value == null || value.isEmpty || value == defaultBaseUrl) {
      await _prefs.remove(_kBaseUrl);
    } else {
      await _prefs.setString(_kBaseUrl, value);
    }
    notifyListeners();
  }

  /// Потоковый вывод ответа (Streaming Response).
  bool get streaming => _prefs.getBool(_kStreaming) ?? true;
  Future<void> setStreaming(bool value) async {
    await _prefs.setBool(_kStreaming, value);
    notifyListeners();
  }

  String? get adminToken => _prefs.getString(_kAdminToken);
  Future<void> setAdminToken(String? token) async {
    if (token == null || token.isEmpty) {
      await _prefs.remove(_kAdminToken);
    } else {
      await _prefs.setString(_kAdminToken, token);
    }
    notifyListeners();
  }
}
