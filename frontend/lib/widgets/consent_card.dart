import 'package:flutter/material.dart';

/// Shown when the backend needs explicit per-project filesystem access
/// consent (`{"type": "consent_request", ...}`). Deliberately styled
/// differently from [SuggestionCard] — different color and icon — so a
/// model-quality suggestion is never mistaken for a real access request.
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
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      color: colorScheme.secondaryContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colorScheme.secondary),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.folder_shared_outlined, color: colorScheme.onSecondaryContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Accès demandé : ${widget.projectPath}',
                    style: Theme.of(
                      context,
                    ).textTheme.titleSmall?.copyWith(color: colorScheme.onSecondaryContainer),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(widget.reason),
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
