import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Shown when the backend needs explicit per-project filesystem access
/// consent (`{"type": "consent_request", ...}`). Deliberately styled with
/// *more* visual weight than [SuggestionCard] (stronger border, brighter
/// icon/title) rather than a different hue — there's only one accent color
/// in this theme, so hierarchy between "soft suggestion" and "real access
/// request" comes from contrast/weight, not color, and a real request must
/// never be mistaken for a dismissible nudge.
class ConsentCard extends StatefulWidget {
  const ConsentCard({
    super.key,
    required this.projectPath,
    required this.actionName,
    required this.reason,
    required this.onDecision,
  });

  final String projectPath;
  final String actionName;
  final String reason;

  /// Called once with the user's choice. The caller owns removing this card
  /// (e.g. by clearing whatever pending-request state it's bound to).
  final ValueChanged<bool> onDecision;

  @override
  State<ConsentCard> createState() => _ConsentCardState();
}

class _ConsentCardState extends State<ConsentCard> {
  // Disabled after the first tap so a slow rebuild can't let a double-click
  // send two conflicting decisions for the same request.
  bool _decided = false;

  void _decide(bool granted) {
    if (_decided) return;
    setState(() => _decided = true);
    widget.onDecision(granted);
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      color: AppTheme.surfaceRaised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppTheme.borderStrong, width: 1.4),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(Icons.folder_shared_outlined, color: AppTheme.textPrimary, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Accès demandé : ${widget.projectPath}',
                    style: AppTheme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(widget.reason, style: AppTheme.textTheme.bodyMedium),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _decided ? null : () => _decide(false),
                  child: const Text('Refuser'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _decided ? null : () => _decide(true),
                  child: const Text('Autoriser'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
