# Rapport d'analyse comparative : SmartRow (vérité terrain) vs Garmin autonome

> **Séance analysée** : 13 décembre 2026 — 2 000 m WaterRower  
> **Vérité terrain** : [smartrow.csv](file:///c:/Users/Emma/repos/connectiq/rower2backend/data/smartrow.csv) (poulie SmartRow, 259 coups, 598 s)  
> **Montre autonome** : [garmin.csv](file:///c:/Users/Emma/repos/connectiq/rower2backend/data/garmin.csv) (export 1 Hz, 568 points, 567 s, mode poignet sans rameur connecté)  
> **Code audité** : [WristRowerEstimator.mc](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/WristRowerEstimator.mc) et [RowerDataModel.mc](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/RowerDataModel.mc)  
> **Script reproductible** : [compare_rowing.py](file:///c:/Users/Emma/repos/connectiq/rower2backend/compare_rowing.py)

---

## 1. Synthèse exécutive

L'analyse chiffrée met en évidence un contraste très net entre la **détection de cadence** (excellente) et l'**estimation de puissance / biomécanique** (fortement bruitée et surestimée) :

1. **La cadence (`SPM`) est très fiable** : biais de **+0,06 SPM**, MAE de **0,38 SPM** (1,5 %), $r = 0{,}844$. Le comptage des coups ne dérive que de **-3,44 %** (-8,3 coups sur 242,3 coups dans la fenêtre alignée).
2. **La puissance est surestimée de +20,5 W (+20,1 %) en moyenne** (MAE = **21,24 W**, RMSE = **31,44 W**) et **décorrélée de la réalité** ($r = -0{,}173$), avec des pics parasites jusqu'à **180 W** alors que SmartRow reste stable entre **99 et 108 W**.
3. **Cause racine identifiée** : la variable interne `_smoothedAEff` (intensité cinétique au poignet), reconstruite analytiquement depuis `garmin.csv`, varie d'un facteur **×3,1** (`3,24` à `10,13 m/s²`, p90 = `9,35 m/s²`) sous l'effet de variations d'angle de poignet / de prise de poignée. Or :
   - $r(\text{aEff}, \text{Puissance SmartRow}) = \mathbf{-0{,}172}$ (aucune corrélation positive avec la puissance réelle) ;
   - $r(\text{aEff}, \text{Puissance Garmin}) = \mathbf{+0{,}970}$ (**94 % de la variance** de la puissance Garmin provient de ce bruit !).
4. **Effet domino sur toutes les métriques dérivées** : la surestimation et les pics de puissance entraînent une allure trop rapide (**-7,51 s/500m**), une dérive de distance de **+109,0 m (+5,84 %, soit +11,64 m/min)** faisant atteindre 2 000 m ~21 s trop tôt, ainsi que des surestimations de travail (**+46,75 J**), force max (**+39,96 N**) et longueur de tirage (**+9,16 cm**).
5. **Gain prouvé par simulation Python** : la combinaison d'une **normalisation adaptative lente de `a_eff`** (EMA O(1)), d'une **réduction de `CAL_ACCEL_EXP` (`0.22 -> 0.06`)** et d'une **recalibration des constantes** réduit la MAE de puissance de **21,2 W à 6,1 W (-71 %)**, la RMSE de **31,4 W à 7,7 W (-75 %)**, l'erreur de distance finale de **+108,5 m à -8,3 m (-92 %)** (et **-0,5 m** à lag = 0 s), et divise par ~3 les erreurs de force, travail et longueur de tirage.

---

## 2. Synchronisation temporelle et harmonisation

### 2.1 Structure des fichiers

| Source | Format | Fréquence | Plage UTC | Durée | Distance brute | Coups bruts |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **SmartRow** | CSV (`;`, décimale `,`) | Par coup (~2,3 s) | `13:35:22Z` → `13:45:20Z` | 598 s | 2 000 m | 259 |
| **Garmin** | CSV (`,`, décimale `.`) | 1 Hz fixe (`dt = 1.0 s`) | `13:35:32Z` → `13:44:59Z` | 567 s | 2 000 m | 238 |

- **Décalage de démarrage** : Garmin démarre **+10,0 s** après SmartRow et termine **21,0 s** avant (car sa distance intégrée atteint 2 000 m plus vite).
- **Corrélation croisée sur la cadence (régime établi $t \ge 20\text{ s}$)** :
  - À `lag = 0 s` : $r = 0{,}7813$ (et $r = 0{,}6686$ sur toute la fenêtre).
  - Décalage optimal détecté : **`best_lag = +15 s`** $\Rightarrow r = \mathbf{0{,}8482}$ (combinaison du décalage d'horloge téléphone/montre et du retard de phase du filtre médian 3 coups + EMA de la montre).
- Les tableaux ci-dessous sont présentés **après application du décalage optimal (+15 s)** sur une grille commune **1 Hz** (563 s de recouvrement). Les valeurs de sensibilité à `lag = 0 s` sont cohérentes à < 1 W près (mentionnées dans la section simulation).

---

## 3. Analyse comparative détaillée

### 3.1 Tableau global par métrique (grille 1 Hz alignée, `lag = +15 s`)

| Métrique | SmartRow (moy) | Garmin (moy) | Biais (GM - SR) | MAE | RMSE | Erreur rel. (%) | Pearson $r$ | $R^2$ (NS) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **Cadence (SPM)** | 25,8 | 25,9 | **+0,06** | **0,38** | **0,51** | **1,5 %** | **0,844** | **0,690** |
| **Coups cumulés recalés (#)** | 122,8 | 118,7 | -4,10 | 4,10 | 4,90 | 3,3 % | 1,000 | 0,995 |
| **Puissance (W)** | 102,1 | 122,7 | **+20,52** | **21,24** | **31,44** | **20,8 %** | **-0,173** | -47,983 |
| **Allure (/500 m, s)** | 150,2 | 142,7 | **-7,51** | **8,01** | **11,31** | **5,3 %** | **-0,190** | -22,931 |
| **Distance cumulée recalée (m)** | 931,2 | 992,3 | **+61,03** | 61,03 | 69,67 | 6,6 % | 1,000 | 0,983 |
| **Force max (N)** | 365,6 | 405,6 | **+39,96** | **47,95** | **75,78** | **13,1 %** | **-0,160** | -26,959 |
| **Travail / coup (J)** | 237,6 | 284,4 | **+46,75** | **48,28** | **72,52** | **20,3 %** | **-0,038** | -39,634 |
| **Longueur du tirage (cm)** | 105,3 | 114,4 | **+9,16** | **9,20** | **10,37** | **8,7 %** | 0,295 | -7,549 |
| **Qualité du coup (%)** | 61,8 | 0,0 *(non calculé)* | — | — | — | — | — | — |

> **Note sur la qualité du coup** : SmartRow fournit la courbe de force complète `#0..#24 (N)`, ce qui donne un facteur de forme réel $\text{Work} / (F_{\max} \cdot L) = \mathbf{61{,}8\,\%}$ (écart-type 1,7 %). En mode autonome Garmin, `x_stroke_quality_0_16` vaut volontairement `0` (`updateBiomechStats(false)` dans [RowerDataModel.mc](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/RowerDataModel.mc#L190)) car la force est elle-même dérivée du travail via un facteur fixe `0.61`.

### 3.2 Dérive cumulée dans le temps (recalée à $t = 0$ de la fenêtre commune)

| Jalon | Temps | Distance SR | Distance GM | Écart Dist. | Coups SR | Coups GM | Écart Coups |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **25 %** | 140 s | 467,0 m | 493,0 m | **+26,0 m (+5,57 %)** | 63,5 | 63,0 | -0,5 (-0,79 %) |
| **50 %** | 281 s | 928,7 m | 996,0 m | **+67,3 m (+7,25 %)** | 123,3 | 119,0 | -4,3 (-3,51 %) |
| **75 %** | 422 s | 1 396,0 m | 1 494,0 m | **+98,0 m (+7,02 %)** | 183,0 | 176,0 | -7,0 (-3,83 %) |
| **100 %** | 562 s | 1 866,0 m | 1 975,0 m | **+109,0 m (+5,84 %)** | 242,3 | 234,0 | -8,3 (-3,44 %) |
| **Taux** | — | — | — | **+11,64 m/min** | — | — | **-0,89 coup/min** |

### 3.3 Analyse par plages de cadence (vérité terrain SmartRow)

| Plage SPM | Durée | SPM (Biais / MAE) | Puissance (Biais / MAE / RMSE) | Allure (Biais / MAE) | Force max (Biais / MAE) | Longueur (Biais / MAE) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **< 20 SPM** | 0 s | *(absent de cette séance)* | — | — | — | — |
| **20–26 SPM** | 429 s | +0,10 / 0,40 | **+20,95 W** / 21,78 W / **34,08 W** | -7,43 s / 8,02 s | +41,25 N / 51,58 N | +8,78 cm / 8,83 cm |
| **> 26 SPM** | 134 s | -0,07 / 0,31 | **+19,15 W** / 19,52 W / **20,82 W** | -7,78 s / 7,99 s | +35,81 N / 36,35 N | +10,39 cm / 10,39 cm |

> **Observation clé** : la RMSE de puissance est **64 % plus élevée** sur la plage `20–26 SPM` (`34,08 W`) que sur `> 26 SPM` (`20,82 W`), non pas à cause de la cadence, mais parce que la plage `20–26 SPM` correspond au milieu/fin de séance (Q2–Q4) où surviennent les dérives d'angle de poignet (`a_eff`).

### 3.4 Évolution par quartiles temporels (dérive non stationnaire)

| Quartile | Fenêtre | SPM SR / GM | Puissance SR / GM | Biais Puiss. | Longueur SR / GM |
| :---: | :---: | :---: | :---: | :---: | :---: |
| **Q1** | 0–139 s | 27,2 / 27,2 | 102,7 / 122,1 W | **+19,4 W** | 101,1 / 111,3 cm |
| **Q2** | 140–280 s | 25,4 / 25,5 | 98,7 / 128,4 W | **+29,7 W** | 104,7 / 116,3 cm |
| **Q3** | 281–421 s | 25,4 / 25,4 | 102,4 / 124,7 W | **+22,3 W** | 107,2 / 117,5 cm |
| **Q4** | 422–562 s | 25,4 / 25,6 | 104,9 / 115,5 W | **+10,6 W** *(pics jusqu'à 180 W en fin de Q4)* | 108,1 / 112,6 cm |

---

## 4. Audit de l'algorithme actuel (`WristRowerEstimator.mc` & `RowerDataModel.mc`)

### 4.1 Pourquoi chaque métrique dérive

1. **Sensibilité excessive à l'accélération poignet `a_eff` ([WristRowerEstimator.mc](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/WristRowerEstimator.mc#L88-L94), [L278-L281](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/WristRowerEstimator.mc#L278-L281))** :
   - Formule actuelle :
     $$v_{\text{boat}} = 3{,}93 \cdot \left(\frac{\text{SPM}}{24}\right)^{0{,}45} \cdot \left(\frac{a_{\text{eff}}}{5{,}60}\right)^{0{,}22}, \quad P = 2{,}80 \cdot v_{\text{boat}}^3 \cdot 0{,}655$$
   - L'exposant effectif sur $a_{\text{eff}}$ dans $P$ est $3 \times 0{,}22 = \mathbf{0{,}66}$.
   - Sur un capteur poignet seul, la norme 3D d'accélération dynamique `a_eff` dépend fortement de l'inclinaison du poignet, de la flexion au catch et de l'à-coup au finish. Sur cette séance, `_smoothedAEff` passe de `4,4` à `10,1 m/s²` sans variation correspondante de la puissance réelle ($r = -0{,}172$). Un doublement parasite de `a_eff` génère un faux pic de puissance de $2^{0{,}66} = +58\,\%$ (observé en minutes 3–4 et minute 9 : `105 W -> 174–180 W`).

2. **Baseline de puissance calibrée ~17–20 % trop haut ([WristRowerEstimator.mc](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/WristRowerEstimator.mc#L88-L90))** :
   - `CAL_REF_BOAT_SPEED_MS = 3.93f` (précédemment augmenté de +14,2 % en watts vs `3.76f`) combiné à `POWER_CALIBRATION_FACTOR = 0.655f` donne `111,3 W` à 24 SPM et `120,8 W` à 25,5 SPM pour `a_eff = 5,60`, alors que SmartRow mesure `~102 W` à 25,5 SPM.

3. **Dérive de distance par intégration directe de la puissance surestimée ([RowerDataModel.mc](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/RowerDataModel.mc#L544-L558))** :
   - Chaque seconde, `onOneSecondTick` intègre $v = (P / 2{,}80)^{1/3}$. Un biais de +20 % sur $P$ se traduit mécaniquement par $(1{,}20)^{1/3} - 1 \approx +6{,}3\,\%$ sur la vitesse et donc la distance — exactement les **+5,84 % (+109,0 m)** mesurés !

4. **Longueur de tirage trop longue et polluée par `a_eff` ([WristRowerEstimator.mc](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/WristRowerEstimator.mc#L107-L109), [L961](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/WristRowerEstimator.mc#L961))** :
   - `HANDLE_LEN_BASE_M = 1.13f` est supérieur de **+7,7 cm** à la moyenne réelle SmartRow (`105,3 cm`).
   - La pente `HANDLE_LEN_SLOPE = 0.025f` fait bondir la longueur estimée à `123 cm` dès que `a_eff` monte à `9–10 m/s²`.

5. **Travail par coup et Force max ([WristRowerEstimator.mc](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/WristRowerEstimator.mc#L115-L116), [L982-L983](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/WristRowerEstimator.mc#L982-L983))** :
   - `FORCE_FORM_FACTOR = 0.61f` est **déjà très juste** (SmartRow réel = `0,618`).
   - Les biais sur `Work` (+46,75 J) et `PeakForce` (+39,96 N) sont des **conséquences directes** du biais et des pics sur `Watts` (et secondairement sur `estLenM`).

6. **Sous-comptage léger des coups (-3,44 %)** :
   - Principalement dû à quelques coups rejetés par `MIN_PEAK_ASYMMETRY_RATIO` / `DRIVE_END_PEAK_FRAC` dont l'intervalle ne tombe pas exactement dans la fenêtre harmonique `HARMONIC_RATIO_TOL = 0.30f` ([L61](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/WristRowerEstimator.mc#L61), [L748-L760](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/WristRowerEstimator.mc#L748-L760)). Impact faible et acceptable (-0,89 coup/min).

---

## 5. Propositions d'évolution embarquables et validation par simulation

Toutes les règles ci-dessous sont **O(1) en CPU et mémoire** (quelques flottants d'état, zéro ML lourd, 100 % compatibles Garmin Connect IQ) :

### Règles proposées
1. **Règle A — Recalibration du gain de puissance (`POWER_CALIBRATION_FACTOR`)** :
   - Passer `POWER_CALIBRATION_FACTOR` de `0.655f` à **`0.556f`** (ou équivalent via `CAL_REF_BOAT_SPEED_MS` de `3.93f` à `3.72f`), ce qui recentre la puissance de référence sur la vérité terrain WaterRower SmartRow.
2. **Règle B — Normalisation adaptative de `a_eff` + réduction de `CAL_ACCEL_EXP`** :
   - Maintenir une baseline lente en ligne `_aEffSessionBase` (EMA avec $\alpha \approx 0{,}008$ par seconde, soit $\tau \approx 125\text{ s}$, ou $\alpha \approx 0{,}02$ par coup) afin d'absorber les dérives lentes d'angle de poignet et de prise de poignée.
   - Remplacer `(aEff / 5.60)^0.22` par `clamp(aEff / _aEffSessionBase, 0.80, 1.25)^0.06` (`CAL_ACCEL_EXP : 0.22f -> 0.06f`).
   - **Avantage** : élimine les faux pics de +60 % dus au poignet tout en conservant une modulation réaliste (~±4 à ±10 % en watts) lors d'une vraie accélération ou d'un sprint court.
3. **Règle C — Recalibration biomécanique (`HANDLE_LEN_*` et `FORCE_FORM_FACTOR`)** :
   - Ajuster `HANDLE_LEN_BASE_M` de `1.13f` à **`1.05f`** et réduire `HANDLE_LEN_SLOPE` de `0.025f` à **`0.008f`** (alimenté par `aEff` normalisé).
   - Ajuster `FORCE_FORM_FACTOR` de `0.61f` à **`0.618f`** (facteur de forme empirique mesuré sur la courbe SmartRow).

### Tableau comparatif Avant / Après (simulation Python sur `garmin.csv` vs `smartrow.csv`)

#### A. Avec alignement par corrélation croisée (`lag = +15 s`)

| Variante simulée | Puiss. Biais | Puiss. MAE | Puiss. RMSE | Allure MAE | Écart Dist. finale | Force MAE | Travail MAE | Long. MAE |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **0. Actuel (`WristRowerEstimator.mc`)** | +20,5 W | 21,2 W | 31,4 W | 8,01 s | **+108,5 m** | 51,0 N | 49,1 J | 7,9 cm |
| **1. Gain seul (`POWER_CAL = 0.550`)** | -0,0 W | 15,9 W | 20,1 W | 7,74 s | -8,6 m | 53,6 N | 37,2 J | 7,9 cm |
| **2. Anti-dérive `aEff` (EMA + `ACCEL_EXP = 0.06`)** | -0,9 W | 6,1 W | 7,7 W | 3,20 s | -8,3 m | 27,0 N | 14,0 J | 7,3 cm |
| **3. Ablation SPM pur (`ACCEL_EXP = 0.00`)** | -0,4 W | 4,7 W | 6,5 W | 2,34 s | -5,3 m | 12,7 N | 10,4 J | 2,7 cm |
| **4. Combinaison complète (Recommandée)** | **-0,9 W** | **6,1 W (-71 %)** | **7,7 W (-75 %)** | **3,20 s (-60 %)** | **-8,3 m (-92 %)** | **15,9 N (-69 %)** | **14,0 J (-71 %)** | **3,1 cm (-61 %)** |

#### B. Vérification de sensibilité sans décalage temporel (`lag = 0 s`, UTC brut)

| Variante simulée | Puiss. Biais | Puiss. MAE | Puiss. RMSE | Allure MAE | Écart Dist. finale | Force MAE | Travail MAE | Long. MAE |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **0. Actuel (`WristRowerEstimator.mc`)** | +19,7 W | 20,7 W | 30,5 W | 7,76 s | **+107,3 m** | 49,1 N | 47,6 J | 7,5 cm |
| **4. Combinaison complète (Recommandée)** | **+0,0 W** | **6,5 W (-69 %)** | **7,8 W (-74 %)** | **3,20 s (-59 %)** | **-0,5 m (-99,5 %)** | **15,1 N (-69 %)** | **14,0 J (-71 %)** | **3,0 cm (-60 %)** |

---

## 6. Limites et précautions avant déploiement

1. **Échantillon mono-séance et plage d'intensité étroite** : cette séance se déroule intégralement entre `25` et `28 SPM` (`99–111 W`, aucun segment `< 20 SPM` ni sprint `> 30 SPM` / `> 180 W`). Avant de figer définitivement `POWER_CALIBRATION_FACTOR` et `CAL_SPM_EXP`, il est fortement recommandé de relancer `compare_rowing.py` sur **2 à 3 séances complémentaires** incluant une séance lente (`18–20 SPM`) et une séance fractionnée (`28–32 SPM`, `150–220 W`).
2. **Choix entre Variante 3 (SPM pur) et Variante 4 (EMA `a_eff` + `ACCEL_EXP = 0.06`)** : la Variante 3 obtient les erreurs les plus basses sur cette séance d'endurance régulière, mais la **Variante 4** est préférable en production car elle préserve la détection d'une poussée plus forte à cadence égale tout en supprimant > 90 % de l'erreur causée par la dérive du poignet.
3. **Code source non modifié** : aucune ligne de [WristRowerEstimator.mc](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/WristRowerEstimator.mc) ni de [RowerDataModel.mc](file:///c:/Users/Emma/repos/connectiq/rower2backend/garmin/source/RowerDataModel.mc) n'a été modifiée. En attente de votre validation pour appliquer les changements retenus.
