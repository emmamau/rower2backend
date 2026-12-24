# Solution Complète : Suivi Rameur FTMS (Backend Express + Frontend Angular + Application Garmin Connect IQ)

Cette solution monorepo permet de suivre en temps réel et d'archiver les séances d'entraînement et les régates sur rameur compatible Bluetooth FTMS.

L'architecture du dépôt est rigoureusement structurée autour de **3 applications interconnectées** :

```
rower2backend/
├── backend/                       # 1. API REST Node.js / Express / TypeScript / PostgreSQL
│   ├── src/                       # Contrôleurs, middleware, routes, services temps réel
│   ├── tests/                     # 24 suites de tests automatisés (sécurité, régate, télémétrie)
│   ├── package.json
│   └── tsconfig.json
│
├── frontend/                      # 2. Application Web Dashboard & Régate Angular 21
│   ├── src/                       # Composants (Cockpit, Régate Canvas, Salons, Administration)
│   ├── public/                    # Assets statiques et manifestes
│   ├── scripts/set-env.js         # Injection dynamique de l'URL API pour Render
│   └── package.json
│
├── garmin/                        # 3. Application Montre Connectée Garmin Connect IQ (Monkey C)
│   ├── source/                    # Code Monkey C (BLE FTMS, UI, Télémétrie REST, I18n)
│   ├── resources/                 # XML drawables, strings, settings, fit_contributions
│   ├── tools/                     # Outils de génération des assets promotionnels du store
│   ├── manifest.xml               # Permissions et montres Garmin supportées
│   ├── monkey.jungle              # Définitions de compilation Connect IQ
│   └── test_fenix7-settings.json  # Paramètres simulateur montre
│
├── docs/                          # Documentation technique, spécifications et captures d'écran
├── render.yaml                    # Blueprint d'orchestration Render (BDD Postgres, API, Frontend)
└── .gitignore                     # Protection globale contre les artefacts de build et clés
```

---

## 🏗️ Déploiement Blueprint sur Render (`render.yaml`)

Le fichier [`render.yaml`](./render.yaml) orchestre automatiquement la chaîne complète :

```yaml
databases:
  - name: rower-postgres-db
    databaseName: rower_db
    user: rower_user
    plan: free

services:
  # 1. API Backend Node.js
  - type: web
    name: rower-api-service
    env: node
    plan: free
    rootDir: backend
    buildCommand: npm install && npm run build
    startCommand: npm start
    envVars:
      - key: DATABASE_URL
        fromDatabase:
          name: rower-postgres-db
          property: connectionString

  # 2. Application Front Web Angular
  - type: web
    name: rower-dashboard-frontend
    env: static
    plan: free
    rootDir: frontend
    buildCommand: npm install && npm run build
    staticPublishPath: dist/frontend/browser
    routes:
      - type: rewrite
        source: /*
        destination: /index.html
    envVars:
      - key: API_URL
        fromService:
          type: web
          name: rower-api-service
          property: host
```

### Transmission de l'URL API au frontend :
1. Dans `render.yaml`, la variable `API_URL` est fournie dynamiquement au frontend à partir de la propriété `host` du service backend `rower-api-service`.
2. Lors du build Render (`npm run build`), le script [`frontend/scripts/set-env.js`](./frontend/scripts/set-env.js) s'exécute automatiquement **avant** `ng build`.
3. Il lit la variable d'environnement `API_URL`, formate le protocole HTTPS si nécessaire, et génère le fichier `src/environments/environment.prod.ts`.
4. Angular compile ensuite l'application en intégrant directement l'URL d'API de Render dans les bundles de production.

---

## 💻 Démarrage en local (Développement)

### 1. Démarrer le Backend
```bash
cd backend
npm install
npm run build
npm start
```
*Le serveur écoute sur `http://localhost:3000`.*

### 2. Démarrer le Frontend Angular
```bash
cd frontend
npm install
npm start
```
*Accessible sur `http://localhost:4200`.*

### 3. Application Garmin
- Fichier binaire pour test direct (USB) : `garmin/bin/RowerApp_fenix7.prg`.
- Fichier de déploiement pour le store : `garmin/bin/RowerApp.iq`.
- Outil de génération des bannières du store : `garmin/tools/generate_store_assets/generate_all.ps1`.
- Configuration de l'URL : gérée via `garmin/source/AppEnvConfig.mc` (commutée automatiquement par `garmin/build-store.ps1 -Env dev|prod`).

