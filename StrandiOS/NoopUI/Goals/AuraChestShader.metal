#include <metal_stdlib>
using namespace metal;

// How light falls on the chest that NoopChestModel builds. The surfaces are real ones, so their edges are smoothed by
// the GPU itself; a few rounded boxes stand in for them where one surface shades or mirrors another.

struct ChestLook {
    float4 enamel;    // what the enamel lets through; w: gold dust in it
    float4 glow;      // the light inside; w: how lit it is, 0 ... 1
    float lid;        // radians, 0 closed
    float clasp;      // radians, 0 closed
    float turn;       // the box's own turn
    float nod;        // the eye's rise
    float time;       // seconds, for the dust
    float2 leant;     // the lid's sine and cosine
    float fine;       // 1 where engraving can be seen, 0 at the size of an icon
    float still;      // 1 for a small still
};

struct ChestVertex { float4 at; float4 out; };

struct ChestSurface {
    float4 clip [[position]];
    // Read inside the surface also where only its edge crosses a pixel.
    float3 at [[centroid_perspective]];
    float3 rest [[centroid_perspective]];  // where the point lies on the closed box
    float3 out [[centroid_perspective]];
    float run [[centroid_perspective]];
    int stuff [[flat]];
    int joint [[flat]];
};

enum { fluted = 0, polished = 1, brushed = 2, velvet = 3, sunray = 4, cushion = 5 };
constant float3 hinge = float3(0, .006, .79);
constant float3 pin = float3(0, .10, -.80);
constant float eyeFar = 9.;
constant float ground = -.95;

// Leaning back about x: the front (-z) goes up.
static float3 lean(float3 p, float a) { float s = sin(a), c = cos(a); return float3(p.x, c * p.y - s * p.z, c * p.z + s * p.y); }

static float3 toEye(float3 p, constant ChestLook &u) {
    float st = sin(u.turn), ct = cos(u.turn), sn = sin(u.nod), cn = cos(u.nod);
    p = float3(ct * p.x - st * p.z, p.y, st * p.x + ct * p.z);
    return float3(p.x, cn * p.y + sn * p.z, cn * p.z - sn * p.y + eyeFar);
}
static float4 seen(float3 p, constant ChestLook &u) {
    float3 v = toEye(p, u);
    float2 at = (v.xy * eyeFar - float2(0, .34) * v.z) / 1.86;
    return float4(at, (v.z - 5.) / 8. * v.z, v.z);
}
static float3 eye(constant ChestLook &u) {
    float3 e = float3(0, eyeFar * sin(u.nod), -eyeFar * cos(u.nod));
    return float3(sin(u.turn) * e.z, e.y, cos(u.turn) * e.z);
}

vertex ChestSurface auraChestVertex(uint id [[vertex_id]], const device ChestVertex *all [[buffer(0)]], constant ChestLook &u [[buffer(1)]]) {
    ChestVertex v = all[id];
    int tag = int(v.at.w + .5), joint = tag / 8;
    float3 p = v.at.xyz, n = v.out.xyz;
    if (joint == 2) { p = lean(p - pin, u.clasp) + pin; n = lean(n, u.clasp); }
    if (joint > 0) { p = lean(p - hinge, u.lid) + hinge; n = lean(n, u.lid); }
    return {seen(p, u), p, v.at.xyz, n, v.out.w, tag % 8, joint};
}

// MARK: What stands in the way

static float slab(float3 p, float3 b, float r) {
    float3 q = abs(p) - b + r;
    return length(max(q, 0.)) + min(max(q.x, max(q.y, q.z)), 0.) - r;
}
// Where a point of the open lid lies on the closed one.
static float3 shut(float3 p, constant ChestLook &u) {
    p -= hinge;
    return float3(p.x, u.leant.y * p.y + u.leant.x * p.z, u.leant.y * p.z - u.leant.x * p.y) + hinge;
}
static float shape(float3 p, constant ChestLook &u) {
    float box = max(slab(p + float3(0, .43, 0), float3(1.19, .43, .77), .16), -slab(p - float3(0, .20, 0), float3(1.06, .82, .64), .16));
    float3 q = shut(p, u);
    float top = max(slab(q - float3(0, .185, 0), float3(1.19, .18, .77), .16), -slab(q + float3(0, .30, 0), float3(1.06, .485, .64), .12));
    return min(min(box, top), p.y - ground);
}

