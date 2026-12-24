---
trigger: always_on
description: Invariants métier stricts sur les salons, l'affichage immédiat du kayak et les règles de départ / compteur de course dans RowerRace (Backend, Flutter, Web Angular).
---

# Invariants — Salons et Départs de course (RowerRace)

Toute modification touchant les salons (`solo`, `duel_bot`, `duel_player`, `multiplayer`), la scène 3D / vue régate, le contrôleur de course ou le backend de timing **DOIT** respecter strictement les invariants ci-dessous.

## 1. Apparition immédiate du kayak du joueur (tous les modes)
- **Règle stricte :** Dès qu'un joueur entre dans un salon — quel que soit le mode (`solo`, `duel_bot`, `duel_player`, `multiplayer`, hors mode spectateur pur) — **son kayak doit immédiatement apparaître sur sa ligne d'eau à la position initiale `0m`**.
- Le kayak du joueur ne doit **jamais** attendre :
  - le premier coup de rame,
  - la fin d'un décompte,
  - la validation préalable du PIN montre ou un paquet WebSocket leaderboard ultérieur.
- **Anti-régression technique :**
  - Flutter (`RaceController`) : `_ensureMyRacerPresent` doit être appelé **inconditionnellement** à l'entrée (`setupFromPrivateRoom`, `joinPublicRace`) même si `participants` contient déjà des bots ou d'autres joueurs, et `_mergeWithExistingRacers` doit préserver le kayak du joueur connecté dans **toutes les phases actives** (`lobbyWaiting`, `countdown15s`, `racing`, `solo`), pas seulement pendant `racing`.
  - Web Angular (`App`) : `activatePrivateRoom` doit garantir la présence immédiate du joueur (`activeUserId`) dans `liveMetricsList` à `0m` dès l'entrée (hors mode preview/spectateur).

## 2. Logique de départ et visibilité du compteur (en haut à gauche)
- **Modes `solo` et `duel_bot` (contre un bot) :**
  - Le départ se fait **exclusivement au premier coup de rame** du joueur (`botStartMode = 'first_stroke'`).
  - Il n'y a **jamais de décompte** avant le départ (ni bouton de démarrage par décompte, ni basculement en `COUNTDOWN` côté backend ou clients).
  - **Compteur / chronomètre en haut à gauche :** strictement **masqué** tant que la course est en attente du premier coup de rame (`lobbyWaiting`).
- **Modes `duel_player` (`duel_1v1`) et `multiplayer` (`multi`) :**
  - Le départ est déclenché **soit manuellement par l'organisateur**, **soit automatiquement à la date et heure programmées**.
  - Dans les deux cas, le départ réel n'est donné **qu'après un décompte obligatoire de 15 secondes** (`15 -> 0`).
  - **Compteur / chronomètre en haut à gauche :** strictement **masqué** tant que la course est en attente (`lobbyWaiting`, avant le décompte de 15s). Il n'est affiché que :
    1. pendant le décompte actif `countdown15s` (`15 -> 0`),
    2. pendant / après la course (`racing`, `finished`, `dnf`).
- **Interdiction absolue de fuite du `lobbyEndsAt` (+24h) :**
  - La borne technique serveur `lobbyEndsAt = now + 24h` des salons en attente (manuel / `solo` / `duel_bot`) ne doit **jamais** être exposée comme `startTime` / `startAtServerMs` / `secondsUntilStart`, ni reprise en fallback par `extractTimingFromPayload` côté client (cause historique du bug `1439:52`).

## 3. Checklist avant toute PR touchant les salons / départs
- Vérifier que les tests de non-régression passent sur Backend (`backend/tests/solo-first-stroke.test.js` et `race-lobby-invariants.test.js`), Flutter (`mobile_flutter/test/race_lobby_invariants_test.dart`) et Web (`frontend/tests/`).
