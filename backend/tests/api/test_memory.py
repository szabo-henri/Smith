from jarvis_backend.api import memory as memory_api
from jarvis_backend.memory import models


async def test_extract_endpoint_returns_run_id_immediately_and_status_reflects_completion(
    client, monkeypatch, tmp_path
):
    db_path = tmp_path / "memory.db"
    monkeypatch.setattr(models, "DEFAULT_DB_PATH", db_path)

    # Never let the background task reach a real Ollama or the production
    # DB path — stub the pipeline itself, same idea as test_extraction.py's
    # mocking of the Ollama call, just one layer further out.
    async def fake_run_extraction(run_id):
        return models.finish_extraction_run(
            db_path,
            run_id,
            status="success",
            conversations_processed=0,
            entities_created=0,
            entities_updated=0,
            relations_created=0,
            summary="Aucune nouvelle conversation à traiter depuis le dernier run.",
        )

    monkeypatch.setattr(memory_api.extraction, "run_extraction", fake_run_extraction)

    response = await client.post("/memory/extract")
    assert response.status_code == 200
    run_id = response.json()["run_id"]
    assert isinstance(run_id, int)

    status_response = await client.get(f"/memory/extract/{run_id}")
    assert status_response.status_code == 200
    body = status_response.json()
    assert body["id"] == run_id
    assert body["status"] == "success"
    assert body["summary"] == "Aucune nouvelle conversation à traiter depuis le dernier run."


async def test_extract_status_for_unknown_run_id_is_404(client, monkeypatch, tmp_path):
    monkeypatch.setattr(models, "DEFAULT_DB_PATH", tmp_path / "memory.db")

    response = await client.get("/memory/extract/999999")
    assert response.status_code == 404


async def test_entities_and_relations_endpoints_list_seeded_data(client, monkeypatch, tmp_path):
    db_path = tmp_path / "memory.db"
    monkeypatch.setattr(models, "DEFAULT_DB_PATH", db_path)

    henri, _ = models.upsert_entity(db_path, "personne", "Henri", "...")
    jarvis, _ = models.upsert_entity(db_path, "projet", "JARVIS", "...")
    models.upsert_relation(db_path, henri.id, jarvis.id, "travaille_sur", "...")

    entities_response = await client.get("/memory/entities")
    assert entities_response.status_code == 200
    names = {e["name"] for e in entities_response.json()}
    assert names == {"Henri", "JARVIS"}

    relations_response = await client.get("/memory/relations")
    assert relations_response.status_code == 200
    relations = relations_response.json()
    assert len(relations) == 1
    assert relations[0]["relation_type"] == "travaille_sur"


async def test_conversations_endpoint_lists_recorded_turns_oldest_first(client, monkeypatch, tmp_path):
    db_path = tmp_path / "memory.db"
    monkeypatch.setattr(models, "DEFAULT_DB_PATH", db_path)

    models.record_conversation(db_path, "session-a", "Henri : Salut.\nNemo : Bonjour !", "qwen2.5-coder:14b")
    models.record_conversation(
        db_path, "session-a", "Henri : Ça va ?\nNemo : Très bien.", "qwen2.5-coder:14b"
    )

    response = await client.get("/memory/conversations")
    assert response.status_code == 200
    body = response.json()
    assert len(body) == 2
    assert body[0]["session_id"] == "session-a"
    assert body[0]["transcript"] == "Henri : Salut.\nNemo : Bonjour !"
    assert body[1]["transcript"] == "Henri : Ça va ?\nNemo : Très bien."
    assert {"id", "session_id", "model", "started_at", "ended_at", "transcript"} <= body[0].keys()


async def test_reset_endpoint_refuses_without_explicit_confirmation(client, monkeypatch, tmp_path):
    db_path = tmp_path / "memory.db"
    monkeypatch.setattr(models, "DEFAULT_DB_PATH", db_path)
    monkeypatch.setattr(memory_api.settings, "chroma_persist_dir", tmp_path / "chroma")
    monkeypatch.setattr(memory_api.settings, "chroma_entities_collection", "test_reset_endpoint")

    models.upsert_entity(db_path, "personne", "Henri", "...")

    missing_body = await client.post("/memory/reset", json={})
    assert missing_body.status_code == 400
    assert models.list_entities(db_path)  # untouched

    explicit_false = await client.post("/memory/reset", json={"confirm": False})
    assert explicit_false.status_code == 400
    assert models.list_entities(db_path)  # still untouched


async def test_reset_endpoint_wipes_the_graph_when_confirmed(client, monkeypatch, tmp_path):
    db_path = tmp_path / "memory.db"
    persist_dir = tmp_path / "chroma"
    collection_name = "test_reset_endpoint"
    monkeypatch.setattr(models, "DEFAULT_DB_PATH", db_path)
    monkeypatch.setattr(memory_api.settings, "chroma_persist_dir", persist_dir)
    monkeypatch.setattr(memory_api.settings, "chroma_entities_collection", collection_name)

    henri, _ = models.upsert_entity(db_path, "personne", "Henri", "...")
    jarvis, _ = models.upsert_entity(db_path, "projet", "JARVIS", "...")
    models.upsert_relation(db_path, henri.id, jarvis.id, "travaille_sur", "...")

    response = await client.post("/memory/reset", json={"confirm": True})

    assert response.status_code == 200
    assert response.json() == {"status": "reset"}
    assert models.list_entities(db_path) == []
    assert models.list_relations(db_path) == []
