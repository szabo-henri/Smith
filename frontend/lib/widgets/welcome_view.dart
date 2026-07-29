import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Sober centered greeting shown when no conversation is active yet — no
/// prompt suggestions or shortcuts, per the "atelier" redesign's minimal
/// home screen. [ChatScreen] places the input bar below this, separately.
class WelcomeView extends StatelessWidget {
  const WelcomeView({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Bonjour, Henri', style: AppTheme.textTheme.titleLarge),
          const SizedBox(height: 6),
          Text(
            'Sur quoi on travaille aujourd\'hui ?',
            style: AppTheme.textTheme.bodyMedium?.copyWith(color: AppTheme.textSecondary),
          ),
        ],
      ),
    );
  }
}
