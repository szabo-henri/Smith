# Contexte projet JARVIS — à coller en début de nouveau chat

Je suis Henri, élève en STI2D (spé AI/Big Data et cybersécurité en prépa TSI visée). Je développe **JARVIS**, un assistant IA personnel local-first sous Ubuntu.

## Contexte technique de ma machine
- Ubuntu, laptop watercooled RTX 5080 + Intel Core Ultra 9
- Ollama déjà installé, modèle Qwen2.5-Coder 32B en usage
- J'utilise déjà VS Code + extension Continue pour du coding assisté

## Ce que JARVIS doit faire
- Chat texte : affiche son raisonnement, du code, des diffs — style assistant de dev
- Voix : STT + TTS naturel, mode conversationnel qui coexiste avec le mode texte
- Accès à mes fichiers : lire, ranger, déplacer sur demande
- Lancer des programmes/applications sur demande
- Accès Internet (recherche/infos)
- Mémoire persistante entre sessions (pas juste le contexte de la conversation en cours)
- M'aide sur mes projets perso en cours
- Automatise des tâches répétitives
- Tourne gratuitement, 100% en local (fallback cloud optionnel, jamais par défaut)

## Contrainte non négociable : sécurité
- Aucune commande shell arbitraire générée par le LLM et exécutée telle quelle
- Catalogue fini de fonctions whitelistées (function calling), avec 3 niveaux de risque :
  auto (lecture) / confirmation simple (déplacement, ouverture app) / confirmation stricte (suppression, exécution script)
- Sandboxing filesystem : accès restreint à des dossiers whitelistés, jamais `/` entier
- Logs d'audit de chaque action
- Accès Internet en whitelist de domaines, pas de requêtes HTTP arbitraires

## Stack retenue
- Frontend : Flutter (desktop Linux)
- Backend/orchestrateur : Python (FastAPI + WebSocket)
- LLM : Ollama local (Qwen2.5-Coder 32B), fallback API cloud optionnel activable manuellement
- STT : Whisper local
- TTS : Piper ou XTTS (à trancher)
- Mémoire : ChromaDB (vector) + SQLite (structuré)

## Historique
Ce projet remplace un précédent nommé `smith_assistant` (vibe-codé avec Gemini, Flutter, contenait juste un `main.dart` basique + dépendances `http` et `flutter_markdown`). On repart proprement de zéro sur l'architecture, en gardant potentiellement des bouts de code Flutter à évaluer au cas par cas. `smith_assistant` n'a aucun rapport avec mon autre projet "Smith" (window manager par hand-tracking) — c'était une collision de nom.

## Où j'en suis
Phase 0 — mise en place des fondations (structure projet, environnement, connexion WebSocket basique, premier chat texte via Ollama).

---

**Ce que j'attends de toi dans ce chat :** [à compléter selon le chat — ex: "aide-moi à écrire le code de la Phase 0" ou "révisons ensemble le plan de la Phase 2"]
