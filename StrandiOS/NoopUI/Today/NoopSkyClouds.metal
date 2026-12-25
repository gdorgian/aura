#include <metal_stdlib>
#include <SwiftUI/SwiftUI.h>
using namespace metal;

// Today's sky: one layer of cloud, lit by the real sun. Each layer is drawn once into a still picture
// (NoopSkyClouds.swift), so this runs only when the weather or the light changes, never per frame.
//
// Density is domain-warped noise inside the layer's band of sky. Light comes from marching a few steps
// from each point toward the sun: cloud between the point and the sun shades it, so the side facing the
// sun glows and the far side (usually the belly) goes dark. Thin edges near the sun get a silver lining.

static float skyHash(float2 p) {
    p = fract(p * float2(127.1, 311.7));
    p += dot(p, p + 34.23);
    return fract(p.x * p.y);
}

static float skyNoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(skyHash(i), skyHash(i + float2(1, 0)), u.x),
               mix(skyHash(i + float2(0, 1)), skyHash(i + float2(1, 1)), u.x), u.y);
}

static float skyFbm(float2 p, int octaves) {
    float v = 0.0, a = 0.5;
    const float2x2 turn = float2x2(1.6, 1.2, -1.2, 1.6);
    for (int i = 0; i < octaves; i++) { v += a * skyNoise(p); p = turn * p + 7.3; a *= 0.5; }
    return v;
}

struct SkyLayer {
    float kind;      // 0 heaped (low), 1 sheet (mid), 2 streaks (high)
    float cover;     // 0...1
    float seed;
    float stretch;   // along the wind, 1 = round
    float2 band;     // centre and half height of the layer, as a fraction of the height
};

/// The cloud field at `uv` (0...1 across the picture, aspect `aspect`), before it is cut into cloud: a coarse
/// mass sets where cloud is and finer noise adds lumps (heaps), rolls (sheets) or strands (streaks) all over it.
static float skyField(float2 uv, float aspect, SkyLayer l) {
    float2 p = float2(uv.x * aspect, uv.y);
    // Streaks are never quite level: each set leans a few degrees its own way.
    if (l.kind == 2) {
        float lean = (fract(l.seed * 0.618) - 0.5) * 0.3;
        p = float2(p.x * cos(lean) - p.y * sin(lean), p.x * sin(lean) + p.y * cos(lean));
    }
    float scale = l.kind == 0 ? 3.6 : l.kind == 1 ? 4.2 : 2.6;
    p = float2(p.x / l.stretch, p.y) * scale + l.seed;

    float2 q = float2(skyFbm(p + float2(0.0, 1.7), 3), skyFbm(p + float2(5.2, 1.3), 3));
    p += (l.kind == 2 ? 0.7 : 0.4) * (q - 0.5);

    float mass, detail, grain;
    if (l.kind == 2) {
        mass = skyFbm(float2(p.x * 0.5, p.y * 2.8), 4);
        detail = skyFbm(float2(p.x * 1.2, p.y * 16.0), 4);
        grain = 0.22;
    } else if (l.kind == 1) {
        mass = skyFbm(p * 0.7, 4);
        detail = skyFbm(float2(p.x * 2.6, p.y * 5.5) + 3.1, 5);
        grain = 0.3;
    } else {
        mass = skyFbm(p * 1.25, 4);
        detail = skyFbm(p * 3.1 + 9.1, 6);
        grain = 0.34;
    }

    // The band, its edges wavering so no layer ends on a ruled line; heaped cloud keeps a flatter base.
    // The band's edges rise and fall across the sky and fade over a long way, so a layer never ends on a line.
    float wobble = (skyFbm(float2(uv.x * aspect * 1.6 + l.seed, l.seed), 3) - 0.5) * 2.2;
    float y = (uv.y - l.band.x) / max(l.band.y, 0.001) + wobble;
    float env = y < 0.0 ? 1.0 - smoothstep(0.0, 1.8, -y)
                        : 1.0 - smoothstep(0.1, 1.6, y);

    return mass * env + (detail - 0.5) * grain * env;
}

