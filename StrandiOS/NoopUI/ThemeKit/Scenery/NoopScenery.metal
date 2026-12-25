// Mountains of our own for a theme with scenery (`NoopKitSceneryArtist`). One terrain, walked by a ray for every pixel; the time of day is only light, sky and mist.
// Drawn once into a still for the size of the page (440 x 840 pt), never per frame.
#include <metal_stdlib>
using namespace metal;

struct NoopSceneLight {
    float4 sun;        // direction, w = size of the disc's glow
    float4 sunColor, ambient, top, mid, low, glow, mist, cloudLit, cloudDark, haze, shadow;
    float4 mood;       // x cloud cover, y mist amount, z stars
    float4 more;       // x cloud streak (0 heaped, 1 bands), y forest warmth, z exposure, w snow
};
struct NoopSceneTile { uint2 at; uint2 full; };

static float hash(float2 p) { float3 q = fract(float3(p.xyx) * 0.1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
static float2 hash2(float2 p) { float3 q = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973)); q += dot(q, q.yzx + 33.33); return fract((q.xx + q.yz) * q.zy); }
static float noise(float2 p) {
    float2 i = floor(p), f = fract(p), u = f * f * f * (f * (f * 6 - 15) + 10);
    return mix(mix(hash(i), hash(i + float2(1, 0)), u.x), mix(hash(i + float2(0, 1)), hash(i + 1), u.x), u.y);
}
static float fbm(float2 p, int n) { float a = 0.5, s = 0; for (int i = 0; i < n; i++) { s += a * noise(p); p = float2x2(1.6, 1.2, -1.2, 1.6) * p; a *= 0.5; } return s; }
/// Sharp crests that fork: rock.
static float ridged(float2 p, int n) {
    float a = 0.5, s = 0, w = 1;
    for (int i = 0; i < n; i++) { float r = 1 - abs(2 * noise(p) - 1); r *= r * w; w = clamp(r * 1.7, 0.0, 1.0); s += a * r; p = float2x2(1.62, 1.18, -1.18, 1.62) * p; a *= 0.5; }
    return s;
}
static float cone(float2 p, float2 c, float2 r, float h) { float d = length((p - c) / r); return h * pow(max(0.0, 1 - d), 1.35); }

