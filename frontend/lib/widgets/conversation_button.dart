import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// The `[PARLER]` badge in the input bar — opens the full-screen voice-mode
/// experience (see screens/voice_mode_screen.dart) rather than recording
/// anything itself. Recording, transcription, and the busy/thinking/
/// responding cycle all moved into that screen once it became a dedicated
/// full-screen experience instead of a small in-bar indicator; this button
/// is now just the launcher, stateless like the other single-purpose
/// badges in this bar. [VoiceButton] (`[VOICE]`, plain dictation) is a
/// separate, unrelated control — untouched by this widget's existence.
class ConversationButton extends StatelessWidget {
  const ConversationButton({
    super.key,
    required this.enabled,
    required this.onOpen,
  });

  final bool enabled;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Conversation vocale — ouvrir le mode vocal',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? onOpen : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: AppTheme.surfaceRaised,
              border: Border.all(color: AppTheme.border),
            ),
            child: Text(
              '[PARLER]',
              style: AppTheme.textTheme.labelSmall
                  ?.copyWith(color: enabled ? null : AppTheme.textMuted),
            ),
          ),
        ),
      ),
    );
  }
}
