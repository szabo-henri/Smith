import 'package:flutter/material.dart';

import '../core/voice_recorder.dart';
import '../theme/app_theme.dart';

enum _VoiceState { idle, recording, transcribing }

/// Mic capture control for one spoken utterance at a time — the `[VOICE]`
/// badge in the input bar. Tap to start listening, tap again to stop; the
/// captured audio streams to the backend's `/ws/voice` endpoint as it's
/// recorded, and the resulting transcript is handed to [onTranscript] for
/// the caller to drop into the message field. Coexists with typed input
/// rather than replacing it (see chat_input_bar.dart).
class VoiceButton extends StatefulWidget {
  const VoiceButton({
    super.key,
    required this.enabled,
    required this.onTranscript,
  });

  final bool enabled;
  final ValueChanged<String> onTranscript;

  @override
  State<VoiceButton> createState() => _VoiceButtonState();
}

class _VoiceButtonState extends State<VoiceButton> {
  final _recorder = VoiceRecorder();
  _VoiceState _state = _VoiceState.idle;

  @override
  void dispose() {
    _recorder.dispose();
    super.dispose();
  }

  Future<void> _handleTap() async {
    switch (_state) {
      case _VoiceState.idle:
        await _startRecording();
      case _VoiceState.recording:
        await _stopAndTranscribe();
      case _VoiceState.transcribing:
        break;
    }
  }

  Future<void> _startRecording() async {
    try {
      await _recorder.start();
      if (mounted) setState(() => _state = _VoiceState.recording);
    } catch (error) {
      _showError('Micro indisponible : $error');
    }
  }

  Future<void> _stopAndTranscribe() async {
    setState(() => _state = _VoiceState.transcribing);
    try {
      final text = await _recorder.stop();
      if (text.trim().isNotEmpty) {
        widget.onTranscript(text.trim());
      }
      if (mounted) setState(() => _state = _VoiceState.idle);
    } catch (error) {
      _showError('Transcription impossible : $error');
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    setState(() => _state = _VoiceState.idle);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final (label, tooltip, color) = switch (_state) {
      _VoiceState.idle => (
          '[VOICE]',
          'Mode vocal — cliquer pour parler',
          AppTheme.textMuted
        ),
      _VoiceState.recording => (
          '[● REC]',
          'Écoute en cours — cliquer pour arrêter',
          AppTheme.alert
        ),
      _VoiceState.transcribing => (
          '[...]',
          'Transcription en cours…',
          AppTheme.accent
        ),
    };
    final active = _state != _VoiceState.idle;
    final canTap = widget.enabled && _state != _VoiceState.transcribing;

    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: canTap ? _handleTap : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: active
                  ? color.withValues(alpha: 0.15)
                  : AppTheme.surfaceRaised,
              border: Border.all(color: active ? color : AppTheme.border),
            ),
            child: Text(
              label,
              style: AppTheme.textTheme.labelSmall?.copyWith(color: color),
            ),
          ),
        ),
      ),
    );
  }
}
