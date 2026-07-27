from datetime import datetime, timezone

from jarvis_backend.memory import models, vector_store


def test_upsert_entity_creates_a_new_entity(tmp_path):
    db_path = tmp_path / "memory.db"

    entity, outcome = models.upsert_entity(db_path, "personne", "Henri", "Développe JARVIS.")

    assert outcome is models.UpsertOutcome.CREATED
    assert entity.name == "Henri"
    assert entity.type == "personne"
    assert entity.description == "Développe JARVIS."
    assert entity.created_at == entity.last_updated_at == entity.last_reinforced_at
    assert models.list_entity_history(db_path, entity.id) == []


def test_upsert_entity_with_changed_description_updates_and_logs_history(tmp_path):
    db_path = tmp_path / "memory.db"
    created, _ = models.upsert_entity(db_path, "projet", "JARVIS", "Assistant personnel.")

    t1 = datetime(2026, 7, 27, 10, 0, tzinfo=timezone.utc)
    updated, outcome = models.upsert_entity(
        db_path,
        "projet",
        "JARVIS",
        "Assistant personnel local-first, phase 3 en cours.",
        source_conversation_id=42,
        now=t1,
    )

    assert outcome is models.UpsertOutcome.UPDATED
    assert updated.id == created.id
    # The current row reflects the new description — never the old one...
    assert updated.description == "Assistant personnel local-first, phase 3 en cours."
    assert updated.last_updated_at == t1.isoformat()
    assert updated.last_reinforced_at == t1.isoformat()

    # ...but nothing is silently overwritten: the previous version is traced.
    history = models.list_entity_history(db_path, created.id)
    assert len(history) == 1
    assert history[0].previous_description == "Assistant personnel."
    assert history[0].new_description == "Assistant personnel local-first, phase 3 en cours."
    assert history[0].source_conversation_id == 42


def test_upsert_entity_with_same_description_only_reinforces(tmp_path):
    db_path = tmp_path / "memory.db"
    created, _ = models.upsert_entity(db_path, "outil", "qwen2.5-coder", "Modèle de chat rapide.")

    t1 = datetime(2026, 7, 27, 11, 0, tzinfo=timezone.utc)
    reinforced, outcome = models.upsert_entity(
        db_path, "outil", "qwen2.5-coder", "Modèle de chat rapide.", now=t1
    )

    assert outcome is models.UpsertOutcome.REINFORCED
    assert reinforced.description == "Modèle de chat rapide."
    # last_reinforced_at moves...
    assert reinforced.last_reinforced_at == t1.isoformat()
    # ...but last_updated_at does not, since the description itself didn't change.
    assert reinforced.last_updated_at == created.last_updated_at
    # A no-op reinforcement leaves nothing to trace — no history row.
    assert models.list_entity_history(db_path, created.id) == []


def test_upsert_entity_never_creates_duplicate_rows_for_same_name(tmp_path):
    db_path = tmp_path / "memory.db"
    models.upsert_entity(db_path, "projet", "JARVIS", "v1")
    models.upsert_entity(db_path, "projet", "JARVIS", "v2")
    models.upsert_entity(db_path, "projet", "JARVIS", "v3")

    entities = models.list_entities(db_path)
    assert len(entities) == 1
    assert entities[0].description == "v3"
    assert len(models.list_entity_history(db_path, entities[0].id)) == 2


def test_upsert_relation_creates_then_reinforces_and_updates(tmp_path):
    db_path = tmp_path / "memory.db"
    henri, _ = models.upsert_entity(db_path, "personne", "Henri", "...")
    jarvis, _ = models.upsert_entity(db_path, "projet", "JARVIS", "...")

    relation, outcome = models.upsert_relation(
        db_path, henri.id, jarvis.id, "travaille_sur", "Développe JARVIS en solo."
    )
    assert outcome is models.UpsertOutcome.CREATED

    _same, outcome = models.upsert_relation(
        db_path, henri.id, jarvis.id, "travaille_sur", "Développe JARVIS en solo."
    )
    assert outcome is models.UpsertOutcome.REINFORCED

    changed, outcome = models.upsert_relation(
        db_path, henri.id, jarvis.id, "travaille_sur", "Développe JARVIS, phase 3 en cours."
    )
    assert outcome is models.UpsertOutcome.UPDATED
    assert changed.id == relation.id
    assert changed.description == "Développe JARVIS, phase 3 en cours."

    assert len(models.list_relations(db_path)) == 1