---

## 🔒 Isolation DEV (`develop`) vs PROD (`main` + tag `v*.*.*`)

| Composant | DEV (`develop`, non tagué) | PROD (`main` + tag `v*.*.*`) |
|---|---|---|
| **Render PostgreSQL** | `rowerrace-db-dev` (plan `free`) | `rower-postgres-db` (plan payant) |
| **Render API** | `rowerrace-api-dev` (`autoDeploy: true`) | `rower-api-service` (`autoDeploy: false`, tag-gated) |
| **Render Front Web** | `rowerrace-web-dev` (`*.onrender.com`, `noindex`) | `rower-dashboard-frontend` (`rowerrace.com`) |
| **Flutter Android** | Flavor `dev` (`com.rowerrace.appmobile.dev`, **RowerRace Dev**, badge `DEV`) | Flavor `prod` (`com.rowerrace.appmobile`, **RowerRace**) |
| **Garmin Connect IQ** | `.prg` local uniquement (`rowerrace-api-dev`, `.iq` bloqué) | `.iq` Store (`rower-api-service`, garde-fou `main` + tag `v*.*.*`) |

### Commandes de build DEV vs PROD

#### Front Web (Angular)
```bash
cd frontend
npm run build:dev     # Cible https://rowerrace-api-dev.onrender.com + badge DEV
npm run build:prod    # Cible https://rower-api-service.onrender.com
```
*(En mode `APP_ENV=dev`, `scripts/set-env.js` refuse de compiler si `API_URL` pointe vers `rower-api-service` ou `rowerrace.com`.)*

#### Mobile Flutter (Android)
```bash
cd mobile_flutter
# Build DEV (APK installable côte à côte : com.rowerrace.appmobile.dev / "RowerRace Dev")
flutter build apk --release --flavor dev \
  --dart-define=ENV=dev \
  --dart-define=API_URL=https://rowerrace-api-dev.onrender.com \
  --dart-define=WEB_URL=https://rowerrace-web-dev.onrender.com

# Build PROD (Play Store AAB - à déclencher via GitHub Actions sur tag v*.*.* sur main)
flutter build appbundle --release --flavor prod \
  --dart-define=ENV=prod \
  --dart-define=API_URL=https://rower-api-service.onrender.com \
  --dart-define=WEB_URL=https://rowerrace.com \
  --dart-define=APP_VERSION=1.0.41
```

#### Garmin Connect IQ (Monkey C)
```powershell
# Build DEV (.prg local / sideload - refuse la génération .iq)
.\garmin\build-store.ps1 -Env dev -Device fenix7

# Build PROD (.iq Store - vérifie que HEAD est sur main avec un tag vX.Y.Z)
.\garmin\build-store.ps1 -Env prod -RunTests
```

### Variables d'environnement manuelles à configurer sur Render (DEV)
Sur le service **`rowerrace-api-dev`** (dashboard Render) :
- `DATABASE_URL` : auto-injectée depuis `rowerrace-db-dev` via `render.yaml`
- `JWT_SECRET` : auto-générée via `generateValue: true` (distincte de la PROD)
- `APP_ENV=dev`, `FRONTEND_URL=https://rowerrace-web-dev.onrender.com`, `CORS_ORIGINS=https://rowerrace-web-dev.onrender.com,http://localhost:4200,http://127.0.0.1:4200` (définis dans `render.yaml`)
- `FLUTTER_APP_SECRET` : secret HMAC DEV (à distinguer de la PROD si souhaité)
- `RESEND_API_KEY` & `EMAIL_FROM` : clé API email sandbox/DEV (ou laisser vide pour désactiver les envois)
- `STRIPE_SECRET_KEY` & `STRIPE_WEBHOOK_SECRET` : clés Stripe **test** (`sk_test_...`, `whsec_...`) — **jamais** les clés live

### Secrets GitHub Actions requis
- **Render PROD Deploy Hook** (`deploy-render-prod.yml`) :
  - `RENDER_API_PROD_DEPLOY_HOOK_URL` (Deploy Hook du service `rower-api-service`)
  - `RENDER_WEB_PROD_DEPLOY_HOOK_URL` (Deploy Hook du service `rower-dashboard-frontend`)
- **Play Store AAB** (`build-aab.yml`, existants) : `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_PASSWORD`, `KEY_ALIAS`
