/* Works out a medal's relief from its flat picture, off the main thread: how the surface leans, the shade in its corners,
   how far each dot lies from an edge, and the walls on its outlines. All measures are in dots of a 1024 picture. */
const REACH = 8, SKIRT = 3, LINE = 0, LOW = 1, HIGH = 2, HEIGHT = [0, .015, .032];

/** `pass` over every row, then over every column. */
function turned(v, n, pass) {
  const a = new Float32Array(n * n), b = new Float32Array(n * n), out = new Float32Array(n * n);
  pass(v, a, n); across(a, b, n); pass(b, a, n); across(a, out, n); return out;
}
function across(a, b, n) {
  for (let v = 0; v < n; v += 32) for (let u = 0; u < n; u += 32) for (let y = v; y < v + 32; y++) for (let x = u, i = y * n + u; x < u + 32; x++, i++) b[x * n + y] = a[i];
}
/** Every row with its first and last value carried on past its ends. */
function rows(a, n, reach, body) {
  const row = new Float32Array(n + 2 * reach);
  for (let y = 0; y < n; y++) { const o = y * n; row.fill(a[o], 0, reach); row.fill(a[o + n - 1], n + reach); row.set(a.subarray(o, o + n), reach); body(row, o); }
}
function soft(f, n, s) {
  if (s < 2) {
    const r = Math.max(1, Math.ceil(s * 3)), w = []; let sum = 0;
    for (let k = 0; k <= r; k++) { w[k] = Math.exp(-k * k / (2 * s * s)); sum += k ? 2 * w[k] : w[k]; }
    return turned(f, n, (a, b) => rows(a, n, r, (row, o) => {
      for (let x = 0; x < n; x++) { const c = x + r; let t = row[c] * w[0]; for (let k = 1; k <= r; k++) t += (row[c + k] + row[c - k]) * w[k]; b[o + x] = t / sum; }
    }));
  }
  const r = Math.max(1, Math.round((Math.sqrt(4 * s * s + 1) - 1) / 2)), all = 1 / (2 * r + 1), m = n - 1;
  return turned(f, n, (a, b) => {
    const line = new Float32Array(n), to = new Float32Array(n);
    for (let y = 0; y < n; y++) {
      const o = y * n; line.set(a.subarray(o, o + n));
      for (let i = 0; i < 3; i++) {
        let sum = line[0] * r; for (let x = 0; x < r; x++) sum += line[x];
        for (let x = 0; x < n; x++) { sum += line[x + r > m ? m : x + r]; to[x] = sum * all; sum -= line[x < r ? 0 : x - r]; }
        line.set(to);
      }
      b.set(line, o);
    }
  });
}
/** Soft slopes without the steps of an 8-bit picture; parts of another height do not mix in. */
function smooth(f, n) {
  const r = 6, near = [...Array(r + 1).keys()].map((k) => Math.exp(-k * k / 24.5));
  return soft(turned(f, n, (a, b) => rows(a, n, r, (row, o) => {
    for (let x = 0; x < n; x++) {
      const c = x + r, me = row[c]; let sum = me, all = 1;
      for (let k = 1; k <= r; k++) {
        const p = row[c + k], q = row[c - k]; let e = (p - me) * 40, d = (q - me) * 40; e *= e; d *= d;
        const v = near[k] / (1 + e * e), w = near[k] / (1 + d * d); sum += p * v + q * w; all += v + w;
      }
      b[o + x] = sum / all;
    }
  })), n, .9);
}
/** Quiet metal is metal too: a dot is less than full only where an edge runs through it. */
function whole(metal, n) {
  const most = turned(metal, n, (a, b) => rows(a, n, 2, (r, o) => { for (let x = 0; x < n; x++) b[o + x] = Math.max(r[x], r[x + 1], r[x + 2], r[x + 3], r[x + 4]); }));
  return metal.map((m, i) => Math.min(1, m / Math.max(.35, most[i] * .92)));
}
/** The square of the way to the nearest dot, each dot starting with its own. */
function nearest(from, n) {
  const none = 1e9, v = new Int32Array(n), z = new Float64Array(n + 1);
  return turned(from, n, (a, b) => {
    for (let y = 0; y < n; y++) {
      const o = y * n; let k = 0; v[0] = 0; z[0] = -Infinity; z[1] = Infinity;
      for (let q = 1; q < n; q++) {
        const f = a[o + q] + q * q; let r = v[k], s = (f - a[o + r] - r * r) / (2 * (q - r));
        while (s <= z[k]) { r = v[--k]; s = (f - a[o + r] - r * r) / (2 * (q - r)); }
        v[++k] = q; z[k] = s; z[k + 1] = Infinity;
      }
      k = 0; for (let q = 0; q < n; q++) { while (z[k + 1] < q) k++; const r = v[k]; b[o + q] = Math.min(none, (q - r) * (q - r) + a[o + r]); }
    }
  });
}
/** How far each dot lies from the edge of a shape: more than 0 inside. */
function distance(shape, n) {
  const out = nearest(shape.map((a) => a <= 0 ? 1e9 : a >= 1 ? 0 : Math.max(0, .5 - a) ** 2), n), into = nearest(shape.map((a) => a >= 1 ? 1e9 : a <= 0 ? 0 : Math.max(0, a - .5) ** 2), n);
  for (let i = 0; i < out.length; i++) out[i] = Math.sqrt(into[i]) - Math.sqrt(out[i]);
  return out;
}
/** The same, smooth between the dots close to the edge. */
function outline(shape, n) {
  const out = distance(shape, n), s = soft(shape, n, 1);
  for (let i = 0; i < out.length; i++) if (Math.abs(out[i]) < 3) {
    const b = Math.min(.9995, Math.max(.0005, s[i])), t = Math.sqrt(-2 * Math.log(Math.min(b, 1 - b))), far = t - (2.30753 + .27061 * t) / (1 + .99229 * t + .04481 * t * t), near = b > .5 ? far : -far;
    out[i] = near + (out[i] - near) * Math.min(1, Math.max(0, (Math.abs(out[i]) - 1.2) / 1.5));
  }
  return out;
}
/** The dots of one kind, in pieces that hang together. */
function pieces(kind, wanted, n, each) {
  const seen = new Uint8Array(n * n), all = new Int32Array(n * n); let end = 0;
  for (let s = 0; s < kind.length; s++) {
    if (kind[s] !== wanted || seen[s]) continue;
    const from = end; let at = end; all[end++] = s; seen[s] = 1;
    while (at < end) {
      const i = all[at++], x = i % n, y = (i - x) / n;
      for (let v = Math.max(0, y - 1); v <= Math.min(n - 1, y + 1); v++) for (let u = Math.max(0, x - 1); u <= Math.min(n - 1, x + 1); u++) { const j = v * n + u; if (kind[j] === wanted && !seen[j]) { seen[j] = 1; all[end++] = j; } }
    }
    each(all.subarray(from, end));
  }
}
/** The height each dot is struck at. What is thin is a line; a short thin end stays with its shape. */
function levels(metal, n, dot) {
  const core = 4 / dot, tip = 48 / dot, thin = 2.3 / dot, thick = 8 / dot, deep = distance(metal, n), away = distance(deep.map((d) => d >= core ? 1 : 0), n);
  const kind = new Uint8Array(n * n), out = new Uint8Array(n * n), deepest = (p) => { let d = 0; for (const i of p) if (deep[i] > d) d = deep[i]; return d; };
  for (let i = 0; i < kind.length; i++) if (metal[i] > 0) kind[i] = -away[i] <= core + 1.2 ? 2 : 1;
  pieces(kind, 1, n, (p) => { let reach = 0; for (const i of p) if (-away[i] > reach) reach = -away[i]; if (reach <= core + tip) for (const i of p) kind[i] = 2; else if (deepest(p) >= thin) for (const i of p) out[i] = LOW; });
  pieces(kind, 2, n, (p) => { const d = deepest(p), l = d >= thick ? HIGH : d >= thin ? LOW : LINE; for (const i of p) out[i] = l; });
  return out;
}
/** The relief of the metal and of the enamel, each carried on over the other, and how much metal lies around a dot. */
function apart(relief, metal, n, dot) {
  const count = n * n, on = new Float32Array(count), off = new Float32Array(count), inside = new Float32Array(count), outside = new Float32Array(count);
  for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) {
    let least = 1, most = 0; for (let v = y ? y - 1 : 0; v <= y + 1 && v < n; v++) for (let u = x ? x - 1 : 0; u <= x + 1 && u < n; u++) { const m = metal[v * n + u]; if (m < least) least = m; if (m > most) most = m; }
    const i = y * n + x; if (least > .6) { inside[i] = 1; on[i] = relief[i]; } if (most < .01) { outside[i] = 1; off[i] = relief[i]; }
  }
  const filled = (f, w) => { const a = soft(f, n, 1.4 / dot), b = soft(w, n, 1.4 / dot), c = soft(f, n, 5 / dot), d = soft(w, n, 5 / dot); for (let i = 0; i < count; i++) a[i] = w[i] ? f[i] : (20 * a[i] + c[i]) / (20 * b[i] + d[i] + 1e-4); return a; };
  return [filled(on, inside), filled(off, outside), soft(inside, n, 2.5 / dot)];
}
/** Walls along the line where `f` is 0, each corner facing straight out of the shape. */
function walls(f, height, n, points, edges) {
  const half = n / 2, s = soft(f, n, 2.2), right = new Int32Array(n * n).fill(-1), under = new Int32Array(n * n).fill(-1);
  const lean = (i) => { const x = i % n, y = (i - x) / n; return [s[y * n + Math.min(n - 1, x + 1)] - s[y * n + Math.max(0, x - 1)], s[Math.max(0, y - 1) * n + x] - s[Math.min(n - 1, y + 1) * n + x]]; };
  const on = (a, b) => {
    const side = b === a + 1, seen = side ? right : under; if (seen[a] >= 0) return seen[a];
    const t = f[a] / (f[a] - f[b]), p = lean(a), q = lean(b), gx = p[0] + (q[0] - p[0]) * t, gy = p[1] + (q[1] - p[1]) * t, long = Math.max(1e-6, Math.hypot(gx, gy));
    const x = (a % n + (side ? t : 0) + .5) / half - 1, y = 1 - (Math.floor(a / n) + (side ? 0 : t) + .5) / half, at = points.length / 6;
    points.push(x, y, -gx / long, -gy / long, height, 0, x, y, -gx / long, -gy / long, height, 1); return seen[a] = at;
  };
  const wall = (p, q) => edges.push(p, q, q + 1, p, q + 1, p + 1);
  for (let y = 0; y < n - 1; y++) for (let x = 0; x < n - 1; x++) {
    const i = y * n + x, is = (f[i] > 0 ? 8 : 0) + (f[i + 1] > 0 ? 4 : 0) + (f[i + n + 1] > 0 ? 2 : 0) + (f[i + n] > 0 ? 1 : 0); if (!is || is === 15) continue;
    const up = () => on(i, i + 1), down = () => on(i + n, i + n + 1), left = () => on(i, i + n), far = () => on(i + 1, i + n + 1);
    switch (is) {
      case 8: wall(left(), up()); break; case 4: wall(up(), far()); break; case 2: wall(far(), down()); break; case 1: wall(down(), left()); break;
      case 12: wall(left(), far()); break; case 6: wall(up(), down()); break; case 3: wall(far(), left()); break; case 9: wall(down(), up()); break;
      case 14: wall(left(), down()); break; case 13: wall(down(), far()); break; case 11: wall(far(), up()); break; case 7: wall(up(), left()); break;
      case 10: wall(left(), up()); wall(far(), down()); break; default: wall(up(), far()); wall(down(), left());
    }
  }
}

