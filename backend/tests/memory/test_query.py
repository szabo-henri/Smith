import sqlite3

from jarvis_backend.memory import models, query, vector_store


def _seed_entity(db_path, persist_dir, collection, entity_type, name, description):
    entity, _outcome = models.upsert_entity(db_path, entity_type, name, description)
    vector_store.upsert_entity_embedding(persist_dir, collection, entity)
    return entity


def test_get_relevant_entities_ranks_by_semantic_similarity(tmp_path):
    db_path = tmp_path / "memory.db"
    persist_dir = tmp_path / "chroma"
    collection = "test_entities"

    _seed_entity(
        db_path, persist_dir, collection, "outil", "qwen2.5-coder",
        "Modèle Ollama utilisé pour le chat rapide et l'extraction de mémoire.",
    )
    _seed_entity(
        db_path, persist_dir, collection, "personne", "Henri",
        "Développe JARVIS seul, aime la randonnée le week-end.",
    )
    _seed_entity(
        db_path, persist_dir, collection, "projet", "JARVIS",
        "Assistant personnel local-first en Python et Flutter.",
    )

    results = query.get_relevant_entities(
        "quel modèle Ollama est utilisé pour le chat ?",
        limit=2,
        db_path=db_path,
        persist_dir=persist_dir,
        collection_name=collection,
    )

    names = [entity.name for entity in results]
    assert len(names) == 2
    # The tool entity, whose description is literally about the topic, must
    # rank at least as relevant as anything else in a 2-result query.
    assert "qwen2.5-coder" in names


def test_get_relevant_entities_returns_empty_list_for_empty_collection(tmp_path):
    db_path = tmp_path / "memory.db"
    persist_dir = tmp_path / "chroma"
    collection = "test_entities_empty"

    results = query.get_relevant_entities(
        "n'importe quel sujet",
        db_path=db_path,
        persist_dir=persist_dir,
        collection_name=collection,
    )

    assert results == []


def test_get_relevant_entities_skips_ids_missing_from_sql(tmp_path):
    # Defensive case: an id ChromaDB knows about but that no longer has a
    # matching SQLite row (e.g. the two stores drifted) must be skipped
    # rather than raising.
    db_path = tmp_path / "memory.db"
    persist_dir = tmp_path / "chroma"
    collection = "test_entities_drift"

    entity = _seed_entity(db_path, persist_dir, collection, "concept", "Sujet fantôme", "Une entité orpheline.")

    conn = sqlite3.connect(db_path)
    try:
        conn.execute("DELETE FROM entities WHERE id = ?", (entity.id,))
        conn.commit()
    finally:
        conn.close()

    results = query.get_relevant_entities(
        "sujet fantôme",
        db_path=db_path,
        persist_dir=persist_dir,
        collection_name=collection,
    )

    assert results == []
