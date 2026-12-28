#version 460 core
// RowerRace ULTRA Water Fragment Shader (Mobile Tile-Based GPU Optimized)
// - All color, normal, Fresnel, reflection probe, and height-fog math in mediump (fp16)
// - Dual-scrolling analytic normal maps (no heavy fluid simulation)
// - Cubemap / Reflection Probe sky+city approximation (no costly SSR)
// - Exponential Height Fog integrated per fragment (no volumetric ray marching)
// - Dynamic Resolution Scaling (uDrsScale) aware

precision mediump float;

#include <flutter/runtime_effect.glsl>

// Uniforms (packed tightly as floats for Flutter FragmentShader compatibility)
uniform float uWidth;
uniform float uHeight;
uniform float uHorizonY;
uniform float uTime;
uniform float uCamX;
uniform float uCamZ;
uniform float uSunX;          // Normalized sun screen X [0..1]
uniform float uClarity;       // [0..1] optical clarity per city
uniform float uChop;          // [0.5..1.4] wave chop amplitude per city
uniform float uMirror;        // [0.5..1.0] reflection probe strength
uniform float uIsNight;       // 0.0 day/sunset, 1.0 night
uniform float uDrsScale;      // [0.68..1.0] dynamic resolution scale

// Packed RGB uniforms (mediump)
uniform float uBedShallowR;
uniform float uBedShallowG;
uniform float uBedShallowB;
uniform float uBedDeepR;
uniform float uBedDeepG;
uniform float uBedDeepB;
uniform float uSkyHorizR;
uniform float uSkyHorizG;
uniform float uSkyHorizB;
uniform float uSkyTopR;
uniform float uSkyTopG;
uniform float uSkyTopB;
uniform float uSunR;
uniform float uSunG;
uniform float uSunB;
uniform float uFogR;
uniform float uFogG;
uniform float uFogB;
uniform float uCityReflR;
uniform float uCityReflG;
uniform float uCityReflB;

out vec4 fragColor;

// Fast tile-GPU friendly dual-scrolling analytic normal map (2 octaves, mediump)
mediump vec3 sampleDualScrollingNormal(mediump vec2 worldXZ, mediump float t, mediump float chop) {
    // Scroll layer A (primary swell)
    mediump vec2 uvA = worldXZ * vec2(0.36, 0.58) + vec2(t * 0.62, t * 0.24);
    mediump float dxA = cos(uvA.x + sin(uvA.y * 0.7)) * 0.14;
    mediump float dzA = cos(uvA.y * 1.15 - uvA.x * 0.35) * 0.12;

    // Scroll layer B (cross-chop normal map at oblique angle)
    mediump vec2 uvB = worldXZ * vec2(0.82, -0.68) + vec2(-t * 0.48, t * 0.71);
    mediump float dxB = sin(uvB.x * 1.1 + uvB.y * 0.5) * 0.085;
    mediump float dzB = cos(uvB.y * 1.3 - uvB.x * 0.4) * 0.085;

    // Blend dual normal maps scaled by city chop amplitude
    mediump float nx = (dxA + dxB) * chop;
    mediump float nz = (dzA + dzB) * chop;
    return normalize(vec3(nx, 1.0, nz));
}

// Simplified Reflection Probe / Cubemap lookup (sky dome + city silhouette band)
mediump vec3 sampleEnvProbe(
    mediump vec3 reflDir,
    mediump float bankProximity,
    mediump vec3 skyHoriz,
    mediump vec3 skyTop,
    mediump vec3 cityRefl
) {
    mediump float upT = clamp(reflDir.y * 1.35, 0.0, 1.0);
    mediump vec3 skyCol = mix(skyHoriz, skyTop, upT);
    // Blend architectural city probe near the banks/horizon (no SSR)
    mediump float cityBand = bankProximity * smoothstep(0.55, 0.02, upT);
    return mix(skyCol, cityRefl, clamp(cityBand * uMirror, 0.0, 0.85));
}

