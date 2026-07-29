import 'package:flutter/material.dart';

import '../models/model_key.dart';
import '../theme/app_theme.dart';

/// Toggle between the two models, styled as ASCII indicator glyphs rather
/// than a filled segmented button or round dot: `■` (filled) marks the
/// active model, `□` (hollow) the inactive one — square glyphs, square hit
/// areas, no glow/shadow. (Not `▮`/`▯`: JetBrains Mono has no glyphs for
/// those code points and silently tofu-boxes them — verified via
/// fontTools' cmap before picking `■`/`□` instead.) The active glyph pulses
/// gently while a reply is streaming and stays static the rest of the time,
/// per the "no permanent animation" design constraint.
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

class _ModelOptionState extends State<_ModelOption>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900));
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
          onTap: widget.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedBuilder(
                  animation: _pulseController,
                  builder: (context, _) {
                    final pulseAlpha = widget.pulsing
                        ? 0.55 + 0.45 * _pulseController.value
                        : 1.0;
                    return Text(
                      widget.active ? '■' : '□',
                      style: TextStyle(
                        fontFamily: AppTheme.monoFontFamily,
                        fontSize: 13,
                        color: widget.active
                            ? AppTheme.accent.withValues(alpha: pulseAlpha)
                            : AppTheme.textMuted,
                      ),
                    );
                  },
                ),
                const SizedBox(width: 6),
                Text(
                  widget.modelKey.displayName,
                  style: TextStyle(
                    fontFamily: AppTheme.monoFontFamily,
                    fontSize: 13,
                    fontWeight:
                        widget.active ? FontWeight.w600 : FontWeight.w400,
                    color: widget.active
                        ? AppTheme.textPrimary
                        : AppTheme.textSecondary,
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
