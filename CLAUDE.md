# RowerRace — Conventions & Invariants Projet

Ce fichier recense les règles métier critiques à préserver impérativement dans tout le dépôt (`backend/`, `mobile_flutter/`, `frontend/`).

## Invariants — Salons et Départs de course

*(Source canonique également chargée automatiquement via [.agents/rules/race-lobby-invariants.md](.agents/rules/race-lobby-invariants.md).)*

### 1. Apparition du kayak (tous les modes)
- Dès qu'un joueur entre dans un salon — quel que soit le mode (`solo`, `duel_bot`, `duel_player`, `multiplayer`, hors spectateur pur) — **son kayak doit immédiatement apparaître sur la ligne d'eau à `0m`**.
- Le kayak ne doit **jamais** attendre le premier coup de rame, la fin d'un décompte, une validation PIN ou un paquet leaderboard ultérieur pour être visible.

### 2. Logique de départ et visibilité du compteur en haut à gauche
- **Modes `solo` et `duel_bot` :**
  - Départ **exclusivement au premier coup de rame** (`first_stroke`), verrouillé côté backend et clients.
  - **Aucun décompte** avant le départ.
  - **Compteur en haut à gauche masqué** tant que la course est en attente du premier coup de rame.
- **Modes `duel_player` et `multiplayer` :**
  - Départ déclenché **manuellement par l'organisateur** ou **automatiquement à la date/heure programmée**.
  - Départ réel uniquement après un **décompte obligatoire de 15 secondes (`15 -> 0`)**.
  - **Compteur en haut à gauche masqué** pendant toute la phase d'attente (`lobbyWaiting`) ; visible uniquement pendant `countdown15s` (`15 -> 0`) et en `racing` / `finished` / `dnf`.
- **Aucune valeur aberrante (type `1439:52`) :** la borne interne `lobbyEndsAt = now + 24h` ne doit jamais fuiter dans `startTime`, `startAtServerMs`, `secondsUntilStart`, ni dans le fallback `extractTimingFromPayload`.
