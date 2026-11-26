import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../core/api_exception.dart';
import '../models/conversation.dart';
import 'pending_store.dart';

/// Состояние экрана истории диалогов.
class HistoryProvider extends ChangeNotifier {
  HistoryProvider({required this._api, required this._pending});

  final ApiClient _api;
  final PendingStore _pending;

  List<Conversation> _items = [];
  bool _loading = false;
  ApiException? _error;

  List<Conversation> get items => _items;
  bool get isLoading => _loading;
  ApiException? get error => _error;
  bool get isEmpty => !_loading && _error == null && _items.isEmpty;

  Future<void> load() async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final server = await _api.listConversations();
      _items = _mergeWithUnsent(server);
    } on ApiException catch (e) {
      _error = e;
      // Даже без сервера показываем локальные неотправленные диалоги.
      _items = _mergeWithUnsent(const []);
    }
    _loading = false;
    notifyListeners();
  }

  List<Conversation> _mergeWithUnsent(List<Conversation> server) {
    final unsent = _pending.conversations();
    final result = [for (final c in server) unsent.containsKey(c.id) ? c.copyWith(hasUnsent: true) : c];
    final known = server.map((c) => c.id).toSet();
    unsent.forEach((id, info) {
      if (known.contains(id)) return;
      result.add(
        Conversation(
          id: id,
          title: info.title,
          role: info.role,
          createdAt: info.createdAt,
          updatedAt: info.createdAt,
          hasUnsent: true,
        ),
      );
    });
    result.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return result;
  }

  /// Удаление диалога (на сервере и локальных черновиков).
  Future<void> delete(String id) async {
    final index = _items.indexWhere((c) => c.id == id);
    if (index < 0) return;
    final removed = _items.removeAt(index);
    notifyListeners();
    try {
      await _pending.removeConversation(id);
      try {
        await _api.deleteConversation(id);
      } on ApiException catch (e) {
        if (e.type != ApiErrorType.notFound) rethrow; // диалог был только локальным
      }
    } on ApiException {
      _items.insert(index, removed);
      notifyListeners();
      rethrow;
    }
  }
}