// MARK: The studio

static float box1(float x, float lo, float hi, float soft) { return smoothstep(lo - soft, lo + soft, x) * smoothstep(hi + soft, hi - soft, x); }

static float bell(float v, float w) { return exp(-v * v / (w * w)); }

// A long softbox overhead, a tall one at the left, a thin strip beside it, a warm one far right; a dark horizon under them.
static float3 studio(float3 r, float rough) {
    float w = .03 + rough * .9;
    float dim = 1. / (1. + rough * 1.2);
    float az = atan2(r.x, -r.z);
    float3 c = mix(float3(.030, .036, .055), float3(.10, .12, .17), smoothstep(-.1, 1., r.y));
    float2 over = r.xz / max(r.y, .05);
    c += float3(3.0, 3.0, 3.05) * dim * box1(over.x, -1.5, 1.25, w * 1.6) * box1(over.y, -1.35, .10, w * 1.6) * smoothstep(.12, .35, r.y);
    c += float3(1.9, 2.05, 2.4) * dim * box1(az, -1.55, -.95, w) * box1(r.y, .02, .80, w);
    c += float3(2.6) * dim * box1(az, -.74, -.68, w * .7) * box1(r.y, .05, .80, w);
    c += float3(1.9, 1.35, .85) * dim * box1(az, .98, 1.42, w) * box1(r.y, -.04, .66, w);
    // A wide card low behind the eye, brighter to its top, for everything that stands upright.
    c += float3(1.05, 1.0, .95) * dim * bell(az + .35, .75 + w) * bell(r.y + .02, .34 + w);
    // A tall window behind the box: what the lid's glass shows.
    float2 back = r.xz / max(r.y, .05);
    c += float3(.52, .60, .76) * dim * box1(back.x + back.y * .32, -1.9, .28, w * 1.5) * box1(back.y, .7, 3.4, w * 4.) * smoothstep(.10, .30, r.y)
        * mix(.15, 1., smoothstep(-1.9, .28, back.x + back.y * .32));
    c += float3(.10, .085, .07) * box1(r.y, -.9, -.12, .15 + w);
    return c;
}

// The light inside, on a point that sees into the box.
static float3 lamp(float3 p, float3 n, constant ChestLook &u) {
    float3 to = float3(clamp(p.x, -.55, .55), -.50, clamp(p.z, -.25, .25)) - p;
    float d2 = dot(to, to);
    return u.glow.rgb * u.glow.w * saturate(dot(n, to) / sqrt(d2) * .75 + .25) / (.20 + d2);
}

// What a mirror at `p` sees along `r`: another part of the box, the floor or the studio.
static float3 mirrored(float3 p, float3 r, float rough, constant ChestLook &u) {
    float t = .035, near = 1.;
    for (int i = 0; i < 6; i++) {
        float d = shape(p + r * t, u);
        near = min(near, d / (t * (.10 + rough * .6)));
        if (d < .004 || t > 2.6) break;
        t += max(d, .02);
    }
    float open = smoothstep(0., 1., near);
    float3 sky = studio(r, rough);
    if (open > .995) return sky;
    float3 q = p + r * t;
    float3 l = shut(q, u);
    float deep = smoothstep(.03, -.10, q.y) * smoothstep(1.16, 1.02, abs(q.x)) * smoothstep(.74, .60, abs(q.z));
    float high = smoothstep(1.16, 1.02, abs(l.x)) * smoothstep(.74, .60, abs(l.z)) * smoothstep(.26, .18, l.y) * smoothstep(-.06, .02, l.y);
    float3 body = q.y < ground + .05 ? float3(.012, .013, .018) : u.enamel.rgb * .16 + float3(.09, .062, .028);
    float3 lined = float3(.10, .060, .028) + float3(.80, .60, .38) * lamp(q, -r, u) * .30;
    body = mix(body, lined, max(deep, high) * smoothstep(0., .05, u.lid));
    return mix(body, sky, open);
}

static float shade(float3 p, float3 n, constant ChestLook &u) {
    float a = shape(p + n * .05, u) / .05, b = shape(p + n * .14, u) / .14, c = shape(p + n * .34, u) / .34;
    return saturate(.15 + .30 * a) * .4 + saturate(b) * .35 + saturate(c) * .25;
}

