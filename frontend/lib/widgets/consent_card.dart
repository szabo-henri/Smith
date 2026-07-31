import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Shown when the backend needs explicit per-project filesystem access
/// consent (`{"type": "consent_request", ...}`). Deliberately styled with
/// *more* visual weight than [SuggestionCard] — an amber border and an
/// explicit `[EN ATTENTE DE CONFIRMATION]` status line — rather than a
/// different hue for the body text; the accent stays reserved for "this is
/// the one thing on screen actually waiting on you," so a real access
/// request must never be mistaken for a dismissible nudge.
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

  /// Read-only actions grant per-folder access ("Accès demandé"), so
  /// [projectPath] is a folder. Filesystem-mutating actions (move_file,
  /// rename_file — see backend/api/websocket.py's _WRITE_ACTIONS, never
  /// cached like folder access) instead pack a "source → destination" or
  /// "ancien → nouveau nom" summary into that same field, so the label needs
  /// to name the actual operation instead of implying folder access.
  String get _label {
    switch (widget.actionName) {
      case 'move_file':
        return 'Déplacement demandé : ${widget.projectPath}';
      case 'rename_file':
        return 'Renommage demandé : ${widget.projectPath}';
      default:
        return 'Accès demandé : ${widget.projectPath}';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      color: AppTheme.surfaceRaised,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: AppTheme.accent, width: 1.4),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '[EN ATTENTE DE CONFIRMATION]',
              style: AppTheme.textTheme.labelSmall?.copyWith(
                color: AppTheme.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text('●',
                    style: AppTheme.textTheme.bodyMedium
                        ?.copyWith(color: AppTheme.accent)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _label,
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
