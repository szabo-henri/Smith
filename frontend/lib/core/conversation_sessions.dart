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
    final match =
        RegExp(r'^Henri\s*:\s*(.+)', dotAll: true).firstMatch(transcript);
    final text = (match?.group(1) ?? transcript).split('\n').first.trim();
    return text.length > 60 ? '${text.substring(0, 60)}…' : text;
  }
}

/// Groups [turns] by session, sorted most-recently-active session first
/// (and each session's own turns oldest first, reading order).
List<ConversationSession> groupConversationsBySession(
    List<ConversationTurn> turns) {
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

/// Date-based section a sidebar entry falls into, same buckets/thresholds as
/// Claude.ai's history list. Order here is display order (most recent
/// first).
enum DatePeriod { today, yesterday, last7Days, older }

String datePeriodLabel(DatePeriod period) => switch (period) {
      DatePeriod.today => "Aujourd'hui",
      DatePeriod.yesterday => 'Hier',
      DatePeriod.last7Days => '7 derniers jours',
      DatePeriod.older => 'Plus ancien',
    };

DatePeriod _periodFor(DateTime activityUtc, DateTime nowLocal) {
  final local = activityUtc.toLocal();
  final localDay = DateTime(local.year, local.month, local.day);
  final today = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
  final daysAgo = today.difference(localDay).inDays;
  if (daysAgo <= 0) return DatePeriod.today;
  if (daysAgo == 1) return DatePeriod.yesterday;
  if (daysAgo <= 7) return DatePeriod.last7Days;
  return DatePeriod.older;
}

/// Buckets [sessions] (expected already sorted most-recent-first, as
/// returned by [groupConversationsBySession]) into date sections, preserving
/// that relative order within each bucket. Empty buckets are omitted
/// entirely rather than shown with a "no conversations" placeholder.
List<(DatePeriod, List<ConversationSession>)> groupSessionsByDatePeriod(
  List<ConversationSession> sessions, {
  DateTime? now,
}) {
  final nowLocal = now ?? DateTime.now();
  final buckets = <DatePeriod, List<ConversationSession>>{};
  for (final session in sessions) {
    final period = _periodFor(session.lastActivityAt, nowLocal);
    (buckets[period] ??= []).add(session);
  }
  return [
    for (final period in DatePeriod.values)
      if (buckets[period] case final bucket?) (period, bucket),
  ];
}
