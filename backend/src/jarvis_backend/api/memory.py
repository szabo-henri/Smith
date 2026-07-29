from fastapi import APIRouter, BackgroundTasks, HTTPException
from pydantic import BaseModel

from jarvis_backend.config import settings
from jarvis_backend.memory import extraction, models

router = APIRouter(prefix="/memory", tags=["memory"])


class ResetConfirmation(BaseModel):
    confirm: bool = False


@router.post("/extract")
async def trigger_extraction(background_tasks: BackgroundTasks) -> dict[str, int]:
    """Manually starts one extraction run. Never triggered automatically —
    that's a Phase 3 non-negotiable (see CLAUDE.md). The `extraction_runs`
    row is created here, synchronously, so `run_id` is valid and the run is
    already visible as "running" via GET /memory/extract/{run_id} by the
    time this call returns; the actual extraction work happens after, as a
    background task, so this request doesn't block on it.
    """
    run = models.create_extraction_run(models.DEFAULT_DB_PATH)
    background_tasks.add_task(extraction.run_extraction, run.id)
    return {"run_id": run.id}


@router.get("/extract/{run_id}")
async def get_extraction_status(run_id: int) -> dict:
    run = models.get_extraction_run(models.DEFAULT_DB_PATH, run_id)
    if run is None:
        raise HTTPException(status_code=404, detail=f"No extraction run with id {run_id}")

    return {
        "id": run.id,
        "status": run.status,
        "started_at": run.started_at,
        "finished_at": run.finished_at,
        "conversations_processed": run.conversations_processed,
        "entities_created": run.entities_created,
        "entities_updated": run.entities_updated,
        "relations_created": run.relations_created,
        "summary": run.summary,
    }


@router.get("/entities")
async def list_entities() -> list[dict]:
    return [
        {
            "id": entity.id,
            "type": entity.type,
            "name": entity.name,
            "description": entity.description,
            "created_at": entity.created_at,
            "last_updated_at": entity.last_updated_at,
            "last_reinforced_at": entity.last_reinforced_at,
        }
        for entity in models.list_entities(models.DEFAULT_DB_PATH)
    ]


@router.get("/conversations")
async def list_conversations() -> list[dict]:
    """Every recorded conversation *turn* (one user/assistant exchange each —
    see memory/models.py's schema doc), oldest first. Turns sharing a
    `session_id` belong to the same app session; the frontend groups them
    into a single sidebar entry rather than this endpoint pre-grouping them,
    consistent with how /entities and /relations hand back raw rows and let
    the client shape the presentation.
    """
    return [
        {
            "id": conversation.id,
            "session_id": conversation.session_id,
            "model": conversation.model,
            "started_at": conversation.started_at,
            "ended_at": conversation.ended_at,
            "transcript": conversation.transcript,
        }
        for conversation in models.get_conversations_since(models.DEFAULT_DB_PATH, None)
    ]


@router.post("/reset")
async def reset_memory(payload: ResetConfirmation) -> dict[str, str]:
    """Wipes the entire knowledge graph — all 5 SQLite tables and the
    ChromaDB collection. Development tool, not for routine use: there's no
    undo (see `models.reset_memory`'s docstring), so it requires an
    explicit `{"confirm": true}` body rather than firing on a bare POST —
    a stray or misrouted request must not be able to trigger it.
    """
    if not payload.confirm:
        raise HTTPException(
            status_code=400,
            detail='Reset refused: send {"confirm": true} to confirm explicitly.',
        )

    models.reset_memory(
        models.DEFAULT_DB_PATH, settings.chroma_persist_dir, settings.chroma_entities_collection
    )
    return {"status": "reset"}


@router.get("/relations")
async def list_relations() -> list[dict]:
    return [
        {
            "id": relation.id,
            "from_entity_id": relation.from_entity_id,
            "to_entity_id": relation.to_entity_id,
            "relation_type": relation.relation_type,
            "description": relation.description,
            "created_at": relation.created_at,
            "last_reinforced_at": relation.last_reinforced_at,
        }
        for relation in models.list_relations(models.DEFAULT_DB_PATH)
    ]