void main() {
    vec2 frag = FlutterFragCoord().xy;
    if (frag.y < uHorizonY || uHeight <= uHorizonY + 1.0) {
        fragColor = vec4(0.0);
        return;
    }

    // Dynamic Resolution Scaling pixel quantization for lower fill-rate cost under thermal load
    mediump float drs = clamp(uDrsScale, 0.68, 1.0);
    vec2 sampleFrag = (drs < 0.99) ? (floor(frag * drs) / drs) : frag;

    mediump float waterH = max(1.0, uHeight - uHorizonY);
    mediump float vNorm = clamp((sampleFrag.y - uHorizonY) / waterH, 0.004, 1.0);
    mediump float uNorm = clamp(sampleFrag.x / max(1.0, uWidth), 0.0, 1.0);

    // Perspective water plane depth approximation (meters ahead of camera)
    mediump float depthM = clamp(7.5 / pow(vNorm, 1.18), 4.0, 240.0);
    mediump float lateral = (uNorm - 0.5) * 2.0; // -1..+1 across screen
    mediump float worldX = uCamX + depthM;
    mediump float worldZ = uCamZ + lateral * depthM * 0.72;

    // Unpack mediump palette colors
    mediump vec3 bedShallow = vec3(uBedShallowR, uBedShallowG, uBedShallowB);
    mediump vec3 bedDeep    = vec3(uBedDeepR, uBedDeepG, uBedDeepB);
    mediump vec3 skyHoriz   = vec3(uSkyHorizR, uSkyHorizG, uSkyHorizB);
    mediump vec3 skyTop     = vec3(uSkyTopR, uSkyTopG, uSkyTopB);
    mediump vec3 sunCol     = vec3(uSunR, uSunG, uSunB);
    mediump vec3 fogCol     = vec3(uFogR, uFogG, uFogB);
    mediump vec3 cityRefl   = vec3(uCityReflR, uCityReflG, uCityReflB);

    // 1. Dual-scrolling Normal Map (attenuated at distance to prevent aliasing shimmer)
    mediump float distAtten = clamp(1.0 - (depthM / 185.0), 0.12, 1.0);
    mediump vec3 N = sampleDualScrollingNormal(vec2(worldX, worldZ), uTime, uChop * distAtten);

    // 2. View vector & Schlick Fresnel (F0 = 0.02 for pure water)
    mediump vec3 V = normalize(vec3(-0.35, 0.18 + vNorm * 0.72, -lateral * 0.25));
    mediump float NdotV = clamp(dot(N, V), 0.02, 1.0);
    mediump float oneMinus = 1.0 - NdotV;
    mediump float fresnel = clamp(0.02 + 0.98 * oneMinus * oneMinus * oneMinus * oneMinus * oneMinus, 0.02, 0.92);

    // 3. Refracted underwater bed + subtle dual-layer caustics (clarity-driven)
    mediump float bankProximity = smoothstep(0.28, 0.95, abs(lateral));
    mediump vec3 waterBody = mix(bedDeep, bedShallow, clamp(bankProximity * 0.65 + (1.0 - vNorm) * 0.20, 0.0, 1.0));
    mediump float causticA = sin(worldX * 0.75 + uTime * 1.9 + N.x * 4.0);
    mediump float causticB = sin(worldZ * 0.92 - uTime * 1.45 + N.z * 4.0);
    mediump float caustic = smoothstep(0.55, 0.98, 0.5 * (causticA * causticB + 1.0));
    mediump float causticAmt = caustic * uClarity * (1.0 - uIsNight * 0.75) * distAtten * 0.26;
    mediump vec3 refracted = waterBody + sunCol * causticAmt;

    // 4. Reflection Probe / Cubemap approximation + Mobile GGX Sun Specular
    mediump vec3 R = reflect(-V, N);
    mediump vec3 envCol = sampleEnvProbe(R, bankProximity, skyHoriz, skyTop, cityRefl);

    mediump float sunDx = (uNorm - uSunX) + N.x * 0.18;
    mediump float sunPath = exp(-(sunDx * sunDx) * (36.0 + vNorm * 48.0));
    mediump float specSparkle = pow(clamp(1.0 - abs(N.x * 1.8 + sunDx * 2.2), 0.0, 1.0), 10.0);
    mediump vec3 specular = sunCol * (sunPath * 0.42 + sunPath * specSparkle * 0.48) * (1.0 - uIsNight * 0.45);

    mediump vec3 surface = mix(refracted, envCol, fresnel * uMirror) + specular;

    // 5. Exponential Height Fog (water level y = 0 -> maximum mist near horizon, no ray marching)
    mediump float fogDensity = mix(0.0085, 0.0115, uIsNight);
    mediump float expFog = clamp(1.0 - exp(-max(0.0, depthM - 22.0) * fogDensity), 0.0, 0.84);
    mediump vec3 finalCol = mix(surface, fogCol, expFog);

    fragColor = vec4(finalCol, 1.0);
}
