#include <metal_stdlib>
#include <SwiftUI/SwiftUI.h>
using namespace metal;

// Frost on Today's glass (NoopSkyOnGlass.swift): it grows in from the screen's top and sides, deepest in the
// top corners, thinning inward to clear glass. Its inner edge is broken up by noise; inside, fine feathered
// crystal lines (warped ridged noise) over a light haze, and a few points sparkle. Drawn only when the amount
// changes, never per frame.

static float frostHash(float2 p) {
    p = fract(p * float2(233.34, 851.73));
    p += dot(p, p + 23.45);
    return fract(p.x * p.y);
}

static float frostNoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(frostHash(i), frostHash(i + float2(1, 0)), u.x),
               mix(frostHash(i + float2(0, 1)), frostHash(i + float2(1, 1)), u.x), u.y);
}

static float frostFbm(float2 p) {
    float v = 0.0, a = 0.5;
    const float2x2 turn = float2x2(1.6, 1.2, -1.2, 1.6);
    for (int i = 0; i < 5; i++) { v += a * frostNoise(p); p = turn * p + 5.1; a *= 0.5; }
    return v;
}

/// The frost itself at `pos`, `m` deep (1 at the edge): feathered crystal lines (thin ridges of a warped
/// noise), ice grain, a light haze and a few sparkles. Returns its opacity.
static float frostCrystals(float2 pos, float m) {
    // Feathered crystal lines: thin ridges of a warped noise.
    float2 q = pos / 7.0;
    q += float2(frostFbm(q * 0.5 + 1.7), frostFbm(q * 0.5 + 8.3)) * 1.5;
    float r = pow(1.0 - abs(frostFbm(q) * 2.0 - 1.0), 22.0);
    // Ice grain: tiny flecks, denser toward the edge.
    float grain = step(0.78 - 0.2 * m, frostNoise(pos / 0.6));
    float haze = frostFbm(pos / 9.0);
    float alpha = m * (0.1 + 0.14 * haze) + m * 0.22 * r + m * 0.12 * grain;
    alpha += m * step(0.996, frostHash(floor(pos / 0.8))) * 0.5;
    return clamp(alpha, 0.0, 0.7);
}

/// `lead`: how far the drawing starts left of the screen; `screen`: the screen's width. Both in points.
[[ stitchable ]] half4 noopGlassFrost(float2 pos, half4 color, float lead, float screen, float amount) {
    if (amount <= 0.001 || screen <= 0.0) return half4(0.0);
    float x = pos.x - lead;
    float side = max(0.0, min(x, screen - x));
    float top = max(0.0, pos.y);
    // In from the nearest edge, as a share of the screen's width; the corners reach further in. The top edge
    // grows less, so the header's words stay clear of it.
    float e = min(min(side, top * 2.0), length(float2(side, top)) * 0.7) / screen;
    float n = frostFbm(pos / 30.0);
    float reach = amount * 0.3;
    // 1 at the edge, thinning to 0 at the frost's broken inner edge.
    float m = 1.0 - smoothstep(0.0, reach, e + (n - 0.5) * 0.12);
    if (m <= 0.0) return half4(0.0);
    m = m * m;
    float alpha = frostCrystals(pos, m);
    half3 c = half3(0.93, 0.97, 1.0);
    return half4(c * half(alpha), half(alpha));
}

/// The same frost everywhere, for a ring's or a button's rim: the shape's mask decides where it lies.
[[ stitchable ]] half4 noopFrostTexture(float2 pos, half4 color) {
    float alpha = clamp(frostCrystals(pos, 1.0) * 1.3, 0.0, 0.8);
    half3 c = half3(0.93, 0.97, 1.0);
    return half4(c * half(alpha), half(alpha));
}
