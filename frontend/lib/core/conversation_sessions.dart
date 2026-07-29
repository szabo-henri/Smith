// Groups flat conversation-turn rows (see memory_models.dart's
// ConversationTurn) into what the history sidebar shows as one entry per
// app session — the backend has no "conversation thread" concept of its
// own, only turns sharing a session_id.

import '../models/memory_models.dart';

/// One sidebar entry: every recorded turn sharing a `session_id`, i.e. one
/// app session's worth of exchanges.
class ConversationSession {
  ConversationSession({required this.sessionId, required this.turns});

  final String sessionId;

  /// Ordered oldest-first (chronological reading order within the session).
  final List<ConversationTurn> turns;

  DateTime get lastActivityAt => turns.last.startedAt;

  /// Short preview for the sidebar list, derived from the first turn's user
  /// line ("Henri : ..."). Falls back to the raw transcript if it doesn't
  /// match that shape — a stale/differently-formatted row must never crash
  /// the sidebar, just render a slightly less clean preview.
  String get preview {
    final transcript = turns.first.transcript;
    final match = RegExp(r'^Henri\s*:\s*(.+)', dotAll: true).firstMatch(transcript);
    final text = (match?.group(1) ?? transcript).split('\n').first.trim();
    return text.length > 60 ? '${text.substring(0, 60)}…' : text;
  }
}

/// Groups [turns] by session, sorted most-recently-active session first
/// (and each session's own turns oldest first, reading order).
List<ConversationSession> groupConversationsBySession(List<ConversationTurn> turns) {
  final bySession = <String, List<ConversationTurn>>{};
  for (final turn in turns) {
    (bySession[turn.sessionId] ??= []).add(turn);
  }

  final sessions = [
    for (final entry in bySession.entries)
      ConversationSession(
        sessionId: entry.key,
        turns: entry.value..sort((a, b) => a.id.compareTo(b.id)),
      ),
  ];
  sessions.sort((a, b) => b.lastActivityAt.compareTo(a.lastActivityAt));
  return sessions;
}