/// Height in kilometres. x to the right, y (z) away from the eye.
static float land(float2 p, int n) {
    float2 q = p + 0.35 * (float2(fbm(p * 0.7 + 3.1, 3), fbm(p * 0.7 + 8.7, 3)) - 0.45);
    float far = smoothstep(6.5, 8.6, p.y);
    float peaks = cone(q, float2(1.75, 10.2), float2(2.3, 2.6), 2.05) + cone(q, float2(0.35, 10.8), float2(1.7, 2.2), 1.15) + cone(q, float2(3.7, 11.2), float2(2.0, 2.4), 1.5)
                + cone(q, float2(-3.1, 12.0), float2(2.6, 2.4), 1.35) + cone(q, float2(-1.4, 12.6), float2(1.9, 2.0), 0.95);
    float rock = ridged(q * 0.95 + float2(4.3, 1.9), n);
    float h = 0.62 + far * (0.10 + peaks * (0.72 + 0.62 * rock) + 0.34 * rock);
    // wooded ridges that come in from both sides, one behind the other
    float hills = 0;
    hills += 0.95 * exp(-pow((p.y - 6.3 - 0.30 * p.x) / 0.75, 2)) * smoothstep(0.9, -2.6, p.x + 0.4 * (noise(p * 1.3) - 0.5));
    hills += 0.88 * exp(-pow((p.y - 5.0 + 0.34 * p.x) / 0.62, 2)) * smoothstep(-0.7, 2.3, p.x + 0.4 * (noise(p * 1.4 + 5) - 0.5));
    hills += 0.78 * exp(-pow((p.y - 3.55 - 0.34 * p.x) / 0.50, 2)) * smoothstep(0.75, -1.5, p.x + 0.3 * (noise(p * 1.7 + 9) - 0.5));
    hills += 0.62 * exp(-pow((p.y - 2.45 + 0.42 * p.x) / 0.42, 2)) * smoothstep(-0.55, 1.05, p.x + 0.25 * (noise(p * 2.1 + 2) - 0.5));
    hills += 0.42 * exp(-pow((p.y - 1.55 - 0.45 * p.x) / 0.34, 2)) * smoothstep(0.55, -0.7, p.x);
    float folds = ridged(q * 1.15 + float2(7.7, 3.4), min(n, 7)), spurs = ridged(q * 2.6 + float2(1.7, 8.2), min(n, 6));
    h += (1 - far) * (hills * (0.40 + 0.70 * folds + 0.16 * spurs) + 0.22 * folds * smoothstep(0.8, 2.2, p.y) + (0.08 + 0.17 * smoothstep(3.2, 1.6, p.y)) * spurs);
    return h;
}
/// Trees: a cone in every cell of a jittered grid, only where woods grow.
static float trees(float2 p, thread float &tone) {
    const float cell = 0.0155;
    float2 g = p / cell, i = floor(g); float best = 0; tone = 0.5;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 c = i + float2(x, y), o = hash2(c); float r = length(g - c - 0.2 - 0.6 * o), tall = 0.5 + 0.8 * hash(c + 17);
        float t = tall * max(0.0, 1 - r / (0.62 + 0.25 * o.x)); if (t > best) { best = t; tone = o.y; }
    }
    return best * (0.012 + 0.012 * hash(floor(p * 9.0)));
}
static float woods(float2 p, float h) { return smoothstep(1.62, 1.30, h + 0.35 * (fbm(p * 3.0, 3) - 0.5)) * (1 - smoothstep(7.0, 9.0, p.y)) * smoothstep(0.82, 0.68, fbm(p * 2.3 + 11.0, 4)); }

static float3 sky(float3 d, constant NoopSceneLight &L, bool clouds) {
    float up = max(d.y, 0.0);
    float t = clamp(up / 0.52, 0.0, 1.0);
    float3 c = mix(L.low.rgb, L.mid.rgb, smoothstep(0.0, 0.42, t)); c = mix(c, L.top.rgb, smoothstep(0.30, 1.0, t));
    float s = max(dot(d, normalize(L.sun.xyz)), 0.0);
    c += L.glow.rgb * (0.55 * pow(s, 10.0) + 0.55 * pow(s, 60.0)) * L.glow.w;
    c += L.sunColor.rgb * smoothstep(0.99965, 0.9998, s) * L.sun.w;
    if (L.mood.z > 0) {
        float2 g = d.xy / max(d.z, 0.2) * 95.0, i = floor(g); float2 o = hash2(i + 31); float r = length(g - i - 0.15 - 0.7 * o), b = hash(i + 5);
        float big = b > 0.985 ? 1.0 : 0.0; if (b > 0.90) c += L.mood.z * float3(0.86, 0.92, 1.0) * smoothstep(0.075 + 0.075 * big, 0.0, r) * (0.35 + 0.65 * fract(b * 71)) * smoothstep(0.04, 0.22, up);
    }
    if (!clouds) return c;
    // clouds on a flat sheet, lit from the sun's side
    float2 stretch = mix(float2(1.0, 1.35), float2(0.55, 2.3), L.more.x);
    float2 uv = d.xz / (up + 0.10) * stretch; float turn = mix(0.0, 0.22, L.more.x); uv = float2(uv.x + turn * uv.y, uv.y - turn * uv.x);
    float2 w = uv * 0.85 + 0.7 * float2(fbm(uv * 1.1 + 2, 4), fbm(uv * 1.1 + 9, 4));
    float2 to = normalize(L.sun.xz) * 0.16;
    float a = fbm(w * 1.15 + 4.2, 7), b = fbm((w + to) * 1.15 + 4.2, 5), cover = 1 - L.mood.x;
    float den = smoothstep(cover, cover + 0.24, a), lit = clamp(0.55 + (a - b) * 3.2, 0.0, 1.0);
    float3 cc = mix(L.cloudDark.rgb, L.cloudLit.rgb, lit) + L.glow.rgb * 0.35 * pow(s, 6.0) * L.glow.w;
    float fade = smoothstep(0.015, 0.12, up);
    return mix(c, cc, den * fade * 0.80);
}

