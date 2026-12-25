#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// The streak flame, burned rather than drawn: a teardrop of fire whose edges are eaten by noise that
// rises through it, coloured from the skin's base (cool edge) through its middle and top to its core
// (hottest, low in the middle). The tier sets how alive it is: a calm candle for common colours, a
// faster, more ragged fire for each step up, and for legendary a palette that drifts through the flame.

namespace noopflame {
    float hash(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }

    float noise(float2 p) {
        float2 i = floor(p), f = fract(p);
        float a = hash(i), b = hash(i + float2(1, 0)), c = hash(i + float2(0, 1)), d = hash(i + float2(1, 1));
        float2 u = f * f * (3.0 - 2.0 * f);
        return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
    }

    float fbm(float2 p) {
        float v = 0.0, a = 0.5;
        for (int i = 0; i < 5; i++) {
            v += a * noise(p);
            p = p * 2.03 + float2(1.7, 9.2);
            a *= 0.5;
        }
        return v;
    }
}

[[ stitchable ]] half4 noopFlame(float2 position, half4 color, float2 size, float time, float tier,
                                 half4 top, half4 mid, half4 base, half4 core) {
    float2 uv = position / size;
    float y = 1.0 - uv.y;               // 0 at the base, 1 at the tip
    float x = uv.x - 0.5;

    float speed = 1.1 + tier * 0.45;
    float ragged = 0.30 + tier * 0.08;

    // The whole flame leans and sways, more at the top than at the base.
    float sway = (noopflame::noise(float2(time * (0.7 + tier * 0.2), 3.1)) - 0.5) * (0.12 + tier * 0.03) * y * y;
    // Heat rising through it bends the fire from side to side, harder toward the tip.
    float warp = (noopflame::fbm(float2(y * 3.0 - time * speed * 0.9, time * 0.3)) - 0.5) * (0.22 + tier * 0.05) * y;
    x -= sway + warp;

    // A teardrop: round at the base, closing to a point at the tip.
    float t = clamp(y / 0.96, 0.0, 1.0);
    float width = 0.42 * pow(sin(3.14159 * pow(t, 0.55)), 0.8);

    // Noise that streams upward: low frequencies tear the outline, high ones lick off its tongues.
    float n = noopflame::fbm(float2(uv.x * 3.4, y * 2.6 - time * speed));
    float n2 = noopflame::fbm(float2(uv.x * 7.0 + 4.0, y * 5.5 - time * speed * 1.8));
    float edge = width * (1.0 - ragged * (n * 1.4 - 0.45) * (0.3 + t));
    float body = 1.0 - abs(x) / max(edge, 1e-3);
    // Tongues: the upper half breaks into licks that rise and separate.
    body -= smoothstep(0.15, 1.0, t) * (n2 - 0.26) * (1.7 + tier * 0.3);
    // Round off the very base and fade the tip, so the point never thins to a hairline.
    body *= smoothstep(0.0, 0.05, y) * (1.0 - smoothstep(0.82, 0.98, t));

    float a = smoothstep(0.0, 0.06, body);
    if (a <= 0.001) { return half4(0.0); }

    // Legendary: the palette drifts up through the flame, so no two moments are the same colour.
    half4 b = base, m = mid, tp = top;
    if (tier > 2.5) {
        float k = 0.5 + 0.5 * sin(time * 1.1 - y * 4.0);
        float j = 0.5 + 0.5 * sin(time * 0.8 + y * 3.0 + 2.0);
        b = mix(base, mid, half(k * 0.8));
        m = mix(mid, top, half(j * 0.7));
        tp = mix(top, base, half((1.0 - k) * 0.5));
    }

    // Heat: hottest low and in the middle, cooling to the edge and the tip. Only the very heart reaches
    // the core colour; most of the flame is its own colour, deepening to the base colour at the rim.
    float heat = clamp(body * 1.25 * (1.15 - t * 0.85) + (n - 0.5) * 0.3, 0.0, 1.0);
    half4 c = mix(b, m, half(smoothstep(0.0, 0.3, heat)));
    c = mix(c, tp, half(smoothstep(0.3, 0.65, heat)));
    c = mix(c, core, half(smoothstep(0.68, 1.0, heat) * (0.8 + tier * 0.06)));
    half alpha = half(a) * c.a;
    return half4(c.rgb * alpha, alpha);
}
