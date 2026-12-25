// The kit's ring of threads (`NoopThreadRing.swift`): strands wound round a thin tube that is itself bent into a circle,
// seen from the front. One pass over the picture, once for each score, size and colour; the picture is kept.
#include <metal_stdlib>
using namespace metal;

// Must match `NoopThreadPress.Sums`. how: life 0-1, radius in points, pixels per point, seed.
struct ThreadRing { float4 color, lit, how; };

static float threadHash(float n) { return fract(sin(n * 91.345 + 47.853) * 43758.5453); }

/// Radius of a strand at angle t, its slope, and its depth (-1 far side of the tube, 1 near side).
/// `turns` is whole, so every strand meets itself again at the top.
static float3 threadAt(float t, float turns, float phase, float tube, float seed, float life) {
    float swell = 0.78 + 0.16 * sin(2 * t + seed) + 0.14 * sin(3 * t - 1.7 * seed), dswell = 0.32 * cos(2 * t + seed) + 0.42 * cos(3 * t - 1.7 * seed);
    float a = turns * t + phase + 0.45 * sin(2 * t + 0.6 * seed), da = turns + 0.90 * cos(2 * t + 0.6 * seed);
    float bend = 0.022 * life * sin(4 * t + 2.3 * seed), dbend = 0.088 * life * cos(4 * t + 2.3 * seed);
    return float3(1 + bend + tube * swell * cos(a), dbend + tube * (dswell * cos(a) - swell * sin(a) * da), sin(a));
}

kernel void noopThreadRing(texture2d<float, access::write> out [[texture(0)]], constant ThreadRing &R [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    float life = R.how.x, rad = R.how.y, px = R.how.z, seed = R.how.w, side = float(out.get_width());
    float2 p = (float2(id) + 0.5 - side / 2) / (rad * px); float r = max(length(p), 1e-4), t = atan2(p.x, -p.y);
    float tube = 0.012 + 0.066 * pow(life, 1.3) + 0.034 * pow(life, 6.0);
    // 1. the soft body: it follows the middle of the cord and is widest where the cord is
    float3 lead = threadAt(t, 9, seed, tube, seed, life);
    float mid = 0.965 + mix(0.10, 0.85, smoothstep(0.72, 0.98, r)) * (lead.x - 1) + 0.010 * life * sin(5 * t + seed), d = r - mid, wide = 0.72 + 0.36 * life + 0.95 * pow(life, 6.0);
    float body = exp(-pow(abs(d) / ((d < 0 ? 0.235 : 0.180) * wide), 1.55)) * (0.40 + 0.40 * life + 0.16 * pow(life, 6.0));
    float3 c = R.color.rgb * body; float a = body;
    // 2. the threads: three of the main cord, then finer ones that turn faster and slower than it
    const int n = 9; float apart = mix(2.05, 0.60, smoothstep(0.55, 1.0, life)); // the main threads weave at a middle score and fall into step at a high one, so the outline itself waves
    float w0 = max(0.0125, 0.62 / rad);
    for (int i = 0; i < n; i++) {
        float k = float(i), turns = i < 3 ? 9 : i < 5 ? 11 : i < 7 ? 7 : 13, phase = seed + (i < 3 ? k * apart : k * 1.77 + 0.4 * seed);
        float3 s = threadAt(t, turns, phase, tube * (i == 0 ? 1.12 : i < 3 ? 0.82 : i < 7 ? 1.15 : 0.70), seed + (i < 3 ? 0.18 * k : 0.31 * k), life);
        float q = abs(r - s.x) / sqrt(1 + pow(s.y / r, 2.0)), w = w0 * (i == 0 ? 1.55 : i < 3 ? 0.80 : 0.50), near = 0.5 + 0.5 * s.z;
        float show = i < 3 ? 1.0 : smoothstep(0.10 + 0.09 * (k - 3), 0.30 + 0.09 * (k - 3), life);
        float line = exp(-pow(q / w, 2.0)) * (i == 0 ? 0.95 : i < 3 ? 0.60 : 0.32) * (0.38 + 0.62 * near) + 0.16 * exp(-q / (w * 3.2)) * (i < 3 ? 1.0 : 0.4);
        line *= show * (0.62 + 0.38 * life) * smoothstep(0.55, 0.72, r); // near the middle the slope has no meaning
        c = mix(c, mix(R.color.rgb, R.lit.rgb, 0.35 + 0.65 * near), min(1.0, line)); a = max(a, a + (1 - a) * min(1.0, line));
    }
    // 3. one pale hair with fewer turns, drawn on top
    { float3 s = threadAt(t, 5, 2.1 * seed + 0.7, tube * 0.95, seed + 1.9, life); float q = abs(r - s.x + 0.012) / sqrt(1 + pow(s.y / r, 2.0)), w = max(0.0052, 0.40 / rad);
      float line = exp(-pow(q / w, 2.0)) * (0.44 + 0.30 * life) * smoothstep(0.55, 0.72, r); c = mix(c, mix(R.lit.rgb, float3(1), 0.62), line); a = a + (1 - a) * line; }
    // 4. sparks: thrown off the inside of the cord, a few outside; never where the figure stands
    int many = int(6 + 104 * pow(life, 1.5));
    for (int i = 0; i < many; i++) {
        float k = float(i) + floor(seed * 13.7), group = i % 2 ? floor(k / 6.0) + 0.5 : k, at = 6.2832 * threadHash(group + 0.37) + 0.34 * (threadHash(k + 5.1) - 0.5), u = threadHash(k + 9.7), far = u < 0.30 ? 1 + 0.10 * (threadHash(k + 2.2) - 0.35) : 0.985 - 0.36 * pow(threadHash(k + 3.3), 1.5) * (0.55 + 0.45 * life);
        float2 q = p - far * float2(sin(at), -cos(at)); float m = threadHash(k + 7.9), size = max((0.0065 + 0.019 * pow(m, 5.0)), 0.42 / rad), l = length(q);
        float dot = smoothstep(size + 0.7 / (rad * px), size - 0.7 / (rad * px), l) * (0.30 + 0.70 * threadHash(k + 4.4)), glow = 0.34 * exp(-pow(l / (size * 2.1), 2.0)) * m;
        c = mix(c, mix(R.lit.rgb, float3(1), 0.55), dot); a = a + (1 - a) * dot; c += R.lit.rgb * glow * (1 - dot); a = min(1.0, a + glow * 0.8);
    }
    out.write(float4(min(c, a), a), id); // light over whatever stands behind: premultiplied
}
