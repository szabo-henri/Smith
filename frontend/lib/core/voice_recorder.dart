import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:record/record.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Captures one spoken utterance from the system microphone and returns its
/// transcript from the backend's dedicated `/ws/voice` endpoint.
///
/// Deliberately a separate connection from [WebSocketClient]'s `/ws/chat`:
/// that protocol is JSON-only and long-lived for a whole conversation, while
/// this one carries binary PCM frames and is short-lived by design — connect,
/// stream, get one transcript, disconnect. One instance handles one
/// start/stop cycle; call [start] again for the next utterance.
class VoiceRecorder {
  VoiceRecorder({this.uri = 'ws://127.0.0.1:8000/ws/voice'});

  final String uri;

  // Must match audio/stt.py's SAMPLE_RATE — the backend has no way to know
  // the sample rate of raw PCM bytes, so this is a fixed protocol contract,
  // not something either side negotiates.
  static const _sampleRate = 16000;

  final AudioRecorder _recorder = AudioRecorder();
  WebSocketChannel? _channel;
  StreamSubscription<Uint8List>? _micSubscription;

  /// Normalized (0..1) microphone level, sampled while recording — feeds
  /// the header mascot's listening animation (see widgets/nemo_orb.dart).
  /// `record` polls the input device's dBFS level independently of the PCM
  /// stream itself, so this works alongside [start]'s `startStream` capture
  /// without any extra plumbing. Only meaningful between [start] and
  /// [stop]/[cancel] — nothing is listening to it once recording ends.
  Stream<double> get amplitudeStream => _recorder
      .onAmplitudeChanged(const Duration(milliseconds: 100))
      .map((amplitude) => _normalizeDb(amplitude.current));

  /// Starts streaming mic audio to the backend. Throws if the microphone
  /// can't be opened (no device, permission denied, etc.) — the caller is
  /// expected to surface that rather than silently doing nothing.
  Future<void> start() async {
    if (!await _recorder.hasPermission()) {
      throw StateError('Permission microphone refusée.');
    }

    final channel = WebSocketChannel.connect(Uri.parse(uri));
    _channel = channel;

    final micStream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _sampleRate,
        numChannels: 1,
      ),
    );
    _micSubscription = micStream.listen(
      (chunk) => channel.sink.add(chunk),
      // A mid-recording device error shouldn't crash the app — the worst
      // case is a transcript that's missing its tail audio, which the
      // backend will just transcribe as-is.
      onError: (_) {},
    );
  }

  /// Stops capture, tells the backend the utterance is complete, and
  /// resolves with the transcribed text once the server replies. Throws on
  /// a server-reported error, a connection drop before a reply arrives, or
  /// if the backend takes too long to answer.
  Future<String> stop() async {
    await _recorder.stop();
    await _micSubscription?.cancel();
    _micSubscription = null;

    final channel = _channel;
    if (channel == null) return '';

    channel.sink.add(jsonEncode({'type': 'stop'}));

    final completer = Completer<String>();
    final subscription = channel.stream.listen(
      (raw) {
        if (completer.isCompleted) return;
        try {
          final decoded = jsonDecode(raw as String) as Map<String, dynamic>;
          switch (decoded['type']) {
            case 'transcript':
              completer.complete(decoded['text'] as String? ?? '');
            case 'error':
              completer.completeError(
                StateError(
                  decoded['message'] as String? ?? 'Erreur de transcription.',
                ),
              );
          }
        } catch (_) {
          // Ignore unparseable frames.
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.completeError(
            StateError('Connexion interrompue avant la transcription.'),
          );
        }
      },
      onError: (_) {
        if (!completer.isCompleted) {
          completer.completeError(StateError('Erreur de connexion.'));
        }
      },
    );

    try {
      return await completer.future.timeout(const Duration(seconds: 30));
    } finally {
      await subscription.cancel();
      await _close();
    }
  }

  /// Aborts an in-progress recording without waiting for a transcript.
  Future<void> cancel() async {
    await _recorder.stop();
    await _micSubscription?.cancel();
    _micSubscription = null;
    await _close();
  }

  Future<void> _close() async {
    await _channel?.sink.close();
    _channel = null;
  }

  Future<void> dispose() async {
    await _recorder.dispose();
    await _micSubscription?.cancel();
    await _close();
  }
}

// Mic input is reported in dBFS (negative, 0 = loudest possible). -45dB is a
// typical quiet-room/silence floor and -5dB a comfortably loud speaking
// level on most laptop mics — not a calibrated measurement, just a range
// picked to make normal speech visibly move the orb without needing to
// shout at the microphone.
double _normalizeDb(double db) {
  const minDb = -45.0;
  const maxDb = -5.0;
  return ((db - minDb) / (maxDb - minDb)).clamp(0.0, 1.0);
}