/** `engraved`: cut into plain metal, like a back, where only the line and the slopes are needed. `rim`: walls end here. */
function relief(dots, n, engraved, rim) {
  const count = n * n, dot = 1024 / n, part = (c) => { const f = new Float32Array(count); for (let i = 0; i < count; i++) f[i] = dots[i * 4 + c] / 255; return f; };
  const metal = whole(part(0), n), slopes = new Int16Array(count * 2), lean = (f, x, y, i) => { X = (f[x < n - 1 ? i + 1 : i] - f[x ? i - 1 : i]) * .5 / dot; Y = (f[y ? i - n : i] - f[y < n - 1 ? i + n : i]) * .5 / dot; };
  let X = 0, Y = 0; const put = (i, x, y) => { slopes[i * 2] = Math.min(1, Math.max(-1, x / 4)) * 32767; slopes[i * 2 + 1] = Math.min(1, Math.max(-1, y / 4)) * 32767; };
  if (engraved) {
    const line = new Uint8Array(count), bead = soft(metal, n, 1);
    for (let y = 0, i = 0; y < n; y++) for (let x = 0; x < n; x++, i++) { line[i] = metal[i] * 255; lean(bead, x, y, i); put(i, 1.9 * X, 1.9 * Y); }
    return { line, slopes };
  }
  const struck = levels(metal, n, dot), only = (l) => { let some = false; const f = new Float32Array(count); for (let i = 0; i < count; i++) if (metal[i] > 0 && struck[i] === l) { f[i] = metal[i]; some = true; } return some || !l ? f : null; };
  const high = only(HIGH), low = only(LOW), line = only(LINE), toHigh = high && outline(high, n), toLow = low && outline(low, n), roundHigh = high && soft(high, n, 1.9 / dot), roundLow = low && soft(low, n, 1.5 / dot);
  const [on, off, broad] = apart(part(2), metal, n, dot), height = smooth(on, n), field = smooth(off, n), bead = soft(line, n, 1 / dot), mass = metal.map((m, i) => m * HEIGHT[struck[i]] / HEIGHT[HIGH]);
  const near = soft(mass, n, 2 / dot), wide = soft(mass, n, 9 / dot), far = soft(mass, n, 26 / dot), dip = soft(height, n, 4 / dot);
  const surface = new Uint8Array(count * 4), shade = new Uint8Array(count * 2), unit = (v) => Math.min(1, Math.max(0, v)) * 255;
  for (let y = 0, i = 0; y < n; y++) for (let x = 0; x < n; x++, i++) {
    const h = toHigh ? toHigh[i] * dot : -REACH, l = toLow ? toLow[i] * dot : -REACH, top = Math.max(h, l) > -SKIRT && (h > l ? roundHigh : roundLow); let sx, sy, own = 1;
    if (top) {
      const k = 7 * Math.min(1, Math.max(0, broad[i] * 2.5 - .85)), e = h > l ? 3.6 : 2.8; lean(height, x, y, i); sx = -X * k; sy = -Y * k; lean(top, x, y, i); sx -= X * e; sy -= Y * e;
      own -= Math.min(.6, Math.max(0, dip[i] - height[i]) * 2.2);
    } else { lean(field, x, y, i); sx = -X * 3; sy = -Y * 3; lean(bead, x, y, i); sx -= X * 1.9; sy -= Y * 1.9; }
    surface[i * 4] = line[i] * 255; surface[i * 4 + 1] = dots[i * 4 + 1]; surface[i * 4 + 2] = unit(.5 + h / REACH / 2); surface[i * 4 + 3] = unit(.5 + l / REACH / 2); put(i, sx, sy);
    shade[i * 2] = unit(own); shade[i * 2 + 1] = unit(1 - Math.min(.68, near[i] * 1.45) - .34 * Math.min(1, wide[i] * 1.5) - .26 * Math.min(1, far[i] * 1.4));
  }
  const points = [], edges = []; if (toHigh) walls(toHigh, HEIGHT[HIGH], n, points, edges); if (toLow) walls(toLow, HEIGHT[LOW], n, points, edges);
  const kept = []; for (let i = 0; i < edges.length; i += 3) if (Math.hypot(points[edges[i] * 6], points[edges[i] * 6 + 1]) < rim) kept.push(edges[i], edges[i + 1], edges[i + 2]);
  return { surface, slopes, shade, points: new Float32Array(points), edges: new Uint32Array(kept), lifts: [low && HEIGHT[LOW], high && HEIGHT[HIGH]].filter(Boolean) };
}

