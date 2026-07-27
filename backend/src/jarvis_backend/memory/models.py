"""SQLite-backed storage for the Phase 3 knowledge graph.

Raw sqlite3, no ORM — mirrors actions/audit.py's `_connect` +
`CREATE TABLE IF NOT EXISTS` pattern rather than introducing a second
DB-access style (e.g. SQLAlchemy) for a single extra database.

Core invariant: nothing is ever silently overwritten. Updating an existing
entity's description always appends the previous value to `entity_history`
first — `entities` reflects the current state, `entity_history` the full
trail. See `upsert_entity`.
"""

import sqlite3
from dataclasses import dataclass
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path

from jarvis_backend.config import settings

DEFAULT_DB_PATH = settings.memory_db_path


def _now_iso(now: datetime | None) -> str:
    return (now or datetime.now(tz=timezone.utc)).isoformat()


def _connect(db_path: Path) -> sqlite3.Connection:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(db_path)
    conn.execute("PRAGMA foreign_keys = ON")
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS entities (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            type TEXT NOT NULL,
            name TEXT NOT NULL UNIQUE,
            description TEXT NOT NULL,
            created_at TEXT NOT NULL,
            last_updated_at TEXT NOT NULL,
            last_reinforced_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS relations (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            from_entity_id INTEGER NOT NULL REFERENCES entities(id),
            to_entity_id INTEGER NOT NULL REFERENCES entities(id),
            relation_type TEXT NOT NULL,
            description TEXT,
            created_at TEXT NOT NULL,
            last_reinforced_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS entity_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            entity_id INTEGER NOT NULL REFERENCES entities(id),
            previous_description TEXT NOT NULL,
            new_description TEXT NOT NULL,
            changed_at TEXT NOT NULL,
            source_conversation_id INTEGER
        );

        CREATE TABLE IF NOT EXISTS extraction_runs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            started_at TEXT NOT NULL,
            finished_at TEXT,
            conversations_processed INTEGER NOT NULL DEFAULT 0,
            entities_created INTEGER NOT NULL DEFAULT 0,
            entities_updated INTEGER NOT NULL DEFAULT 0,
            relations_created INTEGER NOT NULL DEFAULT 0,
            status TEXT NOT NULL,
            summary TEXT
        );

        -- Batch extraction's input, written by websocket.py's
        -- _schedule_conversation_recording — one row per completed turn's
        -- final, user-visible exchange (never the intermediate tool-calling
        -- rounds; see that function's docstring).
        CREATE TABLE IF NOT EXISTS conversations (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id TEXT NOT NULL,
            model TEXT NOT NULL,
            started_at TEXT NOT NULL,
            ended_at TEXT,
            transcript TEXT NOT NULL
        );
        """
    )
    return conn


class UpsertOutcome(str, Enum):
    """What `upsert_entity`/`upsert_relation` actually did."""

    CREATED = "created"
    UPDATED = "updated"  # existing row, description text changed
    REINFORCED = "reinforced"  # existing row, same description — only last_reinforced_at moved


@dataclass
class Entity:
    id: int
    type: str
    name: str
    description: str
    created_at: str
    last_updated_at: str
    last_reinforced_at: str


@dataclass
class Relation:
    id: int
    from_entity_id: int
    to_entity_id: int
    relation_type: str
    description: str | None
    created_at: str
    last_reinforced_at: str


@dataclass
class EntityHistoryRecord:
    id: int
    entity_id: int
    previous_description: str
    new_description: str
    changed_at: str
    source_conversation_id: int | None


@dataclass
class ExtractionRun:
    id: int
    started_at: str
    finished_at: str | None
    conversations_processed: int
    entities_created: int
    entities_updated: int
    relations_created: int
    status: str
    summary: str | None


@dataclass
class Conversation:
    id: int
    session_id: str
    model: str
    started_at: str
    ended_at: str | None
    transcript: str


def _entity_from_row(row: tuple) -> Entity:
    return Entity(*row)


def _relation_from_row(row: tuple) -> Relation:
    return Relation(*row)


def _run_from_row(row: tuple) -> ExtractionRun:
    return ExtractionRun(*row)


def _conversation_from_row(row: tuple) -> Conversation:
    return Conversation(*row)


_ENTITY_COLUMNS = "id, type, name, description, created_at, last_updated_at, last_reinforced_at"
_RELATION_COLUMNS = "id, from_entity_id, to_entity_id, relation_type, description, created_at, last_reinforced_at"
_RUN_COLUMNS = (
    "id, started_at, finished_at, conversations_processed, entities_created, "
    "entities_updated, relations_created, status, summary"
)
_CONVERSATION_COLUMNS = "id, session_id, model, started_at, ended_at, transcript"


def get_entity_by_id(db_path: Path, entity_id: int) -> Entity | None:
    conn = _connect(db_path)
    try:
        row = conn.execute(
            f"SELECT {_ENTITY_COLUMNS} FROM entities WHERE id = ?", (entity_id,)
        ).fetchone()
        return _entity_from_row(row) if row else None
    finally:
        conn.close()


def get_entity_by_name(db_path: Path, name: str) -> Entity | None:
    conn = _connect(db_path)
    try:
        row = conn.execute(
            f"SELECT {_ENTITY_COLUMNS} FROM entities WHERE name = ?", (name,)
        ).fetchone()
        return _entity_from_row(row) if row else None
    finally:
        conn.close()


def list_entities(db_path: Path) -> list[Entity]:
    conn = _connect(db_path)
    try:
        rows = conn.execute(f"SELECT {_ENTITY_COLUMNS} FROM entities ORDER BY id").fetchall()
        return [_entity_from_row(row) for row in rows]
    finally:
        conn.close()


def list_relations(db_path: Path) -> list[Relation]:
    conn = _connect(db_path)
    try:
        rows = conn.execute(f"SELECT {_RELATION_COLUMNS} FROM relations ORDER BY id").fetchall()
        return [_relation_from_row(row) for row in rows]
    finally:
        conn.close()


def list_entity_history(db_path: Path, entity_id: int) -> list[EntityHistoryRecord]:
    conn = _connect(db_path)
    try:
        rows = conn.execute(
            "SELECT id, entity_id, previous_description, new_description, changed_at, "
            "source_conversation_id FROM entity_history WHERE entity_id = ? ORDER BY id",
            (entity_id,),
        ).fetchall()
        return [EntityHistoryRecord(*row) for row in rows]
    finally:
        conn.close()


def upsert_entity(
    db_path: Path,
    entity_type: str,
    name: str,
    description: str,
    source_conversation_id: int | None = None,
    now: datetime | None = None,
) -> tuple[Entity, UpsertOutcome]:
    """Creates a new entity, or reconciles with an existing one of the same
    `name`.

    If the entity already exists:
    - and the new description differs, the *previous* description is
      appended to `entity_history` (never dropped) before `entities` is
      updated to the new one — outcome UPDATED.
    - and the description is identical (a plain reinforcement — the same
      fact mentioned again), only `last_reinforced_at` moves; nothing is
      overwritten and no history row is written, since there's nothing new
      to preserve — outcome REINFORCED.

    `entity_type` is not currently updated in place if it disagrees with an
    existing row — extraction should already be consistent about a given
    name's type, and silently reclassifying an entity is its own kind of
    silent overwrite.
    """
    now_iso = _now_iso(now)
    conn = _connect(db_path)
    try:
        row = conn.execute(
            "SELECT id, description FROM entities WHERE name = ?", (name,)
        ).fetchone()

        if row is None:
            cursor = conn.execute(
                "INSERT INTO entities (type, name, description, created_at, last_updated_at, "
                "last_reinforced_at) VALUES (?, ?, ?, ?, ?, ?)",
                (entity_type, name, description, now_iso, now_iso, now_iso),
            )
            conn.commit()
            entity = _entity_from_row(
                conn.execute(
                    f"SELECT {_ENTITY_COLUMNS} FROM entities WHERE id = ?", (cursor.lastrowid,)
                ).fetchone()
            )
            return entity, UpsertOutcome.CREATED

        entity_id, previous_description = row

        if description == previous_description:
            conn.execute(
                "UPDATE entities SET last_reinforced_at = ? WHERE id = ?", (now_iso, entity_id)
            )
            conn.commit()
            outcome = UpsertOutcome.REINFORCED
        else:
            conn.execute(
                "INSERT INTO entity_history (entity_id, previous_description, new_description, "
                "changed_at, source_conversation_id) VALUES (?, ?, ?, ?, ?)",
                (entity_id, previous_description, description, now_iso, source_conversation_id),
            )
            conn.execute(
                "UPDATE entities SET description = ?, last_updated_at = ?, last_reinforced_at = ? "
                "WHERE id = ?",
                (description, now_iso, now_iso, entity_id),
            )
            conn.commit()
            outcome = UpsertOutcome.UPDATED

        entity = _entity_from_row(
            conn.execute(
                f"SELECT {_ENTITY_COLUMNS} FROM entities WHERE id = ?", (entity_id,)
            ).fetchone()
        )
        return entity, outcome
    finally:
        conn.close()


def upsert_relation(
    db_path: Path,
    from_entity_id: int,
    to_entity_id: int,
    relation_type: str,
    description: str | None,
    now: datetime | None = None,
) -> tuple[Relation, UpsertOutcome]:
    """Same reconciliation idea as `upsert_entity`, keyed on the
    (from, to, relation_type) triple rather than a name. Relations don't get
    a history table of their own — only entity descriptions are the kind of
    evolving narrative Phase 3 asks to trace; a relation's own description is
    just replaced when it's re-extracted with different wording, same as
    `entity_type` above.
    """
    now_iso = _now_iso(now)
    conn = _connect(db_path)
    try:
        row = conn.execute(
            "SELECT id, description FROM relations WHERE from_entity_id = ? AND to_entity_id = ? "
            "AND relation_type = ?",
            (from_entity_id, to_entity_id, relation_type),
        ).fetchone()

        if row is None:
            cursor = conn.execute(
                "INSERT INTO relations (from_entity_id, to_entity_id, relation_type, description, "
                "created_at, last_reinforced_at) VALUES (?, ?, ?, ?, ?, ?)",
                (from_entity_id, to_entity_id, relation_type, description, now_iso, now_iso),
            )
            conn.commit()
            relation = _relation_from_row(
                conn.execute(
                    f"SELECT {_RELATION_COLUMNS} FROM relations WHERE id = ?", (cursor.lastrowid,)
                ).fetchone()
            )
            return relation, UpsertOutcome.CREATED

        relation_id, previous_description = row
        outcome = UpsertOutcome.REINFORCED if description == previous_description else UpsertOutcome.UPDATED
        conn.execute(
            "UPDATE relations SET description = ?, last_reinforced_at = ? WHERE id = ?",
            (description, now_iso, relation_id),
        )
        conn.commit()
        relation = _relation_from_row(
            conn.execute(
                f"SELECT {_RELATION_COLUMNS} FROM relations WHERE id = ?", (relation_id,)
            ).fetchone()
        )
        return relation, outcome
    finally:
        conn.close()


def record_conversation(
    db_path: Path,
    session_id: str,
    transcript: str,
    model: str,
    started_at: datetime | None = None,
    ended_at: datetime | None = None,
) -> Conversation:
    """Persists one completed turn's user/assistant exchange for later batch
    extraction. Called from api/websocket.py's
    `_schedule_conversation_recording` once a turn's final, user-visible
    answer has finished streaming.
    """
    conn = _connect(db_path)
    try:
        cursor = conn.execute(
            "INSERT INTO conversations (session_id, model, started_at, ended_at, transcript) "
            "VALUES (?, ?, ?, ?, ?)",
            (
                session_id,
                model,
                _now_iso(started_at),
                ended_at.isoformat() if ended_at else None,
                transcript,
            ),
        )
        conn.commit()
        return _conversation_from_row(
            conn.execute(
                f"SELECT {_CONVERSATION_COLUMNS} FROM conversations WHERE id = ?",
                (cursor.lastrowid,),
            ).fetchone()
        )
    finally:
        conn.close()


def get_conversations_since(db_path: Path, since: datetime | None) -> list[Conversation]:
    """All conversations started after `since` (ISO-8601 string comparison,
    valid since every timestamp here is written by `_now_iso` in the same
    UTC-aware format), or every conversation on record if `since` is None —
    i.e. there's no prior successful extraction run yet.
    """
    conn = _connect(db_path)
    try:
        if since is None:
            rows = conn.execute(
                f"SELECT {_CONVERSATION_COLUMNS} FROM conversations ORDER BY id"
            ).fetchall()
        else:
            rows = conn.execute(
                f"SELECT {_CONVERSATION_COLUMNS} FROM conversations WHERE started_at > ? ORDER BY id",
                (since.isoformat(),),
            ).fetchall()
        return [_conversation_from_row(row) for row in rows]
    finally:
        conn.close()


def create_extraction_run(db_path: Path, now: datetime | None = None) -> ExtractionRun:
    now_iso = _now_iso(now)
    conn = _connect(db_path)
    try:
        cursor = conn.execute(
            "INSERT INTO extraction_runs (started_at, status) VALUES (?, ?)",
            (now_iso, "running"),
        )
        conn.commit()
        return _run_from_row(
            conn.execute(
                f"SELECT {_RUN_COLUMNS} FROM extraction_runs WHERE id = ?", (cursor.lastrowid,)
            ).fetchone()
        )
    finally:
        conn.close()


def finish_extraction_run(
    db_path: Path,
    run_id: int,
    *,
    status: str,
    conversations_processed: int,
    entities_created: int,
    entities_updated: int,
    relations_created: int,
    summary: str | None,
    now: datetime | None = None,
) -> ExtractionRun:
    now_iso = _now_iso(now)
    conn = _connect(db_path)
    try:
        conn.execute(
            "UPDATE extraction_runs SET finished_at = ?, status = ?, conversations_processed = ?, "
            "entities_created = ?, entities_updated = ?, relations_created = ?, summary = ? "
            "WHERE id = ?",
            (
                now_iso,
                status,
                conversations_processed,
                entities_created,
                entities_updated,
                relations_created,
                summary,
                run_id,
            ),
        )
        conn.commit()
        return _run_from_row(
            conn.execute(
                f"SELECT {_RUN_COLUMNS} FROM extraction_runs WHERE id = ?", (run_id,)
            ).fetchone()
        )
    finally:
        conn.close()


def get_extraction_run(db_path: Path, run_id: int) -> ExtractionRun | None:
    conn = _connect(db_path)
    try:
        row = conn.execute(
            f"SELECT {_RUN_COLUMNS} FROM extraction_runs WHERE id = ?", (run_id,)
        ).fetchone()
        return _run_from_row(row) if row else None
    finally:
        conn.close()


def get_last_successful_extraction_run(db_path: Path) -> ExtractionRun | None:
    conn = _connect(db_path)
    try:
        row = conn.execute(
            f"SELECT {_RUN_COLUMNS} FROM extraction_runs WHERE status = 'success' "
            "ORDER BY finished_at DESC LIMIT 1"
        ).fetchone()
        return _run_from_row(row) if row else None
    finally:
        conn.close()


def reset_memory(db_path: Path, persist_dir: Path, collection_name: str) -> None:
    """Wipes the entire knowledge graph: all 5 SQLite tables and the
    ChromaDB entity-embeddings collection.

    Development/reset tool, reusable any time Phase 3 needs a clean slate
    after test or exploration data — not something the extraction pipeline
    itself ever calls. No confirmation gate here; that belongs at the
    caller (see api/memory.py's POST /memory/reset, which requires an
    explicit {"confirm": true} body). Irreversible: nothing is archived
    before deletion, unlike `upsert_entity`'s history-preserving updates —
    a reset is meant to actually get rid of the test data, not trace it.

    Deletes `entity_history` and `relations` before `entities` since both
    reference it by foreign key (PRAGMA foreign_keys = ON in `_connect`).
    """
    conn = _connect(db_path)
    try:
        conn.executescript(
            """
            DELETE FROM entity_history;
            DELETE FROM relations;
            DELETE FROM entities;
            DELETE FROM extraction_runs;
            DELETE FROM conversations;
            """
        )
        conn.commit()
    finally:
        conn.close()

    # Local import: vector_store.py imports Entity from this module, so a
    # module-level import here would be a circular import. Safe at call
    # time, since by then both modules are already fully loaded.
    from jarvis_backend.memory import vector_store

    vector_store.reset_collection(persist_dir, collection_name)
