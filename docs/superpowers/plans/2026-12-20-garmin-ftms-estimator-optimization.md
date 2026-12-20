# Garmin FTMS Wrist Estimator Optimization Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Réduire significativement l'erreur d'estimation puissance / allure / distance / biomécanique FTMS de l'application Garmin en mode autonome (`WristRowerEstimator.mc`), en particulier sur les efforts doux/courts (séance 5 : `+29 W`, `-12,3 %` de coups) tout en préservant l'immunité aux dérives d'angle de poignet.

**Architecture:** Remplacement progressif du signal d'intensité `aEff` (dominé à 94 % par `drivePeakMs2` et neutralisé par `_aEffSessionBase`) par l'impulsion horizontale signée du tirage (`drive_impulse`, $\Delta v$ en m/s) extraite par projection perpendiculaire à la gravité $\hat{g}$ et suivi adaptatif de l'axe principal de traction $\hat{u}_{\text{pull}}$ en $O(1)$. Chaque étape est d'abord validée en simulation Python (`compare_rowing.py`) sur les 5 couples SmartRow/Garmin de `data/`, puis portée en Monkey C avec tests unitaires (`RowerPowerTest.mc`) et complétée par l'auto-calibration persistante (mode Shadow + correction cubique de distance).

**Tech Stack:** Monkey C (Garmin Connect IQ SDK), PowerShell (`garmin/build-store.ps1`), Python 3.12 (`.venv-analysis` : `numpy`, `pandas`, `scipy`, `fitparse`, `pytest`).

**Spec / Référence d'audit :** [rapport_comparaison.md](file:///C:/Users/Emma/repos/connectiq/rower2backend/rapport_comparaison.md) et [resultat_2026-12-19_20-40-11.txt](file:///C:/Users/Emma/repos/connectiq/rower2backend/resultat/resultat_2026-12-19_20-40-11.txt).

## Global Constraints

- Complexité stricte $O(1)$ en CPU et mémoire par échantillon (25–32 Hz) : aucun tableau dynamique dans la boucle `processAccelSamples`, uniquement des primitives et tampons circulaires pré-alloués.
- Règle d'activation stricte : `WristRowerEstimator` ne publie dans `RowerDataModel` que lorsque `_publishEnabled == true` (jamais d'écrasement d'un rameur BLE/FTMS/SmartRow connecté).
- Plafonds de sécurité inchangés : `MIN_SPM = 10.0f`, `MAX_SPM = 36.0f`, `MIN_WATTS = 0`, `MAX_WATTS = 250`, `MIN_STROKE_INTERVAL_MS = 1650`, `MIN_HANDLE_LENGTH_M = 0.85f`, `MAX_HANDLE_LENGTH_M = 1.25f`.
- Pas d'injection de la fréquence cardiaque (FC) dans la puissance instantanée (lag physiologique +43 à +58 s et dérive cardiaque démontrés dans le benchmark).
- Toute constante recalibrée dans `WristRowerEstimator.mc` doit rester parsable par `_MC_CONST_RE` dans `compare_rowing.py` (format `static const NAME = 0.123f;`).
- Commande tests Python : `.venv-analysis\Scripts\python.exe -m pytest test_compare_rowing.py -v`
- Commande benchmark multi-séances : `.venv-analysis\Scripts\python.exe compare_rowing.py --data-dir data`
- Commande tests + build Garmin : `powershell -NoProfile -ExecutionPolicy Bypass -File garmin\build-store.ps1 -RunTests`

---

### Task 1: Simulation Python (`compare_rowing.py`) — Modèle `drive_impulse` absolu & replay 25 Hz horizontal/signé

**Files:**
- Modify: `compare_rowing.py:45-170` (`DEFAULT_ALGO`, `apply_calibration_to_mc`)
- Modify: `compare_rowing.py:672-815` (`replay_wrist_estimator_25hz`)
- Modify: `compare_rowing.py:1445-1580` (`_simulate_variant`)
- Modify: `compare_rowing.py:2384-2625` et `3172-3600` (`simulate_wrist_improvements`, `optimize_ftms_calibration_multi`, `simulate_wrist_improvements_multi`)
- Test: `test_compare_rowing.py`

**Interfaces:**
- Consumes: `data/smartRow*.csv` et `data/garmin*.fit` (champs FIT `wrist_drive_impulse`, `wrist_spm`, et `SensorLogger` 3 axes).
- Produces:
  - `replay_wrist_estimator_25hz(accel_df, algo=None, mode="legacy"|"horizontal_signed") -> Dict[str, Any]`
  - `_simulate_variant(..., impulse_series=None, impulse_ref=5.60, impulse_exp=0.0, handle_impulse_slope=0.0)`
  - Constantes optimisées multi-séances (`CAL_REF_IMPULSE_MS`, `CAL_IMPULSE_EXP`, `CAL_SPM_EXP`, `POWER_CALIBRATION_FACTOR`, `HANDLE_LEN_BASE_M`, `HANDLE_LEN_IMPULSE_SLOPE`) validées avant tout portage Monkey C.

- [ ] **Step 1: Écrire les tests unitaires Python qui échouent dans `test_compare_rowing.py`**

