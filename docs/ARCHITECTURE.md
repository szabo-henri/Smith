# JARVIS — Architecture du projet

> Assistant IA personnel, local-first, sécurisé. Remplace le projet `smith_assistant`.
> Auteur : Henri (STI2D) — Ubuntu, RTX 5080, Intel Core Ultra 9.

## 1. Vision

Un assistant qui :
- Discute en texte (montre son raisonnement, du code, des diffs) **et** en voix (naturel, conversationnel) — les deux modes coexistent.
- A accès à mes fichiers : peut lire, ranger, déplacer sur demande.
- Peut lancer des programmes/applications sur demande.
- Peut accéder à Internet (recherche, infos).
- Se souvient de moi entre les sessions (mémoire persistante propre).
- M'aide sur mes projets perso (contexte de mes projets en cours).
- Automatise des tâches répétitives.
- Tourne **gratuitement, en local**, sur ma machine — pas de dépendance cloud obligatoire.
- Est **sécurisé par design** : aucune action destructive sans confirmation, sandboxing strict.

## 2. Stack technique

| Composant | Techno | Pourquoi |
|---|---|---|
| Frontend | Flutter (desktop Linux) | Déjà commencé, un seul framework UI à maîtriser |
| Backend/Orchestrateur | Python (FastAPI + WebSocket) | Écosystème IA/LLM natif, gère Ollama/Whisper/TTS/RAG facilement |
| LLM local | Ollama : `qwen2.5-coder:14b` ("Rapide", par défaut) + `qwen3-coder:30b` ("Approfondi", MoE ~3.3B actifs) | Routing manuel entre les deux via l'UI (boutons Rapide/Approfondi + suggestion contextuelle) — jamais de switch automatique |
| LLM cloud (optionnel, fallback) | API Claude, activable manuellement | Pour tâches complexes hors capacité du modèle local — jamais par défaut |
| STT (voix → texte) | Whisper (local, via `faster-whisper`) | Tourne bien sur RTX 5080, gratuit, précis |
| TTS (texte → voix) | XTTS-v2 (local, via `coqui-tts`) | Tranché en faveur de XTTS (plus naturel) ; voix par défaut parmi ses ~58 voix intégrées, pas de clonage |
| Mémoire longue terme | ChromaDB (vector) + SQLite (structuré) | RAG pour rappel contextuel + stockage faits/préférences |
| Communication Frontend↔Backend | WebSocket local (localhost) | Stream texte + audio en temps réel |

## 3. Architecture logique

```
Flutter UI (texte + voix)
        │  WebSocket (localhost)
        ▼
Orchestrateur Python (FastAPI)
   ├── Router d'intention (simple réponse / action système / recherche web)
   ├── LLM layer (Ollama local, fallback cloud optionnel)
   ├── Actions layer (whitelist de fonctions, sandboxed)
   ├── Mémoire layer (ChromaDB + SQLite)
   └── Audio layer (Whisper STT, Piper/XTTS TTS)
```

## 4. Sécurité — non négociable

**Principe : le LLM ne génère jamais de commande shell arbitraire exécutée telle quelle.**

- Actions limitées à un **catalogue de fonctions whitelistées** (function calling), pas de `exec()` libre.
- Trois niveaux de risque par action :
  - **Auto** (lecture seule : lister fichiers, lire contenu, rechercher) → exécution immédiate
  - **Confirmation simple** (déplacer/renommer un fichier, ouvrir une app) → confirmation orale ou clic
  - **Confirmation stricte** (supprimer, exécuter un script inconnu, modifier des fichiers systèmes) → confirmation explicite détaillée, jamais de suppression définitive (passage corbeille)
- **Sandboxing filesystem** : accès restreint à une liste de dossiers whitelistés (`~/Documents/Smith` par défaut actuellement) — pas accès à `/` en entier, jamais à `/etc`, `/root`, config système.
- **Logs d'audit** : chaque action (même en lecture) est journalisée avec timestamp, horodatage, raison invoquée par le LLM.
- **Pas d'accès réseau sortant non contrôlé** : whitelist de domaines pour la recherche web, pas de requêtes HTTP arbitraires générées par le LLM.
- Accès Internet et exécution de programmes = fonctionnalités *après* que le socle sécurité + sandboxing soit solide, pas en même temps.

## 5. Phasage du développement

**Phase 0 — Fondations ✅ Terminée**
- Structure du projet, environnement Python (`uv`) + Flutter, connexion WebSocket basique.
- LLM layer minimal : chat texte simple avec Ollama.

