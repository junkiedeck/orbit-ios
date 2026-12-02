#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// ORBIT HOLO shaders (2026-11-28). A few hundred ALU ops per pixel, drawn at 0.6x resolution: cheap on the A13 too.

static float hHash(float3 p) {
    p = fract(p * 0.3183099 + 0.1);
    p *= 17.0;
    return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

static float hNoise(float3 x) {
    float3 i = floor(x);
    float3 f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(hHash(i + float3(0, 0, 0)), hHash(i + float3(1, 0, 0)), f.x),
                   mix(hHash(i + float3(0, 1, 0)), hHash(i + float3(1, 1, 0)), f.x), f.y),
               mix(mix(hHash(i + float3(0, 0, 1)), hHash(i + float3(1, 0, 1)), f.x),
                   mix(hHash(i + float3(0, 1, 1)), hHash(i + float3(1, 1, 1)), f.x), f.y), f.z);
}

static float hFbm(float3 p) {
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < 4; i++) {
        v += a * hNoise(p);
        p = p * 2.03 + float3(1.7, 9.2, 3.1);
        a *= 0.5;
    }
    return v;
}

/// The crystal core: a glass sphere holding a slow violet/blue nebula, caustic sparkles, a bright fresnel rim,
/// a specular highlight and a soft halo outside. Premultiplied output, so it floats on anything.
/// energy 0..1 = brighter and faster (listening / thinking); hue < 0 bleeds toward red (error).
[[ stitchable ]] half4 holoOrb(float2 pos, half4 color, float2 size, float t, float energy, float hue) {
    float2 uv = (pos - size * 0.5) / (min(size.x, size.y) * 0.5);
    float r = length(uv);
    float e = clamp(energy, 0.0, 1.0);
    float hr = clamp(-hue, 0.0, 1.0);

    float3 violet = mix(float3(0.78, 0.84, 0.95), float3(1.0, 0.28, 0.32), hr);
    float3 blue = mix(float3(0.55, 0.68, 0.95), float3(1.0, 0.45, 0.30), hr);
    float3 ice = float3(0.86, 0.92, 1.0);
    float3 magenta = float3(0.70, 0.80, 1.0);

    float halo = exp(-max(r - 0.92, 0.0) * 7.0) * (0.30 + 0.35 * e);
    if (r >= 1.0) {
        float3 c = violet * halo;
        return half4(half3(c), half(halo));
    }

    float z = sqrt(max(0.0, 1.0 - r * r));
    float3 n = float3(uv.x, -uv.y, z);

    // the nebula, seen through the glass (the lens bends it toward the rim)
    float speed = 0.12 + 0.25 * e;
    float3 p = float3(uv * (1.35 - 0.35 * z), t * speed);
    float ang = t * (0.15 + 0.3 * e) + r * 2.4;
    float ca = cos(ang);
    float sa = sin(ang);
    float2 sw = float2(ca * p.x - sa * p.y, sa * p.x + ca * p.y);
    float neb = hFbm(float3(sw * 1.8, p.z));
    float wisps = hFbm(float3(sw * 3.7 + 4.0, p.z * 1.7));

    float3 inside = mix(float3(0.02, 0.02, 0.07), blue * 0.55, smoothstep(0.35, 0.8, neb));
    inside = mix(inside, violet * 0.9, smoothstep(0.5, 0.95, wisps));
    inside += magenta * 0.25 * smoothstep(0.75, 1.0, neb * wisps * 1.6);
    inside += ice * pow(max(0.0, 1.0 - r), 3.0) * (0.25 + 0.5 * e);

    // caustic sparkles
    float sp = hNoise(float3(uv * 22.0, t * 1.5));
    inside += ice * pow(sp, 18.0) * 1.4 * z;

    // fresnel rim
    float fres = pow(1.0 - z, 2.6);
    inside += mix(violet, ice, 0.5) * fres * (0.9 + 0.6 * e);

    // specular highlight (light from the top left) and a faint second one bottom right
    float3 l = normalize(float3(-0.45, 0.55, 0.7));
    float spec = pow(max(dot(reflect(-l, n), float3(0.0, 0.0, 1.0)), 0.0), 38.0);
    inside += float3(1.0) * spec * 0.9;
    float2 h2 = uv - float2(0.42, 0.5);
    inside += ice * exp(-dot(h2, h2) * 60.0) * 0.25;

    float edge = 1.0 - smoothstep(0.985, 1.0, r);
    float3 c = min(inside, float3(1.0)) * edge + violet * halo * (1.0 - edge);
    float a = edge + halo * (1.0 - edge);
    return half4(half3(c), half(a));
}
