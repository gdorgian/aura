#include <metal_stdlib>
using namespace metal;

// A medal as an object in a photo studio: metal and enamel under a few large, soft lights that stand still while it turns.
// All light is added up in linear light and turned into screen colours once, at the end.

// Must match MedalUniforms in StruckMedal.swift.
struct MedalUniforms {
    float3x3 rotation;
    float3 tint;
    float3 enamel;
    float3 bright;
    int3 flags;   // crystal, second colour, chip
    float2 light; // the eye beside the middle
    float lift;   // how high the caps being drawn stand over the field
    float thick;
};

struct CasePoint { packed_float3 position; packed_float3 normal; float part; float inside; };
struct WallPoint { packed_float2 position; packed_float2 normal; float height; float top; };

enum { partMetal = 0, partField = 1, partBack = 2, partWall = 3, partHigh = 4, partLow = 5 };

struct StudioPoint {
    float4 clip [[position]];
    float3 pos;
    float3 normal [[centroid_perspective]];
    float3 object [[centroid_perspective]];
    float inside [[centroid_perspective]];
    float2 dial [[center_perspective]]; // where the picture is read: its steps from dot to dot stay even across triangles
    int part [[flat]];
};

// The front field and the back's, as in MedalBody.
static float dome(float2 p) { return .098 - .05 * dot(p, p); }

static StudioPoint placed(float3 object, float3 normal, float inside, int part, constant MedalUniforms &u) {
    float3 pos = u.rotation * object;
    float w = 1 - pos.z / 6.4;
    return {float4(pos.xy * .888, .5 * (w - pos.z * .32), w), pos, u.rotation * normal, object, inside, object.xy, part};
}

vertex StudioPoint medalCaseVertex(uint id [[vertex_id]], const device CasePoint *points [[buffer(0)]],
                                   constant MedalUniforms &u [[buffer(1)]]) {
    const CasePoint p = points[id];
    return placed(float3(p.position), float3(p.normal), p.inside, int(p.part + .5), u);
}

// The tops of the raised shapes: the field again, lifted. The picture cuts them out.
vertex StudioPoint medalCapVertex(uint id [[vertex_id]], const device CasePoint *points [[buffer(0)]],
                                  constant MedalUniforms &u [[buffer(1)]]) {
    const CasePoint p = points[id];
    return placed(float3(p.position) + float3(0, 0, u.lift), float3(p.normal), p.inside, u.lift > .02 ? partHigh : partLow, u);
}

vertex StudioPoint medalWallVertex(uint id [[vertex_id]], const device WallPoint *points [[buffer(0)]],
                                   constant MedalUniforms &u [[buffer(1)]]) {
    const WallPoint p = points[id];
    float2 at = float2(p.position);
    float z = dome(at) * u.thick + (p.top > .5 ? p.height : -.004);
    return placed(float3(at, z), float3(float2(p.normal), 0), p.top, partWall, u);
}

constexpr sampler dots(address::clamp_to_edge, filter::linear, mip_filter::linear, max_anisotropy(8));

static float3 linear(float3 c) { return pow(c, float3(2.2)); }

/// A large light with soft edges, seen in the direction `d`: 1 in its middle.
static float softbox(float3 d, float3 to, float2 size, float soft) {
    float3 side = normalize(cross(float3(0, 1, 0), to)), up = cross(to, side);
    float front = dot(d, to);
    float2 p = abs(float2(dot(d, side), dot(d, up))) / max(front, .05);
    float2 m = 1 - smoothstep(size - soft, size + soft, p);
    return front > 0 ? m.x * m.y : 0;
}

/// What a surface sees of the studio when it looks along `d` from `pos`. The rougher it is, the softer.
static float studio(float3 d, float3 pos, float rough) {
    // The lights stand near, so they slide over a flat face.
    d = normalize(d + pos * float3(.34, .34, .1));
    float soft = .10 + rough;
    float room = .05 + .09 * smoothstep(-.9, .9, d.y);
    float key = softbox(d, normalize(float3(-.42, .62, .66)), float2(.62, .50), soft + .22);
    float right = softbox(d, normalize(float3(.93, .16, .32)), float2(.40, .85), soft);
    float left = softbox(d, normalize(float3(-.97, -.05, .10)), float2(.28, .9), soft);
    float low = softbox(d, normalize(float3(.25, -.86, .40)), float2(.9, .22), soft);
    return room + 1.05 * key + .85 * right + .62 * left + .42 * low;
}