static float shade(float3 p, float3 s) { // shadow of the land
    float k = 1, t = 0.04;
    for (int i = 0; i < 40; i++) { float3 q = p + s * t; float d = q.y - land(q.xz, 5); if (d < 0.0005) return 0; k = min(k, 9 * d / t); t += clamp(d * 0.6, 0.02, 0.35); if (q.y > 3.6 || t > 7) break; }
    return smoothstep(0.0, 1.0, k);
}

kernel void noopScenery(texture2d<float, access::write> out [[texture(0)]], constant NoopSceneLight &L [[buffer(0)]], constant NoopSceneTile &T [[buffer(1)]], uint2 id [[thread_position_in_grid]]) {
    uint2 px = id + T.at; if (px.x >= T.full.x || px.y >= T.full.y) return;
    float3 sum = 0; const int AA = 2; float3 s = normalize(L.sun.xyz);
    for (int ay = 0; ay < AA; ay++) for (int ax = 0; ax < AA; ax++) {
        float2 pt = (float2(px) + (float2(ax, ay) + 0.5) / AA) / float(T.full.x) * 440.0;
        float3 d = normalize(float3((pt.x - 220) / 440 * 0.92, -(pt.y - 303) / 440 * 0.92, 1)), eye = float3(0, 1.72, 0);
        float t = 0.55, h = 0; bool hit = false; float tone = 0;
        for (int i = 0; i < 700; i++) {
            float3 p = eye + d * t; h = land(p.xz, t < 8 ? 7 : 9); float w = woods(p.xz, h); if (w > 0.02 && t < 7) h += w * trees(p.xz, tone);
            float g = p.y - h; if (g < 0.0006 * t) { hit = true; break; }
            t += max(0.0012 * t, g * (t < 5 ? 0.30 : 0.24)); if (t > 24 || (p.y > 4.2 && d.y > 0)) break;
        }
        float3 c;
        if (hit) {
            float3 p = eye + d * t; float e = 0.0011 * t; float tn;
            float base = land(p.xz, 9), w = woods(p.xz, base);
            float hx = land(p.xz + float2(e, 0), 9), hz = land(p.xz + float2(0, e), 9);
            float3 rough = normalize(float3(base - hx, e, base - hz)); float grow = 0;
            if (w > 0.02 && t < 7.5) { grow = trees(p.xz, tone); hx += w * trees(p.xz + float2(e, 0), tn); hz += w * trees(p.xz + float2(0, e), tn); base += w * grow; }
            float3 n = normalize(float3(base - hx, e, base - hz)); n = normalize(mix(n, rough, 0.35));
            float grain = fbm(p.xz * 14, 4), speck = noise(p.xz * 260 + p.y * 190);
            float3 rock = mix(float3(0.13, 0.145, 0.17), float3(0.29, 0.285, 0.29), grain);
            float3 grass = mix(float3(0.13, 0.19, 0.07), float3(0.27, 0.29, 0.10), fbm(p.xz * 5, 3));
            float3 leaf = mix(float3(0.022, 0.066, 0.046), float3(0.120, 0.150, 0.045), tone * (0.35 + 0.65 * L.more.y)) * (0.22 + 0.95 * clamp(grow / 0.019, 0.0, 1.0)) * (0.55 + 0.9 * speck) * (0.62 + 0.8 * fbm(p.xz * 4.0 + 5.0, 3));
            float3 m = mix(rock, grass, smoothstep(0.62, 0.86, rough.y) * (1 - smoothstep(1.5, 2.2, base)) * 0.8); m = mix(m, grass * 0.75, (1 - smoothstep(6.0, 8.0, t)) * 0.8 * (1 - w)); m = mix(m, leaf, w);
            float snow = L.more.w * smoothstep(2.02, 2.45, base + 0.30 * (grain - 0.5)) * smoothstep(0.50, 0.74, rough.y + 0.12 * grain); m = mix(m, float3(0.78, 0.83, 0.90), snow);
            float sh = shade(p + n * 0.012, s), dif = clamp(dot(n, s), 0.0, 1.0), back = clamp(dot(n, normalize(float3(-s.x, 0.2, -s.z))), 0.0, 1.0);
            c = m * (L.sunColor.rgb * dif * sh * 2.6 + L.ambient.rgb * (0.62 + 0.55 * n.y) * 1.15 + L.sunColor.rgb * back * 0.10);
            c += L.sunColor.rgb * w * 0.05 * pow(clamp(dot(d, s), 0.0, 1.0), 4.0) * sh;
        } else { t = 24; c = sky(d, L, true); }
        // air: far land takes the colour of the low sky, mist lies in the valleys in drifts
        float through = 1; float3 air = 0; const int steps = 44; float dt = min(t, 13.0) / steps, z = dt * hash(float2(px) + 3.0 * ax + 7.0 * ay);
        for (int i = 0; i < steps; i++, z += dt) {
            float3 p = eye + d * z; float drift = fbm(p.xz * float2(0.75, 1.15) + float2(p.y * 0.9, 1.3), 5), torn = fbm(p.xz * 3.1 + p.y * 2.2, 3);
            float side = smoothstep(-0.25, 0.75, p.x - 0.15 * (p.z - 2.0)) * exp(-pow((p.z - 2.15) / 0.62, 2.0)), lay = exp(-pow(max(0.0, p.y - 0.70 - 0.16 * side) / 0.24, 2.0)), bank = smoothstep(0.42 - 0.17 * side, 0.72 - 0.10 * side, drift + 0.18 * (torn - 0.5));
            float den = L.mood.y * (5.2 * lay * bank * smoothstep(0.7, 1.9, z) + 0.022 * smoothstep(1.0, 8.0, z) * exp(-max(0.0, p.y - 0.9) * 0.55));
            float a = 1 - exp(-den * dt); float3 mc = L.mist.rgb * (0.80 + 0.36 * smoothstep(0.5, 1.15, p.y)) + L.glow.rgb * L.glow.w * (0.30 * pow(max(dot(d, s), 0.0), 5.0) + 0.10 * side);
            air += through * a * mc; through *= 1 - a;
        }
        c = c * through + air;
        if (hit) c = mix(c, mix(L.haze.rgb, L.low.rgb, smoothstep(9.0, 24.0, t)), L.haze.w * (1 - exp(-pow(t / 9.5, 1.25))));
        sum += c;
    }
    float3 c = sum / (AA * AA) * L.more.z;
    { float l = dot(c, float3(0.3, 0.6, 0.1)); c += L.shadow.rgb * pow(clamp(1 - l, 0.0, 1.0), 6.0); }
    // a near bank of cloud from the right, in the open stretch under the panel
    {
        float2 q = float2(px) / float(T.full.x) * 440.0; float2 w = q / float2(150.0, 78.0); w += 0.9 * float2(fbm(w * 0.9 + 3.0, 4), fbm(w * 0.9 + 17.0, 4));
        float n = fbm(w + float2(5.2, 1.3), 6), from = smoothstep(70.0, 430.0, q.x), up = q.y - (512.0 - 30.0 * from);
        float a = smoothstep(0.62 - 0.36 * from, 1.02 - 0.30 * from, n + 0.16 * from) * exp(-pow(up / (up < 0 ? 44.0 : 52.0), 2.0));
        c = mix(c, L.mist.rgb * (1.06 - 0.10 * clamp(up / 50.0, -1.0, 1.0)), 0.80 * a * min(1.0, 0.45 + 0.6 * L.mood.y));
    }
    c = pow(clamp(c, 0.0, 1.0), float3(1.0)); c += (hash(float2(px) + 0.5) - 0.5) / 255.0;
    out.write(float4(c, 1), id);
}
