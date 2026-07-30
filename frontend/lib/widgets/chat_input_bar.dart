import 'package:flutter/material.dart';

import '../models/model_key.dart';
import '../theme/app_theme.dart';
import 'conversation_button.dart';
import 'model_selector.dart';
import 'voice_button.dart';

/// The message-composition card: text field on top, model selector and
/// send button on a row below it — all inside one square-cornered surface.
/// The model selector used to float as a separate always-visible bar above
/// the message list; it now lives inside the same visual object as the
/// input itself (its behavior — sticky selection, contextual suggestion — is
/// unchanged, only the placement moved).
class ChatInputBar extends StatelessWidget {
  const ChatInputBar({
    super.key,
    required this.controller,
    required this.selectedModel,
    required this.onModelChanged,
    required this.onSend,
    required this.onTranscript,
    required this.onOpenVoiceMode,
    required this.isStreaming,
  });

  final TextEditingController controller;
  final ModelKey selectedModel;
  final ValueChanged<ModelKey> onModelChanged;
  final VoidCallback onSend;
  final ValueChanged<String> onTranscript;

  /// Opens the full-screen voice-mode experience (see
  /// screens/voice_mode_screen.dart) — [ConversationButton] is just the
  /// launcher now, it doesn't record anything itself.
  final VoidCallback onOpenVoiceMode;
  final bool isStreaming;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
      decoration: const BoxDecoration(
          color: AppTheme.surface,
          border:
              Border.fromBorderSide(BorderSide(color: AppTheme.borderStrong))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                r'$',
                style: AppTheme.textTheme.bodyLarge
                    ?.copyWith(color: AppTheme.accent),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: controller,
                  minLines: 1,
                  maxLines: 6,
                  style: AppTheme.textTheme.bodyLarge,
                  decoration: const InputDecoration(
                      hintText: 'écris un message…', isCollapsed: true),
                  onSubmitted: (_) => onSend(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              ModelSelector(
                  selected: selectedModel,
                  onChanged: onModelChanged,
                  isStreaming: isStreaming),
              // Expanded + a right-aligned Wrap (rather than Spacer + a fixed
              // Row of badges) so that a narrow window wraps the trailing
              // badges onto a second line instead of overflowing — with four
              // action badges plus the model selector, plain Row math no
              // longer reliably fits on one line at every window width.
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    const _KeyboardHint(),
                    VoiceButton(
                      enabled: !isStreaming,
                      onTranscript: onTranscript,
                    ),
                    ConversationButton(
                      enabled: !isStreaming,
                      onOpen: onOpenVoiceMode,
                    ),
                    _SendButton(enabled: !isStreaming, onTap: onSend),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Compact keyboard-badge showing the send shortcut — Enter/`onSubmitted`
/// is the only one implemented, so this shows exactly that, not a
/// placeholder for shortcuts that don't exist yet. A tooltip carries the
/// full "Entrée pour envoyer" wording; the badge itself stays small enough
/// to sit comfortably next to the model selector and send button.
class _KeyboardHint extends StatelessWidget {
  const _KeyboardHint();

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Entrée pour envoyer',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
            color: AppTheme.surfaceRaised,
            border: Border.all(color: AppTheme.border)),
        // U+23CE (⏎), not U+21B5 (↵) — JetBrains Mono has no glyph for the
        // latter and silently tofu-boxes it (checked via fontTools' cmap).
        child: Text('⏎', style: AppTheme.textTheme.labelSmall),
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({required this.enabled, required this.onTap});

  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: enabled ? AppTheme.accent : AppTheme.surfaceRaised,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.all(9),
          // Text glyph, not Icon(Icons.arrow_upward, ...) — rendered as a
          // garbled character when the Material Icons font failed to load
          // in a real build. '↑' comes from the same bundled JetBrains Mono
          // used everywhere else, so it can't hit that failure mode.
          child: Text(
            '↑',
            style: TextStyle(
              fontFamily: AppTheme.monoFontFamily,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: enabled ? AppTheme.onAccent : AppTheme.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}
