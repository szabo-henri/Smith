"""Phase 3 batch extraction: turns recorded conversations into knowledge-graph
entities and relations.

Deliberately never called from the live chat path (websocket.py / mixed into
a request) — only from the manually-triggered `POST /memory/extract` in
api/memory.py, run as a FastAPI background task. Uses its own direct Ollama
call (`_extract_from_transcript`) rather than llm/ollama_client.stream_chat:
this is a plain non-streaming "answer this JSON schema" request, and Phase 3
was scoped to leave the chat streaming/tool-calling path untouched.
"""

import json
import logging
from datetime import datetime
from pathlib import Path
from typing import Any

import httpx

from jarvis_backend.config import settings
from jarvis_backend.memory import models, vector_store

logger = logging.getLogger(__name__)

_EXTRACTION_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "entities": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "type": {"type": "string"},
                    "name": {"type": "string"},
                    "description": {"type": "string"},
                },
                "required": ["type", "name", "description"],
            },
        },
        "relations": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "from": {"type": "string"},
                    "to": {"type": "string"},
                    "relation_type": {"type": "string"},
                    "description": {"type": "string"},
                },
                "required": ["from", "to", "relation_type", "description"],
            },
        },
    },
    "required": ["entities", "relations"],
}

_EXTRACTION_SYSTEM_PROMPT = (
    "Tu analyses une conversation entre Henri et Nemo, son assistant personnel, pour "
    "construire sa mémoire à long terme.\n\n"
    "RÈGLE PRINCIPALE — SOIS EXHAUSTIF ET GRANULAIRE : n'extrais jamais un résumé global. "
    "Décompose la conversation en autant d'entités distinctes que nécessaire. Chaque fait "
    "concret, préférence, décision, option évoquée (même non tranchée), détail de design ou "
    "choix technique mérite sa propre entité — même si plusieurs de ces éléments apparaissent "
    "dans la même phrase. Une conversation riche doit produire plusieurs entités, pas "
    "seulement les personnes/projets évidents.\n"
    "EXCEPTION IMPORTANTE À CETTE EXHAUSTIVITÉ : les dossiers et fichiers mentionnés parce "
    "que Nemo vient de les lister ou lire (list_directory, read_file, search_files) pour "
    "une simple vérification technique NE SONT PAS des \"faits concrets\" à extraire — ce "
    "sont des détails d'implémentation transitoires, pas des connaissances durables sur "
    "Henri ou le projet. Ignore-les complètement, même s'il y en a beaucoup, sauf s'ils sont "
    "eux-mêmes le sujet d'une décision ou d'une discussion (voir RÈGLE — BRUIT FILESYSTEM "
    "plus bas, qui prime sur l'exhaustivité pour ce cas précis).\n\n"
    "RÈGLE OBLIGATOIRE — ANCRES : \"Henri\" (type personne) et, s'il est question de lui, "
    "\"Nemo\" (type personne) doivent systématiquement apparaître comme entités dans la "
    "liste \"entities\" dès qu'une relation les référence comme from/to — jamais seulement "
    "en tant que from/to d'une relation sans être eux-mêmes déclarés comme entité. Le reste "
    "du graphe se rattache à eux, donc ils ne doivent jamais être omis.\n\n"
    "Types d'entités possibles : personne, projet, décision, étape, préférence, outil, "
    "concept, ou autre.\n"
    "- Une préférence de design, de couleur, de style d'interaction = une entité "
    "\"préférence\" par préférence, jamais une seule entité fourre-tout.\n"
    "- Un langage ou outil évoqué mais pas encore choisi = une entité \"outil\" ou \"concept\", "
    "avec la description qui précise explicitement qu'il est envisagé et pas encore décidé.\n\n"
    "RÈGLE — BRUIT FILESYSTEM (dossier / fichier) : un résultat d'action filesystem "
    "(list_directory, read_file, search_files) rapporté dans la conversation NE DOIT PAS "
    "systématiquement devenir une entité \"dossier\" ou \"fichier\". Une simple consultation "
    "technique ponctuelle — lister un dossier ou lire un fichier pour vérifier son contenu et "
    "répondre à une question précise — n'a aucune valeur de connaissance durable : n'en "
    "extrais AUCUNE entité dossier/fichier dans ce cas, seulement les entités réellement en "
    "jeu (personne, décision, etc.), s'il y en a. Ne crée une entité \"dossier\" ou \"fichier\" "
    "que si la structure du projet est activement discutée, décidée ou organisée par Henri — "
    "c'est-à-dire si le dossier/fichier est un sujet de la conversation, pas seulement un "
    "moyen d'y répondre.\n"
    "Exemple à IGNORER : \"Henri : liste-moi le contenu du dossier backend. Nemo : Il "
    "contient src/, tests/, pyproject.toml.\" -> aucune entité dossier/fichier (pure "
    "vérification technique, sans valeur de connaissance durable).\n"
    "Exemple à CAPTER : \"Henri : on organise le projet avec un dossier backend et un dossier "
    "frontend séparés. Nemo : Bonne organisation.\" -> une entité \"dossier\" nommée "
    "\"backend\" et une entité \"dossier\" nommée \"frontend\", car c'est une décision "
    "structurelle durable sur l'organisation du projet.\n\n"
    "RICHESSE DES DESCRIPTIONS : chaque description doit contenir le détail concret "
    "mentionné dans la conversation, jamais une paraphrase générique.\n"
    "Mauvais exemple : \"description\": \"Assistant personnel\"\n"
    "Bon exemple : \"description\": \"Assistant IA façon Jarvis (Iron Man), interface en "
    "sphère de points animés bleu ciel, interaction principalement vocale.\"\n\n"
    "RELATIONS : relie les entités avec relation_type parmi dépend_de / a_décidé / bloque / "
    "fait_partie_de / préfère / travaille_sur / utilise / autre. Exemples d'usage :\n"
    "- Henri --travaille_sur--> Nemo (Henri développe le projet)\n"
    "- Nemo --préfère--> Design sphère bleu ciel (le projet a cette préférence de design)\n"
    "- Henri --a_décidé--> ... (si une décision explicite est prise)\n"
    "Crée une relation pour chaque entité liée à Henri ou au projet en cours, même une simple "
    "\"préfère\" ou \"utilise\".\n\n"
    "EXEMPLE COMPLET :\n"
    "Transcript :\n"
    "\"Henri : Je veux ajouter un mode sombre à l'appli, avec un accent violet. On utilise "
    "déjà Flutter pour le frontend.\n"
    "Nemo : Bonne idée, je note.\"\n\n"
    "JSON attendu :\n"
    "{\n"
    '  "entities": [\n'
    '    {"type": "personne", "name": "Henri", "description": "Développe l\'application ; '
    "souhaite un mode sombre avec accent violet, utilise Flutter.\"},\n"
    '    {"type": "préférence", "name": "Mode sombre", "description": "Henri veut ajouter un '
    'mode sombre à l\'application."},\n'
    '    {"type": "préférence", "name": "Accent violet", "description": "Couleur d\'accent '
    'violette souhaitée pour le mode sombre."},\n'
    '    {"type": "outil", "name": "Flutter", "description": "Framework déjà utilisé pour le '
    'frontend de l\'application."}\n'
    "  ],\n"
    '  "relations": [\n'
    '    {"from": "Henri", "to": "Mode sombre", "relation_type": "préfère", "description": '
    '"Henri souhaite ce mode d\'affichage."},\n'
    '    {"from": "Mode sombre", "to": "Accent violet", "relation_type": "utilise", '
    '"description": "Le mode sombre utilise cet accent de couleur."},\n'
    '    {"from": "Henri", "to": "Flutter", "relation_type": "utilise", "description": "Henri '
    'utilise Flutter pour le frontend."}\n'
    "  ]\n"
    "}\n"
    "Remarque sur l'exemple : \"Henri\" apparaît à la fois dans \"entities\" et comme \"from\" "
    "de plusieurs relations — ne jamais référencer un nom en from/to sans aussi le déclarer "
    "dans \"entities\".\n\n"
    "Ignore uniquement le small talk pur (salutations, remerciements) sans aucune valeur "
    "d'information. Tout le reste doit être capté. Réponds uniquement avec le JSON demandé, "
    "rien d'autre."
)


