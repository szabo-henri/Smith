// Dart mirrors of the JSON shapes returned by the backend's Phase 3 memory
// endpoints (see `backend/src/jarvis_backend/api/memory.py`). Plain REST
// responses, decoded once by MemoryClient — unrelated to ChatEvent, which
// models the separate WebSocket chat protocol.

/// One run of `POST /memory/extract`. The backend only ever writes
/// `status` as `"running"`, `"success"`, or `"error"` (see
/// `memory/models.py`'s `create_extraction_run`/`finish_extraction_run`) —
/// there's no distinct "pending" wire value, so [isFinished] is simply
/// "not still running".
class ExtractionRun {
  ExtractionRun({
    required this.id,
    required this.status,
    required this.startedAt,
    this.finishedAt,
    required this.conversationsProcessed,
    required this.entitiesCreated,
    required this.entitiesUpdated,
    required this.relationsCreated,
    this.summary,
  });

  factory ExtractionRun.fromJson(Map<String, dynamic> json) {
    return ExtractionRun(
      id: json['id'] as int,
      status: json['status'] as String,
      startedAt: DateTime.parse(json['started_at'] as String),
      finishedAt: json['finished_at'] != null
          ? DateTime.parse(json['finished_at'] as String)
          : null,
      conversationsProcessed: json['conversations_processed'] as int,
      entitiesCreated: json['entities_created'] as int,
      entitiesUpdated: json['entities_updated'] as int,
      relationsCreated: json['relations_created'] as int,
      summary: json['summary'] as String?,
    );
  }

  final int id;
  final String status;
  final DateTime startedAt;
  final DateTime? finishedAt;
  final int conversationsProcessed;
  final int entitiesCreated;
  final int entitiesUpdated;
  final int relationsCreated;
  final String? summary;

  bool get isFinished => status == 'success' || status == 'error';
  bool get isSuccess => status == 'success';
}

/// One node of the knowledge graph. `type`/`relationType` below are open
/// strings on the backend (an intentionally-open enum — see
/// `docs/ARCHITECTURE.md`), not fixed Dart enums, so a type the backend
/// starts producing later doesn't require a frontend change to display.
class MemoryEntity {
  MemoryEntity({
    required this.id,
    required this.type,
    required this.name,
    required this.description,
    required this.createdAt,
    required this.lastUpdatedAt,
    required this.lastReinforcedAt,
  });

  factory MemoryEntity.fromJson(Map<String, dynamic> json) {
    return MemoryEntity(
      id: json['id'] as int,
      type: json['type'] as String,
      name: json['name'] as String,
      description: json['description'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      lastUpdatedAt: DateTime.parse(json['last_updated_at'] as String),
      lastReinforcedAt: DateTime.parse(json['last_reinforced_at'] as String),
    );
  }

  final int id;
  final String type;
  final String name;
  final String description;
  final DateTime createdAt;
  final DateTime lastUpdatedAt;
  final DateTime lastReinforcedAt;
}

/// One edge of the knowledge graph, linking two [MemoryEntity.id]s.
class MemoryRelation {
  MemoryRelation({
    required this.id,
    required this.fromEntityId,
    required this.toEntityId,
    required this.relationType,
    this.description,
    required this.createdAt,
    required this.lastReinforcedAt,
  });

  factory MemoryRelation.fromJson(Map<String, dynamic> json) {
    return MemoryRelation(
      id: json['id'] as int,
      fromEntityId: json['from_entity_id'] as int,
      toEntityId: json['to_entity_id'] as int,
      relationType: json['relation_type'] as String,
      description: json['description'] as String?,
      createdAt: DateTime.parse(json['created_at'] as String),
      lastReinforcedAt: DateTime.parse(json['last_reinforced_at'] as String),
    );
  }

  final int id;
  final int fromEntityId;
  final int toEntityId;
  final String relationType;
  final String? description;
  final DateTime createdAt;
  final DateTime lastReinforcedAt;
}

/// One recorded conversation *turn* — a single user/assistant exchange, not
/// a whole chat thread (see `docs/ARCHITECTURE.md`/`websocket.py`'s
/// `_schedule_conversation_recording`: one row per completed reply).
/// [sessionId] is what groups turns into what the sidebar shows as one
/// "conversation" — see `core/conversation_sessions.dart`.
class ConversationTurn {
  ConversationTurn({
    required this.id,
    required this.sessionId,
    required this.model,
    required this.startedAt,
    this.endedAt,
    required this.transcript,
  });

  factory ConversationTurn.fromJson(Map<String, dynamic> json) {
    return ConversationTurn(
      id: json['id'] as int,
      sessionId: json['session_id'] as String,
      model: json['model'] as String,
      startedAt: DateTime.parse(json['started_at'] as String),
      endedAt: json['ended_at'] != null ? DateTime.parse(json['ended_at'] as String) : null,
      transcript: json['transcript'] as String,
    );
  }

  final int id;
  final String sessionId;
  final String model;
  final DateTime startedAt;
  final DateTime? endedAt;
  final String transcript;
}
