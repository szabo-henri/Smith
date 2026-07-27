"""Read-only semantic access to the knowledge graph.

Not wired into the chat flow yet — Phase 3 only lays the foundation.
`get_relevant_entities` is meant to be called from a future prompt-building
step (websocket.py) to pull relevant graph context into a conversation.
"""

from pathlib import Path

from jarvis_backend.config import settings
from jarvis_backend.memory import vector_store
from jarvis_backend.memory.models import Entity, get_entity_by_id


def get_relevant_entities(
    topic: str,
    limit: int = 10,
    db_path: Path = settings.memory_db_path,
    persist_dir: Path = settings.chroma_persist_dir,
    collection_name: str = settings.chroma_entities_collection,
) -> list[Entity]:
    """The `limit` entities most semantically relevant to `topic`, most
    relevant first — a ChromaDB similarity search over entity embeddings,
    resolved back to full `Entity` rows from SQLite (the source of truth).

    Skips any id ChromaDB returns that no longer has a matching SQLite row
    rather than raising — the two stores are updated together by
    `extraction.py`, but this stays defensive against them drifting apart
    (e.g. a manually edited DB) instead of breaking the caller's context lookup.
    """
    entity_ids = vector_store.query_relevant_entity_ids(persist_dir, collection_name, topic, limit)

    entities = []
    for entity_id in entity_ids:
        entity = get_entity_by_id(db_path, entity_id)
        if entity is not None:
            entities.append(entity)
    return entities
