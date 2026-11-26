import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

class RecordedAudio {
  RecordedAudio(this.bytes, this.filename, this.mimeType);
  final Uint8List bytes;
  final String filename;
  final String mimeType;
}

/// Запись голоса с микрофона (пакет record) для голосового помощника.
class VoiceRecorder {
  final AudioRecorder _recorder = AudioRecorder();
  ({AudioEncoder encoder, String ext, String mime})? _format;

  Future<({AudioEncoder encoder, String ext, String mime})> _pickFormat() async {
    final candidates = <({AudioEncoder encoder, String ext, String mime})>[
      (encoder: AudioEncoder.aacLc, ext: 'm4a', mime: 'audio/mp4'),
      (encoder: AudioEncoder.opus, ext: kIsWeb ? 'webm' : 'ogg', mime: kIsWeb ? 'audio/webm' : 'audio/ogg'),
      (encoder: AudioEncoder.wav, ext: 'wav', mime: 'audio/wav'),
    ];
    for (final c in candidates) {
      if (await _recorder.isEncoderSupported(c.encoder)) return c;
    }
    return candidates.last;
  }

  /// Возвращает false, если пользователь не дал доступ к микрофону.
  Future<bool> start() async {
    if (!await _recorder.hasPermission()) return false;
    final format = _format = await _pickFormat();
    var path = '';
    if (!kIsWeb) {
      final dir = await getTemporaryDirectory();
      path = '${dir.path}/voice_input.${format.ext}'; // файл перезаписывается при каждой записи
    }
    await _recorder.start(
      RecordConfig(encoder: format.encoder, numChannels: 1, sampleRate: 16000, bitRate: 64000),
      path: path,
    );
    return true;
  }

  Stream<double> amplitude() => _recorder
      .onAmplitudeChanged(const Duration(milliseconds: 120))
      .map((a) => ((a.current + 50) / 50).clamp(0.0, 1.0));

  Future<RecordedAudio?> stop() async {
    final path = await _recorder.stop();
    final format = _format;
    if (path == null || format == null) return null;
    final bytes = await XFile(path).readAsBytes();
    if (bytes.isEmpty) return null;
    return RecordedAudio(bytes, 'voice.${format.ext}', format.mime);
  }

  Future<void> cancel() => _recorder.cancel();

  Future<void> dispose() => _recorder.dispose();
}