/// Light that falls on a dull surface.
static float daylight(float3 n, float3 pos) {
    float key = saturate(.35 + .65 * dot(n, normalize(float3(-.34 - pos.x * .22, .52 - pos.y * .22, .78))));
    return .22 + .78 * key;
}

static float3 metalLight(float3 n, float3 view, float3 pos, float3 tint, float rough, float shade) {
    float3 r = reflect(-view, n);
    float face = saturate(dot(n, view));
    // Metal lights itself in its corners, which deepens its colour.
    float3 base = pow(tint, float3(2.75));
    float3 f = base + (1 - base) * .55 * pow(1 - face, 5.);
    float seen = studio(r, pos, rough);
    // The room is a little cooler than its lights.
    float3 light = seen * 1.12 * mix(float3(.90, .98, 1.12), float3(1), saturate(seen * 1.4));
    return f * light * mix(shade, 1., .12) + base * .05 * daylight(n, pos) * shade;
}

/// Bright light rolls off softly and never cuts.
static float3 screen(float3 c, float2 at) {
    float peak = max(c.r, max(c.g, c.b));
    float rolled = peak < .55 ? peak : .55 + .45 * (1 - exp(-(peak - .55) / .45));
    c *= rolled / max(peak, 1e-4);
    // The brightest light loses some of its colour, as it does in a photo.
    c = mix(c, float3(rolled), .35 * smoothstep(.7, 1.3, peak));
    c = pow(c, float3(1 / 2.2));
    // Less than one step of the screen, so a soft slope has no bands.
    float dither = fract(52.9829189 * fract(dot(floor(at), float2(.06711056, .00583715)))) - .5;
    return saturate(c + dither / 255);
}

