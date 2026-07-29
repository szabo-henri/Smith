import 'package:flutter/material.dart';

import '../models/model_key.dart';
import '../theme/app_theme.dart';
import 'model_selector.dart';

/// The message-composition card: text field on top, model selector and
/// send button on a row below it — all inside one rounded surface. The
/// model selector used to float as a separate always-visible bar above the
/// message list; it now lives inside the same visual object as the input
/// itself (its behavior — sticky selection, contextual suggestion — is
/// unchanged, only the placement moved).
class ChatInputBar extends StatelessWidget {
  const ChatInputBar({
    super.key,
    required this.controller,
    required this.selectedModel,
    required this.onModelChanged,
    required this.onSend,
    required this.isStreaming,
  });

  final TextEditingController controller;
  final ModelKey selectedModel;
  final ValueChanged<ModelKey> onModelChanged;
  final VoidCallback onSend;
  final bool isStreaming;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: controller,
            minLines: 1,
            maxLines: 6,
            style: AppTheme.textTheme.bodyLarge,
            decoration: const InputDecoration(hintText: 'Écris un message…', isCollapsed: true),
            onSubmitted: (_) => onSend(),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              ModelSelector(selected: selectedModel, onChanged: onModelChanged, isStreaming: isStreaming),
              const Spacer(),
              _SendButton(enabled: !isStreaming, onTap: onSend),
            ],
          ),
        ],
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
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.all(9),
          child: Icon(
            Icons.arrow_upward,
            size: 18,
            color: enabled ? AppTheme.onAccent : AppTheme.textMuted,
          ),
        ),
      ),
    );
  }
}