def test_upsert_relation_distinguishes_by_relation_type(tmp_path):
    db_path = tmp_path / "memory.db"
    henri, _ = models.upsert_entity(db_path, "personne", "Henri", "...")
    jarvis, _ = models.upsert_entity(db_path, "projet", "JARVIS", "...")

    models.upsert_relation(db_path, henri.id, jarvis.id, "travaille_sur", "...")
    models.upsert_relation(db_path, henri.id, jarvis.id, "a_décidé", "A décidé de l'architecture.")

    assert len(models.list_relations(db_path)) == 2


def test_record_and_fetch_conversations_since(tmp_path):
    db_path = tmp_path / "memory.db"
    early = datetime(2026, 7, 20, 9, 0, tzinfo=timezone.utc)
    later = datetime(2026, 7, 27, 9, 0, tzinfo=timezone.utc)

    models.record_conversation(db_path, "session-1", "user: bonjour", "qwen2.5-coder:14b", started_at=early)
    models.record_conversation(
        db_path, "session-2", "user: statut du projet ?", "qwen2.5-coder:14b", started_at=later
    )

    assert len(models.get_conversations_since(db_path, None)) == 2

    cutoff = datetime(2026, 7, 25, 0, 0, tzinfo=timezone.utc)
    since_cutoff = models.get_conversations_since(db_path, cutoff)
    assert len(since_cutoff) == 1
    assert since_cutoff[0].session_id == "session-2"


def test_extraction_run_lifecycle(tmp_path):
    db_path = tmp_path / "memory.db"
    run = models.create_extraction_run(db_path)
    assert run.status == "running"
    assert run.finished_at is None
    assert models.get_last_successful_extraction_run(db_path) is None

    finished = models.finish_extraction_run(
        db_path,
        run.id,
        status="success",
        conversations_processed=3,
        entities_created=2,
        entities_updated=1,
        relations_created=1,
        summary="2 nouvelles entités, 1 mise à jour.",
    )

    assert finished.status == "success"
    assert finished.finished_at is not None
    assert finished.summary == "2 nouvelles entités, 1 mise à jour."

    last_success = models.get_last_successful_extraction_run(db_path)
    assert last_success is not None
    assert last_success.id == run.id


def test_only_successful_runs_count_as_last_successful(tmp_path):
    db_path = tmp_path / "memory.db"
    failed_run = models.create_extraction_run(db_path)
    models.finish_extraction_run(
        db_path,
        failed_run.id,
        status="error",
        conversations_processed=0,
        entities_created=0,
        entities_updated=0,
        relations_created=0,
        summary="Échec.",
    )

    assert models.get_last_successful_extraction_run(db_path) is None


def test_reset_memory_empties_all_tables_and_the_chroma_collection(tmp_path):
    db_path = tmp_path / "memory.db"
    persist_dir = tmp_path / "chroma"
    collection_name = "test_reset"

    henri, _ = models.upsert_entity(db_path, "personne", "Henri", "v1")
    models.upsert_entity(db_path, "personne", "Henri", "v2")  # populates entity_history
    jarvis, _ = models.upsert_entity(db_path, "projet", "JARVIS", "...")
    models.upsert_relation(db_path, henri.id, jarvis.id, "travaille_sur", "...")
    models.record_conversation(db_path, "s1", "transcript de test", "qwen2.5-coder:14b")
    run = models.create_extraction_run(db_path)
    models.finish_extraction_run(
        db_path,
        run.id,
        status="success",
        conversations_processed=1,
        entities_created=2,
        entities_updated=0,
        relations_created=1,
        summary="...",
    )
    vector_store.upsert_entity_embedding(persist_dir, collection_name, henri)

    # Sanity check: everything is actually populated before the reset.
    assert models.list_entities(db_path)
    assert models.list_relations(db_path)
    assert models.list_entity_history(db_path, henri.id)
    assert models.get_conversations_since(db_path, None)
    assert models.get_extraction_run(db_path, run.id) is not None
    assert vector_store.get_collection(persist_dir, collection_name).count() == 1

    models.reset_memory(db_path, persist_dir, collection_name)

    assert models.list_entities(db_path) == []
    assert models.list_relations(db_path) == []
    assert models.list_entity_history(db_path, henri.id) == []
    assert models.get_conversations_since(db_path, None) == []
    assert models.get_extraction_run(db_path, run.id) is None
    assert vector_store.get_collection(persist_dir, collection_name).count() == 0


def test_reset_memory_is_safe_when_nothing_exists_yet(tmp_path):
    db_path = tmp_path / "memory.db"
    persist_dir = tmp_path / "chroma"

    # No prior create_extraction_run/upsert_entity/etc — the DB file and the
    # Chroma collection may not even exist on disk yet. Must not raise.
    models.reset_memory(db_path, persist_dir, "test_reset_empty")

    assert models.list_entities(db_path) == []
