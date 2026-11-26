import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/api_exception.dart';
import '../core/voice_recorder.dart';
import '../models/ai_role.dart';
import '../models/chat_message.dart';
import '../providers/chat_provider.dart';
import '../providers/connectivity_provider.dart';
import '../widgets/message_bubble.dart';
import '../widgets/role_picker.dart';
import '../widgets/settings_sheet.dart';
import '../widgets/state_views.dart';
import '../widgets/typing_indicator.dart';
import 'admin_screen.dart';
import 'history_screen.dart';

enum _VoiceState { idle, recording, transcribing }

/// Экран чата с AI.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  final _voice = VoiceRecorder();
  late final ChatProvider _chat = context.read<ChatProvider>();

  String? _imageDataUrl;
  _VoiceState _voiceState = _VoiceState.idle;
  Duration _recordElapsed = Duration.zero;
  Timer? _recordTimer;
  bool _showScrollDown = false;

  static const _imageMaxBytes = 4 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    _chat.addListener(_onChatChanged);
    _input.addListener(() => setState(() {}));
    _scroll.addListener(() {
      final show = _scroll.hasClients && _scroll.offset > 300;
      if (show != _showScrollDown) setState(() => _showScrollDown = show);
    });
  }

  @override
  void dispose() {
    _chat.removeListener(_onChatChanged);
    _recordTimer?.cancel();
    _voice.dispose();
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Ошибки отправки показываются в SnackBar с кнопкой «Повторить».
  void _onChatChanged() {
    final error = _chat.takeError();
    if (error == null || !mounted) return;
    final failed = _chat.messages.lastWhere(
      (m) => m.status == MessageStatus.failed,
      orElse: () => _chat.messages.isEmpty
          ? ChatMessage(id: '', sender: Sender.user, text: '', createdAt: DateTime.now())
          : _chat.messages.last,
    );
    showErrorSnackBar(context, error, onRetry: failed.id.isEmpty ? null : () => _retry(failed));
  }

  Future<void> _send({String? text}) async {
    final fromInput = text == null;
    final message = text ?? _input.text;
    final image = _imageDataUrl;
    if (_chat.isSending || (message.trim().isEmpty && image == null)) return;
    setState(() => _imageDataUrl = null);
    _scrollToBottom();
    final ok = await _chat.send(message, imageDataUrl: image);
    // Поле ввода очищается только после успешной отправки.
    if (ok && fromInput && mounted && _input.text == message) _input.clear();
  }

  Future<void> _retry(ChatMessage message) async {
    final ok = await _chat.retry(message.id);
    if (ok && _input.text.trim() == message.text) _input.clear();
  }

  void _scrollToBottom() {
    if (_scroll.hasClients) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  // ---------- Изображения ----------

  Future<void> _pickImage() async {
    final canUseCamera =
        !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
    ImageSource? source = ImageSource.gallery;
    if (canUseCamera) {
      source = await showModalBottomSheet<ImageSource>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Сделать фото'),
                onTap: () => Navigator.pop(context, ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Выбрать из галереи'),
                onTap: () => Navigator.pop(context, ImageSource.gallery),
              ),
            ],
          ),
        ),
      );
    }
    if (source == null) return;
    try {
      final file = await ImagePicker().pickImage(source: source, maxWidth: 1280, maxHeight: 1280, imageQuality: 80);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.length > _imageMaxBytes) {
        _toast('Изображение слишком большое (максимум 4 МБ)');
        return;
      }
      final name = file.name.toLowerCase();
      final mime =
          file.mimeType ??
          (name.endsWith('.png')
              ? 'image/png'
              : name.endsWith('.webp')
              ? 'image/webp'
              : name.endsWith('.gif')
              ? 'image/gif'
              : 'image/jpeg');
      setState(() => _imageDataUrl = 'data:$mime;base64,${base64Encode(bytes)}');
      _focus.requestFocus();
    } catch (e) {
      _toast('Не удалось загрузить изображение');
    }
  }

  // ---------- Голосовой ввод ----------

  Future<void> _startRecording() async {
    try {
      final started = await _voice.start();
      if (!started) {
        _toast('Нет доступа к микрофону. Разрешите его в настройках устройства.');
        return;
      }
      setState(() {
        _voiceState = _VoiceState.recording;
        _recordElapsed = Duration.zero;
      });
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        setState(() => _recordElapsed += const Duration(seconds: 1));
        if (_recordElapsed.inSeconds >= 120) _stopRecording(); // ограничение длины записи
      });
    } catch (e) {
      _toast('Не удалось начать запись: $e');
    }
  }

  Future<void> _cancelRecording() async {
    _recordTimer?.cancel();
    await _voice.cancel();
    setState(() => _voiceState = _VoiceState.idle);
  }

  Future<void> _stopRecording() async {
    _recordTimer?.cancel();
    if (_voiceState != _VoiceState.recording) return;
    setState(() => _voiceState = _VoiceState.transcribing);
    try {
      final audio = await _voice.stop();
      if (audio == null) throw const ApiException(ApiErrorType.validation, 'Запись пустая — попробуйте ещё раз');
      if (!mounted) return;
      if (!context.read<ConnectivityProvider>().isOnline) throw ApiException.offline();
      final text = await context.read<ApiClient>().transcribe(
        audio.bytes,
        filename: audio.filename,
        mimeType: audio.mimeType,
      );
      if (!mounted) return;
      setState(() => _voiceState = _VoiceState.idle);
      // Распознанный текст подставляется в поле ввода и сразу отправляется AI.
      _input.text = text;
      await _send();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _voiceState = _VoiceState.idle);
      showErrorSnackBar(context, e);
    } catch (e) {
      if (!mounted) return;
      setState(() => _voiceState = _VoiceState.idle);
      _toast('Ошибка записи: $e');
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
  }

  // ---------- Навигация ----------

  Future<void> _openHistory() async {
    final result = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => HistoryScreen(currentConversationId: _chat.conversationId)));
    if (result == null) return;
    if (result == HistoryScreen.newChatResult) {
      _chat.newChat();
    } else {
      await _chat.openConversation(result);
    }
  }

  Future<void> _pickRole() async {
    final role = await showRolePicker(context, _chat.role);
    if (role != null) _chat.setRole(role);
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<ChatProvider>();
    final online = context.watch<ConnectivityProvider>().isOnline;
    final role = chat.role;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        title: Row(
          children: [
            Hero(
              tag: 'app-logo',
              child: CircleAvatar(
                radius: 18,
                backgroundColor: role.color.withValues(alpha: 0.15),
                child: Icon(role.icon, color: role.color, size: 20),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(chat.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)),
                  Text(
                    chat.showTyping ? 'печатает…' : role.name,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: role.color),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(tooltip: 'Роль помощника', onPressed: _pickRole, icon: const Icon(Icons.psychology_alt_outlined)),
          IconButton(
            tooltip: 'Новый чат',
            onPressed: () => _chat.newChat(),
            icon: const Icon(Icons.add_comment_outlined),
          ),
          IconButton(tooltip: 'История чатов', onPressed: _openHistory, icon: const Icon(Icons.history)),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'settings') showSettingsSheet(context);
              if (v == 'admin') Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AdminScreen()));
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'settings',
                child: ListTile(leading: Icon(Icons.settings_outlined), title: Text('Настройки')),
              ),
              PopupMenuItem(
                value: 'admin',
                child: ListTile(leading: Icon(Icons.insights_outlined), title: Text('Панель администратора')),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (!online) const OfflineBanner(),
          Expanded(
            child: Center(
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 860), child: _buildBody(chat)),
            ),
          ),
          _buildComposer(chat),
        ],
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      floatingActionButton: _showScrollDown
          ? Padding(
              padding: const EdgeInsets.only(bottom: 72),
              child: FloatingActionButton.small(
                onPressed: _scrollToBottom,
                child: const Icon(Icons.keyboard_arrow_down),
              ),
            )
          : null,
    );
  }

  Widget _buildBody(ChatProvider chat) {
    if (chat.isLoading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [CircularProgressIndicator(), SizedBox(height: 16), Text('Загрузка диалога…')],
        ),
      );
    }
    if (chat.loadError != null) return StateView.error(chat.loadError!, onRetry: chat.reload);
    if (chat.isEmpty) {
      return _EmptyChat(
        role: chat.role,
        onSuggestion: (s) => _send(text: s),
      );
    }

    final messages = chat.messages;
    final typing = chat.showTyping;
    final count = messages.length + (typing ? 1 : 0);
    return ListView.builder(
      controller: _scroll,
      reverse: true, // новые сообщения внизу, история прокручивается вверх
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      itemCount: count,
      itemBuilder: (context, index) {
        if (typing && index == 0) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: chat.role.color.withValues(alpha: 0.15),
                  child: Icon(chat.role.icon, size: 18, color: chat.role.color),
                ),
                const SizedBox(width: 8),
                const TypingIndicator(),
              ],
            ),
          );
        }
        final message = messages[messages.length - 1 - (index - (typing ? 1 : 0))];
        return MessageBubble(
          key: ValueKey(message.id),
          message: message,
          role: chat.role,
          onRetry: chat.isSending ? null : () => _retry(message),
          onDiscard: () => chat.discard(message.id),
        );
      },
    );
  }

  Widget _buildComposer(ChatProvider chat) {
    final scheme = Theme.of(context).colorScheme;
    final hasContent = _input.text.trim().isNotEmpty || _imageDataUrl != null;

    return Material(
      color: scheme.surfaceContainerLow,
      child: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_imageDataUrl != null)
                    _ImagePreview(dataUrl: _imageDataUrl!, onRemove: () => setState(() => _imageDataUrl = null)),
                  if (_voiceState != _VoiceState.idle)
                    _RecordingBar(
                      transcribing: _voiceState == _VoiceState.transcribing,
                      elapsed: _recordElapsed,
                      level: _voice.amplitude(),
                      onCancel: _cancelRecording,
                      onStop: _stopRecording,
                    )
                  else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        IconButton(
                          tooltip: 'Прикрепить изображение',
                          onPressed: chat.isSending ? null : _pickImage,
                          icon: const Icon(Icons.add_photo_alternate_outlined),
                        ),
                        Expanded(
                          child: TextField(
                            controller: _input,
                            focusNode: _focus,
                            readOnly: chat.isSending,
                            minLines: 1,
                            maxLines: 6,
                            maxLength: 4000,
                            textCapitalization: TextCapitalization.sentences,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _send(),
                            decoration: InputDecoration(
                              hintText: _imageDataUrl != null ? 'Спросите о фото…' : 'Сообщение…',
                              counterText: '',
                              filled: true,
                              fillColor: scheme.surface,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        if (chat.isSending)
                          IconButton.filledTonal(
                            tooltip: 'Остановить',
                            onPressed: chat.cancelSending,
                            icon: const Icon(Icons.stop_rounded),
                          )
                        else if (hasContent)
                          IconButton.filled(
                            tooltip: 'Отправить',
                            onPressed: _send,
                            icon: const Icon(Icons.send_rounded),
                          )
                        else
                          IconButton.filledTonal(
                            tooltip: 'Голосовой ввод',
                            onPressed: _startRecording,
                            icon: const Icon(Icons.mic_none_rounded),
                          ),
                      ],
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

class _EmptyChat extends StatelessWidget {
  const _EmptyChat({required this.role, required this.onSuggestion});

  final AiRole role;
  final ValueChanged<String> onSuggestion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 40,
              backgroundColor: role.color.withValues(alpha: 0.12),
              child: Icon(role.icon, size: 40, color: role.color),
            ),
            const SizedBox(height: 16),
            Text('Начните диалог', style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              '${role.name}: ${role.description.toLowerCase()}',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in role.suggestions)
                  ActionChip(
                    label: Text(s),
                    avatar: const Icon(Icons.lightbulb_outline, size: 18),
                    onPressed: () => onSuggestion(s),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ImagePreview extends StatelessWidget {
  const _ImagePreview({required this.dataUrl, required this.onRemove});

  final String dataUrl;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final bytes = UriData.parse(dataUrl).contentAsBytes();
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Row(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(bytes, width: 72, height: 72, fit: BoxFit.cover),
              ),
              Positioned(
                top: -8,
                right: -8,
                child: IconButton.filled(
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Убрать изображение',
                  onPressed: onRemove,
                  icon: const Icon(Icons.close),
                ),
              ),
            ],
          ),
          const SizedBox(width: 12),
          const Expanded(child: Text('Изображение прикреплено. Задайте вопрос о нём или просто отправьте.')),
        ],
      ),
    );
  }
}

class _RecordingBar extends StatelessWidget {
  const _RecordingBar({
    required this.transcribing,
    required this.elapsed,
    required this.level,
    required this.onCancel,
    required this.onStop,
  });

  final bool transcribing;
  final Duration elapsed;
  final Stream<double> level;
  final VoidCallback onCancel;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final time = '${elapsed.inMinutes}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}';
    if (transcribing) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
            SizedBox(width: 12),
            Text('Распознаю речь…'),
          ],
        ),
      );
    }
    return Row(
      children: [
        IconButton(tooltip: 'Отменить запись', onPressed: onCancel, icon: const Icon(Icons.delete_outline)),
        Icon(Icons.fiber_manual_record, color: scheme.error, size: 16),
        const SizedBox(width: 8),
        Text(time, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
        const SizedBox(width: 12),
        Expanded(
          child: StreamBuilder<double>(
            stream: level,
            builder: (context, snapshot) => ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: snapshot.data ?? 0, minHeight: 6),
            ),
          ),
        ),
        const SizedBox(width: 8),
        const Text('Говорите…'),
        const SizedBox(width: 4),
        IconButton.filled(tooltip: 'Готово', onPressed: onStop, icon: const Icon(Icons.check_rounded)),
      ],
    );
  }
}
