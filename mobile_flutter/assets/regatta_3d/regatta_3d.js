(function () {
  'use strict';

  function notifyFlutter(payload) {
    try {
      if (window.Regatta3DBridge && typeof window.Regatta3DBridge.postMessage === 'function') {
        window.Regatta3DBridge.postMessage(JSON.stringify(payload));
      }
    } catch (_) {}
  }

  function hasWebGL2() {
    try {
      var canvas = document.createElement('canvas');
      return !!(window.WebGL2RenderingContext && canvas.getContext('webgl2'));
    } catch (_) {
      return false;
    }
  }

  var sceneReadySent = false;
  window.addEventListener('error', function (ev) {
    if (!sceneReadySent) {
      notifyFlutter({ type: 'webgl_unsupported', error: ev && ev.message ? ev.message : 'js_error' });
    }
  });

  if (typeof THREE === 'undefined' || !hasWebGL2()) {
    notifyFlutter({ type: 'webgl_unsupported' });
    return;
  }

  // --- Configuration & État ---
  var QUALITY_PRESETS = {
    eco: { pixelRatio: 1.0, shadows: false, trees: 110, fish: 12, birds: 6, wakeParticles: 24, waterSegments: 64 },
    balanced: { pixelRatio: 1.5, shadows: true, trees: 220, fish: 24, birds: 12, wakeParticles: 48, waterSegments: 96 },
    ultra: { pixelRatio: 2.0, shadows: true, trees: 360, fish: 36, birds: 18, wakeParticles: 80, waterSegments: 128 }
  };

  var LIGHTING_PRESETS = {
    morning: {
      skyTop: 0x1b4b7a,
      skyHorizon: 0xffcfa0,
      fogColor: 0xd9b89c,
      fogDensity: 0.0014,
      sunColor: 0xffd59e,
      sunIntensity: 1.45,
      sunPos: [140, 55, 160],
      hemiSky: 0x9ec8f0,
      hemiGround: 0x2a3b2c,
      hemiIntensity: 0.75,
      waterDeep: 0x072c44,
      waterShallow: 0x17627a
    },
    day: {
      skyTop: 0x0f5ea8,
      skyHorizon: 0x9bd4f5,
      fogColor: 0x8cc6e8,
      fogDensity: 0.0010,
      sunColor: 0xfff8e7,
      sunIntensity: 1.75,
      sunPos: [110, 140, 90],
      hemiSky: 0xbfe4ff,
      hemiGround: 0x2d4a36,
      hemiIntensity: 0.85,
      waterDeep: 0x053352,
      waterShallow: 0x0e7490
    },
    sunset: {
      skyTop: 0x1c1438,
      skyHorizon: 0xff7b54,
      fogColor: 0xc86d5c,
      fogDensity: 0.0016,
      sunColor: 0xff8c42,
      sunIntensity: 1.5,
      sunPos: [180, 28, -140],
      hemiSky: 0xff9d76,
      hemiGround: 0x1d1b2f,
      hemiIntensity: 0.65,
      waterDeep: 0x091a30,
      waterShallow: 0x264863
    }
  };

  var state = {
    cameraMode: 'chase',
    quality: 'balanced',
    lighting: 'day',
    targetDistance: 2000,
    myUserId: '',
    followedUserId: '',
    isRaceActive: false,
    myNamePosition: 'auto',
    opponentNamePosition: 'auto'
  };

  var LANE_WIDTH = 6.5; // largeur visuelle confortable entre couloirs
  var MAX_LANES = 8;
  var COURSE_HALF_WIDTH = (MAX_LANES * LANE_WIDTH) * 0.5 + 8;

  // --- Scène, Caméra, Renderer ---
  var container = document.getElementById('canvas-container');
  var labelsLayer = document.getElementById('labels-layer');

  var initW = window.innerWidth || document.documentElement.clientWidth || 1;
  var initH = window.innerHeight || document.documentElement.clientHeight || 1;
  var lastW = initW;
  var lastH = initH;

  var scene = new THREE.Scene();
  var camera = new THREE.PerspectiveCamera(58, initW / initH, 0.2, 2600);
  var renderer;
  try {
    renderer = new THREE.WebGLRenderer({ antialias: true, powerPreference: 'high-performance' });
  } catch (e) {
    notifyFlutter({ type: 'webgl_unsupported', error: String(e) });
    return;
  }

  renderer.outputEncoding = THREE.sRGBEncoding;
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  renderer.toneMappingExposure = 1.05;
  renderer.setSize(initW, initH);
  container.appendChild(renderer.domElement);

  // --- Lumières ---
  var hemiLight = new THREE.HemisphereLight(0xbfe4ff, 0x2d4a36, 0.85);
  scene.add(hemiLight);

  var sunLight = new THREE.DirectionalLight(0xfff8e7, 1.75);
  sunLight.castShadow = true;
  sunLight.shadow.mapSize.width = 1024;
  sunLight.shadow.mapSize.height = 1024;
  sunLight.shadow.camera.near = 10;
  sunLight.shadow.camera.far = 360;
  var dShadow = 90;
  sunLight.shadow.camera.left = -dShadow;
  sunLight.shadow.camera.right = dShadow;
  sunLight.shadow.camera.top = dShadow;
  sunLight.shadow.camera.bottom = -dShadow;
  scene.add(sunLight);
  scene.add(sunLight.target);

  // --- Ciel procédural ---
  var skyUniforms = {
    uTopColor: { value: new THREE.Color(0x0f5ea8) },
    uHorizonColor: { value: new THREE.Color(0x9bd4f5) },
    uSunDir: { value: new THREE.Vector3(0.5, 0.6, 0.4).normalize() },
    uSunColor: { value: new THREE.Color(0xfff8e7) }
  };

  var skyMesh = new THREE.Mesh(
    new THREE.SphereGeometry(1800, 32, 20),
    new THREE.ShaderMaterial({
      side: THREE.BackSide,
      depthWrite: false,
      uniforms: skyUniforms,
      vertexShader: [
        'varying vec3 vWorldPos;',
        'void main() {',
        '  vec4 wp = modelMatrix * vec4(position, 1.0);',
        '  vWorldPos = wp.xyz;',
        '  gl_Position = projectionMatrix * viewMatrix * wp;',
        '}'
      ].join('\n'),
      fragmentShader: [
        'uniform vec3 uTopColor;',
        'uniform vec3 uHorizonColor;',
        'uniform vec3 uSunDir;',
        'uniform vec3 uSunColor;',
        'varying vec3 vWorldPos;',
        'void main() {',
        '  vec3 dir = normalize(vWorldPos - cameraPosition);',
        '  float h = clamp(dir.y, 0.0, 1.0);',
        '  vec3 col = mix(uHorizonColor, uTopColor, pow(h, 0.55));',
        '  float sunAmt = max(dot(dir, uSunDir), 0.0);',
        '  col += uSunColor * pow(sunAmt, 32.0) * 0.45;',
        '  col += uSunColor * smoothstep(0.996, 0.9992, sunAmt) * 1.4;',
        '  gl_FragColor = vec4(col, 1.0);',
        '}'
      ].join('\n')
    })
  );
  scene.add(skyMesh);

  // --- Eau réaliste par Shader ---
  var waterUniforms = {
    uTime: { value: 0 },
    uSunDir: { value: new THREE.Vector3(0.5, 0.6, 0.4).normalize() },
    uSunColor: { value: new THREE.Color(0xfff8e7) },
    uDeepColor: { value: new THREE.Color(0x053352) },
    uShallowColor: { value: new THREE.Color(0x0e7490) },
    uSkyColor: { value: new THREE.Color(0x9bd4f5) },
    uFogColor: { value: new THREE.Color(0x8cc6e8) },
    uFogDensity: { value: 0.0010 }
  };

  var waterMat = new THREE.ShaderMaterial({
    uniforms: waterUniforms,
    vertexShader: [
      'uniform float uTime;',
      'varying vec3 vWorldPos;',
      'varying float vWaveH;',
      'void main() {',
      '  vec4 wp = modelMatrix * vec4(position, 1.0);',
      '  float w1 = sin(wp.x * 0.35 + uTime * 1.9) * cos(wp.z * 0.28 + uTime * 1.4) * 0.08;',
      '  float w2 = sin(wp.x * 0.9 - uTime * 2.5 + wp.z * 0.7) * 0.035;',
      '  float h = w1 + w2;',
      '  wp.y += h;',
      '  vWorldPos = wp.xyz;',
      '  vWaveH = h;',
      '  gl_Position = projectionMatrix * viewMatrix * wp;',
      '}'
    ].join('\n'),
    fragmentShader: [
      'uniform float uTime;',
      'uniform vec3 uSunDir;',
      'uniform vec3 uSunColor;',
      'uniform vec3 uDeepColor;',
      'uniform vec3 uShallowColor;',
      'uniform vec3 uSkyColor;',
      'uniform vec3 uFogColor;',
      'uniform float uFogDensity;',
      'varying vec3 vWorldPos;',
      'varying float vWaveH;',
      'void main() {',
      '  float nx = cos(vWorldPos.x * 0.42 + uTime * 2.1) * 0.14 + cos(vWorldPos.x * 1.2 - uTime * 2.7) * 0.07;',
      '  float nz = sin(vWorldPos.z * 0.36 + uTime * 1.7) * 0.14 + sin(vWorldPos.z * 1.1 + uTime * 2.3) * 0.07;',
      '  vec3 N = normalize(vec3(nx, 1.0, nz));',
      '  vec3 V = normalize(cameraPosition - vWorldPos);',
      '  float fresnel = pow(1.0 - max(dot(N, V), 0.0), 3.2);',
      '  float shoreMix = smoothstep(10.0, 42.0, abs(vWorldPos.z));',
      '  vec3 baseCol = mix(uDeepColor, uShallowColor, 0.35 + 0.4 * (1.0 - shoreMix) + vWaveH * 1.8);',
      '  vec3 col = mix(baseCol, uSkyColor * 0.92, clamp(fresnel * 0.85, 0.0, 0.88));',
      '  vec3 H = normalize(uSunDir + V);',
      '  float spec = pow(max(dot(N, H), 0.0), 140.0);',
      '  col += uSunColor * spec * 1.35;',
      '  float dist = length(cameraPosition - vWorldPos);',
      '  float fogFactor = 1.0 - exp(-pow(dist * uFogDensity, 2.0));',
      '  col = mix(col, uFogColor, clamp(fogFactor, 0.0, 1.0));',
      '  gl_FragColor = vec4(col, 1.0);',
      '}'
    ].join('\n')
  });

  var waterMesh = new THREE.Mesh(new THREE.PlaneGeometry(1400, 320, 96, 48), waterMat);
  waterMesh.rotation.x = -Math.PI / 2;
  scene.add(waterMesh);

  // --- Groupe Monde / Décors ---
  var worldGroup = new THREE.Group();
  scene.add(worldGroup);

  var courseGroup = new THREE.Group();
  scene.add(courseGroup);

  var wildlifeGroup = new THREE.Group();
  scene.add(wildlifeGroup);

  var boatsGroup = new THREE.Group();
  scene.add(boatsGroup);

  // --- Génération des décors (Berges, Montagnes, Bâtiments, Arbres) ---
  var treeTrunkMat = new THREE.MeshStandardMaterial({ color: 0x4b3621, roughness: 0.9 });
  var treeLeafMat = new THREE.MeshStandardMaterial({ color: 0x245934, roughness: 0.85 });
  var trunkInstanced = null;
  var leafInstanced = null;

  function buildEnvironment(preset) {
    while (worldGroup.children.length > 0) {
      worldGroup.remove(worldGroup.children[0]);
    }

    var bankLen = 2600;
    var bankOffsetZ = COURSE_HALF_WIDTH + 18;
    var grassMat = new THREE.MeshStandardMaterial({ color: 0x2d5e34, roughness: 0.92 });
    var rockMat = new THREE.MeshStandardMaterial({ color: 0x5c636b, roughness: 0.9 });

    // Berges gauche & droite
    [-1, 1].forEach(function (side) {
      var bank = new THREE.Mesh(new THREE.BoxGeometry(bankLen, 3.2, 65), grassMat);
      bank.position.set(1000, 0.8, side * (bankOffsetZ + 22));
      bank.receiveShadow = true;
      worldGroup.add(bank);

      var riprap = new THREE.Mesh(new THREE.BoxGeometry(bankLen, 1.4, 3.5), rockMat);
      riprap.position.set(1000, 0.1, side * (bankOffsetZ - 9));
      worldGroup.add(riprap);
    });

    // Montagnes à l'horizon
    var mountainMat = new THREE.MeshStandardMaterial({ color: 0x3b4d5e, roughness: 0.95, flatShading: true });
    var snowMat = new THREE.MeshStandardMaterial({ color: 0xdde8f0, roughness: 0.8, flatShading: true });
    for (var m = 0; m < 28; m++) {
      var h = 55 + (m % 5) * 26;
      var r = 60 + (m % 4) * 25;
      var side = (m % 2 === 0) ? 1 : -1;
      var mx = -250 + m * 105;
      var mz = side * (170 + (m % 3) * 45);
      var cone = new THREE.Mesh(new THREE.ConeGeometry(r, h, 6), mountainMat);
      cone.position.set(mx, h * 0.45, mz);
      worldGroup.add(cone);
      if (h > 95) {
        var cap = new THREE.Mesh(new THREE.ConeGeometry(r * 0.34, h * 0.34, 6), snowMat);
        cap.position.set(mx, h * 0.78, mz);
        worldGroup.add(cap);
      }
    }

    // Bâtiments : Tribunes, Hangars à bateaux, Tour d'arrivée
    var concreteMat = new THREE.MeshStandardMaterial({ color: 0xcbd5e1, roughness: 0.75 });
    var roofMat = new THREE.MeshStandardMaterial({ color: 0x1e293b, roughness: 0.5, metalness: 0.2 });
    var glassMat = new THREE.MeshStandardMaterial({ color: 0x38bdf8, roughness: 0.15, metalness: 0.7 });

    // Hangars près du départ
    for (var b = 0; b < 3; b++) {
      var shed = new THREE.Mesh(new THREE.BoxGeometry(28, 7, 14), concreteMat);
      shed.position.set(40 + b * 45, 5.2, -(bankOffsetZ + 12));
      shed.castShadow = true;
      worldGroup.add(shed);
      var roof = new THREE.Mesh(new THREE.BoxGeometry(30, 1.2, 16), roofMat);
      roof.position.set(40 + b * 45, 9.2, -(bankOffsetZ + 12));
      worldGroup.add(roof);
    }

    // Tribunes près de l'arrivée
    var finishX = state.targetDistance;
    for (var t = 0; t < 2; t++) {
      var tx = finishX - 110 + t * 85;
      var stand = new THREE.Mesh(new THREE.BoxGeometry(65, 10, 16), concreteMat);
      stand.position.set(tx, 6.5, bankOffsetZ + 14);
      stand.castShadow = true;
      worldGroup.add(stand);
      var canopy = new THREE.Mesh(new THREE.BoxGeometry(68, 1.0, 18), roofMat);
      canopy.position.set(tx, 14.5, bankOffsetZ + 13);
      worldGroup.add(canopy);
    }

    // Tour des juges à l'arrivée
    var tower = new THREE.Mesh(new THREE.BoxGeometry(10, 22, 10), concreteMat);
    tower.position.set(finishX + 4, 12, bankOffsetZ + 8);
    tower.castShadow = true;
    worldGroup.add(tower);
    var towerGlass = new THREE.Mesh(new THREE.BoxGeometry(10.6, 5, 10.6), glassMat);
    towerGlass.position.set(finishX + 4, 19.5, bankOffsetZ + 8);
    worldGroup.add(towerGlass);

    // Arbres (InstancedMesh pour 60 FPS)
    var count = preset.trees;
    var trunkGeo = new THREE.CylinderGeometry(0.35, 0.5, 3.2, 6);
    var leafGeo = new THREE.ConeGeometry(2.4, 7.0, 7);
    trunkInstanced = new THREE.InstancedMesh(trunkGeo, treeTrunkMat, count);
    leafInstanced = new THREE.InstancedMesh(leafGeo, treeLeafMat, count);
    var dummy = new THREE.Object3D();
    for (var i = 0; i < count; i++) {
      var s = (i % 2 === 0) ? 1 : -1;
      var x = -120 + (i / count) * 2400;
      var z = s * (bankOffsetZ + 5 + ((i * 37) % 32));
      var sc = 0.85 + ((i * 13) % 10) * 0.06;
      dummy.position.set(x, 2.4 + 1.5 * sc, z);
      dummy.scale.set(sc, sc, sc);
      dummy.updateMatrix();
      trunkInstanced.setMatrixAt(i, dummy.matrix);

      dummy.position.set(x, 2.4 + 4.8 * sc, z);
      dummy.updateMatrix();
      leafInstanced.setMatrixAt(i, dummy.matrix);
    }
    worldGroup.add(trunkInstanced);
    worldGroup.add(leafInstanced);
  }

  // --- Lignes d'eau olympiques & Arches ---
  function buildCourse(targetDist) {
    while (courseGroup.children.length > 0) {
      courseGroup.remove(courseGroup.children[0]);
    }
    var dist = Math.max(200, targetDist || 2000);
    var buoyStep = 25;
    var numSteps = Math.floor(dist / buoyStep) + 1;
    var numLines = MAX_LANES + 1;
    var totalBuoys = numSteps * numLines;

    var buoyGeo = new THREE.SphereGeometry(0.26, 10, 8);
    var buoyMat = new THREE.MeshStandardMaterial({ roughness: 0.35, metalness: 0.1 });
    var buoys = new THREE.InstancedMesh(buoyGeo, buoyMat, totalBuoys);
    var dummy = new THREE.Object3D();
    var color = new THREE.Color();
    var idx = 0;

    for (var l = 0; l < numLines; l++) {
      var z = (l - MAX_LANES * 0.5) * LANE_WIDTH;
      for (var s = 0; s < numSteps; s++) {
        var x = s * buoyStep;
        dummy.position.set(x, 0.06, z);
        var scale = (s % 4 === 0) ? 1.25 : 0.95;
        dummy.scale.set(scale, scale, scale);
        dummy.updateMatrix();
        buoys.setMatrixAt(idx, dummy.matrix);

        if (x <= 100 || x >= dist - 200) {
          color.setHex(0xef4444); // Rouge départ/arrivée
        } else if (s % 4 === 0) {
          color.setHex(0xfacc15); // Jaune tous les 100m
        } else {
          color.setHex(0xf8fafc); // Blanc intermédiaire
        }
        buoys.setColorAt(idx, color);
        idx++;
      }
    }
    buoys.instanceMatrix.needsUpdate = true;
    if (buoys.instanceColor) buoys.instanceColor.needsUpdate = true;
    courseGroup.add(buoys);

    // Arche de départ & Arche d'arrivée
    function addArch(xPos, archColorHex) {
      var pillarMat = new THREE.MeshStandardMaterial({ color: 0xe2e8f0, metalness: 0.4, roughness: 0.4 });
      var bannerMat = new THREE.MeshStandardMaterial({ color: archColorHex, emissive: archColorHex, emissiveIntensity: 0.25 });
      var span = MAX_LANES * LANE_WIDTH + 6;
      [-span * 0.5, span * 0.5].forEach(function (pz) {
        var p = new THREE.Mesh(new THREE.CylinderGeometry(0.35, 0.45, 7.5, 10), pillarMat);
        p.position.set(xPos, 3.7, pz);
        courseGroup.add(p);
      });
      var bar = new THREE.Mesh(new THREE.BoxGeometry(1.4, 1.6, span + 1.2), bannerMat);
      bar.position.set(xPos, 7.4, 0);
      courseGroup.add(bar);
    }
    addArch(0, 0x00e5ff);
    addArch(dist, 0xfacc15);
  }

  // --- Faune : Oiseaux & Poissons ---
  var birds = [];
  var fishes = [];

  function buildWildlife(preset) {
    while (wildlifeGroup.children.length > 0) {
      wildlifeGroup.remove(wildlifeGroup.children[0]);
    }
    birds = [];
    fishes = [];

    var birdMat = new THREE.MeshStandardMaterial({ color: 0xf8fafc, roughness: 0.6 });
    for (var i = 0; i < preset.birds; i++) {
      var g = new THREE.Group();
      var body = new THREE.Mesh(new THREE.ConeGeometry(0.16, 0.75, 5), birdMat);
      body.rotation.z = -Math.PI / 2;
      g.add(body);

      var wingL = new THREE.Mesh(new THREE.BoxGeometry(0.35, 0.04, 0.85), birdMat);
      wingL.position.set(0, 0.04, -0.42);
      g.add(wingL);

      var wingR = new THREE.Mesh(new THREE.BoxGeometry(0.35, 0.04, 0.85), birdMat);
      wingR.position.set(0, 0.04, 0.42);
      g.add(wingR);

      g.userData = {
        wingL: wingL,
        wingR: wingR,
        baseX: 100 + i * 130,
        baseY: 16 + (i % 4) * 5,
        baseZ: ((i % 2 === 0) ? 1 : -1) * (10 + (i % 5) * 6),
        phase: i * 1.3,
        speed: 6 + (i % 3) * 2
      };
      wildlifeGroup.add(g);
      birds.push(g);
    }

    var fishMat = new THREE.MeshStandardMaterial({ color: 0x38bdf8, metalness: 0.5, roughness: 0.2 });
    for (var f = 0; f < preset.fish; f++) {
      var fg = new THREE.Group();
      var fBody = new THREE.Mesh(new THREE.SphereGeometry(0.22, 8, 6), fishMat);
      fBody.scale.set(2.1, 0.7, 0.55);
      fg.add(fBody);
      var fTail = new THREE.Mesh(new THREE.ConeGeometry(0.16, 0.25, 4), fishMat);
      fTail.rotation.z = -Math.PI / 2;
      fTail.position.x = -0.45;
      fg.add(fTail);

      fg.userData = {
        baseX: 40 + f * 75,
        baseZ: ((f % 7) - 3) * 5.2,
        phase: f * 0.9,
        jumpTimer: (f % 5) * 2.5
      };
      wildlifeGroup.add(fg);
      fishes.push(fg);
    }
  }

  // --- Construction d'un Kayak 3D + Pagayeur animé ---
  var DEFAULT_COLORS = [0xff0055, 0x00f0ff, 0x39ff14, 0xffe600, 0xff6600, 0xb026ff, 0x00ff9d, 0xff3366];
  var boatModels = {}; // userId -> { group, hullMat, bladeMatL, bladeMatR, torso, armL, armR, paddleGroup, wakeMesh, data }

  function parseHex(hex, fallback) {
    if (!hex || typeof hex !== 'string') return fallback;
    var clean = hex.trim().replace('#', '');
    if (clean.length === 3) clean = clean[0] + clean[0] + clean[1] + clean[1] + clean[2] + clean[2];
    var val = parseInt(clean, 16);
    return isNaN(val) ? fallback : val;
  }

  function createKayakEntry(userId, laneIndex, kayakCfg) {
    var group = new THREE.Group();

    var fallbackColor = DEFAULT_COLORS[(Math.max(0, laneIndex - 1)) % DEFAULT_COLORS.length];
    var hullHex = kayakCfg && kayakCfg.hullColor ? parseHex(kayakCfg.hullColor, fallbackColor) : fallbackColor;
    var bladeHex = kayakCfg && kayakCfg.bladeColor ? parseHex(kayakCfg.bladeColor, 0x00f0ff) : 0x00f0ff;

    var hullMat = new THREE.MeshStandardMaterial({ color: hullHex, roughness: 0.22, metalness: 0.25 });
    var accentMat = new THREE.MeshStandardMaterial({ color: 0x0f172a, roughness: 0.4, metalness: 0.3 });
    var bladeMat = new THREE.MeshStandardMaterial({ color: bladeHex, roughness: 0.25, metalness: 0.2 });

    // Coque effilée K1 (~5.2m)
    var hull = new THREE.Mesh(new THREE.CylinderGeometry(0.28, 0.28, 3.2, 12), hullMat);
    hull.rotation.z = Math.PI / 2;
    hull.scale.set(0.65, 1.0, 1.0);
    hull.position.y = 0.14;
    hull.castShadow = true;
    group.add(hull);

    var bow = new THREE.Mesh(new THREE.ConeGeometry(0.28, 1.35, 12), hullMat);
    bow.rotation.z = -Math.PI / 2;
    bow.scale.set(0.65, 1.0, 1.0);
    bow.position.set(2.27, 0.16, 0);
    bow.castShadow = true;
    group.add(bow);

    var stern = new THREE.Mesh(new THREE.ConeGeometry(0.28, 1.2, 12), hullMat);
    stern.rotation.z = Math.PI / 2;
    stern.scale.set(0.65, 1.0, 1.0);
    stern.position.set(-2.2, 0.15, 0);
    stern.castShadow = true;
    group.add(stern);

    // Bande racing
    var stripe = new THREE.Mesh(new THREE.BoxGeometry(3.4, 0.04, 0.14), accentMat);
    stripe.position.set(0.1, 0.33, 0);
    group.add(stripe);

    // Hiloire
    var cockpit = new THREE.Mesh(new THREE.TorusGeometry(0.26, 0.045, 8, 16), accentMat);
    cockpit.rotation.x = Math.PI / 2;
    cockpit.scale.set(1.45, 0.9, 1);
    cockpit.position.set(-0.05, 0.34, 0);
    group.add(cockpit);

    // Pagayeur articulé
    var torsoGroup = new THREE.Group();
    torsoGroup.position.set(-0.08, 0.38, 0);
    group.add(torsoGroup);

    var vestMat = new THREE.MeshStandardMaterial({ color: hullHex, roughness: 0.55 });
    var suitMat = new THREE.MeshStandardMaterial({ color: 0x1e293b, roughness: 0.7 });
    var skinMat = new THREE.MeshStandardMaterial({ color: 0xe8b896, roughness: 0.65 });

    var torso = new THREE.Mesh(new THREE.CylinderGeometry(0.17, 0.15, 0.52, 10), vestMat);
    torso.position.y = 0.26;
    torso.castShadow = true;
    torsoGroup.add(torso);

    var head = new THREE.Mesh(new THREE.SphereGeometry(0.13, 10, 10), skinMat);
    head.position.y = 0.64;
    head.castShadow = true;
    torsoGroup.add(head);

    var cap = new THREE.Mesh(new THREE.SphereGeometry(0.135, 10, 6, 0, Math.PI * 2, 0, Math.PI * 0.55), hullMat);
    cap.position.y = 0.65;
    torsoGroup.add(cap);

    // Bras + Pagaie double
    var paddleGroup = new THREE.Group();
    paddleGroup.position.set(0.18, 0.42, 0);
    torsoGroup.add(paddleGroup);

    var shaft = new THREE.Mesh(new THREE.CylinderGeometry(0.018, 0.018, 2.25, 8), accentMat);
    shaft.rotation.x = Math.PI / 2;
    paddleGroup.add(shaft);

    var bladeL = new THREE.Mesh(new THREE.BoxGeometry(0.16, 0.025, 0.42), bladeMat);
    bladeL.position.set(0, 0, -1.12);
    bladeL.rotation.x = 0.3;
    paddleGroup.add(bladeL);

    var bladeR = new THREE.Mesh(new THREE.BoxGeometry(0.16, 0.025, 0.42), bladeMat);
    bladeR.position.set(0, 0, 1.12);
    bladeR.rotation.x = -0.3;
    paddleGroup.add(bladeR);

    var armL = new THREE.Mesh(new THREE.CylinderGeometry(0.045, 0.04, 0.42, 6), suitMat);
    armL.position.set(-0.08, 0.02, -0.24);
    armL.rotation.z = Math.PI / 2.4;
    paddleGroup.add(armL);

    var armR = new THREE.Mesh(new THREE.CylinderGeometry(0.045, 0.04, 0.42, 6), suitMat);
    armR.position.set(-0.08, 0.02, 0.24);
    armR.rotation.z = Math.PI / 2.4;
    paddleGroup.add(armR);

    // Sillage en V derrière la poupe
    var wakeMat = new THREE.MeshBasicMaterial({
      color: 0xe0f7ff,
      transparent: true,
      opacity: 0.42,
      side: THREE.DoubleSide,
      depthWrite: false
    });
    var wakeGeo = new THREE.PlaneGeometry(5.5, 1.4);
    var wakeMesh = new THREE.Mesh(wakeGeo, wakeMat);
    wakeMesh.rotation.x = -Math.PI / 2;
    wakeMesh.position.set(-4.6, 0.04, 0);
    group.add(wakeMesh);

    // Badge HTML flottant
    var badgeEl = document.createElement('div');
    badgeEl.className = 'boat-badge';
    labelsLayer.appendChild(badgeEl);

    boatsGroup.add(group);
    return {
      group: group,
      torsoGroup: torsoGroup,
      paddleGroup: paddleGroup,
      hullMat: hullMat,
      bladeMat: bladeMat,
      wakeMesh: wakeMesh,
      wakeMat: wakeMat,
      badgeEl: badgeEl,
      strokePhase: Math.random() * Math.PI * 2,
      displayDist: 0,
      targetDist: 0,
      speedMs: 0,
      spm: 0,
      watts: 0,
      lane: laneIndex,
      name: '',
      isMe: false
    };
  }

  // --- Application des réglages ---
  function applyQuality() {
    var preset = QUALITY_PRESETS[state.quality] || QUALITY_PRESETS.balanced;
    renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, preset.pixelRatio));
    renderer.shadowMap.enabled = preset.shadows;
    sunLight.castShadow = preset.shadows;
    buildEnvironment(preset);
    buildWildlife(preset);
  }

  function applyLighting() {
    var lp = LIGHTING_PRESETS[state.lighting] || LIGHTING_PRESETS.day;
    scene.fog = new THREE.FogExp2(lp.fogColor, lp.fogDensity);
    hemiLight.color.setHex(lp.hemiSky);
    hemiLight.groundColor.setHex(lp.hemiGround);
    hemiLight.intensity = lp.hemiIntensity;

    sunLight.color.setHex(lp.sunColor);
    sunLight.intensity = lp.sunIntensity;
    var sunDir = new THREE.Vector3(lp.sunPos[0], lp.sunPos[1], lp.sunPos[2]).normalize();

    skyUniforms.uTopColor.value.setHex(lp.skyTop);
    skyUniforms.uHorizonColor.value.setHex(lp.skyHorizon);
    skyUniforms.uSunDir.value.copy(sunDir);
    skyUniforms.uSunColor.value.setHex(lp.sunColor);

    waterUniforms.uSunDir.value.copy(sunDir);
    waterUniforms.uSunColor.value.setHex(lp.sunColor);
    waterUniforms.uDeepColor.value.setHex(lp.waterDeep);
    waterUniforms.uShallowColor.value.setHex(lp.waterShallow);
    waterUniforms.uSkyColor.value.setHex(lp.skyHorizon);
    waterUniforms.uFogColor.value.setHex(lp.fogColor);
    waterUniforms.uFogDensity.value = lp.fogDensity;
  }

  applyQuality();
  applyLighting();
  buildCourse(state.targetDistance);

  // --- API appelée par Flutter ---
  window.updateRegattaSettings = function (cfg) {
    if (!cfg) return;
    if (cfg.cameraMode) state.cameraMode = cfg.cameraMode;
    if (cfg.myNamePosition) state.myNamePosition = cfg.myNamePosition;
    if (cfg.opponentNamePosition) state.opponentNamePosition = cfg.opponentNamePosition;
    if (cfg.quality && cfg.quality !== state.quality) {
      state.quality = cfg.quality;
      applyQuality();
    }
    if (cfg.lighting && cfg.lighting !== state.lighting) {
      state.lighting = cfg.lighting;
      applyLighting();
    }
  };

  window.updateRegattaState = function (payload) {
    if (!payload) return;
    if (typeof payload.targetDistance === 'number' && payload.targetDistance !== state.targetDistance) {
      state.targetDistance = payload.targetDistance;
      buildCourse(state.targetDistance);
    }
    if (payload.myUserId) state.myUserId = payload.myUserId;
    if (payload.followedUserId) state.followedUserId = payload.followedUserId;
    state.isRaceActive = !!payload.isRaceActive;

    var racers = Array.isArray(payload.racers) ? payload.racers : [];
    var activeIds = {};

    for (var i = 0; i < racers.length; i++) {
      var r = racers[i];
      var uid = String(r.userId || '');
      if (!uid) continue;
      activeIds[uid] = true;

      var entry = boatModels[uid];
      if (!entry) {
        entry = createKayakEntry(uid, r.lane || (i + 1), r.kayak);
        boatModels[uid] = entry;
      }
      entry.targetDist = typeof r.exactDist === 'number' ? r.exactDist : (r.dist || 0);
      if (Math.abs(entry.targetDist - entry.displayDist) > 25) {
        entry.displayDist = entry.targetDist;
      }
      entry.speedMs = typeof r.speedMs === 'number' ? r.speedMs : 0;
      entry.spm = typeof r.spm === 'number' ? r.spm : 0;
      entry.watts = typeof r.watts === 'number' ? r.watts : 0;
      entry.lane = r.lane || (i + 1);
      entry.name = r.name || uid;
      entry.isMe = (uid === state.myUserId);
      entry.badgeEl.className = entry.isMe ? 'boat-badge is-me' : 'boat-badge';

      if (r.kayak) {
        if (r.kayak.hullColor) entry.hullMat.color.setHex(parseHex(r.kayak.hullColor, 0x00e5ff));
        if (r.kayak.bladeColor) entry.bladeMat.color.setHex(parseHex(r.kayak.bladeColor, 0x00f0ff));
      }
    }

    // Supprimer les bateaux sortis
    Object.keys(boatModels).forEach(function (uid) {
      if (!activeIds[uid]) {
        var b = boatModels[uid];
        boatsGroup.remove(b.group);
        if (b.badgeEl && b.badgeEl.parentNode) b.badgeEl.parentNode.removeChild(b.badgeEl);
        delete boatModels[uid];
      }
    });
  };

  // --- Boucle d'animation 60 FPS ---
  var clock = new THREE.Clock();
  var camPos = new THREE.Vector3(-12, 5.5, 0);
  var camLook = new THREE.Vector3(10, 1.0, 0);
  var projVec = new THREE.Vector3();

  function animate() {
    requestAnimationFrame(animate);
    var curW = window.innerWidth || document.documentElement.clientWidth;
    var curH = window.innerHeight || document.documentElement.clientHeight;
    if (curW > 0 && curH > 0 && (curW !== lastW || curH !== lastH)) {
      lastW = curW;
      lastH = curH;
      camera.aspect = curW / curH;
      camera.updateProjectionMatrix();
      renderer.setSize(curW, curH);
    }
    var dt = Math.min(clock.getDelta(), 0.05);
    var elapsed = clock.elapsedTime;
    waterUniforms.uTime.value = elapsed;

    // 1. Mise à jour des kayaks & pagaies
    var followEntry = boatModels[state.followedUserId] || boatModels[state.myUserId] || null;
    var myEntry = boatModels[state.myUserId] || followEntry;

    Object.keys(boatModels).forEach(function (uid) {
      var b = boatModels[uid];
      if (!followEntry) followEntry = b;

      // Interpolation fluide + extrapolation vitesse
      var diff = b.targetDist - b.displayDist;
      b.displayDist += diff * Math.min(1, dt * 8.0);
      if (state.isRaceActive && b.speedMs > 0.1) {
        b.displayDist += b.speedMs * dt * 0.25;
      }

      var laneZ = (b.lane - 1 - (MAX_LANES - 1) * 0.5) * LANE_WIDTH;
      b.group.position.x = b.displayDist;
      b.group.position.z = laneZ;

      // Tangage / roulis selon cadence
      var strokeFreq = b.spm > 1 ? (b.spm / 60) * Math.PI * 2 : 0;
      if (strokeFreq > 0) {
        b.strokePhase += strokeFreq * dt;
      }
      var bob = Math.sin(elapsed * 2.2 + b.lane) * 0.03 + Math.sin(b.strokePhase * 2) * 0.025;
      b.group.position.y = bob;
      b.group.rotation.z = Math.sin(b.strokePhase * 2) * 0.015;
      b.group.rotation.x = Math.sin(b.strokePhase) * (strokeFreq > 0 ? 0.035 : 0.01);

      // Mouvement de pagaie & buste
      if (strokeFreq > 0) {
        b.torsoGroup.rotation.y = Math.sin(b.strokePhase) * 0.28;
        b.paddleGroup.rotation.x = Math.sin(b.strokePhase) * 0.65;
        b.paddleGroup.rotation.z = Math.cos(b.strokePhase) * 0.38;
      } else {
        b.torsoGroup.rotation.y *= 0.9;
        b.paddleGroup.rotation.x *= 0.9;
        b.paddleGroup.rotation.z *= 0.9;
      }

      // Sillage proportionnel à la vitesse
      var speedRatio = Math.min(1, b.speedMs / 5.5);
      b.wakeMat.opacity = 0.08 + speedRatio * 0.45;
      b.wakeMesh.scale.set(0.6 + speedRatio * 0.9, 0.7 + speedRatio * 0.6, 1);
    });

    // 2. Caméra dynamique
    var targetX = followEntry ? followEntry.group.position.x : 0;
    var targetZ = followEntry ? followEntry.group.position.z : 0;
    var desiredPos = new THREE.Vector3();
    var desiredLook = new THREE.Vector3();

    if (state.cameraMode === 'firstPerson') {
      desiredPos.set(targetX + 1.05, 1.08, targetZ);
      desiredLook.set(targetX + 35, 0.9, targetZ);
    } else if (state.cameraMode === 'broadcast') {
      desiredPos.set(targetX - 18, 17, targetZ + 32);
      desiredLook.set(targetX + 16, 0.6, 0);
    } else {
      // 'chase' 3e personne
      desiredPos.set(targetX - 9.5, 3.6, targetZ + 1.6);
      desiredLook.set(targetX + 14, 0.9, targetZ);
    }

    camPos.lerp(desiredPos, Math.min(1, dt * 6.5));
    camLook.lerp(desiredLook, Math.min(1, dt * 8.0));
    camera.position.copy(camPos);
    camera.lookAt(camLook);

    // Suivi de l'eau, du ciel et du soleil autour de la caméra
    waterMesh.position.x = camPos.x + 80;
    skyMesh.position.copy(camPos);
    var lp = LIGHTING_PRESETS[state.lighting] || LIGHTING_PRESETS.day;
    sunLight.position.set(targetX + lp.sunPos[0] * 0.5, lp.sunPos[1], lp.sunPos[2] * 0.5);
    sunLight.target.position.set(targetX + 15, 0, 0);

    // 3. Faune (oiseaux & poissons)
    for (var bi = 0; bi < birds.length; bi++) {
      var bird = birds[bi];
      var ud = bird.userData;
      var bx = (ud.baseX + elapsed * ud.speed) % 2200;
      if (bx < targetX - 150) bx += 2200;
      bird.position.set(bx, ud.baseY + Math.sin(elapsed * 1.4 + ud.phase) * 1.2, ud.baseZ + Math.cos(elapsed * 0.7 + ud.phase) * 5);
      var flap = Math.sin(elapsed * 7.5 + ud.phase) * 0.55;
      ud.wingL.rotation.x = flap;
      ud.wingR.rotation.x = -flap;
    }

    for (var fi = 0; fi < fishes.length; fi++) {
      var fish = fishes[fi];
      var fud = fish.userData;
      var cycle = (elapsed + fud.jumpTimer) % 7.5;
      var jumpY = -0.35;
      var rotZ = 0;
      if (cycle < 0.9) {
        var t = cycle / 0.9;
        jumpY = -0.3 + Math.sin(t * Math.PI) * 1.15;
        rotZ = (0.5 - t) * 1.2;
      }
      fish.position.set(fud.baseX + Math.sin(elapsed * 0.6 + fud.phase) * 4, jumpY, fud.baseZ + Math.cos(elapsed * 0.5 + fud.phase) * 1.5);
      fish.rotation.z = rotZ;
    }

    // 4. Projection des badges HTML flottants
    var w = window.innerWidth;
    var h = window.innerHeight;
    var myDist = myEntry ? myEntry.displayDist : 0;

    Object.keys(boatModels).forEach(function (uid) {
      var b = boatModels[uid];
      var hide = (b.isMe && state.myNamePosition === 'none') || (!b.isMe && state.opponentNamePosition === 'none') ||
                 (state.cameraMode === 'firstPerson' && b === followEntry);

      if (hide) {
        b.badgeEl.style.opacity = '0';
        return;
      }

      projVec.set(b.group.position.x, b.group.position.y + 1.55, b.group.position.z);
      projVec.project(camera);

      if (projVec.z > 1 || projVec.z < -1) {
        b.badgeEl.style.opacity = '0';
        return;
      }

      var sx = (projVec.x * 0.5 + 0.5) * w;
      var sy = (-projVec.y * 0.5 + 0.5) * h;

      if (sx < -40 || sx > w + 40 || sy < 20 || sy > h - 20) {
        b.badgeEl.style.opacity = '0';
        return;
      }

      b.badgeEl.style.opacity = '1';
      b.badgeEl.style.left = sx.toFixed(1) + 'px';
      b.badgeEl.style.top = sy.toFixed(1) + 'px';

      var gapHtml = '';
      if (!b.isMe) {
        var delta = Math.round(b.displayDist - myDist);
        var cls = delta >= 0 ? 'ahead' : 'behind';
        var sign = delta > 0 ? '+' : '';
        gapHtml = '<span class="gap ' + cls + '">' + sign + delta + 'm</span>';
      }
      b.badgeEl.innerHTML = '<span>L' + b.lane + ' ' + escapeHtml(b.name) + '</span>' + gapHtml;
    });

    renderer.render(scene, camera);
  }

  function escapeHtml(str) {
    return String(str)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;');
  }

  window.addEventListener('resize', function () {
    camera.aspect = window.innerWidth / window.innerHeight;
    camera.updateProjectionMatrix();
    renderer.setSize(window.innerWidth, window.innerHeight);
  });

  sceneReadySent = true;
  notifyFlutter({ type: 'ready' });
  animate();
})();
