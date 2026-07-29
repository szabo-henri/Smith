from jarvis_backend.memory import extraction, models


def _patch_extract(monkeypatch, transcripts_to_results: dict[str, dict]):
    """Stubs out the only network call extraction.py makes (to Ollama), so
    these tests never depend on a real Ollama instance running. Keyed by
    transcript text so a test can script a different mocked extraction per
    conversation.
    """

    async def fake_extract(transcript, model, ollama_url):
        return transcripts_to_results[transcript]

    monkeypatch.setattr(extraction, "_extract_from_transcript", fake_extract)


async def test_run_extraction_creates_new_entities_and_relations(monkeypatch, tmp_path):
    db_path = tmp_path / "memory.db"
    persist_dir = tmp_path / "chroma"
    collection = "test_entities"

    models.record_conversation(db_path, "s1", "Henri: je bosse sur JARVIS en ce moment.", "qwen2.5-coder:14b")
    _patch_extract(
        monkeypatch,
        {
            "Henri: je bosse sur JARVIS en ce moment.": {
                "entities": [
                    {"type": "personne", "name": "Henri", "description": "Développeur de JARVIS."},
                    {"type": "projet", "name": "JARVIS", "description": "Assistant personnel local-first."},
                ],
                "relations": [
                    {
                        "from": "Henri",
                        "to": "JARVIS",
                        "relation_type": "travaille_sur",
                        "description": "Développe activement JARVIS.",
                    }
                ],
            }
        },
    )

    run = models.create_extraction_run(db_path)
    finished = await extraction.run_extraction(
        run.id, db_path=db_path, persist_dir=persist_dir, collection_name=collection
    )

    assert finished.status == "success"
    assert finished.conversations_processed == 1
    assert finished.entities_created == 2
    assert finished.entities_updated == 0
    assert finished.relations_created == 1
    assert "Henri" in finished.summary or "JARVIS" in finished.summary

    entities = {e.name: e for e in models.list_entities(db_path)}
    assert set(entities) == {"Henri", "JARVIS"}
    relations = models.list_relations(db_path)
    assert len(relations) == 1
    assert relations[0].from_entity_id == entities["Henri"].id
    assert relations[0].to_entity_id == entities["JARVIS"].id


async def test_run_extraction_merges_into_existing_entity_instead_of_duplicating(monkeypatch, tmp_path):
    db_path = tmp_path / "memory.db"
    persist_dir = tmp_path / "chroma"
    collection = "test_entities"

    # Pre-existing entity from an earlier (already successful) run.
    models.upsert_entity(db_path, "projet", "JARVIS", "Assistant personnel, phase 1.")

    models.record_conversation(db_path, "s1", "Henri: JARVIS est maintenant en phase 3.", "qwen2.5-coder:14b")
    _patch_extract(
        monkeypatch,
        {
            "Henri: JARVIS est maintenant en phase 3.": {
                "entities": [
                    {"type": "projet", "name": "JARVIS", "description": "Assistant personnel, phase 3."},
                ],
                "relations": [],
            }
        },
    )

    run = models.create_extraction_run(db_path)
    finished = await extraction.run_extraction(
        run.id, db_path=db_path, persist_dir=persist_dir, collection_name=collection
    )

    assert finished.entities_created == 0
    assert finished.entities_updated == 1

    entities = models.list_entities(db_path)
    assert len(entities) == 1  # merged, not duplicated
    assert entities[0].description == "Assistant personnel, phase 3."

    history = models.list_entity_history(db_path, entities[0].id)
    assert len(history) == 1
    assert history[0].previous_description == "Assistant personnel, phase 1."


