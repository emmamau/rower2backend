# 🚣 Simulateur de Charge Garmin FTMS (Jusqu'à 30 Montres)

Ce simulateur haute fidélité permet de tester la charge de la plateforme en simulant jusqu'à **30 montres Garmin réelles** connectées à des rameurs indoor (Concept2, WaterRower, SmartRow) transmettant leur télémétrie FTMS.

L'agent web intégré fournit un tableau de bord complet pour piloter la flotte, associer des comptes de test par PIN, engager les coureurs sur des courses privées/duels/publiques et monitorer la charge du serveur en temps réel.

---

## 🚀 Démarrage Rapide (Windows)

Double-cliquez simplement sur :
```cmd
simulator/start_simulator.bat
```

Ou manuellement via le terminal :
```bash
cd simulator
python -m pip install -r requirements.txt
python main.py
```
Puis ouvrez votre navigateur sur : **[http://localhost:8080](http://localhost:8080)**.

---

## 🌟 Fonctionnalités Clés

### 1. Agent Web Ergonomique (`http://localhost:8080`)
* **30 Montres Virtuelles individuelles :**
  * Modèles Garmin réalistes (*Forerunner 965*, *Fénix 7 Pro*, *Epix Pro*, *Enduro 3*, *Tactix 7*, etc.).
  * Rameurs simulés (*Concept2 RowErg PM5*, *FTMS Bluetooth*, *WaterRower*).
  * Cartes de contrôle individuelles avec jauges de distance, puissance (W), split (/500m), cadence (SPM) et fréquence cardiaque (BPM).
* **Observabilité & Métriques de Charge Serveur :**
  * **Débit réel :** requêtes par seconde (`req/s`).
  * **Latence réseau & backend :** RTT moyen, minimum, maximum et **p95** (95e percentile).
  * **Code HTTP :** Compteurs `200 OK`, `429 TooManyRequests` (limiteur de débit) et `500 Server Error`.
  * **Bassin 2D animé :** Visualisation de l'avancement des 30 bateaux sur 2000m en temps réel avec classement dynamique.

---

## 🛠️ Modes d'Utilisation

### A. Scénario 1-Clic : Initialisation et Course Complète
1. Cliquez sur le bouton jaune **`⚡ 1-Clic : Initialiser 30 comptes & pré-appairer`**.
   * Le script crée 30 comptes utilisateurs (`test_runner_01` à `30`).
   * Il génère les codes d'appairage Garmin et appaire les 30 montres virtuelles.
   * Les jetons (`deviceToken`) sont sauvegardés localement dans `simulator/virtual_watches.json`.
2. Créez un salon privé ou un duel sur le web (ex: PIN `A8K9Z`).
3. Saisissez ce code dans le champ **`PIN SALON`** de la barre d'outils et cliquez sur **`Engager sélection PIN`**.
4. Cliquez sur **`▶ Démarrer la Télémétrie`**.
   * Les 30 montres transmettent leur position au départ.
   * Dès que le salon passe en `RUNNING` (ou dès le premier coup de rame), la course s'élance !

### B. Scénario Appairage Manuel
1. Sur le frontend web de la plateforme, générez un code d'appairage à 6 caractères pour votre utilisateur.
2. Sur la carte de la montre souhaitée (ex: Montre #1), saisissez ce code dans le champ `PIN 6-CARACT` et cliquez sur **`Appairer`**.
3. La montre obtient son jeton officiel et est désormais liée à cet utilisateur.

### C. Scénario Course Publique
1. Sélectionnez les montres souhaitées (ou cliquez sur *Tout cocher*).
2. Cliquez sur **`Course Publique (Tous)`**.
3. Les montres interrogent le backend pour récupérer l'identifiant de la course horaire et s'enregistrent sur la grille de départ.

### D. Tests de Charge en Production (Bouclier Anti-Triche Actif)
1. Rendez-vous dans le **Dashboard Admin** (`/admin`), onglet **`🛡️ Anti-Triche & Charge`**.
2. Cliquez sur **`🚀 Ouvrir une session de test de charge (2 heures)`** : une clé secrète (ex: `LTK-7F9B1E4A`) est générée.
3. Copiez cette clé et collez-la dans le champ **`🔑 Clé Test Admin`** de l'agent web du simulateur (`http://localhost:8080`), puis cliquez sur **`Définir Clé`**.
4. Toutes les requêtes du simulateur seront acceptées par le backend. Dès l'expiration du délai (ou par clic sur *Réarmer le bouclier*), tout script non autorisé sera immédiatement bloqué (HTTP 403).

---

## ⚡ Modélisation Biomécanique Réaliste (Indiscernable d'un Vrai Joueur)

Le moteur applique fidèlement la physique officielle Concept2 intégrée au backend (`TelemetryValidator`) :
1. **Équation Concept2 :**
   $$\text{Vitesse } v = \left(\frac{P}{2.80}\right)^{1/3} \quad\text{et}\quad \text{Allure } /500m = \frac{500}{v}$$
2. **Fluctuations Humaines :**
   * Légère oscillation stochastique de puissance ($\pm 2.5\%$).
   * Cadence SPM physiquement liée à la puissance ($SPM = 18 + 0.45 \times \sqrt{P} \pm \text{jitter}$).
   * Dérive cardiaque progressive simulant la fatigue physiologique (montée de 130 à 175 BPM au fil des 2000m).
3. **Respect du Limiteur de Cadence (`garminBoostRateLimiter`) :**
   * Chaque montre émet sur `/api/garmin/boost` à **1 Hz** (1 paquet par seconde).
   * Comme chaque montre dispose de son propre `deviceToken` et `deviceId`, le backend autorise les 30 flux concurrents sans déclencher de blocage intempestif.

---

## 📁 Structure des Fichiers

| Fichier | Rôle |
|---|---|
| `main.py` | Serveur FastAPI exposant l'API de contrôle et le dashboard web |
| `engine.py` | Moteur asynchrone haute performance (`aiohttp`) simulant les 30 montres |
| `store.py` | Gestion de l'état des montres, calculs physiques et persistance JSON |
| `test_users_seeder.py` | Automatisation de la création et de l'appairage des comptes de test |
| `guest_swarm.py` | Simulateur CLI d'invités temporaires (1 à 100) via code PIN + Socket.IO |
| `templates/index.html` | Interface Web responsive temps réel (thème Dark Pro Carbon) |
| `virtual_watches.json` | Fichier local contenant les tokens et réglages des montres |
| `start_simulator.bat` | Lanceur Windows en un double-clic |

---

## 👥 Simulateur CLI d'invités temporaires (`guest_swarm.py`, 1 à 100)

Permet de lancer de **1 à 100 invités temporaires** (`SimGuest_001` à `SimGuest_100`) qui rejoignent une course via son code PIN, ouvrent une vraie connexion Socket.IO, restent passifs sans émettre de télémétrie pendant `WAITING` / `COUNTDOWN`, rament dès le départ officiel (`RUNNING`), puis quittent proprement le salon et révoquent leur jeton à l'arrivée (`FINISHED`) ou sur `Ctrl+C`.

### Installation de la dépendance WebSocket
```bash
cd simulator
python -m pip install -r requirements.txt
```

### Exemples de commandes
**10 invités** (allures réparties linéairement de `1:55` à `3:30 / 500m`) :
```bash
python simulator/guest_swarm.py --pin A8K9Z --count 10 --max-pace 1:55
```

**100 invités** (allures réparties linéairement de `1:45` à `3:30 / 500m`, avec clé anti-triche de prod) :
```bash
python simulator/guest_swarm.py --pin PERM1 --count 100 --max-pace 1:45 --backend-url https://rower-api-service.onrender.com --load-test-key LTK-XXXX --stagger-ms 100
```

Options disponibles : `--pin` (obligatoire), `--count` (`1`–`100`), `--max-pace` (`1:45`–`3:30`, défaut `3:30`), `--min-pace` (`1:45`–`3:30`, défaut `3:30`), `--humans` (vrais prénoms internationaux aléatoires + pays), `--backend-url`, `--load-test-key`, `--spoof-signature`, `--stagger-ms` (défaut `100`), `--no-ready`.

---

## 🤖 Pilotage par Telegram

Vous pouvez lancer, suivre et arrêter une simulation d'essaim d'invités directement depuis Telegram :

1. Créez un bot via `@BotFather` et récupérez son token.
2. Renseignez le token soit dans le dashboard web (`http://localhost:8080`, panneau **Pilotage par Telegram**), soit via variables d'environnement :
   ```bash
   set SIMULATOR_TELEGRAM_BOT_TOKEN=123456:ABC-DEF...
   set SIMULATOR_TELEGRAM_ALLOWED_CHAT_IDS=987654321
   ```
3. Envoyez directement dans Telegram :
   * `/sim A8K9Z 15 1:50 2:20 humain` *(ou `A8K9Z 15 1:50 2:20 humain`, ou `A8K9Z 15 1:50-2:20 humain`)* — lance 15 joueurs humains avec de vrais prénoms internationaux aléatoires et leur pays, répartis entre `1:50` et `2:20 / 500m`. Sans l'option `humain` (`human`), les noms restent `SimGuest_001…`. Si une seule allure est fournie (`A8K9Z 15 1:55 humain`), l'allure min vaut `3:30 / 500m`.
   * `/status` — état en direct de la simulation.
   * `/stop` — arrêt immédiat et nettoyage des kayaks.
   * `/backend https://rower-api-service.onrender.com` — changer le serveur cible.
   * `/key LTK-XXXX` — définir la clé admin anti-triche (`/key clear` pour l'effacer).
   * `/id` — afficher votre `chat_id` Telegram pour verrouiller la liste blanche.

URL de prod : https://rower-api-service.onrender.com