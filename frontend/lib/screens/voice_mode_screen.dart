import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/voice_recorder.dart';
import '../theme/app_theme.dart';
import '../widgets/drifting_particles_background.dart';
import '../widgets/nemo_sphere.dart';

enum _LocalState { idle, recording, transcribing }

/// Full-screen voice-conversation experience — what `[PARLER]` opens,
/// replacing the old small header orb + input-bar badge with a dedicated
/// screen that takes over the whole UI, ChatGPT-voice-mode style. Stays
/// open across as many spoken exchanges as the user wants; only an
/// explicit tap on the close button returns to text chat — finishing one
/// exchange does not auto-close it.
///
/// This screen owns its own [VoiceRecorder] and its own tap-to-talk
/// recording/transcription cycle (mirroring what `ConversationButton` used
/// to do before this redesign). What it does *not* own is the actual chat
/// turn: [onTranscript] hands the recognized text to `ChatScreen`, which
/// sends it through the exact same `/ws/chat` machinery as typed
/// messages — model routing, tool calls, consent prompts all still apply,
/// nothing about that pipeline changes here. [turnState] is `ChatScreen`'s
/// live view of that turn (idle/thinking/responding — never `listening`,
/// since this screen is the only thing that knows about its own
/// recording), combined locally with this screen's own recording/
/// transcribing sub-state to pick what the sphere actually shows.
class VoiceModeScreen extends StatefulWidget {
  const VoiceModeScreen({
    super.key,
    required this.turnState,
    required this.onTranscript,
  });

  final ValueListenable<NemoOrbState> turnState;
  final ValueChanged<String> onTranscript;

  @override
  State<VoiceModeScreen> createState() => _VoiceModeScreenState();
}

class _VoiceModeScreenState extends State<VoiceModeScreen> {
  final _recorder = VoiceRecorder();
  _LocalState _localState = _LocalState.idle;
  Stream<double>? _amplitudeStream;

  @override
  void dispose() {
    if (_localState == _LocalState.recording) {
      _recorder.cancel();
    }
    _recorder.dispose();
    super.dispose();
  }

  Future<void> _handleTap() async {
    switch (_localState) {
      case _LocalState.idle:
        // Only refuse to *start* a new recording while a turn is in
        // flight — stopping one already in progress (below) is always
        // allowed regardless of turnState.
        if (widget.turnState.value != NemoOrbState.idle) return;
        await _startRecording();
      case _LocalState.recording:
        await _stopAndTranscribe();
      case _LocalState.transcribing:
        break;
    }
  }

  Future<void> _startRecording() async {
    try {
      await _recorder.start();
      if (mounted) {
        setState(() {
          _localState = _LocalState.recording;
          _amplitudeStream = _recorder.amplitudeStream;
        });
      }
    } catch (error) {
      _showError('Micro indisponible : $error');
    }
  }

  Future<void> _stopAndTranscribe() async {
    setState(() {
      _localState = _LocalState.transcribing;
      _amplitudeStream = null;
    });
    try {
      final text = await _recorder.stop();
      if (mounted) setState(() => _localState = _LocalState.idle);
      if (text.trim().isNotEmpty) {
        widget.onTranscript(text.trim());
      }
    } catch (error) {
      _showError('Transcription impossible : $error');
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    setState(() {
      _localState = _LocalState.idle;
      _amplitudeStream = null;
    });
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// The local recording/transcribing sub-state takes priority over
  /// `ChatScreen`'s turn state — e.g. once the user starts talking again,
  /// the sphere must show "listening" immediately, even if `remoteState`
  /// hasn't caught up to "idle" yet for some reason. "Transcribing" (STT
  /// running, no LLM call yet) maps onto `thinking` rather than inventing
  /// a fifth visual mode, per the instruction to keep the existing
  /// 4-state vocabulary.
  NemoOrbState _resolveDisplayState(NemoOrbState remoteState) {
    return switch (_localState) {
      _LocalState.recording => NemoOrbState.listening,
      _LocalState.transcribing => NemoOrbState.thinking,
      _LocalState.idle => remoteState,
    };
  }

  String _statusLabel(NemoOrbState state) => switch (state) {
        NemoOrbState.idle => 'Appuyer pour parler',
        NemoOrbState.listening => "Je t'écoute…",
        NemoOrbState.thinking => 'Nemo réfléchit…',
        NemoOrbState.responding => 'Nemo répond…',
      };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      // Lifted above the Stack (rather than scoped to just the sphere
      // Column, as before) so `state` — and the color derived from it —
      // is shared between the sphere itself and the drifting-particles
      // background beneath it, keeping both in visual sync.
      body: ValueListenableBuilder<NemoOrbState>(
        valueListenable: widget.turnState,
        builder: (context, remoteState, _) {
          final state = _resolveDisplayState(remoteState);
          return Stack(
            children: [
              // Behind everything, filling the whole window (not just the
              // SafeArea content) — a background decoration, not part of
              // the interactive layout.
              Positioned.fill(child: DriftingParticlesBackground(state: state)),
              SafeArea(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // Sized off *this screen's own* available height rather
                    // than a flat constant, so bumping the sphere up can't
                    // clip/overflow on a smaller window — the fixed chrome
                    // around it (close button row, spacing, status label,
                    // bottom margin) stays the same regardless of size, so
                    // the fraction is tuned against that budget: comfortably
                    // larger than the old fixed 260 at the app's default
                    // 1280x720 window (~350 vs 260), while still shrinking
                    // gracefully on a smaller one instead of pushing content
                    // off-screen.
                    final sphereSize = (constraints.maxHeight * 0.48).clamp(220.0, 420.0);
                    return Column(
                      children: [
                        Align(
                          alignment: Alignment.topRight,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: _CloseButton(
                              onTap: () => Navigator.of(context).maybePop(),
                            ),
                          ),
                        ),
                        const Spacer(),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            GestureDetector(
                              onTap: _handleTap,
                              child: StreamBuilder<double>(
                                stream: _amplitudeStream,
                                initialData: 0.0,
                                builder: (context, snapshot) => NemoSphere(
                                  state: state,
                                  amplitude: snapshot.data ?? 0.0,
                                  size: sphereSize,
                                ),
                              ),
                            ),
                            const SizedBox(height: 32),
                            Text(
                              _statusLabel(state),
                              style: AppTheme.textTheme.bodyMedium
                                  ?.copyWith(color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                        const Spacer(),
                        const SizedBox(height: 32),
                      ],
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Fermer le mode vocal',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: AppTheme.surfaceRaised,
              border: Border.all(color: AppTheme.border),
            ),
            child: Text('[FERMER]', style: AppTheme.textTheme.labelSmall),
          ),
        ),
      ),
    );
  }
}