async def _extract_from_transcript(transcript: str, model: str, ollama_url: str) -> dict[str, Any]:
    """One structured-output call to the extraction model, using Ollama's
    native `format` JSON-schema parameter to force the shape rather than
    relying on prompting alone.
    """
    payload = {
        "model": model,
        "messages": [
            {"role": "system", "content": _EXTRACTION_SYSTEM_PROMPT},
            {"role": "user", "content": transcript},
        ],
        "stream": False,
        "format": _EXTRACTION_SCHEMA,
    }
    async with httpx.AsyncClient(base_url=ollama_url, timeout=None) as client:
        response = await client.post("/api/chat", json=payload)
        response.raise_for_status()
        content = response.json()["message"]["content"]

    try:
        parsed = json.loads(content)
    except json.JSONDecodeError:
        logger.warning("extraction model returned non-JSON content, skipping: %.200r", content)
        return {"entities": [], "relations": []}

    return {
        "entities": parsed.get("entities") or [],
        "relations": parsed.get("relations") or [],
    }


def _resolve_entity_id(db_path: Path, name_to_id: dict[str, int], name: str) -> int | None:
    """An entity id for `name`, preferring one just created/updated in this
    same run (so a relation can reference an entity extracted moments ago
    from the same conversation) and falling back to a pre-existing entity
    from an earlier run. None if `name` matches nothing at all — the
    extraction model referenced an entity it never actually described,
    which is dropped rather than guessed at.
    """
    if name in name_to_id:
        return name_to_id[name]
    entity = models.get_entity_by_name(db_path, name)
    return entity.id if entity else None


