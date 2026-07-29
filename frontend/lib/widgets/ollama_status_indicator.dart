import 'dart:async';

import 'package:flutter/material.dart';

import '../core/health_client.dart';
import '../theme/app_theme.dart';

/// Permanent, always-visible "voyant" in the header showing whether the
/// backend can currently reach Ollama — not just a one-time check at app
/// launch. Polls on an interval for as long as this widget is alive (i.e.
/// the whole session, since it lives in the AppBar) and never stops
/// silently: a failed check is a real status (disconnected), not a paused
/// indicator.
class OllamaStatusIndicator extends StatefulWidget {
  const OllamaStatusIndicator({super.key, this.client});

  /// Injectable so widget tests can supply a fake instead of hitting a real
  /// backend; defaults to a real [HealthClient] when omitted.
  final HealthClient? client;

  @override
  State<OllamaStatusIndicator> createState() => _OllamaStatusIndicatorState();
}

class _OllamaStatusIndicatorState extends State<OllamaStatusIndicator> {
  static const _pollInterval = Duration(seconds: 10);

  late final HealthClient _client = widget.client ?? HealthClient();
  OllamaStatus? _status;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _poll();
    _timer = Timer.periodic(_pollInterval, (_) => _poll());
  }

  Future<void> _poll() async {
    final status = await _client.checkStatus();
    if (mounted) setState(() => _status = status);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final connected = _status == OllamaStatus.connected;
    final label = switch (_status) {
      null => 'Ollama — vérification…',
      OllamaStatus.connected => 'Ollama connecté',
      OllamaStatus.disconnected => 'Ollama déconnecté',
    };
    final color = switch (_status) {
      null => AppTheme.textMuted,
      OllamaStatus.connected => AppTheme.statusOk,
      OllamaStatus.disconnected => AppTheme.alert,
    };

    return Tooltip(
      message: label,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('●',
              style: TextStyle(
                  fontFamily: AppTheme.monoFontFamily,
                  fontSize: 11,
                  color: color)),
          const SizedBox(width: 6),
          Text(
            connected ? 'ollama' : 'ollama --',
            style: AppTheme.textTheme.labelSmall?.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}