async def test_run_extraction_only_processes_conversations_since_last_success(monkeypatch, tmp_path):
    db_path = tmp_path / "memory.db"
    persist_dir = tmp_path / "chroma"
    collection = "test_entities"

    conv1 = models.record_conversation(db_path, "s1", "premier message", "qwen2.5-coder:14b")
    _patch_extract(monkeypatch, {"premier message": {"entities": [], "relations": []}})
    run1 = models.create_extraction_run(db_path)
    await extraction.run_extraction(run1.id, db_path=db_path, persist_dir=persist_dir, collection_name=collection)

    # A second conversation arrives after the first (successful) run.
    conv2 = models.record_conversation(db_path, "s2", "deuxième message", "qwen2.5-coder:14b")
    _patch_extract(
        monkeypatch,
        {
            "deuxième message": {
                "entities": [{"type": "concept", "name": "Deuxième sujet", "description": "..."}],
                "relations": [],
            }
        },
    )
    run2 = models.create_extraction_run(db_path)
    finished2 = await extraction.run_extraction(
        run2.id, db_path=db_path, persist_dir=persist_dir, collection_name=collection
    )

    # Only the new conversation was processed — not conv1 again.
    assert finished2.conversations_processed == 1
    assert finished2.entities_created == 1
    assert conv1.id != conv2.id


async def test_run_extraction_skips_relations_to_unknown_entities(monkeypatch, tmp_path):
    db_path = tmp_path / "memory.db"
    persist_dir = tmp_path / "chroma"
    collection = "test_entities"

    models.record_conversation(db_path, "s1", "texte", "qwen2.5-coder:14b")
    _patch_extract(
        monkeypatch,
        {
            "texte": {
                "entities": [{"type": "personne", "name": "Henri", "description": "..."}],
                "relations": [
                    {
                        "from": "Henri",
                        "to": "Un projet jamais décrit",
                        "relation_type": "travaille_sur",
                        "description": "...",
                    }
                ],
            }
        },
    )

    run = models.create_extraction_run(db_path)
    finished = await extraction.run_extraction(
        run.id, db_path=db_path, persist_dir=persist_dir, collection_name=collection
    )

    assert finished.status == "success"
    assert finished.relations_created == 0
    assert models.list_relations(db_path) == []


async def test_run_extraction_with_no_conversations_is_a_success_no_op(tmp_path):
    db_path = tmp_path / "memory.db"
    persist_dir = tmp_path / "chroma"
    collection = "test_entities"

    run = models.create_extraction_run(db_path)
    finished = await extraction.run_extraction(
        run.id, db_path=db_path, persist_dir=persist_dir, collection_name=collection
    )

    assert finished.status == "success"
    assert finished.conversations_processed == 0
    assert finished.entities_created == 0


async def test_run_extraction_skips_filesystem_browsing_noise(monkeypatch, tmp_path):
    """A conversation that's just a technical filesystem check (list_directory
    / read_file results relayed back to Henri) shouldn't leave "dossier"/
    "fichier" entities in the graph — see the extraction system prompt's
    "RÈGLE — BRUIT FILESYSTEM". The mocked result here is the actual output
    observed live against qwen2.5-coder:14b for this transcript (verified
    consistent across repeated runs); this test locks in that the pipeline
    correctly persists exactly what a well-behaved extraction returns,
    i.e. no dossier/fichier noise for a pure consultation.
    """
    db_path = tmp_path / "memory.db"
    persist_dir = tmp_path / "chroma"
    collection = "test_entities"

    transcript = (
        "Henri : Liste-moi le contenu du dossier backend.\n"
        "Nemo : Le dossier backend contient : src/, tests/, pyproject.toml, uv.lock, "
        "README.md, .venv/.\n"
        "Henri : Et maintenant liste le contenu de src/jarvis_backend.\n"
        "Nemo : Il contient : api/, llm/, memory/, actions/, audio/, config.py, main.py.\n"
        "Henri : Lis-moi le contenu de config.py.\n"
        "Nemo : Voici le contenu de config.py : il définit la classe Settings avec host, "
        "port, ollama_url, whitelisted_folders, extraction_model, chargés depuis les "
        "variables d'environnement préfixées JARVIS_.\n"
        "Henri : Merci, c'est clair."
    )
    models.record_conversation(db_path, "s1", transcript, "qwen2.5-coder:14b")
    _patch_extract(
        monkeypatch,
        {
            transcript: {
                "entities": [
                    {
                        "type": "personne",
                        "name": "Henri",
                        "description": "Demande des informations sur le contenu des dossiers et fichiers.",
                    },
                    {
                        "type": "personne",
                        "name": "Nemo",
                        "description": "Assistant personnel d'Henri, répond à ses demandes de "
                        "liste de dossiers et lecture de fichiers.",
                    },
                ],
                "relations": [],
            }
        },
    )

    run = models.create_extraction_run(db_path)
    finished = await extraction.run_extraction(
        run.id, db_path=db_path, persist_dir=persist_dir, collection_name=collection
    )

    assert finished.status == "success"
    entities = models.list_entities(db_path)
    assert {e.name for e in entities} == {"Henri", "Nemo"}
    assert all(e.type not in ("dossier", "fichier") for e in entities)