**Phase 1 — Cœur conversationnel ✅ Terminée**
- Chat texte streamé, rendu Markdown + coloration syntaxique dans les bulles.
- Routing manuel entre deux modèles (`qwen2.5-coder:14b` "Rapide" / `qwen3-coder:30b` "Approfondi"), avec suggestion contextuelle jamais automatique.
- Mémoire courte terme (historique de conversation dans le tour en cours).

**Phase 2 — Sécurité & Actions ✅ Terminée et validée**
- Catalogue d'actions whitelistées, en lecture seule pour l'instant (`list_directory`, `read_file`, `search_files`), sandboxées sur les dossiers whitelistés.
- Consentement par session (bulle Accepter/Refuser, un refus ne bloque que le tour en cours).
- Logs d'audit SQLite (`jarvis_audit.db`) de chaque action, y compris refus et tentatives hors sandbox.
- Contournement documenté d'une limitation d'Ollama : `qwen2.5-coder:14b` ne renvoie jamais de `tool_calls` structuré, l'appel de fonction arrive en JSON brut dans le texte streamé.

**Phase 3 — Mémoire longue terme 🔄 Fondations posées et validées, recall pas encore branché**
- SQLite (`jarvis_memory.db` : entities / relations / entity_history / extraction_runs / conversations) + ChromaDB pour la recherche sémantique.
- Enregistrement automatique des conversations (fire-and-forget), extraction manuelle par LLM avec structured output JSON.
- Panneau mémoire + toile de connaissances plein écran (style Obsidian) dans l'UI Flutter, layout force-directed, entités structurelles (dossier/fichier) visuellement démotées.
- **Reste à faire** : le RAG pour rappel de contexte entre sessions n'est pas encore branché sur le chat — la récupération sémantique existe (lecture seule) mais n'est pas encore appelée depuis le flux de conversation ; extraction encore manuelle (pas d'automatisation planifiée pour l'instant).

**Phase 4 — Voix ✅ Terminée (mode un tour, pas de boucle continue)**
- Whisper (STT) intégré via `faster-whisper` (GPU, RTX 5080 laptop) : endpoint dédié `/ws/voice`, bouton `[VOICE]` fonctionnel dans l'UI Flutter (capture micro en streaming, transcription en fin d'énoncé) — dictée simple, texte injecté dans le champ de saisie, envoi manuel.
- XTTS-v2 (TTS) intégré via `coqui-tts` (GPU) : endpoint dédié `/ws/tts`, voix par défaut parmi les ~58 voix intégrées du modèle (pas de clonage).
- Nouveau bouton `[PARLER]`, distinct de `[VOICE]` : conversation vocale complète — écoute → transcription → envoi automatique (sans confirmation) via le circuit normal de `/ws/chat` → réponse texte + lecture audio de la réponse → retour au repos. Volontairement un mode "un tour" et non une boucle d'écoute continue (qui demanderait annulation d'écho + détection de fin de parole, pas construit pour cette passe).
- Écueil de dépendances rencontré et corrigé : le wheel `torch` par défaut de PyPI embarque désormais CUDA 13, ce qui entre en collision sur disque avec les paquets `nvidia-cublas-cu12`/`nvidia-cudnn-cu12` déjà utilisés par `faster-whisper`/ctranslate2 (mêmes chemins d'installation, versions mélangées). Fixé en épinglant `torch`/`torchaudio` sur un build `cu128` (index PyTorch dédié) — voir CLAUDE.md pour le détail.

**Phase 5 — Actions étendues**
- Déplacement/rangement de fichiers (avec confirmation).
- Lancement de programmes.
- Accès Internet (whitelist de domaines).

**Phase 6 — Automatisation**
- Tâches planifiées / déclenchées par événements.

## 6. Ce qu'on abandonne de `smith_assistant`

- Le nom (collision avec le projet Smith existant, hand-tracking window manager — projet différent, pas de fusion prévue).
- Le code Flutter existant (`lib/main.dart`) sera revu à la Phase 0/1 — probablement repris partiellement plutôt que jeté entièrement, à évaluer.

## 7. Questions ouvertes

Tranchées depuis la Phase 0 :
- Nom définitif : **JARVIS**.
- Dossiers whitelistés par défaut : `~/Documents/Smith` (le repo lui-même) — à étendre plus tard si besoin.
- Format des logs d'audit : **SQLite dédié** (`jarvis_audit.db`).
- Piper vs XTTS pour le TTS : **XTTS-v2** (plus naturel, latence acceptable sur RTX 5080 — synthèse ~0.7s pour ~3s d'audio).

Plus de question ouverte pour la Phase 4 — mode un tour jugé suffisant pour l'instant ; une boucle de conversation continue resterait à évaluer si le besoin se présente.