/// One layer of cloud. `sun` is where the sun (or the glow under the horizon) sits in this picture's
/// 0...1 space; `lit` how strongly it lights the cloud (0 at night or under a thick deck).
[[ stitchable ]] half4 noopSkyCloud(float2 position, half4 color, float2 size,
                                     float kind, float cover, float seed, float stretch, float2 band,
                                     float2 sun, float lit, half4 sunColor, half4 shadeColor,
                                     float opacity, float darkness) {
    float2 uv = position / size;
    float aspect = size.x / size.y;

    // An overcast ceiling: one deck over the whole sky, no sky between, only its soft
    // rolls lighter and darker. `cover` is how closed it is; light comes through its thin places, more
    // toward the sun, and its base darkens toward the horizon.
    if (kind == 3) {
        float2 p = float2(uv.x * aspect / max(stretch, 0.001) * 1.3, uv.y * 2.4) + seed;
        float2 w = float2(skyFbm(p * 0.6 + 4.1, 3), skyFbm(p * 0.6 + 8.7, 3));
        float roll = skyFbm(p + (w - 0.5) * 0.8, 5);
        float fine = skyFbm(p * 3.2 + 2.3, 4);
        float2 toSun = (sun - uv) * float2(aspect, 1.0);
        float glow = exp(-length(toSun) * 1.6);
        float thin = clamp((roll - 0.42) * 1.8, 0.0, 1.0);
        float light = clamp(0.12 + 0.45 * thin + 0.35 * glow * thin, 0.0, 1.0) * lit;
        half3 shade = shadeColor.rgb * half(1.0 - darkness * 0.6);
        half3 c = mix(shade, sunColor.rgb, half(light));
        c *= half(1.0 - 0.14 * (fine - 0.5) - 0.18 * smoothstep(0.35, 1.0, uv.y));
        float a = cover * opacity * (0.9 + 0.1 * roll);
        return half4(min(c, half3(1.0)) * half(a), half(a));
    }

    SkyLayer l = { kind, cover, seed, stretch, band };

    float f = skyField(uv, aspect, l);
    float threshold = mix(0.6, 0.28, cover);
    float soft = kind == 1 ? 0.1 : 0.07;
    float d = smoothstep(threshold, threshold + soft, f);
    if (d < 0.004) { return half4(0.0); }

    float2 toSun = (sun - uv) * float2(aspect, 1.0);
    float dist = length(toSun);
    float2 dir = toSun / max(dist, 0.0001);
    dir.x /= aspect;

    // Each lump's slope: where the field falls away toward the sun, that face looks at it and is lit.
    float eps = kind == 2 ? 0.004 : 0.008;
    float slope = (f - skyField(uv + dir * eps, aspect, l)) / eps;
    float face = clamp(0.38 + slope * (kind == 2 ? 0.05 : 0.09), 0.0, 1.0);

    // Depth: how much cloud lies further toward the sun. Deep inside a heap, or on its far side, is shade.
    float depth = 0.0;
    for (int i = 1; i <= 3; i++) {
        depth += max(0.0, skyField(uv + dir * (0.025 * float(i)), aspect, l) - threshold);
    }
    float thick = kind == 2 ? 1.0 : kind == 1 ? 2.2 : 3.0;
    float light = clamp(face * exp(-depth * thick), 0.0, 1.0) * lit;

    // Heaped cloud sits on a flat, darker base: where the cloud thins out just below a point, that point is
    // its underside, in its own shadow while the sun stands above it. With the sun below (dusk) the
    // undersides stay lit as before.
    if (kind == 0) {
        float below = skyField(uv + float2(0.0, 0.03), aspect, l);
        float over = smoothstep(0.0, 0.15, uv.y - sun.y);
        float base = clamp((f - below) * 8.0, 0.0, 1.0) * smoothstep(threshold, threshold + 0.15, f) * over;
        light *= 1.0 - 0.6 * base;
    }

    // Silver lining: thin cloud close to the sun glows through.
    float near = 1.0 - smoothstep(0.0, 0.5, dist);
    float lining = near * near * (1.0 - d) * lit * 1.2;

    half3 shade = shadeColor.rgb * half(1.0 - darkness * 0.6);
    half3 c = mix(shade, sunColor.rgb, half(light));
    c += sunColor.rgb * half(lining);

    float a = d * opacity * (kind == 2 ? 0.75 : 1.0);
    return half4(min(c, half3(1.0)) * half(a), half(a));
}