static float3 film(float3 x) {
    x = saturate(x * (2.51 * x + .03) / (x * (2.43 * x + .59) + .14));
    return mix(12.92 * x, 1.055 * pow(x, float3(1. / 2.4)) - .055, step(.0031308, x));
}

static float speck(float2 q) { return fract(sin(dot(q, float2(127.1, 311.7))) * 43758.5453); }

static float noise(float2 p) {
    float2 i = floor(p), f = p - i;
    f = f * f * (3. - 2. * f);
    return mix(mix(speck(i), speck(i + float2(1, 0)), f.x), mix(speck(i + float2(0, 1)), speck(i + 1.), f.x), f.y);
}

// A line engraved every whole step of `x`, gone where the screen cannot hold it.
static float line(float x) {
    float w = fwidth(x);
    return (cos(x * 2. * M_PI_F)) * smoothstep(.55, .15, w);
}

// MARK: The box

fragment float4 auraChestFragment(ChestSurface in [[stage_in]], constant ChestLook &u [[buffer(1)]]) {
    float3 p = in.at, n = normalize(in.out), v = normalize(eye(u) - p);
    float facing = max(dot(n, v), .001);
    // A bead thinner than a pixel mirrors all it bends through, not one sparkling point of it.
    float bent = min(length(fwidth(n)) * .55, .45);
    float3 col;
    float ao = shade(p, n, u);
    if (in.stuff == velvet || in.stuff == cushion) {
        bool coin = in.stuff == cushion;
        if (coin) {
            // The clasp's enamel.
            float3 r = reflect(-v, n);
            float3 base = u.enamel.rgb * studio(reflect(-v, n), .45) * .42;
            col = base * ao + studio(r, .02) * (.030 + .5 * pow(1. - facing, 5.));
        } else {
            // Velvet: dark where it faces the eye, bright along its edge.
            float3 cloth = float3(.46, .27, .14);
            float nap = .92 + .08 * noise(in.rest.xz * 90. + in.rest.y * 60.) * u.fine;
            float sheen = pow(1. - facing, 2.5);
            float3 light = float3(.16, .17, .20) * saturate(.5 + .5 * n.y) + float3(.5) * saturate(dot(n, normalize(float3(-.4, .8, -.45))));
            col = cloth * nap * (light * ao * .55) + cloth * sheen * light * ao * .8;
            col += cloth * nap * lamp(p, n, u) * (1. + sheen);
            // The light's own seat, in the middle of the floor.
            if (in.joint == 0) col += u.glow.rgb * u.glow.w * .6 * bell(p.x, .70) * bell(p.z, .36) * smoothstep(-.50, -.60, p.y);
        }
    } else if (in.stuff == fluted || in.stuff == sunray) {
        // Clear enamel over engraved metal: the metal's glint comes up through the colour, the room lies on the glass above.
        float3 m = n;
        float glint = 1., cut = 0.;
        float3 along;
        if (in.stuff == fluted) {
            float y = in.rest.y, end = smoothstep(-.665, -.615, y) * smoothstep(-.192, -.242, y);
            float3 side = normalize(cross(float3(0, 1, 0), n));
            // Round grooves with a sharp ridge between them.
            float g = fract(in.run * 84. + .5) - .5;
            float soft = smoothstep(.5, .5 - max(fwidth(in.run * 84.) * 1.2, .02), abs(g));
            m = normalize(n + side * g * 1.7 * end * soft);
            n = normalize(n + side * g * 1.15 * end * soft);
            ao *= 1. - .5 * end * smoothstep(.30, .5, abs(g));
            ao *= .35 + .65 * smoothstep(-.68, -.60, y) * smoothstep(-.165, -.26, y);
            along = float3(0, 1, 0);
            cut = line(in.rest.y * 60.) * .10;
        } else {
            float2 c = in.rest.xz;
            float a = atan2(c.y, c.x), far = length(c);
            float3 flat = float3(c.x, 0, c.y) / max(far, 1e-4);
            along = normalize(lean(flat, in.joint > 0 ? u.lid : 0.) - n * dot(lean(flat, u.lid), n));
            // Rays from the middle, and a finer wave between them.
            float rays = a / (2. * M_PI_F) * 180.;
            float3 side = cross(n, along);
            m = normalize(n + side * (sin(rays * 2. * M_PI_F) * .16 * smoothstep(.6, .2, fwidth(rays))));
            float ring = far * 26. + sin(a * 24.) * .22;
            cut = line(rays) * .16 + line(ring) * .07 * smoothstep(.36, .46, far);
            if (far < .33) cut = line(far * 60.) * .16;
        }
        float3 r = reflect(-v, n);
        float face = max(dot(n, v), .001), fres = .050 + .85 * pow(1. - face, 5.);
        // The engraved metal: long glints across the cut, as on a watch dial.
        float3 l1 = normalize(float3(-.45, .86, -.35)), l2 = normalize(float3(.62, .60, -.30)), l3 = normalize(float3(-.95, .25, -.35));
        float3 h1 = normalize(l1 + v), h2 = normalize(l2 + v), h3 = normalize(l3 + v);
        float fan = 1.5 * pow(max(1. - pow(dot(along, h1), 2.), 0.), 34.) * saturate(dot(m, l1))
            + 1.0 * pow(max(1. - pow(dot(along, h2), 2.), 0.), 46.) * saturate(dot(m, l2))
            + .8 * pow(max(1. - pow(dot(along, h3), 2.), 0.), 30.) * saturate(dot(m, l3));
        if (in.stuff == fluted) {
            // Upright cuts throw the light of the tall card back in upright lines.
            float3 l = normalize(float3(-.62, .12, -.78)), e = normalize(float3(.55, .10, -.84));
            fan = 1.9 * pow(saturate(dot(m, normalize(l + v))), 26.) + .9 * pow(saturate(dot(m, normalize(e + v))), 40.);
        }
        glint = (.10 + .26 * saturate(dot(m, l1)) + fan * .85) * (1. + cut * u.fine);
        // Seen aslant the glass is deeper, so its colour is too.
        float3 through = pow(u.enamel.rgb, float3(.62 + .36 / max(face, .5)));
        col = through * glint * (.55 + .45 * ao) * ao;
        col += u.enamel.rgb * studio(reflect(-v, m), .5) * .35 * ao;
        if (u.enamel.w > 0.) {
            float s = noise(in.rest.xz * 120. + in.rest.y * 77.);
            col += float3(1., .68, .30) * u.enamel.w * (smoothstep(.90, .99, s) * .8 * u.fine + .035 + .10 * saturate(cut * 6.)) * fan;
        }
        // Between the flutes there is nothing but more flutes to see.
        col += (in.stuff == fluted ? studio(r, .03 + bent) * (.2 + .8 * ao) : mirrored(p + n * .01, r, .015 + bent, u)) * fres * (.4 + .6 * ao);
    } else {
        // Gold.
        float3 tint = float3(1.0, .70, .34);
        float3 r = reflect(-v, n);
        float fres = pow(1. - facing, 5.);
        float3 see;
        if (in.stuff == brushed) {
            // Drawn along its length: the light spreads up and down.
            float hair = (noise(float2(in.rest.y * 420., (in.rest.x + in.rest.z) * 5.)) - .5) * u.fine;
            float3 up = float3(0, 1, 0);
            float3 a = reflect(-v, normalize(n + up * (.10 + hair * .10))), b = reflect(-v, normalize(n - up * (.16 - hair * .10)));
            see = mirrored(p + n * .01, r, .22 + bent, u) * .44 + studio(a, .22 + bent) * .34 * ao + studio(b, .22 + bent) * .26 * ao;
            see *= 1. + hair * .16;
        } else {
            see = mirrored(p + n * .01, r, .035 + bent, u);
        }
        float3 metal = mix(tint, float3(1), fres * .7);
        col = metal * see * (.45 + .55 * ao) + tint * tint * .020 * (.3 + ao);
        // Rims that look into the box take its light.
        if (u.glow.w > 0.) {
            float over = in.joint == 0 ? smoothstep(-.10, 0., p.y) : 1.;
            bool faces = in.joint == 0 || lean(n, -u.lid).y < .2;
            if (faces) col += tint * lamp(p, n, u) * .16 * over;
        }
    }
    return float4(film(col * 1.05), 1);
}

