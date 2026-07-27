"""Thin wrapper around the ChromaDB collection used for semantic entity
lookup — one embedding per entity, keyed by its SQLite id, text built from
`name` + `description`. Kept separate from memory/models.py (the source of
truth) because Chroma is a derived index: it can always be rebuilt from
`entities`, never the other way around.
"""

from pathlib import Path

import chromadb
from chromadb.api.models.Collection import Collection
from chromadb.errors import NotFoundError

from jarvis_backend.memory.models import Entity


def get_collection(persist_dir: Path, collection_name: str) -> Collection:
    persist_dir.mkdir(parents=True, exist_ok=True)
    client = chromadb.PersistentClient(path=str(persist_dir))
    return client.get_or_create_collection(name=collection_name)


def reset_collection(persist_dir: Path, collection_name: str) -> None:
    """Empties the collection — development/reset tool (see
    memory/models.py's `reset_memory`), not something the extraction
    pipeline itself ever calls. Chroma has no bulk "delete all documents"
    primitive, so this drops the collection outright and recreates it
    empty; a collection that doesn't exist yet (e.g. reset before any
    extraction has ever run) is not an error.
    """
    persist_dir.mkdir(parents=True, exist_ok=True)
    client = chromadb.PersistentClient(path=str(persist_dir))
    try:
        client.delete_collection(name=collection_name)
    except NotFoundError:
        pass
    client.get_or_create_collection(name=collection_name)


def upsert_entity_embedding(persist_dir: Path, collection_name: str, entity: Entity) -> None:
    """(Re)indexes one entity. Safe to call for both a newly created entity
    and one whose description just changed — `upsert` replaces any existing
    vector for this id, matching how `entities.description` itself is the
    current-state row (the history lives in SQL, not here).
    """
    collection = get_collection(persist_dir, collection_name)
    collection.upsert(
        ids=[str(entity.id)],
        documents=[f"{entity.name}: {entity.description}"],
        metadatas=[{"name": entity.name, "type": entity.type}],
    )


def query_relevant_entity_ids(
    persist_dir: Path, collection_name: str, topic: str, limit: int
) -> list[int]:
    """Entity ids ranked by semantic relevance to `topic`, most relevant
    first. Empty if the collection has nothing indexed yet.
    """
    collection = get_collection(persist_dir, collection_name)
    count = collection.count()
    if count == 0:
        return []

    results = collection.query(query_texts=[topic], n_results=min(limit, count))
    return [int(entity_id) for entity_id in results["ids"][0]]