// MARK: - The moon
//
// The disc lit by the sun from its real side and phase: `toSun` is the direction on screen from the moon to
// the sun, `elongation` the angle between them (radians; 0 new, pi full). Seen as a ball, each point of the
// disc faces the viewer by its normal; the sun's light falls along (sin e * toSun, -cos e). The lit face has
// faint seas; the dark face keeps a little earthshine, strongest at a thin crescent. A soft glow sits round it.
[[ stitchable ]] half4 noopSkyMoon(float2 position, half4 color, float2 size, float radius,
                                    float2 toSun, float elongation, float glow, float day, half4 tint) {
    float2 c = size * 0.5;
    float2 q = (position - c) / radius;
    float r2 = dot(q, q);

    float lit = (1.0 - cos(elongation)) * 0.5;
    // The glow: wider and brighter the fuller the moon; none by day.
    float dist = sqrt(r2);
    float halo = exp(-max(dist - 1.0, 0.0) * 1.1) * glow * (0.12 + 0.6 * lit) * (1.0 - day);

    if (r2 > 1.0) {
        return half4(tint.rgb * half(halo), half(halo));
    }
    float3 n = float3(q.x, q.y, sqrt(1.0 - r2));
    float2 dir = normalize(toSun + 0.0001);
    float3 l = float3(sin(elongation) * dir.x, sin(elongation) * dir.y, -cos(elongation));
    float facing = dot(n, l);
    float sunlit = smoothstep(-0.04, 0.06, facing);

    // Seas: darker patches that stay put, as the moon always shows us the same face.
    float seas = skyFbm(q * 2.1 + float2(3.7, 1.2), 4);
    float albedo = 0.92 - 0.28 * smoothstep(0.48, 0.66, seas);
    float limb = 0.82 + 0.18 * n.z;

    float earthshine = 0.16 * (1.0 - lit) * (1.0 - day);
    float bright = sunlit * albedo * limb + earthshine * albedo;
    // Soft edge to the disc.
    float edge = 1.0 - smoothstep(0.94, 1.0, dist);
    // By day the moon is pale and thin against the blue: only its lit face shows, faintly.
    // The dark face is ashen and faint, the sky showing through it; by day only the lit face shows.
    float a = edge * (day > 0.5 ? sunlit * 0.55 : max(sunlit, 0.32 * (1.0 - lit) + 0.1));
    half3 col = min(tint.rgb * half(bright * (1.05 + 0.3 * lit)), half3(1.0));
    // Earthshine's light is bounced from the Earth: a touch blue.
    col = mix(col, half3(0.55, 0.62, 0.75) * half(bright * 2.2), half((1.0 - sunlit) * 0.6));
    float alpha = max(a, halo);
    return half4(col * half(a) + tint.rgb * half(halo * (1.0 - a)), half(alpha));
}

// MARK: - Aurora
//
// Ribbons, as photographs show them: a large band that sweeps across the sky in a slow S, and a fainter one
// behind it. Each has a soft, bright lower edge; from it the light rises and fades, faintly combed upward;
// green, turning teal and then soft magenta at the top, with a hint of pink under the edge in a strong
// storm. `reach` 0...1: how high the ribbons climb and how bright they are.

static float ribbonEdge(float x, float seed, float height, float sway) {
    return height + sway * sin(x * 1.6 + seed) + 0.6 * sway * sin(x * 3.1 + seed * 1.7)
         + 0.08 * (skyFbm(float2(x * 0.9, seed), 3) - 0.5);
}

