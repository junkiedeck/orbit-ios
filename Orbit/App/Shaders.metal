#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Rose's GPU visuals. All of it is a few hundred ALU ops per pixel: easily 60 fps (120 on ProMotion) on A18.

static float hash3(float3 p) {
    p = fract(p * 0.3183099 + 0.1);
    p *= 17.0;
    return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

static float noise3(float3 x) {
    float3 i = floor(x);
    float3 f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(hash3(i + float3(0, 0, 0)), hash3(i + float3(1, 0, 0)), f.x),
                   mix(hash3(i + float3(0, 1, 0)), hash3(i + float3(1, 1, 0)), f.x), f.y),
               mix(mix(hash3(i + float3(0, 0, 1)), hash3(i + float3(1, 0, 1)), f.x),
                   mix(hash3(i + float3(0, 1, 1)), hash3(i + float3(1, 1, 1)), f.x), f.y), f.z);
}

static float fbm3(float3 p, int octaves) {
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < octaves; i++) {
        v += a * noise3(p);
        p = p * 2.03 + float3(1.7, 9.2, 3.1);
        a *= 0.5;
    }
    return v;
}

/// The Rose orb: a lit 3D sphere of liquid gold with a living plasma core, fresnel rim, specular highlight,
/// a soft bloom around it and sonar rings while she listens. Output is premultiplied, so it floats on anything.
/// level  = voice loudness 0..1 (yours while listening, hers while speaking)
/// tilt   = device tilt (CoreMotion) -> the light and the plasma move like a real object in your hand
/// energy = 0 idle, 1 listening (rings), 0.5 thinking (faster swirl)
[[ stitchable ]] half4 roseOrb(float2 pos, half4 color, float2 size, float t, float level, float2 tilt, float energy) {
    float2 uv = (pos - size * 0.5) / (min(size.x, size.y) * 0.5);
    float r = 0.58 + 0.06 * level + 0.012 * sin(t * 1.3);
    float d = length(uv);
    float3 gold = float3(0.96, 0.76, 0.42);
    float3 hot = float3(1.0, 0.90, 0.68);

    float glow = exp(-max(d - r, 0.0) * 4.5) * (0.30 + 0.55 * level + 0.25 * energy);
    float3 col = gold * glow;
    float alpha = glow;

    if (d < r + 0.01) {
        float2 p = uv / r;
        float z = sqrt(max(0.0, 1.0 - dot(p, p)));
        float3 n = normalize(float3(p, z));
        float spin = t * (0.12 + 0.10 * energy);
        float3 q = n * 1.55 + float3(spin + tilt.x * 0.7, spin * 0.8 + tilt.y * 0.7, t * 0.06);
        float warp = noise3(q * 2.1 + float3(0.0, 0.0, t * 0.18));
        float plasma = fbm3(q * 1.7 + warp * 1.5, 3);
        float3 L = normalize(float3(-0.45 + tilt.x * 0.6, 0.55 - tilt.y * 0.6, 0.72));
        float diff = clamp(dot(n, L), 0.0, 1.0);
        float3 H = normalize(L + float3(0.0, 0.0, 1.0));
        float spec = pow(clamp(dot(n, H), 0.0, 1.0), 56.0);
        float fres = pow(1.0 - z, 2.4);
        float3 deep = float3(0.30, 0.18, 0.07);
        float3 base = mix(deep, gold, smoothstep(0.18, 0.62, plasma));
        base += hot * pow(clamp(plasma, 0.0, 1.0), 3.0) * (0.9 + 1.4 * level);
        float3 sphere = base * (0.50 + 0.70 * diff) + spec * float3(1.0, 0.97, 0.9) + fres * gold * (0.75 + level);
        float edge = smoothstep(r + 0.01, r - 0.012, d);
        col = mix(col, sphere, edge);
        alpha = max(alpha, edge);
    }

    if (energy > 0.0) {                                       // sonar rings while listening
        for (int k = 0; k < 2; k++) {
            float ph = fract(t * 0.55 + float(k) * 0.5);
            float rr = r + 0.06 + ph * 0.45;
            float x = (d - rr) * 22.0;                        // (pow() of a negative base is undefined in Metal)
            float ring = exp(-x * x) * (1.0 - ph) * energy * 0.8;
            col += gold * ring;
            alpha = max(alpha, ring);
        }
    }
    alpha = clamp(alpha, 0.0, 1.0);
    return half4(half3(col * alpha), half(alpha));
}

/// Slow gold aurora over warm black: the Deck's background.
[[ stitchable ]] half4 roseAurora(float2 pos, half4 color, float2 size, float t) {
    float2 uv = pos / size;
    float n = fbm3(float3(uv * float2(1.6, 2.4), t * 0.04), 3);
    float n2 = fbm3(float3(uv * float2(3.0, 1.2) + 4.0, t * 0.03), 2);
    float3 base = float3(0.039, 0.035, 0.027);
    float3 gold = float3(0.85, 0.62, 0.30);
    float band = smoothstep(0.48, 0.78, n) * pow(1.0 - uv.y, 1.6) * 0.20;
    float band2 = smoothstep(0.55, 0.85, n2) * uv.y * 0.06;
    float vign = 1.0 - smoothstep(0.3, 1.1, length(uv - float2(0.5, 0.22)));
    float3 col = base + gold * (band + band2) + gold * 0.045 * vign;
    return half4(half3(col), 1.0h);
}

/// Apple Intelligence-style edge glow: light pours in from the rounded screen edges, flowing gold/amber/cream,
/// swelling with the voice. Pure math per pixel (no blur pass), premultiplied.
[[ stitchable ]] half4 edgeGlow(float2 pos, half4 color, float2 size, float t, float level, float corner, float on) {
    float2 p = pos - size * 0.5;
    float2 b = size * 0.5 - corner;
    float2 q = abs(p) - b;
    float sd = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - corner;   // < 0 inside the screen shape
    float d = max(-sd, 0.0);
    float ang = atan2(p.y, p.x);
    float wob = 0.5 + 0.5 * sin(ang * 3.0 + t * 2.3) * sin(ang * 2.0 - t * 1.7);
    float w = 9.0 + 34.0 * level + 10.0 * wob;
    float g = exp(-d / w);
    float3 c1 = float3(0.96, 0.74, 0.40);
    float3 c2 = float3(1.00, 0.52, 0.32);
    float3 c3 = float3(1.00, 0.94, 0.82);
    float3 col = mix(mix(c1, c2, 0.5 + 0.5 * sin(ang * 2.0 + t * 1.3)), c3, 0.35 + 0.35 * sin(ang * 5.0 - t * 2.9));
    float a = clamp(g * (0.45 + 0.75 * level) * on, 0.0, 1.0);
    return half4(half3(col * a), half(a));
}
