import 'package:flutter/material.dart';

import '../models/model_key.dart';
import '../theme/app_theme.dart';

/// Shown after a `{"type": "suggestion", ...}` frame arrives. Purely
/// informative: the model only switches if the user taps "Passer à …" —
/// dismissing or ignoring it changes nothing. Styled deliberately lighter
/// (thin border, muted icon) than [ConsentCard] — a model-quality nudge is
/// a soft suggestion, not a decision with real consequences, so it must
/// never carry the same visual weight as a real access request.
class SuggestionCard extends StatelessWidget {
  const SuggestionCard({
    super.key,
    required this.suggestedModel,
    required this.reason,
    required this.onAccept,
    required this.onDismiss,
  });

  final ModelKey suggestedModel;
  final String reason;
  final VoidCallback onAccept;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      color: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: AppTheme.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text('○',
                    style: AppTheme.textTheme.bodyMedium
                        ?.copyWith(color: AppTheme.textSecondary)),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(reason, style: AppTheme.textTheme.bodyMedium)),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: onDismiss, child: const Text('Ignorer')),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: onAccept,
                  child: Text('Passer à ${suggestedModel.modelLabel}'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
