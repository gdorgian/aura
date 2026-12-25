// The small shapes of a drawing that never stops (`NoopInk.swift`): dots, drops and streaks, each one square of pixels.
#include <metal_stdlib>
using namespace metal;

// Must match `NoopInkMark`.
struct InkMark {
    float2 centre, half_, axis;   // points; `axis` is where the mark's own x points
    float line;                   // a stroke's width; 0 is filled
    float shape;                  // `NoopInkMark.Shape`
    float4 from, to;              // not premultiplied
};

struct InkDot {
    float4 position [[position]];
    float2 at;                    // from the centre, along the mark's own axes, in pixels
    uint id [[flat]];
};

// frame: the drawing's size in points, pixels per point.
vertex InkDot noopInkVertex(uint corner [[vertex_id]], uint id [[instance_id]], constant InkMark *marks [[buffer(0)]], constant float4 &frame [[buffer(1)]]) {
    InkMark m = marks[id];
    float px = frame.z;
    float2 side = float2(corner & 1 ? 1 : -1, corner & 2 ? 1 : -1);
    float2 at = side * ((m.half_ + m.line / 2) * px + 1);
    float2 p = m.centre * px + m.axis * at.x + float2(-m.axis.y, m.axis.x) * at.y;
    InkDot out;
    out.position = float4(p.x / (frame.x * px) * 2 - 1, 1 - p.y / (frame.y * px) * 2, 0, 1);
    out.at = at;
    out.id = id;
    return out;
}

static float inkEllipse(float2 p, float2 r) {
    float k = length(p / r), slope = length(p / (r * r));
    return slope < 1e-4 ? -min(r.x, r.y) : k * (k - 1) / slope;
}

fragment float4 noopInkFragment(InkDot in [[stage_in]], constant InkMark *marks [[buffer(0)]], constant float4 &frame [[buffer(1)]]) {
    constant InkMark &m = marks[in.id];
    float px = frame.z, line = m.line * px / 2;
    float2 r = m.half_ * px;
    int shape = int(m.shape);
    // How much of the pixel the shape covers, from its sixteen parts.
    float cover = 0;
    for (int i = 0; i < 16; i++) {
        float2 q = in.at + (float2(i & 3, i >> 2) - 1.5) / 4;
        float d;
        if (shape == 0) {
            d = inkEllipse(q, r);
        } else if (shape == 1) {
            float2 e = abs(q) - float2(r.x - r.y, 0);
            d = length(max(e, 0)) - r.y;
        } else {
            float2 e = abs(q) - r;
            d = max(e.x, e.y);
        }
        if (line > 0) { d = abs(d) - line; }
        cover += saturate(0.5 - d * 4);
    }
    cover /= 16;
    float along;
    if (shape == 0) {
        along = saturate(in.at.y / r.y * 0.5 + 0.5);
    } else if (shape == 3) {
        along = 1 - saturate(abs(in.at.x) / r.x);
    } else {
        // A streak's colour runs between its ends, not its round caps.
        float reach = shape == 1 ? r.x - r.y : r.x;
        along = saturate(in.at.x / max(reach, 1e-3) * 0.5 + 0.5);
    }
    // Mixed after the alpha is in, as a canvas does.
    return mix(float4(m.from.rgb * m.from.a, m.from.a), float4(m.to.rgb * m.to.a, m.to.a), along) * cover;
}
