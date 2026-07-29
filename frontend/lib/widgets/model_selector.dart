import 'package:flutter/material.dart';

import '../models/model_key.dart';
import '../theme/app_theme.dart';

/// Toggle between the two models, styled as a physical indicator light
/// rather than a filled segmented button: each option shows a small dot
/// that lights up amber when selected, dim gray otherwise — with a subtle
/// shadow only on the lit dot, never a permanent glow. The lit dot pulses
/// gently while a reply is streaming and stays static the rest of the
/// time, per the "no permanent animation" design constraint.
class ModelSelector extends StatelessWidget {
  const ModelSelector({
    super.key,
    required this.selected,
    required this.onChanged,
    this.isStreaming = false,
  });

  final ModelKey selected;
  final ValueChanged<ModelKey> onChanged;
  final bool isStreaming;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final key in ModelKey.values) ...[
          if (key != ModelKey.values.first) const SizedBox(width: 2),
          _ModelOption(
            modelKey: key,
            active: key == selected,
            pulsing: key == selected && isStreaming,
            onTap: () => onChanged(key),
          ),
        ],
      ],
    );
  }
}

class _ModelOption extends StatefulWidget {
  const _ModelOption({
    required this.modelKey,
    required this.active,
    required this.pulsing,
    required this.onTap,
  });

  final ModelKey modelKey;
  final bool active;
  final bool pulsing;
  final VoidCallback onTap;

  @override
  State<_ModelOption> createState() => _ModelOptionState();
}

class _ModelOptionState extends State<_ModelOption> with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _ModelOption oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  // Only actually ticks while pulsing — an idle dot is fully static, never
  // a background animation running for no visible reason.
  void _syncAnimation() {
    if (widget.pulsing) {
      if (!_pulseController.isAnimating) _pulseController.repeat(reverse: true);
    } else {
      _pulseController.stop();
      _pulseController.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.modelKey.modelLabel,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: widget.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedBuilder(
                  animation: _pulseController,
                  builder: (context, _) {
                    final pulseAlpha = widget.pulsing ? 0.55 + 0.45 * _pulseController.value : 1.0;
                    return Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: widget.active
                            ? AppTheme.accent.withValues(alpha: pulseAlpha)
                            : AppTheme.textMuted,
                        boxShadow: widget.active
                            ? [
                                BoxShadow(
                                  color: AppTheme.accent.withValues(alpha: 0.5 * pulseAlpha),
                                  blurRadius: 5,
                                  spreadRadius: 1,
                                ),
                              ]
                            : null,
                      ),
                    );
                  },
                ),
                const SizedBox(width: 6),
                Text(
                  widget.modelKey.displayName,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: widget.active ? FontWeight.w600 : FontWeight.w400,
                    color: widget.active ? AppTheme.textPrimary : AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