// MARK: What it stands on

struct ChestQuad { float4 clip [[position]]; float3 at; float2 uv; };

vertex ChestQuad auraChestFloorVertex(uint id [[vertex_id]], constant ChestLook &u [[buffer(1)]]) {
    float2 c = float2(id & 1, id >> 1) * 2. - 1.;
    float3 p = float3(c.x * 3.4, ground, c.y * 3.4);
    ChestQuad q = {seen(p, u), p, c};
    q.clip.z = q.clip.w * .999;
    return q;
}

// The box's shadow and its faint image in the floor, and the light that comes back down from the lid.
fragment float4 auraChestFloor(ChestQuad in [[stage_in]], constant ChestLook &u [[buffer(1)]]) {
    float3 p = in.at;
    float2 q = abs(p.xz) - float2(1.03, .61);
    float out = length(max(q, 0.)) + min(max(q.x, q.y), 0.);
    float dark = .80 * exp(-max(out, 0.) * max(out, 0.) * 60.) + .50 * exp(-max(out, 0.) * 3.2) * (1. - u.still);
    float4 v = float4(toEye(p, u), 1);
    float2 at = (v.xy * eyeFar / v.z - float2(0, .34)) / 1.86;
    // Gone before the picture's own edge.
    float2 rim = 1. - smoothstep(.62, .97, abs(at));
    float room = rim.x * rim.y;
    float away = max(out, 0.);
    // In front, wide and low, as the lid's lining throws it.
    float spill = u.glow.w * (1. - exp(-away * 3.5)) * bell(p.x, 1.15) * bell(p.z + 1.15, .80) * .12 * (1. - u.still);
    float3 light = film(u.glow.rgb * spill) * room;
    return float4(light, max(saturate(dark) * room * (1. - spill), max(light.r, light.g)));
}

