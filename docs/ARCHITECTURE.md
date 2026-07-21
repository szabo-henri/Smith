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
| LLM local | Qwen2.5-Coder 32B via Ollama | Déjà en place sur la machine d'Henri |
| LLM cloud (optionnel, fallback) | API Claude, activable manuellement | Pour tâches complexes hors capacité du modèle local — jamais par défaut |
| STT (voix → texte) | Whisper (local) | Tourne bien sur RTX 5080, gratuit, précis |
| TTS (texte → voix) | Piper (rapide/léger) ou XTTS (plus naturel) | À trancher selon latence acceptable |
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
- **Sandboxing filesystem** : accès restreint à une liste de dossiers whitelistés au départ (`~/Projects`, `~/Documents`, etc.) — pas accès à `/` en entier, jamais à `/etc`, `/root`, config système.
- **Logs d'audit** : chaque action (même en lecture) est journalisée avec timestamp, horodatage, raison invoquée par le LLM.
- **Pas d'accès réseau sortant non contrôlé** : whitelist de domaines pour la recherche web, pas de requêtes HTTP arbitraires générées par le LLM.
- Accès Internet et exécution de programmes = fonctionnalités *après* que le socle sécurité + sandboxing soit solide, pas en même temps.

## 5. Phasage du développement

**Phase 0 — Fondations (cette phase)**
- Structure du projet, environnement Python + Flutter, connexion WebSocket basique.
- LLM layer minimal : chat texte simple avec Ollama/Qwen2.5-Coder.

**Phase 1 — Cœur conversationnel**
- Chat texte complet : affichage code/raisonnement/diffs dans l'UI Flutter.
- Mémoire courte terme (contexte de session).

**Phase 2 — Sécurité & Actions**
- Catalogue d'actions whitelistées (lecture fichiers d'abord, uniquement).
- Système de confirmation (UI + logique).
- Logs d'audit.

**Phase 3 — Mémoire longue terme**
- ChromaDB + SQLite, RAG pour rappel de contexte entre sessions.

**Phase 4 — Voix**
- Whisper (STT) intégré.
- Piper/XTTS (TTS) intégré.
- Mode vocal dans l'UI.

**Phase 5 — Actions étendues**
- Déplacement/rangement de fichiers (avec confirmation).
- Lancement de programmes.
- Accès Internet (whitelist de domaines).

**Phase 6 — Automatisation**
- Tâches planifiées / déclenchées par événements.

## 6. Ce qu'on abandonne de `smith_assistant`

- Le nom (collision avec le projet Smith existant, hand-tracking window manager — projet différent, pas de fusion prévue).
- Le code Flutter existant (`lib/main.dart`) sera revu à la Phase 0/1 — probablement repris partiellement plutôt que jeté entièrement, à évaluer.

## 7. Questions ouvertes à trancher en Phase 0

- Nom définitif du projet (JARVIS littéral, ou autre ?).
- Piper vs XTTS pour le TTS (latence vs naturel).
- Structure exacte des dossiers whitelistés par défaut.
- Format des logs d'audit (fichier local simple vs SQLite dédié).