Ajouter dans `test_compare_rowing.py` un test vérifiant que :
1. `_simulate_variant` en mode `impulse_absolute` différencie deux régimes à même SPM (26 SPM, impulsion `4.76 m/s` vs `6.12 m/s`) contrairement au mode `adaptive_ema` qui converge vers la même puissance.
2. `replay_wrist_estimator_25hz(..., mode="horizontal_signed")` sur un signal synthétique (poussée horizontale + freinage opposé + bruit vertical) détecte des durées de tirage (`mean_drive_ms`) < 900 ms et rejette la composante verticale.

```python
def test_simulate_variant_impulse_absolute_distinguishes_effort_at_same_spm():
    n = 120
    sr_t = np.arange(n, dtype=float)
    base_df = pd.DataFrame({
        "t_s": sr_t,
        "gm_spm": np.full(n, 26.0),
        "gm_power_w": np.full(n, 120.0),
        "sr_power_w": np.full(n, 90.0),
        "sr_pace_s": np.full(n, 157.0),
        "sr_distance_m_tared": np.cumsum(np.full(n, 3.18)),
        "sr_stroke_work_j": np.full(n, 208.0),
        "sr_peak_force_n": np.full(n, 355.0),
        "sr_stroke_length_cm": np.full(n, 95.0),
    })
    aeff = np.full(n, 6.0)
    res_soft = cr._simulate_variant(
        base_df, aeff,
        name="soft",
        power_cal_factor=0.636, ref_boat_speed=3.839,
        spm_exp=0.55, accel_exp=0.0,
        aeff_norm_mode="impulse_absolute",
        impulse_series=np.full(n, 4.76),
        impulse_ref=5.65, impulse_exp=0.35,
        handle_base_m=1.14, handle_impulse_slope=0.14,
    )
    res_hard = cr._simulate_variant(
        base_df, aeff,
        name="hard",
        power_cal_factor=0.636, ref_boat_speed=3.839,
        spm_exp=0.55, accel_exp=0.0,
        aeff_norm_mode="impulse_absolute",
        impulse_series=np.full(n, 6.12),
        impulse_ref=5.65, impulse_exp=0.35,
        handle_base_m=1.14, handle_impulse_slope=0.14,
    )
    assert res_hard["metrics"]["power_w"]["gm_mean"] > res_soft["metrics"]["power_w"]["gm_mean"] + 25.0
    assert res_hard["metrics"]["stroke_length_cm"]["gm_mean"] > res_soft["metrics"]["stroke_length_cm"]["gm_mean"] + 12.0


def test_replay_horizontal_signed_separates_drive_from_braking():
    rate = 25.0
    t = np.arange(0, 20.0, 1.0 / rate)
    x = np.zeros_like(t)
    y = np.zeros_like(t)
    z = np.full_like(t, 1000.0)  # gravité sur Z
    for k in range(8):
        t0 = 1.0 + k * 2.3
        drive_mask = (t >= t0) & (t < t0 + 0.65)
        brake_mask = (t >= t0 + 0.65) & (t < t0 + 1.15)
        x[drive_mask] += 700.0 * np.sin(np.pi * (t[drive_mask] - t0) / 0.65)
        x[brake_mask] -= 650.0 * np.sin(np.pi * (t[brake_mask] - t0 - 0.65) / 0.50)
        z[drive_mask] += 300.0 * np.sin(2.0 * np.pi * (t[drive_mask] - t0) / 0.65)
    accel_df = pd.DataFrame({"t_s": t, "x_mg": x, "y_mg": y, "z_mg": z})
    rep = cr.replay_wrist_estimator_25hz(accel_df, mode="horizontal_signed")
    assert rep["strokes_detected"] >= 6
    assert 450.0 <= rep["mean_drive_ms"] <= 850.0
```

- [ ] **Step 2: Exécuter pytest pour vérifier l'échec attendu**

Run: `.venv-analysis\Scripts\python.exe -m pytest test_compare_rowing.py -k "impulse_absolute or horizontal_signed" -v`
Expected: FAIL (`TypeError: unexpected keyword argument 'impulse_series'` / `'mode'`).

- [ ] **Step 3: Implémenter `impulse_absolute` dans `_simulate_variant` et `mode="horizontal_signed"` dans `replay_wrist_estimator_25hz`**

Dans `compare_rowing.py` :
1. Dans `_simulate_variant`, ajouter les paramètres optionnels `impulse_series: Optional[np.ndarray] = None`, `impulse_ref: float = 5.65`, `impulse_exp: float = 0.0`, `handle_impulse_slope: float = 0.0`. Quand `aeff_norm_mode == "impulse_absolute"` et `impulse_series` est fourni :
   - Calculer `imp_ratio = np.clip(impulse_series / max(impulse_ref, 1.0), 0.60, 1.50)`.
   - Appliquer `v_boat = ref_boat_speed * ((spm / CAL_REF_SPM) ** spm_exp) * (imp_ratio ** impulse_exp)`.
   - Calculer `len_m = np.clip(handle_base_m + (impulse_series - impulse_ref) * handle_impulse_slope, MIN_HANDLE_LENGTH_M, MAX_HANDLE_LENGTH_M)`.
