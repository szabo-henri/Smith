import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

/// Synthesizes one piece of text into a playable WAV buffer via the
/// backend's `/ws/tts` endpoint.
///
/// One `synthesize()` call opens its own short-lived connection and closes
/// it once done — mirrors [VoiceRecorder]'s one-utterance-per-connection
/// shape (see core/voice_recorder.dart): synthesis is a one-shot
/// request/response, not a standing connection reused across calls.
class TtsClient {
  TtsClient({this.uri = 'ws://127.0.0.1:8000/ws/tts'});

  final String uri;

  // Must match audio/tts.py's SAMPLE_RATE — fixed protocol contract, same
  // spirit as VoiceRecorder's _sampleRate for the STT direction.
  static const _sampleRate = 24000;

  /// Sends `text` to the backend and resolves with a playable WAV byte
  /// buffer once the whole utterance has been synthesized and streamed
  /// back as PCM16 chunks. Throws on a server-reported error, a dropped
  /// connection, or a 30s timeout.
  Future<Uint8List> synthesize(String text) async {
    final channel = WebSocketChannel.connect(Uri.parse(uri));
    final pcmBytes = <int>[];
    final completer = Completer<Uint8List>();

    final subscription = channel.stream.listen(
      (raw) {
        if (completer.isCompleted) return;

        if (raw is List<int>) {
          pcmBytes.addAll(raw);
          return;
        }

        try {
          final decoded = jsonDecode(raw as String) as Map<String, dynamic>;
          switch (decoded['type']) {
            case 'done':
              completer.complete(
                _wrapPcm16AsWav(Uint8List.fromList(pcmBytes), sampleRate: _sampleRate),
              );
            case 'error':
              completer.completeError(
                StateError(decoded['message'] as String? ?? 'Erreur de synthèse vocale.'),
              );
          }
        } catch (_) {
          // Ignore unparseable frames.
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.completeError(
            StateError('Connexion interrompue avant la fin de la synthèse.'),
          );
        }
      },
      onError: (_) {
        if (!completer.isCompleted) {
          completer.completeError(StateError('Erreur de connexion.'));
        }
      },
    );

    channel.sink.add(jsonEncode({'text': text}));

    try {
      return await completer.future.timeout(const Duration(seconds: 30));
    } finally {
      await subscription.cancel();
      await channel.sink.close();
    }
  }
}

/// Wraps raw PCM16 mono samples in a minimal 44-byte WAV header so the
/// result is a self-contained, playable audio file — `audioplayers`
/// transparently writes `BytesSource` bytes to a temp file on Linux before
/// handing them to GStreamer, which needs a well-formed container to sniff
/// the format from (there's no separate "raw PCM" playback path used here).
Uint8List _wrapPcm16AsWav(
  Uint8List pcm, {
  required int sampleRate,
  int numChannels = 1,
  int bitsPerSample = 16,
}) {
  final byteRate = sampleRate * numChannels * bitsPerSample ~/ 8;
  final blockAlign = numChannels * bitsPerSample ~/ 8;
  final header = ByteData(44);

  void writeAscii(int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      header.setUint8(offset + i, value.codeUnitAt(i));
    }
  }

  writeAscii(0, 'RIFF');
  header.setUint32(4, 36 + pcm.length, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  header.setUint32(16, 16, Endian.little); // fmt chunk size
  header.setUint16(20, 1, Endian.little); // PCM
  header.setUint16(22, numChannels, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, byteRate, Endian.little);
  header.setUint16(32, blockAlign, Endian.little);
  header.setUint16(34, bitsPerSample, Endian.little);
  writeAscii(36, 'data');
  header.setUint32(40, pcm.length, Endian.little);

  final wav = Uint8List(44 + pcm.length);
  wav.setRange(0, 44, header.buffer.asUint8List());
  wav.setRange(44, wav.length, pcm);
  return wav;
}