async def test_run_extraction_captures_explicit_structure_decision(monkeypatch, tmp_path):
    """Contrast case for the test above: when the project's folder structure
    is itself the subject of the conversation (a real organizational
    decision), the corresponding "dossier" entities should still be
    created. Mocked result is the actual live output for this transcript.
    """
    db_path = tmp_path / "memory.db"
    persist_dir = tmp_path / "chroma"
    collection = "test_entities"

    transcript = (
        "Henri : On va organiser le projet avec un dossier backend en Python et un dossier "
        "frontend en Flutter, bien séparés.\n"
        "Nemo : Bonne organisation, ça permet de garder la logique serveur et l'interface "
        "découplées."
    )
    models.record_conversation(db_path, "s1", transcript, "qwen2.5-coder:14b")
    _patch_extract(
        monkeypatch,
        {
            transcript: {
                "entities": [
                    {
                        "type": "personne",
                        "name": "Henri",
                        "description": "Organise le projet avec un dossier backend en Python "
                        "et un dossier frontend en Flutter.",
                    },
                    {
                        "type": "dossier",
                        "name": "backend",
                        "description": "Dossier contenant le code serveur.",
                    },
                    {
                        "type": "dossier",
                        "name": "frontend",
                        "description": "Dossier contenant le code client.",
                    },
                ],
                "relations": [],
            }
        },
    )

    run = models.create_extraction_run(db_path)
    finished = await extraction.run_extraction(
        run.id, db_path=db_path, persist_dir=persist_dir, collection_name=collection
    )

    assert finished.status == "success"
    entities = {e.name: e for e in models.list_entities(db_path)}
    assert entities["backend"].type == "dossier"
    assert entities["frontend"].type == "dossier"


async def test_run_extraction_skips_failed_conversation_but_keeps_going(monkeypatch, tmp_path):
    db_path = tmp_path / "memory.db"
    persist_dir = tmp_path / "chroma"
    collection = "test_entities"

    models.record_conversation(db_path, "s1", "bonne conversation", "qwen2.5-coder:14b")
    models.record_conversation(db_path, "s2", "conversation qui plante", "qwen2.5-coder:14b")

    async def fake_extract(transcript, model, ollama_url):
        if transcript == "conversation qui plante":
            raise RuntimeError("ollama unreachable")
        return {
            "entities": [{"type": "concept", "name": "Sujet OK", "description": "..."}],
            "relations": [],
        }

    monkeypatch.setattr(extraction, "_extract_from_transcript", fake_extract)

    run = models.create_extraction_run(db_path)
    finished = await extraction.run_extraction(
        run.id, db_path=db_path, persist_dir=persist_dir, collection_name=collection
    )

    assert finished.status == "success"
    assert finished.conversations_processed == 1
    assert finished.entities_created == 1
    assert "1 conversation(s) n'ont pas pu être analysée" in finished.summary