[[ stitchable ]] half4 noopSkyAurora(float2 position, half4 color, float2 size, float horizon, float zenith,
                                      float reach, float seed) {
    float2 uv = position / size;
    float span = horizon - zenith;
    float up = (horizon - uv.y) / span;                  // 0 at the horizon, 1 overhead
    if (up < -0.05) { return half4(0.0); }
    float x = uv.x * size.x / size.y;

    half3 green = half3(0.22, 0.98, 0.58);
    half3 teal = half3(0.20, 0.80, 0.85);
    half3 magenta = half3(0.80, 0.38, 0.85);
    half3 pink = half3(1.0, 0.45, 0.62);

    half3 light = half3(0.0);
    float total = 0.0;
    for (int i = 0; i < 2; i++) {
        float s = seed + float(i) * 11.7;
        float weight = i == 0 ? 1.0 : 0.45;
        // The near ribbon climbs higher; a weak aurora keeps both low over the horizon.
        float height = (i == 0 ? 0.16 : 0.08) + (i == 0 ? 0.3 : 0.15) * reach;
        // The near ribbon sweeps up across the sky; the far one lies lower and flatter.
        float tilt = (i == 0 ? 0.14 : 0.05) * (x - 0.6);
        float edge = ribbonEdge(x * (i == 0 ? 1.0 : 1.4), s, height, (i == 0 ? 0.11 : 0.05) * (0.5 + reach)) + tilt;
        float d = up - edge;                                // above the lower edge when positive
        float tall = (0.16 + 0.34 * reach) * (i == 0 ? 1.0 : 0.6);

        float below = 1.6 * exp(-max(-d, 0.0) / 0.01);      // a soft fall-off under the edge
        float above = 1.6 * exp(-max(d, 0.0) / (tall * 0.7)); // the light rising and fading
        float body = d < 0.0 ? below : above;
        // The edge itself glows a little brighter.
        body += 0.2 * exp(-abs(d) / 0.025);
        // Faint combing upward, soft and slowly varying, never stripes.
        float comb = 0.55 + 0.45 * skyFbm(float2(x * 14.0 + s, d * 0.5), 3);
        // The ribbon thins and thickens along its length.
        float along = 0.35 + 0.65 * smoothstep(0.2, 0.75, skyFbm(float2(x * 0.5 + s * 0.3, s), 3));
        float intensity = body * comb * along * weight;

        float t = clamp(d / tall, 0.0, 1.5);
        half3 c = mix(green, teal, half(smoothstep(0.25, 0.8, t)));
        c = mix(c, magenta, half(smoothstep(0.7, 1.3, t) * (0.5 + 0.5 * reach)));
        c = mix(c, pink, half((d < 0.0 ? 1.0 : 0.0) * smoothstep(0.004, 0.03, -d) * reach * 0.8));
        light += c * half(intensity);
        total += intensity;
    }
    float a = clamp(total * (0.3 + 0.3 * reach), 0.0, 0.8) * smoothstep(-0.05, 0.05, up);
    half3 c = total > 0.0001 ? light / half(total) : green;
    return half4(c * half(a), half(a));
}

// MARK: - Rainbow
//
// A piece of a rainbow as a photograph shows it: one leg rising from the horizon on one side of the sky and
// arching up, fading out before the top. The colours run continuously, violet inside to red outside, over a
// band a few percent of the bow's radius; the sky just inside the bow is a little brighter. `center` and
// `radius` are in points; `side` is +1 for a bow rising on the right, -1 on the left.

static half3 rainbowColor(float t) {        // 0 violet (inside) ... 1 red (outside)
    half3 violet = half3(0.58, 0.38, 1.0), blue = half3(0.30, 0.55, 1.0), green = half3(0.36, 0.90, 0.48);
    half3 yellow = half3(1.0, 0.92, 0.40), orange = half3(1.0, 0.60, 0.28), red = half3(1.0, 0.30, 0.30);
    if (t < 0.2) return mix(violet, blue, half(t / 0.2));
    if (t < 0.45) return mix(blue, green, half((t - 0.2) / 0.25));
    if (t < 0.62) return mix(green, yellow, half((t - 0.45) / 0.17));
    if (t < 0.8) return mix(yellow, orange, half((t - 0.62) / 0.18));
    return mix(orange, red, half(min(1.0, (t - 0.8) / 0.2)));
}

[[ stitchable ]] half4 noopSkyRainbow(float2 position, half4 color, float2 center, float radius, float side,
                                       float horizonY, float strength) {
    float2 d = position - center;
    float r = length(d);
    float width = radius * 0.05;
    float t = (r - (radius - width)) / width;             // 0 inner edge ... 1 outer edge
    // Angle from straight up, on the chosen side: 0 at the top, pi/2 level with the centre.
    float ang = atan2(d.x * side, -d.y);
    // Rises from the horizon on its side and fades before the top.
    float arc = smoothstep(0.1, 0.55, ang) * (1.0 - smoothstep(1.55, 1.7, ang));
    // Brightest low, where the rain is.
    float low = 0.55 + 0.45 * smoothstep(0.5, 1.3, ang);
    float sky = smoothstep(horizonY + 2.0, horizonY - 30.0, position.y);
    float band = smoothstep(-0.25, 0.15, t) * (1.0 - smoothstep(0.85, 1.25, t));
    float inside = (1.0 - smoothstep(-2.5, 0.0, t)) * smoothstep(-6.0, -2.5, t) * 0.25;
    float a = (band * 0.32 + inside * 0.25) * arc * low * sky * strength;
    if (a < 0.002) { return half4(0.0); }
    half3 c = band > 0.01 ? rainbowColor(clamp(t, 0.0, 1.0)) : half3(1.0);
    return half4(c * half(a), half(a));
}