fragment float4 medalStudioFragment(StudioPoint in [[stage_in]],
                                    constant MedalUniforms &u [[buffer(1)]],
                                    texture2d<float> front [[texture(0)]],
                                    texture2d<float> frontSlopes [[texture(1)]],
                                    texture2d<float> frontShade [[texture(2)]],
                                    texture2d<float> back [[texture(3)]],
                                    texture2d<float> backSlopes [[texture(4)]],
                                    texture2d<float> backShade [[texture(5)]]) {
    float3 n = normalize(in.normal);
    float3 view = normalize(float3(u.light, 6.4) - in.pos);
    float2 p = in.object.xy;
    int part = in.part;
    float alpha = 1;
    float3 color;

    if (part == partMetal) {
        float3 o = normalize(transpose(u.rotation) * n);
        float2 along = normalize(float2(p.y, -p.x));
        float turn = atan2(p.x, p.y) / 6.28318530718, shade = 1;
        bool face = o.z > .5 && in.object.z > .05;
        // The worked band of a frame lies between two fine grooves.
        float from = .034, to = u.flags.x == 1 ? .112 : .110, fine = fwidth(in.inside) + .0008;
        float band = smoothstep(from, from + fine, in.inside) * (1 - smoothstep(to - fine, to, in.inside));
        float groove = exp(-pow((in.inside - from) / .0022, 2.)) + exp(-pow((in.inside - to) / .0022, 2.));
        if (u.flags.x == 1 && face) {
            // A crystal's is cut in facets.
            float facet = floor(turn * 24), tilt = (fmod(abs(facet), 2.) * 2 - 1) * .055 + .035 * sin(facet * 2.4);
            n = normalize(n + u.rotation * float3((along * tilt + normalize(p) * .05) * band, 0));
            shade = 1 - .55 * groove;
        } else if (u.flags.z == 1 && (face || in.inside < .03)) {
            // A chip's is milled, and so is its edge.
            float reeds = turn * 144, wide = (abs(dot(along, dfdx(p))) + abs(dot(along, dfdy(p)))) * 23 / length(p);
            // On the edge they run out softly where it turns round to the face.
            float lines = face ? band : 1 - smoothstep(.0, .22, abs(o.z));
            n = normalize(n + u.rotation * float3(along * sin(reeds * 6.28318530718) * .32 * lines * saturate(1.3 - wide * 2.6), 0));
            if (face) shade = 1 - .55 * groove;
        }
        color = metalLight(n, view, in.pos, u.tint, .16, shade);
        return float4(screen(color, in.clip.xy), 1);
    }
    if (part == partWall) {
        // Darker toward its foot.
        color = metalLight(n, view, in.pos, u.tint, .22, .30 + .62 * smoothstep(0., 1., in.inside));
        return float4(screen(color, in.clip.xy), 1);
    }

    bool isBack = part == partBack;
    float2 q = in.dial * float2(.5, -.5) + .5;
    // The back is seen from behind, so its picture is turned about.
    if (isBack) q.x = 1 - q.x;
    float4 surface = isBack ? back.sample(dots, q) : front.sample(dots, q);
    float2 slope = (isBack ? backSlopes.sample(dots, q) : frontSlopes.sample(dots, q)).xy * 4;
    float2 shades = (isBack ? backShade.sample(dots, q) : frontShade.sample(dots, q)).rg;
    float shade = shades.g;
    // Fine work seen at a slant is narrower than a dot: its slopes fade before they break up.
    float across = max(length(dfdx(q)), length(dfdy(q))) * 1024;
    if (part == partField || part == partBack) slope *= min(1., 1.44 / max(across * across, 1e-3));
    if (part == partHigh || part == partLow) {
        float edge = ((part == partHigh ? surface.b : surface.a) - .5) * 16;
        float dot = max(length(fwidth(q)) * 1024 * .7071, 1e-3);
        alpha = saturate(edge / dot + 1);
        if (alpha < .02) discard_fragment();
        shade = shades.r;
    }

    // Beside a raised shape the slopes are the shape's own.
    if (part == partField) slope *= smoothstep(2.6, 4.6, (.5 - max(surface.b, surface.a)) * 16);

    // Where the surface bends within a dot the dot sees more of the studio, so nothing sparkles.
    float bend = min(.55, length(fwidth(slope)) * .55);

    if (isBack) {
        n = normalize(u.rotation * float3(float2(slope.x, -slope.y) * .5 + p * .016, -1));
        float corner = 1 - .45 * exp(-max(in.inside, 0.) / .02);
        color = metalLight(n, view, in.pos, u.tint, .34 + bend, shade * corner) + linear(u.tint) * .10 * shade * corner;
        color *= mix(1., .10, surface.r);
        return float4(screen(color, in.clip.xy), 1);
    }

    float3 lean = float3(-slope + p * .1 * u.thick, 1);
    n = normalize(u.rotation * lean);
    float tone = surface.g;
    if (part != partField) {
        color = metalLight(n, view, in.pos, u.tint, .18 + bend, shade) * mix(1., clamp(tone / .62, .35, 1.3), .55);
        return float4(screen(color, in.clip.xy) * alpha, alpha);
    }

    // Enamel: its own colour under soft light, below a clear coat.
    float3 smoothNormal = normalize(u.rotation * float3(p * .1 * u.thick, 1));
    float r = length(p);
    float3 enamel = linear(u.enamel), bright = linear(u.bright);
    float lit = tone * 2;
    float3 body = enamel * (.28 + .92 * lit * lit) + bright * .30 * smoothstep(.5, 1., tone);
    float glow = 1.12 - .42 * smoothstep(.0, .95, length(p - float2(-.08, .10)));
    float3 ray = reflect(-view, n);
    // Brushed from the middle out under the enamel: two broad, soft fans that move as it turns.
    float2 fan = r > .001 ? p / r : float2(0, 1);
    float3 over = reflect(-view, smoothNormal);
    float2 toward = normalize(float2(.55, .83) + over.xy * 1.4);
    glow *= 1 + .16 * (pow(dot(fan, toward), 4.) - .4) * smoothstep(.0, .5, r);
    if (u.flags.y == 1) {
        float turn = atan2(p.x, p.y) - over.x * 1.14 + .44 * p.y;
        body += mix(bright, bright.brg, .5 + .5 * cos(turn * 3.)) * exp(-pow((r - .8) / .26, 2.)) * (.10 + .06 * sin(turn * 4.));
    }
    float wall = max(in.inside, 0.);
    float corner = (1 - .58 * exp(-wall / .010)) * (1 - .46 * exp(-wall / .085));
    shade *= corner;
    color = body * glow * daylight(n, in.pos) * .85 * shade;
    float coat = .028 + .5 * pow(1 - saturate(dot(n, view)), 5.);
    color += coat * studio(ray, in.pos, .34) * shade * mix(float3(1), bright, .3);
    float line = surface.r;
    if (line > .004) {
        float3 bead = metalLight(n, view, in.pos, u.tint, .42, mix(shade, 1., .5)) * mix(1., clamp(tone / .62, .35, 1.25), .4);
        color = mix(color, bead, line);
    }
    return float4(screen(color, in.clip.xy), 1);
}
