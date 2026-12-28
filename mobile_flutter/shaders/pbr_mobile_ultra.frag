#version 460 core
// RowerRace ULTRA Mobile PBR Material Fragment Shader (Cook-Torrance GGX allégé + Baked AO)
// - 100% precision mediump float (fp16) pour GPU mobiles Tile-Based (Adreno / Mali / Apple)
// - Éclairage hybride : 1 lumière directionnelle principale (soleil) + Light Probe hémisphérique
// - Baked AO intégré directement (zéro SSAO temps réel, zéro GI temps réel)
// - Brouillard exponentiel en altitude (Height Fog) intégré sans ray marching

precision mediump float;

#include <flutter/runtime_effect.glsl>

// Uniforms (25 floats packs 1:1 avec Ultra3DResourceController.buildPbrMaterialShader)
uniform float uAlbedoR;
uniform float uAlbedoG;
uniform float uAlbedoB;
uniform float uRoughness;      // [0.15..0.95] (0.28 kayak carbone/vernis, 0.72 pierre monument)
uniform float uMetallic;       // [0.0..0.9]
uniform float uBakedAo;        // [0.35..1.0] AO pré-cuite (creux cockpit / corniches)
uniform float uSunDirX;
uniform float uSunDirY;
uniform float uSunDirZ;
uniform float uViewDirX;
uniform float uViewDirY;
uniform float uViewDirZ;
uniform float uSunR;
uniform float uSunG;
uniform float uSunB;
uniform float uSkyHorizR;
uniform float uSkyHorizG;
uniform float uSkyHorizB;
uniform float uGroundR;
uniform float uGroundG;
uniform float uGroundB;
uniform float uFogR;
uniform float uFogG;
uniform float uFogB;
uniform float uDepthM;         // Profondeur caméra (mètres)
uniform float uHeightY;        // Altitude moyenne surface (mètres)
uniform float uLightFactor;    // [0.34 nuit .. 1.0 jour]
uniform float uIsNight;        // 0.0 ou 1.0
uniform float uRectX;
uniform float uRectY;
uniform float uRectW;
uniform float uRectH;

out vec4 fragColor;

void main() {
    vec2 frag = FlutterFragCoord().xy;
    mediump vec2 uv = clamp((frag - vec2(uRectX, uRectY)) / max(vec2(1.0), vec2(uRectW, uRectH)), 0.0, 1.0);

    // Normale profilée analytique (pont bombé / façade légèrement courbée) en mediump
    mediump float curvatureZ = (uv.x - 0.5) * 0.65;
    mediump float curvatureY = 1.0 - (uv.y - 0.35) * 0.45;
    mediump vec3 N = normalize(vec3(0.10, max(0.15, curvatureY), curvatureZ));
    mediump vec3 V = normalize(vec3(uViewDirX, uViewDirY, uViewDirZ));
    mediump vec3 L = normalize(vec3(uSunDirX, uSunDirY, uSunDirZ));
    mediump vec3 H = normalize(L + V);

    mediump float NdotL = max(dot(N, L), 0.0);
    mediump float NdotV = max(dot(N, V), 0.05);
    mediump float NdotH = max(dot(N, H), 0.0);
    mediump float VdotH = max(dot(V, H), 0.0);

    mediump vec3 albedo   = vec3(uAlbedoR, uAlbedoG, uAlbedoB);
    mediump vec3 sunCol   = vec3(uSunR, uSunG, uSunB);
    mediump vec3 skyCol   = vec3(uSkyHorizR, uSkyHorizG, uSkyHorizB);
    mediump vec3 groundCol = vec3(uGroundR, uGroundG, uGroundB);
    mediump vec3 fogCol   = vec3(uFogR, uFogG, uFogB);

    // 1. Baked AO modulée par bord inférieur (contact quille / socle monument)
    mediump float edgeAo = mix(1.0, 0.78, smoothstep(0.65, 1.0, uv.y));
    mediump float ao = clamp(uBakedAo * edgeAo, 0.35, 1.0);

    // 2. Light Probe hémisphérique (ciel/eau) - pas de GI temps réel
    mediump vec3 hemiAmbient = mix(groundCol, skyCol, clamp(N.y * 0.5 + 0.5, 0.0, 1.0));
    mediump vec3 ambient = albedo * hemiAmbient * mix(0.52, 0.38, uIsNight) * uLightFactor * ao;

    // 3. Mobile Cook-Torrance (GGX simplifié + Fresnel Schlick, sans Smith sqrt coûteux)
    mediump float r = clamp(uRoughness, 0.12, 0.96);
    mediump float a = r * r;
    mediump float a2 = a * a;
    mediump float denom = NdotH * NdotH * (a2 - 1.0) + 1.0;
    mediump float D = a2 / (3.14159 * denom * denom + 0.0001);

    mediump vec3 F0 = mix(vec3(0.04), albedo, clamp(uMetallic, 0.0, 0.95));
    mediump float om = 1.0 - VdotH;
    mediump vec3 F = F0 + (vec3(1.0) - F0) * (om * om * om * om * om);

    mediump vec3 spec = clamp((D * F * NdotL) / (4.0 * NdotV + 0.15), 0.0, mix(0.75, 0.42, uIsNight)) * sunCol;
    mediump vec3 diff = albedo * (1.0 - uMetallic * 0.65) * (NdotL * 0.72 * uLightFactor * ao) * sunCol;

    mediump vec3 lit = ambient + diff + spec;

    // 4. Brouillard exponentiel en altitude (Height Fog, zéro ray marching)
    mediump float dist = max(0.0, uDepthM - 26.0);
    mediump float density = mix(0.0082, 0.0110, uIsNight);
    mediump float heightAtten = exp(-max(0.0, uHeightY) * 0.095);
    mediump float fogAmt = clamp(1.0 - exp(-dist * density * heightAtten), 0.0, 0.80);

    fragColor = vec4(clamp(mix(lit, fogCol, fogAmt), 0.0, 1.0), 1.0);
}
