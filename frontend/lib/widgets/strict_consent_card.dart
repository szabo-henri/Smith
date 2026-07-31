import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Shown instead of [ConsentCard] when the backend's `consent_request` frame
/// carries `"protected": true` — the file being moved/renamed is marked
/// "important" in `actions/protected_files.py`. Deliberately a separate
/// widget rather than `ConsentCard` with a `protected` flag threaded through
/// (Phase 5's spec: "pas juste le même composant recyclé") — a genuinely
/// different visual weight (solid alert-red header block instead of a
/// bordered accent line, an explicit warning icon, no "dismiss lightly"
/// affordance) so this reads as categorically more serious than an ordinary
/// write confirmation, not just a recolored version of it.
class StrictConsentCard extends StatefulWidget {
  const StrictConsentCard({
    super.key,
    required this.projectPath,
    required this.actionName,
    required this.reason,
    required this.onDecision,
  });

  final String projectPath;
  final String actionName;
  final String reason;

  /// Called once with the user's choice. The caller owns removing this card.
  final ValueChanged<bool> onDecision;

  @override
  State<StrictConsentCard> createState() => _StrictConsentCardState();
}

class _StrictConsentCardState extends State<StrictConsentCard> {
  bool _decided = false;

  void _decide(bool granted) {
    if (_decided) return;
    setState(() => _decided = true);
    widget.onDecision(granted);
  }

  String get _label {
    switch (widget.actionName) {
      case 'move_file':
        return 'Déplacement demandé : ${widget.projectPath}';
      case 'rename_file':
        return 'Renommage demandé : ${widget.projectPath}';
      default:
        return 'Action demandée : ${widget.projectPath}';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      color: AppTheme.surfaceRaised,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: AppTheme.alert, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Solid fill header, not just a thin border line — the extra
          // visual weight is the whole point of this widget existing
          // separately from ConsentCard.
          Container(
            width: double.infinity,
            color: AppTheme.alert,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                const Icon(Icons.warning_amber_rounded, size: 16, color: AppTheme.onAlert),
                const SizedBox(width: 6),
                Text(
                  'FICHIER PROTÉGÉ — CONFIRMATION STRICTE',
                  style: AppTheme.textTheme.labelSmall?.copyWith(
                    color: AppTheme.onAlert,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_label, style: AppTheme.textTheme.titleSmall),
                const SizedBox(height: 6),
                Text(
                  widget.reason,
                  style: AppTheme.textTheme.bodyMedium?.copyWith(color: AppTheme.alert),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      onPressed: _decided ? null : () => _decide(false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.textPrimary,
                        side: const BorderSide(color: AppTheme.border),
                      ),
                      child: const Text('Annuler'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _decided ? null : () => _decide(true),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.alert,
                        foregroundColor: AppTheme.onAlert,
                      ),
                      child: const Text('Confirmer malgré tout'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
