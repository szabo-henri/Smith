import 'package:flutter/material.dart';

import '../core/conversation_sessions.dart';
import '../core/memory_client.dart';
import '../theme/app_theme.dart';

/// Collapsible history drawer — closed by default, opened via the hamburger
/// icon in the chat screen's AppBar. Lists past conversations (grouped by
/// session, most recent first) and a "nouvelle conversation" action.
///
/// On "resuming" a past conversation: the backend has no mechanism to
/// re-seed a *new* WebSocket connection's message history, so selecting an
/// entry here only restores its messages for display in [ChatScreen] — the
/// model itself has no memory of that earlier exchange the moment a new
/// message is sent from it (see ChatScreen's own doc for how that's
/// surfaced to the user rather than silently pretending otherwise).
class ConversationSidebar extends StatefulWidget {
  const ConversationSidebar({
    super.key,
    required this.client,
    required this.onSelectSession,
    required this.onNewConversation,
  });

  final MemoryClient client;
  final ValueChanged<ConversationSession> onSelectSession;
  final VoidCallback onNewConversation;

  @override
  State<ConversationSidebar> createState() => _ConversationSidebarState();
}

class _ConversationSidebarState extends State<ConversationSidebar> {
  List<ConversationSession>? _sessions;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final turns = await widget.client.getConversations();
      if (!mounted) return;
      setState(() => _sessions = groupConversationsBySession(turns));
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Impossible de charger l\'historique.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Drawer(
      backgroundColor: AppTheme.surface,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: OutlinedButton(
                onPressed: widget.onNewConversation,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.textPrimary,
                  side: const BorderSide(color: AppTheme.borderStrong),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.zero),
                ),
                child: const Text('+ nouvelle conversation'),
              ),
            ),
            const Divider(height: 1),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(_error!,
              style: AppTheme.textTheme.bodySmall, textAlign: TextAlign.center),
        ),
      );
    }
    final sessions = _sessions;
    if (sessions == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (sessions.isEmpty) {
      return Center(
        child: Text(
          'Aucune conversation pour le moment.',
          style: AppTheme.textTheme.bodySmall,
          textAlign: TextAlign.center,
        ),
      );
    }
    final groups = groupSessionsByDatePeriod(sessions);
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: groups.length,
      itemBuilder: (context, index) {
        final (period, groupSessions) = groups[index];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Text(
                datePeriodLabel(period).toUpperCase(),
                style:
                    AppTheme.textTheme.labelSmall?.copyWith(letterSpacing: 1.0),
              ),
            ),
            for (final session in groupSessions)
              ListTile(
                onTap: () => widget.onSelectSession(session),
                title: Text(
                  session.preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.textTheme.bodyMedium,
                ),
                subtitle: Text(_formatTimestamp(session.lastActivityAt),
                    style: AppTheme.textTheme.labelSmall),
              ),
          ],
        );
      },
    );
  }
}

String _formatTimestamp(DateTime utc) {
  final local = utc.toLocal();
  final now = DateTime.now();
  final sameDay = local.year == now.year &&
      local.month == now.month &&
      local.day == now.day;
  final time =
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  if (sameDay) return "Aujourd'hui · $time";
  final day = local.day.toString().padLeft(2, '0');
  final month = local.month.toString().padLeft(2, '0');
  return '$day/$month · $time';
}
