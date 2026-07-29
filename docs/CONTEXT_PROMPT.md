# Contexte projet JARVIS — à coller en début de nouveau chat

Je suis Henri, élève en STI2D (spé AI/Big Data, prépa TSI visée). Je développe **JARVIS**, un assistant IA personnel local-first sous Ubuntu (RTX 5080 16GB VRAM, Intel Core Ultra 9).

## Repo
`/home/user-h/Documents/Smith` — monorepo `backend/` (Python/uv/FastAPI) + `frontend/` (Flutter Linux desktop). Sur GitHub (`henriszabo7894`).

## Stack effective
- Backend : FastAPI + WebSocket, `uv` pour Python
- LLM local via Ollama : `qwen2.5-coder:14b` (modèle "Rapide", par défaut) et `qwen3-coder:30b` (modèle "Approfondi", MoE ~3.3B actifs)
- Frontend : Flutter, thème clair/lavande pour le chat, thème sombre dédié pour la mémoire
- Mémoire : SQLite (`jarvis_audit.db` pour les logs d'action, `jarvis_memory.db` pour le graphe de connaissances) + ChromaDB (recherche sémantique)

## État d'avancement par phase

**Phase 0-1 — Terminées.** Chat streaming fonctionnel, mémoire courte terme (historique de conversation), rendu Markdown + coloration syntaxique dans les bulles, routing manuel entre les deux modèles via boutons "Rapide"/"Approfondi" toujours visibles, bulle de suggestion contextuelle (jamais de switch automatique).

**Phase 2 — Terminée et validée.** Actions filesystem en lecture seule (`list_directory`, `read_file`, `search_files`) sandboxées sur `~/Documents/Smith`, avec :
- Consentement par session : première demande d'accès à un nouveau dossier → bulle Accepter/Refuser dans l'UI ; un refus ne bloque que ce tour, une nouvelle demande explicite redéclenche le consentement
- Logs d'audit SQLite de chaque action, y compris les refus/tentatives hors sandbox
- **Point technique critique à connaître** : `qwen2.5-coder:14b` ne renvoie JAMAIS `message.tool_calls` structuré via Ollama — il streame l'appel de fonction comme texte JSON brut dans `message.content` (bug connu de l'écosystème Ollama, pas de notre code). Le backend détecte ce format dégradé par parsing du contenu accumulé (y compris quand le modèle l'enveloppe dans un fence markdown ```json```). Autre point corrigé : `tools` n'est plus envoyé à Ollama après qu'un tool call ait eu lieu DANS LE MÊME TOUR de reformulation (sinon le modèle rejoue l'appel en boucle), mais reste bien renvoyé à chaque nouveau tour de conversation.
- Un system prompt minimal a été ajouté au chat (absent avant) pour stabiliser l'identité de JARVIS — qwen2.5-coder hallucinait occasionnellement "je suis Claude d'Anthropic" sans lui.

**Phase 3 — Fondations posées et validées, toile visuelle en cours de finition.**
- Modèle de données : `entities` / `relations` / `entity_history` (rien n'est jamais écrasé silencieusement) / `extraction_runs` / `conversations`
- Enregistrement automatique des conversations (fire-and-forget, aucune latence ajoutée au chat), uniquement l'échange final visible (pas les rounds intermédiaires de tool-calling)
- Extraction déclenchée manuellement (pas d'automatisation pour l'instant) via un modèle dédié — actuellement `qwen2.5-coder:14b` aussi (pas de modèle spécialisé séparé téléchargé, à revoir si besoin), avec structured output JSON forcé par Ollama et un prompt système musclé (exhaustivité, granularité, few-shot, ancrage des entités référencées, exception explicite pour ne pas transformer une simple consultation filesystem en entité dossier/fichier) qui produit une extraction riche et fiable en conditions réelles
- Endpoint de reset complet (`POST /memory/reset`, protégé par confirmation) pour repartir propre pendant les tests
- **Panneau mémoire** dans l'UI (Drawer sombre) : bouton "Lancer l'extraction" (poll + toast + résumé), liste d'entités, bouton "Voir la toile", bouton "Réinitialiser la mémoire" (couleur d'alerte distincte)
- **Toile de connaissances** (`KnowledgeGraphScreen`, écran plein écran, package `graphview` + `InteractiveViewer`) : direction "style Obsidian" (sombre, organique, professionnel, surtout PAS l'esthétique "IA générique" avec glow/glassmorphism). Importance visuelle des nœuds = degré de connexion (nombre de relations), calculé côté client. Entités "dossier"/"fichier" (issues des actions filesystem) traitées comme catégorie structurelle secondaire, visuellement discrète (taille et couleur systématiquement plus discrètes, indépendamment du degré).
  - Corrigé : zoom initial (le "world size" de la simulation force-directed n'était pas plafonné — paramètres de repulsion/attraction/itérations retunés), arêtes qui ne se terminaient pas proprement au bord des cercles (`_ClippedEdgeRenderer` custom, clip sur le cercle réel plutôt que la boîte de layout, courbe de Bézier légère), palette désaturée à 9 teintes réparties sur la roue chromatique (les 8 types + fallback étaient auparavant quasi indiscernables), halo restreint au survol/sélection uniquement.
  - **Labels des nœuds — traité au dernier round** : les labels étaient à l'intérieur du contenu transformé par `InteractiveViewer` (donc "ancrés monde"), ce qui les faisait grossir/rétrécir avec le zoom au lieu de rester lisibles. Corrigé en les sortant dans un overlay séparé "ancré écran" (`_computeLabelPlacements` / `_buildLabelOverlay`) : taille de police constante quel que soit le zoom (position projetée depuis les coordonnées monde via la matrice de transform), troncature dynamique selon la distance au label déjà placé le plus proche, et anti-chevauchement par priorité de degré (un label qui chevaucherait un label déjà placé est abandonné plutôt que dessiné par-dessus). Vérifié visuellement (capture d'écran zoomée) avant validation.
  - **Reste à faire si besoin** : mouvement/respiration continue subtile façon Obsidian (physique de type spring en repos) — explicitement mise de côté au profit d'un layout statique bien équilibré, pas encore retentée depuis le dernier passage de tuning du layout.

## Principes de travail établis dans ce projet
- Sécurité non négociable : jamais de commande shell arbitraire, function calling whitelisté uniquement, sandboxing filesystem, logs d'audit, confirmation explicite pour toute action au-delà de la lecture
- Chaque fonctionnalité livrée par Claude Code est testée en conditions réelles (pas juste via les tests unitaires) avant d'être considérée comme terminée — plusieurs bugs de ce projet n'apparaissaient qu'en usage réel contre le vrai Ollama, jamais dans les tests mockés
- Diagnostic avant correction : face à un bug, on demande d'abord d'instrumenter/vérifier la cause réelle plutôt que de corriger à l'aveugle
- Commits réguliers après chaque fonctionnalité validée, avec messages clairs

---

**Ce que j'attends de toi dans ce chat :** [à compléter selon la suite — ex: "reprends le diagnostic du point labels de la toile" ou "on passe à Phase 5"]