def _build_summary(
    conversations_processed: int,
    entities_created: int,
    entities_updated: int,
    relations_created: int,
    themes: list[str],
    failures: int,
) -> str:
    if conversations_processed == 0 and failures == 0:
        return "Aucune nouvelle conversation à traiter depuis le dernier run."

    parts = [
        f"{conversations_processed} conversation(s) traitée(s), {entities_created} nouvelle(s) "
        f"entité(s), {entities_updated} mise(s) à jour, {relations_created} nouvelle(s) relation(s)."
    ]
    if themes:
        parts.append(f"Thèmes principaux : {', '.join(themes[:5])}.")
    if failures:
        parts.append(f"{failures} conversation(s) n'ont pas pu être analysée(s) et ont été ignorées.")
    return " ".join(parts)


async def run_extraction(
    run_id: int,
    db_path: Path = settings.memory_db_path,
    persist_dir: Path = settings.chroma_persist_dir,
    collection_name: str = settings.chroma_entities_collection,
    model: str = settings.extraction_model,
    ollama_url: str = settings.ollama_url,
    now: datetime | None = None,
) -> models.ExtractionRun:
    """Runs one batch extraction pass against an already-created
    `extraction_runs` row (`run_id` — see `models.create_extraction_run`):
    every conversation recorded since the last *successful* run (or all of
    them, on the first run) is sent to the extraction model, and the
    resulting entities/relations are merged into the graph.

    Taking an existing run id rather than creating one itself is what lets
    the API layer (api/memory.py) create the row and hand back `run_id`
    synchronously, then run the rest of this as a background task — the
    row exists, and is queryable as "running", before extraction starts.

    Always finishes the row it was given — an entirely fatal error is
    recorded as status="error" rather than left stuck at "running" forever.
    """
    try:
        last_run = models.get_last_successful_extraction_run(db_path)
        since = datetime.fromisoformat(last_run.finished_at) if last_run and last_run.finished_at else None
        conversations = models.get_conversations_since(db_path, since)

        entities_created = 0
        entities_updated = 0
        relations_created = 0
        themes: list[str] = []
        conversations_processed = 0
        failures = 0

        for conversation in conversations:
            try:
                extracted = await _extract_from_transcript(conversation.transcript, model, ollama_url)
            except Exception:
                # One bad transcript / a transient Ollama error shouldn't
                # sink the whole batch — skip it, keep going, and surface
                # the failure count in the run's summary.
                logger.exception(
                    "extraction call failed for conversation %s, skipping", conversation.id
                )
                failures += 1
                continue

            name_to_id: dict[str, int] = {}
            for raw_entity in extracted["entities"]:
                name = raw_entity.get("name")
                if not name:
                    continue
                entity_type = raw_entity.get("type") or "autre"
                description = raw_entity.get("description") or ""

                entity, outcome = models.upsert_entity(
                    db_path,
                    entity_type,
                    name,
                    description,
                    source_conversation_id=conversation.id,
                    now=now,
                )
                name_to_id[name] = entity.id
                vector_store.upsert_entity_embedding(persist_dir, collection_name, entity)

                if outcome is models.UpsertOutcome.CREATED:
                    entities_created += 1
                    themes.append(name)
                elif outcome is models.UpsertOutcome.UPDATED:
                    entities_updated += 1

            for raw_relation in extracted["relations"]:
                from_name = raw_relation.get("from")
                to_name = raw_relation.get("to")
                if not from_name or not to_name:
                    continue

                from_id = _resolve_entity_id(db_path, name_to_id, from_name)
                to_id = _resolve_entity_id(db_path, name_to_id, to_name)
                if from_id is None or to_id is None:
                    logger.warning(
                        "skipping relation referencing unknown entity: %s -> %s", from_name, to_name
                    )
                    continue

                relation_type = raw_relation.get("relation_type") or "autre"
                description = raw_relation.get("description")
                _relation, outcome = models.upsert_relation(
                    db_path, from_id, to_id, relation_type, description, now=now
                )
                if outcome is models.UpsertOutcome.CREATED:
                    relations_created += 1

            conversations_processed += 1

        # Only a total wipeout (conversations existed but every single one
        # failed) counts as a failed *run* — partial progress is still
        # progress, and is never rolled back (each upsert already committed).
        status = "error" if conversations and conversations_processed == 0 else "success"
        summary = _build_summary(
            conversations_processed, entities_created, entities_updated, relations_created, themes, failures
        )

        return models.finish_extraction_run(
            db_path,
            run_id,
            status=status,
            conversations_processed=conversations_processed,
            entities_created=entities_created,
            entities_updated=entities_updated,
            relations_created=relations_created,
            summary=summary,
            now=now,
        )
    except Exception as exc:
        logger.exception("extraction run %s failed fatally", run_id)
        return models.finish_extraction_run(
            db_path,
            run_id,
            status="error",
            conversations_processed=0,
            entities_created=0,
            entities_updated=0,
            relations_created=0,
            summary=f"Échec de l'extraction : {exc}",
            now=now,
        )