2. Dans `replay_wrist_estimator_25hz`, ajouter `mode: str = "legacy"` :
   - Quand `mode == "horizontal_signed"`, soustraire la projection sur $\hat{g}$ pour obtenir $\vec{a}_{\text{horiz}}$, mettre à jour un axe unitaire $\hat{u}_{\text{pull}}$ par EMA orientée sur les échantillons où $\|\vec{a}_{\text{horiz}}\| > 2.5\,\text{m/s}^2$, et segmenter le drive sur la composante signée lissée $a_{\parallel} = \max(0, \vec{a}_{\text{horiz}} \cdot \hat{u}_{\text{pull}})$.
3. Ajouter une variante `8. Candidat A/B Impulse absolu` dans `simulate_wrist_improvements` et `simulate_wrist_improvements_multi` pour comparer directement le `Loss`, `P.MAE`, `DistErr` et `Long.MAE` sur les 5 séances (et particulièrement la séance 5).

- [ ] **Step 4: Exécuter les tests unitaires Python et le benchmark multi-séances**

Run: `.venv-analysis\Scripts\python.exe -m pytest test_compare_rowing.py -v`
Expected: PASS (100 % des tests verts).

Run: `.venv-analysis\Scripts\python.exe compare_rowing.py --data-dir data`
Expected: Vérifier que la variante `Impulse absolu` abaisse nettement `Loss` sur la séance 5 (`1.330 → < 0.45`) et améliore `Loss` global (`< 0.25`) et `Long.MAE` par rapport à `0. Actuel (0.315)`. Noter les constantes optimales (`CAL_REF_IMPULSE_MS`, `CAL_IMPULSE_EXP`, `CAL_SPM_EXP`, `POWER_CALIBRATION_FACTOR`, `HANDLE_LEN_BASE_M`, `HANDLE_LEN_IMPULSE_SLOPE`) pour Task 3.

- [ ] **Step 5: Commit**

```bash
git add compare_rowing.py test_compare_rowing.py
git commit -m "feat(analysis): add impulse_absolute model and horizontal signed 25Hz replay"
```

---

### Task 2: Signal 25 Hz horizontal & axe de traction signé dans `WristRowerEstimator.mc`

**Files:**
- Modify: `garmin/source/WristRowerEstimator.mc:20-66` (constantes filtrage / axe)
- Modify: `garmin/source/WristRowerEstimator.mc:140-200` (état pré-alloué `_ux, _uy, _uz, _pullAxisInit`)
- Modify: `garmin/source/WristRowerEstimator.mc:440-520` (`resetState`, `clearRhythmState`)
- Modify: `garmin/source/WristRowerEstimator.mc:575-715` (`processAccelSamples`)
- Test: `garmin/source/RowerPowerTest.mc`

**Interfaces:**
- Consumes: Vecteur gravité `(_gx, _gy, _gz)` existant et `_effectiveRateHz`.
- Produces:
  - Signal de traction horizontal signé `aPullSmooth` alimentant la machine à états Drive/Recovery.
  - `effImpulse` = $\int_{a_{\parallel}>0} a_{\parallel}(t)\,dt$ (impulsion de poussée pure, sans redressement du freinage au finish).
  - Test de réorientation gravité sans `sqrt` dans le cas nominal (normes au carré) et calcul de `endHoldSamples` / `motionSec` aligné sur `_effectiveRateHz`.

- [ ] **Step 1: Écrire les tests Monkey C qui échouent dans `garmin/source/RowerPowerTest.mc`**