// MARK: The light in the air

// Upright sheets, one behind the other, from the back of the opening to its front.
vertex ChestQuad auraChestAirVertex(uint id [[vertex_id]], uint sheet [[instance_id]], constant ChestLook &u [[buffer(1)]]) {
    float2 c = float2(id & 1, id >> 1);
    float3 p = float3((c.x * 2. - 1.) * 1.7, c.y * 1.75 - .02, mix(.60, -.60, (float(sheet) + .5) / 14.));
    return {seen(p, u), p, c};
}
fragment float4 auraChestAir(ChestQuad in [[stage_in]], constant ChestLook &u [[buffer(1)]]) {
    float3 p = in.at;
    float3 q = shut(p, u);
    float under = smoothstep(.16, -.16, q.y);
    float h = p.y + .02, wide = 1.02 + .22 * h, deep = .62 + .25 * h;
    float edge = smoothstep(wide, wide * .35, abs(p.x)) * smoothstep(deep, deep * .25, abs(p.z));
    float a = p.x / (1. + .35 * h);
    float shafts = .72 + .28 * sin(a * 7. + 1.1 + p.z * .8) * sin(a * 17. + .4 - p.z * 1.7);
    float air = u.glow.w * edge * under * shafts * exp(-h * 1.5) * .080 * smoothstep(0., .10, h);
    float3 c = u.glow.rgb * air;
    return float4(c, air * .25);
}

struct ChestMote { float4 clip [[position]]; float2 uv; float light; };

vertex ChestMote auraChestDustVertex(uint id [[vertex_id]], uint which [[instance_id]], constant ChestLook &u [[buffer(1)]]) {
    float k = float(which);
    float3 h = fract(sin(float3(k * 12.9898 + 1., k * 78.233 + 2., k * 37.719 + 3.)) * 43758.5453);
    float life = fract(h.y + u.time * (.045 + .03 * h.z));
    float3 p = float3((h.x * 2. - 1.) * .85 + .05 * sin(u.time * .7 + k), .02 + life * 1.05, (h.z * 2. - 1.) * .45 + .04 * cos(u.time * .5 + k * 2.));
    float3 q = shut(p, u);
    float2 c = float2(id & 1, id >> 1) * 2. - 1.;
    float size = (.006 + .010 * h.x * h.z);
    ChestMote m;
    m.clip = seen(p, u);
    m.clip.xy += c * size * m.clip.w;
    m.uv = c;
    m.light = u.glow.w * smoothstep(0., .15, life) * smoothstep(1., .55, life) * smoothstep(.06, -.10, q.y) * (.35 + .65 * h.y);
    return m;
}
fragment float4 auraChestDust(ChestMote in [[stage_in]], constant ChestLook &u [[buffer(1)]]) {
    float a = in.light * exp(-dot(in.uv, in.uv) * 3.5) * step(dot(in.uv, in.uv), 1.);
    return float4(u.glow.rgb * a, a * .4);
}