/** Half floats and their smaller copies: WebGL cannot make these itself. */
const HALF = new Uint16Array(65536);
{ const f = new Float32Array(1), b = new Uint32Array(f.buffer); for (let v = -32768; v < 32768; v++) { f[0] = Math.max(-1, v / 32767); const e = (b[0] >> 23 & 255) - 112; HALF[v + 32768] = b[0] >>> 16 & 32768 | (e > 0 ? (e << 10) + ((b[0] & 0x7fffff) + 4096 >> 13) : Math.round(Math.abs(f[0]) * 16777216)); } }
function halves(slopes, n) {
  const out = []; let a = slopes;
  for (;;) {
    out.push(Uint16Array.from(a, (v) => HALF[v + 32768])); if (n === 1) return out;
    const m = n / 2, b = new Int16Array(m * m * 2); for (let y = 0, o = 0; y < m; y++) for (let x = 0; x < m; x++) for (let c = 0; c < 2; c++, o++) { const i = (y * 2 * n + x * 2) * 2 + c; b[o] = Math.round((a[i] + a[i + 2] + a[i + 2 * n] + a[i + 2 * n + 2]) / 4); }
    a = b; n = m;
  }
}
onmessage = ({ data: { id, dots, n, engraved, rim } }) => {
  const r = relief(dots, n, engraved, rim); r.slopes = halves(r.slopes, n);
  postMessage({ id, r }, [...r.slopes, r.surface, r.shade, r.line, r.points, r.edges].filter(Boolean).map((a) => a.buffer));
};