Ajouter à la fin de `garmin/source/RowerPowerTest.mc` deux tests `(:test)` :
1. `testWristHorizontalSignedRejectsVerticalNoiseAndBrakingLobe` : injecte un cycle de 2.3 s avec poussée horizontale de 0.65 s sur +X, freinage opposé de 0.50 s sur -X, et oscillation verticale sur Z (`±350 mG`). Vérifie que `getLastDriveMs()` reste dans `[420, 880]` ms (le freinage n'est plus fusionné dans le drive) et que la cadence est exacte (`24.5..27.5 SPM`).
2. `testWristHorizontalAxisSurvives90DegWristReorientation` : effectue 6 coups sur +X puis pivote le poignet de 90° (poussée sur +Y) pendant 8 coups ; vérifie que l'axe $\hat{u}_{\text{pull}}$ reconverge en ≤ 3 coups sans tomber à 0 W.

```monkeyc
(:test)
function testWristHorizontalSignedRejectsVerticalNoiseAndBrakingLobe(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(false);
    est.setSampleRateHz(25);

    var n = 25 * 20;
    var x = new [n] as Array<Number>;
    var y = new [n] as Array<Number>;
    var z = new [n] as Array<Number>;
    for (var i = 0; i < n; i++) {
        var t = i.toFloat() / 25.0f;
        var phase = t - (Math.floor(t / 2.3f).toFloat() * 2.3f);
        var ax = 0.0f;
        var az = 1000.0f;
        if (phase >= 0.2f && phase < 0.85f) {
            var u = (phase - 0.2f) / 0.65f;
            ax = 720.0f * Math.sin(3.14159265f * u).toFloat();
            az += 320.0f * Math.sin(6.2831853f * u).toFloat();
        } else if (phase >= 0.85f && phase < 1.35f) {
            var ub = (phase - 0.85f) / 0.50f;
            ax = -680.0f * Math.sin(3.14159265f * ub).toFloat();
        }
        x[i] = ax.toNumber();
        y[i] = 0;
        z[i] = az.toNumber();
    }
    est.processAccelSamples(x, y, z);
    var drvMs = est.getLastDriveMs();
    logger.debug("T65 signed drive: drvMs=" + drvMs + " spm=" + model.strokeRate + " W=" + model.instantPower);
    Test.assert(drvMs >= 420 && drvMs <= 880);
    Test.assert(model.strokeRate >= 24.5f && model.strokeRate <= 27.5f);
    return true;
}
```

- [ ] **Step 2: Lancer les tests Garmin pour vérifier l'échec attendu**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File garmin\build-store.ps1 -RunTests`
Expected: FAIL sur `T65` (`drvMs > 950 ms` car la norme 3D redresse actuellement le freinage `-680 mG` en positif et fusionne les deux lobes).

- [ ] **Step 3: Implémenter la projection horizontale, le suivi de l'axe $\hat{u}_{\text{pull}}$, l'optimisation `sqrt` et `_effectiveRateHz` dans `WristRowerEstimator.mc`**

Dans `garmin/source/WristRowerEstimator.mc` :
1. Ajouter les constantes et primitives d'état (0 allocation dans la boucle) :
   ```monkeyc
   private static const PULL_AXIS_EMA_ALPHA   = 0.08f; // Suivi lent de l'axe principal horizontal
   private static const PULL_AXIS_UPDATE_MIN  = 2.20f; // Seuil de norme horizontale (m/s^2) pour MAJ axe
   private static const GRAVITY_REORIENT_COS2 = 0.8836f; // 0.94^2 (évite sqrt dans le cas nominal)
   ```
   et champs d'instance `_ux as Float = 0.0f; _uy as Float = 0.0f; _uz as Float = 0.0f; _pullAxisInit as Boolean = false;`.
2. Dans `processAccelSamples` :
   - Optimiser le test de réorientation gravité par normes au carré (`dot > 0` et `dot*dot < GRAVITY_REORIENT_COS2 * rawMag2 * gNorm2`).
   - Calculer le vecteur gravité unitaire $(\hat{g}_x, \hat{g}_y, \hat{g}_z)$ (un seul `invG = 1.0f / sqrt(gNorm2)`).
   - Calculer la composante horizontale $\vec{a}_{\text{horiz}} = \vec{a}_{\text{dyn}} - (\vec{a}_{\text{dyn}}\cdot\hat{g})\,\hat{g}$ et sa norme $h = \|\vec{a}_{\text{horiz}}\|$.
   - Mettre à jour $\hat{u}_{\text{pull}}$ lorsqu'on détecte une accélération franche ($h \ge \text{PULL\_AXIS\_UPDATE\_MIN}$) :
     - Si `!_pullAxisInit` : initialiser $\hat{u} = \vec{a}_{\text{horiz}} / h$.
     - Sinon : calculer `proj = dot(a_horiz, u)`. Mettre à jour $\hat{u}$ vers le signe du lobe dominant (si `proj > 0.0f`, EMA directe ; si `_inDrive == false && _secondsSinceStroke >= 3 && proj < -PULL_AXIS_UPDATE_MIN`, autoriser le basculement rapide après rotation 90° du poignet) et renormaliser $\hat{u}$ dans le plan horizontal.
   - Alimenter le filtre FIR 4 échantillons (`_smoothBuf`) par `aPull = (proj > 0.0f) ? proj : 0.0f` (signal de tirage horizontal positif uniquement ; fallback sur `h` uniquement tant que `!_pullAxisInit`).
   - Remplacer `_sampleRateHz` par `rate` (`_effectiveRateHz`) dans le calcul de `endHoldSamples` et `motionSec`.
3. Réinitialiser `_ux, _uy, _uz, _pullAxisInit` dans `resetState()` et `clearRhythmState()`.

- [ ] **Step 4: Lancer la suite complète de tests Garmin**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File garmin\build-store.ps1 -RunTests`
Expected: PASS (tous les 65+ tests Monkey C passent, y compris T48 rotation 90°, T50 tilt mid-session, T65 séparation drive/freinage).

- [ ] **Step 5: Commit**

```bash
git add garmin/source/WristRowerEstimator.mc garmin/source/RowerPowerTest.mc
git commit -m "feat(garmin): project wrist accel to signed horizontal pull axis"
```

---

### Task 3: Loi de puissance & longueur de tirage basées sur `drive_impulse` absolu

**Files:**
- Modify: `garmin/source/WristRowerEstimator.mc:75-125` (constantes `CAL_REF_IMPULSE_MS`, `CAL_IMPULSE_EXP`, `HANDLE_LEN_IMPULSE_SLOPE`, etc.)
- Modify: `garmin/source/WristRowerEstimator.mc:170-190` et `220-290` (`_impBuf`, `estimateDynamicPowerFromImpulse`)
- Modify: `garmin/source/WristRowerEstimator.mc:860-990` (`finalizeDrive` : lissage `_smoothedImpulseMs`, suppression de l'auto-écrasement `_aEffSessionBase` pour la puissance, longueur de tirage pilotée par `_smoothedImpulseMs`)
- Modify: `compare_rowing.py:45-170` (ajout des nouvelles constantes dans `DEFAULT_ALGO` et `apply_calibration_to_mc`)
- Test: `garmin/source/RowerPowerTest.mc`

**Interfaces:**
- Consumes: `effImpulse` (impulsion horizontale signée issue de Task 2) et constantes optimisées issues de Task 1.
- Produces:
  - `public static function estimateDynamicPowerFromImpulse(spm as Float, impulseMs as Float) as Float`
  - `public function getSmoothedImpulseMs() as Float`
  - Estimation `handleLength` (cm) dynamique sur `[85, 125]` cm pilotée par `_smoothedImpulseMs`.
  - Compatibilité conservée des getters FIT existants (`getSmoothedAEff()`, `getLastDriveImpulseMs()`, etc.) afin de ne pas casser `BleDelegate.mc` ni `compare_rowing.py`.

- [ ] **Step 1: Écrire le test Monkey C qui échoue dans `garmin/source/RowerPowerTest.mc`**

Ajouter `testWristImpulseAbsoluteDistinguishesSoftShortVsHardLongAtSameSpm` :
- Alimente l'estimateur à **26 SPM** avec 12 coups courts/doux (amplitude `0.95 m`) → enregistre `softW`, `softLen`.
- Réinitialise puis alimente à **26 SPM** avec 12 coups longs/appuyés (amplitude `1.25 m`) → enregistre `hardW`, `hardLen`.
- Vérifie que `hardW >= softW + 20` et `hardLen >= softLen + 10` (impossible avec l'ancien `_aEffSessionBase` qui reconverge au même point).

```monkeyc
(:test)
function testWristImpulseAbsoluteDistinguishesSoftShortVsHardLongAtSameSpm(logger as Logger) as Boolean {
    var mSoft = newWristModel();
    var eSoft = new WristRowerEstimator(mSoft, null);
    eSoft.setRaceLocked(false);
    wristFeed(eSoft, 25, 14, 2.31f, 0.72f, 0.92f, null);
    var softW = mSoft.instantPower;
    var softLen = mSoft.handleLengthCm;

    var mHard = newWristModel();
    var eHard = new WristRowerEstimator(mHard, null);
    eHard.setRaceLocked(false);
    wristFeed(eHard, 25, 14, 2.31f, 0.72f, 1.32f, null);
    var hardW = mHard.instantPower;
    var hardLen = mHard.handleLengthCm;

    logger.debug("T66 26SPM soft=" + softW + "W/" + softLen + "cm hard=" + hardW + "W/" + hardLen + "cm");
    Test.assert(hardW >= softW + 20);
    Test.assert(hardLen >= softLen + 8);
    return true;
}
```

- [ ] **Step 2: Lancer les tests Garmin pour vérifier l'échec attendu**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File garmin\build-store.ps1 -RunTests`
Expected: FAIL sur `T66` (`softW ≈ hardW` et `softLen ≈ hardLen` à cause de `_aEffSessionBase` et `CAL_ACCEL_EXP = 0.052f`).

- [ ] **Step 3: Implémenter le modèle `drive_impulse` absolu dans `WristRowerEstimator.mc` et synchroniser `compare_rowing.py`**

Dans `garmin/source/WristRowerEstimator.mc` :
1. Définir les constantes calibrées issues de Task 1 :
   - `CAL_REF_IMPULSE_MS` (ex. `5.65f`, valeur exacte issue de Task 1)
   - `CAL_IMPULSE_EXP` (ex. `0.32f`, valeur exacte issue de Task 1)
   - `IMPULSE_RATIO_MIN = 0.65f`, `IMPULSE_RATIO_MAX = 1.45f`
   - `MAX_IMPULSE_STEP_MS = 0.45f`
   - `HANDLE_LEN_IMPULSE_SLOPE` (ex. `0.12f` m par m/s d'impulsion)
   - Ajuster `CAL_SPM_EXP`, `POWER_CALIBRATION_FACTOR`, `HANDLE_LEN_BASE_M` aux valeurs optimisées de Task 1.
2. Filtrer `effImpulse` avec un médian 3 coups (`_impBuf`) + EMA (`IMPULSE_EMA_ALPHA = 0.25f`, startup `0.55f`) + step-cap `±MAX_IMPULSE_STEP_MS` → `_smoothedImpulseMs`.
3. Calculer la puissance via `estimateDynamicPowerFromImpulse(_smoothedSpm, _smoothedImpulseMs)` :
   ```monkeyc
   public static function estimateDynamicPowerFromImpulse(
       spm as Float,
       impulseMs as Float
   ) as Float {
       if (spm < MIN_SPM || impulseMs <= 0.0f) {
           return 0.0f;
       }
       var effSpm = (spm > MAX_SPM) ? MAX_SPM : spm;
       var impRatio = impulseMs / CAL_REF_IMPULSE_MS;
       if (impRatio < IMPULSE_RATIO_MIN) { impRatio = IMPULSE_RATIO_MIN; }
       if (impRatio > IMPULSE_RATIO_MAX) { impRatio = IMPULSE_RATIO_MAX; }
       var spmFactor = Math.pow(effSpm / CAL_REF_SPM, CAL_SPM_EXP).toFloat();
       var impFactor = Math.pow(impRatio, CAL_IMPULSE_EXP).toFloat();
       var vBoat = CAL_REF_BOAT_SPEED_MS * spmFactor * impFactor;
       var watts = ERG_DRAG_CONST * vBoat * vBoat * vBoat * POWER_CALIBRATION_FACTOR;
       if (watts < 0.0f) { watts = 0.0f; }
       var maxW = MAX_WATTS.toFloat();
       if (watts > maxW) { watts = maxW; }
       return watts;
   }
   ```
4. Calculer `rawLenM = HANDLE_LEN_BASE_M + ((_smoothedImpulseMs - CAL_REF_IMPULSE_MS) * HANDLE_LEN_IMPULSE_SLOPE)` clampé sur `[MIN_HANDLE_LENGTH_M, MAX_HANDLE_LENGTH_M]`, suivi du lissage EMA existant.
5. Vérifier/adapter `T63` (`testWristAdaptiveAEffBaselineRejectsWristAngleDrift`) pour refléter la nouvelle immunité (la projection horizontale rejette la dérive d'angle de poignet, et la rotation du poignet ne crée pas de pic `+60 %`).
6. Ajouter les nouvelles constantes dans `DEFAULT_ALGO` et `decimals_map` de `compare_rowing.py` pour que `--apply` fonctionne toujours proprement.

- [ ] **Step 4: Lancer les tests Garmin + Python**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File garmin\build-store.ps1 -RunTests`
Expected: PASS (tous les tests Monkey C verts).

Run: `.venv-analysis\Scripts\python.exe -m pytest test_compare_rowing.py -v`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add garmin/source/WristRowerEstimator.mc garmin/source/RowerPowerTest.mc compare_rowing.py
git commit -m "feat(garmin): drive power and handle length from absolute horizontal drive impulse"
```

---

### Task 4: Seuils adaptatifs coups doux, coasting immobile réactif & nettoyage release

**Files:**
- Modify: `garmin/source/WristRowerEstimator.mc:42-66` (constantes seuils steady, `IMMOBILE_COAST_START_SEC = 3`, `DEBUG_STROKE_LOG = false`)
- Modify: `garmin/source/WristRowerEstimator.mc:630-660` et `720-735` (utilisation des seuils steady quand `_consecutiveStrokes >= 3`)
- Modify: `garmin/source/WristRowerEstimator.mc:1035-1075` (`onOneSecondTick` coasting immobile à 3 s vs actif à 5 s)
- Test: `garmin/source/RowerPowerTest.mc`

**Interfaces:**
- Consumes: `_consecutiveStrokes`, `_activeMotionBudgetSec`, `aPullSmooth`.
- Produces:
  - Détection sans décrochage des coups doux (< 95 W) une fois le rythme établi, sans augmenter les faux départs à l'arrêt.
  - Coasting démarré à `3 s` dès que le poignet est immobile (`wristImmobile == true`), conservé à `5..8 s` quand le poignet bouge encore.
  - Zéro allocation de logs debug par coup en release (`DEBUG_STROKE_LOG = false`).

- [ ] **Step 1: Écrire les tests Monkey C qui échouent dans `garmin/source/RowerPowerTest.mc`**

Ajouter :
1. `testWristSteadyAdaptiveThresholdTracksSoftStrokesAfterLock` : 4 coups normaux pour verrouiller le rythme, suivis de 8 coups doux (`peak ~ 2.5 m/s²`, entre `2.30` et `3.00`) → vérifie que tous les coups doux sont comptés (`strokeCount >= 11`) sans perte de cadence.
2. `testWristImmobileCoastingStartsAt3SecondsWhileActiveHolds5Seconds` : après 6 coups établis, simule 3 ticks sans mouvement (`_activeMotionBudgetSec == 0`) → vérifie que `model.instantPower` a déjà commencé à décroître au tick 3 (réduction des ~15 m fantômes à l'arrêt), alors que si du mouvement poignet persiste, la puissance reste maintenue jusqu'au tick 5.

```monkeyc
(:test)
function testWristImmobileCoastingStartsAt3SecondsWhileActiveHolds5Seconds(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(false);
    wristFeed(est, 25, 6, 2.30f, 0.72f, 1.15f, null);
    var steadyW = model.instantPower;
    Test.assert(steadyW >= 70);

    // Exhaust active motion budget (1-2s) and reach tick 3 immobile
    est.onOneSecondTick();
    est.onOneSecondTick();
    est.onOneSecondTick();
    logger.debug("T68 immobile tick3: steadyW=" + steadyW + " nowW=" + model.instantPower);
    Test.assert(model.instantPower < steadyW);
    return true;
}
```

- [ ] **Step 2: Lancer les tests Garmin pour vérifier l'échec attendu**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File garmin\build-store.ps1 -RunTests`
Expected: FAIL sur `T67` (coups doux rejetés car `MIN_DRIVE_PEAK_MS2 = 3.00f`) et `T68` (`model.instantPower == steadyW` au tick 3 car `IMMOBILE_COAST_START_SEC = 5`).

- [ ] **Step 3: Implémenter les seuils steady, le coasting immobile à 3 s et `DEBUG_STROKE_LOG = false`**

Dans `garmin/source/WristRowerEstimator.mc` :
1. Ajouter :
   ```monkeyc
   private static const DRIVE_START_STEADY_MS2    = 1.55f;
   private static const MIN_DRIVE_PEAK_STEADY_MS2 = 2.30f;
   private static const IMMOBILE_COAST_START_SEC  = 3;
   private static const DEBUG_STROKE_LOG          = false;
   ```
2. Dans `processAccelSamples`, calculer `var startThresh = (_consecutiveStrokes >= 3) ? DRIVE_START_STEADY_MS2 : DRIVE_START_THRESH_MS2;` et dans `finalizeDrive`, `var minPeak = (_consecutiveStrokes >= 3) ? MIN_DRIVE_PEAK_STEADY_MS2 : MIN_DRIVE_PEAK_MS2;`.
3. Dans `onOneSecondTick()`, vérifier que `wristImmobile` déclenche bien le coasting à `IMMOBILE_COAST_START_SEC` (`3 s`), tout en maintenant `coastStartSec >= 5` lorsque `!wristImmobile`.
4. Mettre à jour les assertions de `testWristNoCoastingCliffAndSpikeFilter` si elles vérifiaient un maintien immobile de 4 s.

- [ ] **Step 4: Lancer la suite complète de tests Garmin**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File garmin\build-store.ps1 -RunTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add garmin/source/WristRowerEstimator.mc garmin/source/RowerPowerTest.mc
git commit -m "feat(garmin): add steady soft-stroke thresholds and faster immobile coasting"
```

---

### Task 5: Auto-calibration persistante (Shadow BLE + étalonnage cubique de distance)

**Files:**
- Modify: `garmin/source/UserManager.mc` (getters/setters `Application.Storage` pour `wristUserPowerGain` et `wristUserImpulseRef`)
- Modify: `garmin/source/WristRowerEstimator.mc:270-310` et `1095-1155` (application du gain utilisateur, convergence automatique en mode Shadow, méthode `applyPostSessionDistanceCalibration`)
- Modify: `garmin/source/BleDelegate.mc` (appel de la sauvegarde auto-calibration à l'arrêt du mode Shadow)
- Test: `garmin/source/RowerPowerTest.mc`

**Interfaces:**
- Consumes: `Storage` (`Toybox.Application.Storage`) via `UserManager`, puissance référence `_model.instantPower` en mode Shadow.
- Produces:
  - `UserManager.getWristUserPowerGain() as Float` (défaut `1.0f`, borné `[0.70f, 1.35f]`)
  - `UserManager.setWristUserPowerGain(gain as Float) as Void`
  - `UserManager.resetWristCalibration() as Void`
  - `WristRowerEstimator.applyPostSessionDistanceCalibration(actualDistM as Number, estimatedDistM as Number) as Float`
  - Mise à jour automatique de `wristUserPowerGain` à la fin d'une session Shadow ayant `>= 30` coups valides (`_shadowTotalN >= 30`).

- [ ] **Step 1: Écrire les tests Monkey C qui échouent dans `garmin/source/RowerPowerTest.mc`**

Ajouter `testWristUserCalibrationShadowAndDistanceCubic` :
1. Vérifie que `applyPostSessionDistanceCalibration(2000, 1850)` ajuste le gain d'un facteur $(2000/1850)^3 \approx 1.263$ (borné dans `[0.70, 1.35]`) et le persiste via `UserManager.getWristUserPowerGain()`.
2. Vérifie que `applyPostSessionDistanceCalibration(3000, 1000)` reste strictement borné à `1.35f` (anti-corruption).
3. Vérifie qu'en mode Shadow avec 35 coups où le rameur BLE affiche `150 W` et l'estimateur prédit `120 W`, `stop()` fait converger `UserManager.getWristUserPowerGain()` vers le haut (ex. `> 1.05f` et `<= 1.35f`), et qu'avec `< 30` coups le gain n'est pas modifié.

```monkeyc
(:test)
function testWristUserCalibrationShadowAndDistanceCubic(logger as Logger) as Boolean {
    UserManager.resetWristCalibration();
    Test.assertEqual(1.0f, UserManager.getWristUserPowerGain());

    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    var g1 = est.applyPostSessionDistanceCalibration(2000, 1850);
    logger.debug("T69 cubic gain 2000/1850=" + g1);
    Test.assert(g1 >= 1.20f && g1 <= 1.30f);
    Test.assert(UserManager.getWristUserPowerGain() >= 1.20f);

    var gClamp = est.applyPostSessionDistanceCalibration(4000, 1000);
    Test.assert(gClamp <= 1.351f && gClamp >= 1.349f);

    UserManager.resetWristCalibration();
    return true;
}
```

- [ ] **Step 2: Lancer les tests Garmin pour vérifier l'échec attendu**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File garmin\build-store.ps1 -RunTests`
Expected: FAIL (symboles `getWristUserPowerGain` / `applyPostSessionDistanceCalibration` inexistants).

- [ ] **Step 3: Implémenter la persistance dans `UserManager.mc` et l'auto-calibration dans `WristRowerEstimator.mc`**

1. Dans `garmin/source/UserManager.mc` :
   ```monkeyc
   static const WRIST_GAIN_MIN = 0.70f;
   static const WRIST_GAIN_MAX = 1.35f;

   static function getWristUserPowerGain() as Float {
       var v = Storage.getValue("wristUserPowerGain");
       if (v != null && (v instanceof Float || v instanceof Number)) {
           var f = v.toFloat();
           if (f >= WRIST_GAIN_MIN && f <= WRIST_GAIN_MAX) {
               return f;
           }
       }
       return 1.0f;
   }

   static function setWristUserPowerGain(gain as Float) as Void {
       var g = gain;
       if (g < WRIST_GAIN_MIN) { g = WRIST_GAIN_MIN; }
       if (g > WRIST_GAIN_MAX) { g = WRIST_GAIN_MAX; }
       Storage.setValue("wristUserPowerGain", g);
   }

   static function resetWristCalibration() as Void {
       Storage.deleteValue("wristUserPowerGain");
   }
   ```
2. Dans `garmin/source/WristRowerEstimator.mc` :
   - Charger `_userPowerGain = UserManager.getWristUserPowerGain()` dans `startInternal()` (en mode standalone ; en mode Shadow, évaluer la puissance **sans** gain ou normaliser par `_userPowerGain` pour calculer le ratio `sumRefWatts / sumBaseWristWatts`).
   - Appliquer `_userPowerGain` dans `finalizeDrive()` sur `rawWatts` (avant clamp `[MIN_WATTS, MAX_WATTS]`).
   - Dans `recordShadow()`, accumuler `_shadowRefSum`, `_shadowBaseEstSum` et `_shadowTotalN` (pour `ref >= 50 && ref <= 250`). Dans `stop()` (si `!_publishEnabled && _shadowTotalN >= 30 && _shadowBaseEstSum > 0.0f`), calculer `sessionGain = _shadowRefSum / _shadowBaseEstSum`, lisser avec l'ancien gain (`newGain = 0.70f * oldGain + 0.30f * sessionGain`) et sauvegarder via `UserManager.setWristUserPowerGain(newGain)`.
   - Implémenter `applyPostSessionDistanceCalibration(actualDistM as Number, estimatedDistM as Number) as Float` : si `actualDistM >= 250 && estimatedDistM >= 250`, calculer `ratio = actualDistM.toFloat() / estimatedDistM.toFloat()`, `newGain = _userPowerGain * ratio * ratio * ratio`, sauver via `UserManager.setWristUserPowerGain(newGain)`, recharger `_userPowerGain` et le retourner.

- [ ] **Step 4: Lancer la suite complète de tests Garmin**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File garmin\build-store.ps1 -RunTests`
Expected: PASS (tous les tests verts, y compris T69).

- [ ] **Step 5: Commit**

```bash
git add garmin/source/UserManager.mc garmin/source/WristRowerEstimator.mc garmin/source/BleDelegate.mc garmin/source/RowerPowerTest.mc
git commit -m "feat(garmin): persist shadow auto-calibration and cubic distance gain"
```

---

### Task 6: Validation bout-en-bout, build Store `.iq` & protocole de validation terrain

**Files:**
- Verify: `garmin/source/WristRowerEstimator.mc`
- Verify: `compare_rowing.py`
- Verify: `resultat/` (nouveau rapport généré)

- [ ] **Step 1: Exécuter la suite complète de tests Python + benchmark sur `data/`**

Run: `.venv-analysis\Scripts\python.exe -m pytest test_compare_rowing.py -v`
Expected: PASS.

Run: `.venv-analysis\Scripts\python.exe compare_rowing.py --data-dir data`
Expected: Vérifier l'amélioration chiffrée sur le tableau `[G2]` (`Loss` global, `P.MAE`, `DistErr`) et sur la séance 5 (`smartRow20261219-1955.csv`).

- [ ] **Step 2: Exécuter les tests unitaires Garmin + packaging Store `.iq`**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File garmin\build-store.ps1 -RunTests`
Expected: Compilation sans erreur ni warning bloquant, 100 % des tests Monkey C réussis, package `.iq` généré.

- [ ] **Step 3: Protocole de validation terrain (montre + SmartRow en parallèle)**

À exécuter sur rameur réel (trace FIT niveau 2 `SensorLogger` activée) :
1. **Séance pyramidale / fractionnée** (~10 min) : `2 min @ 20 SPM (~80 W)` → `2 min @ 24 SPM (~120 W)` → `2 min @ 28 SPM (~170 W)` → `1 min @ 31+ SPM (~210 W)` → `2 min récup @ 22 SPM (~90 W)`.
2. **Séance endurance douce / tirage court** (~5 min, `~85–95 W`, `~95–100 cm`) pour vérifier l'absence de décrochage de coups et de surestimation.
3. Relancer `run_compare_rowing.bat` sur le dossier `data/` enrichi pour confirmer la généralisation hors plage `25–27 SPM`.

---

## Critères d'acceptation globaux

| Métrique cible (5 séances `data/`) | Avant (`resultat_2026-12-19`) | Cible après implémentation |
| :--- | :---: | :---: |
| **Coût global (`Loss`)** | `0,315` | **`< 0,22`** |
| **Puissance MAE globale** | `14,1 W` | **`< 10,5 W`** |
| **Séance 5 (douce 89 W) — Biais puissance** | `+29,1 W` (`Loss = 1,33`) | **`< ±10 W` (`Loss < 0,40`)** |
| **Séance 5 — Coups manqués** | `-12,3 %` | **`< 3,5 %`** |
| **Longueur de tirage MAE (séance 5)** | `21,6 cm` | **`< 8 cm`** |
| **Tests Monkey C (`build-store.ps1 -RunTests`)** | PASS | **100 % PASS (tous anciens + nouveaux tests)** |
