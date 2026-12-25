/* The medals and Sober coins: the app's own shapes and light, on one shared WebGL2 canvas. Small ones are pictures. */
(() => {
const V = 'd2276e2d';
const MEDALS = [{"key":"sport-running.5","id":"sport-running","name":"Running","tone":"#242953","light":"#42fbe1","tint":"#b7f6df","finish":"Aurora","tier":5,"kind":"sport"},{"key":"engine.4","id":"engine","name":"Engine","tone":"#0c6778","light":"#5ae3ca","tint":"#ffe0a6","finish":"Peacock","tier":4,"kind":"trophy"},{"key":"tonnage.5","id":"tonnage","name":"Tonnage","tone":"#421456","light":"#e492f0","tint":"#ffe0a6","finish":"Tyrian","tier":5,"kind":"trophy"},{"key":"sport-yoga.3","id":"sport-yoga","name":"Yoga","tone":"#514089","light":"#d3abfa","tint":"#ffc6df","finish":"Wisteria","tier":3,"kind":"sport"},{"key":"step-up.5","id":"step-up","name":"Step Up","tone":"#0d4134","light":"#74deb0","tint":"#ffe0a6","finish":"Deep forest","tier":5,"kind":"trophy"},{"key":"sport-climbing.4","id":"sport-climbing","name":"Climbing","tone":"#a32d59","light":"#ffabd0","tint":"#ffc6df","finish":"Wild rose","tier":4,"kind":"sport"}];
const VS = `#version 300 es
precision highp float; precision highp int;
layout(location=0) in vec3 aP; layout(location=1) in vec3 aN; layout(location=2) in vec2 aI;
uniform mat3 R; uniform int kind; uniform float lift;
out vec3 vP; centroid out vec3 vN; centroid out vec3 vO; centroid out float vI; out vec2 vD; flat out int vM;
void main(){
  vec3 o=aP,n=aN; vI=aI.y;
  if(kind==0) vM=int(aI.x+.5);
  else if(kind==1){ o.z=.098-.05*dot(aP.xy,aP.xy)+(aI.y>.5?aI.x:-.004); vM=3; }
  else { o.z+=lift; vM=lift>.02?4:5; }
  vec3 p=R*o; vP=p; vN=R*n; vO=o; vD=o.xy; gl_Position=vec4(p.xy*.888,-p.z*.32,1.-p.z/6.4);
}`;
// 0 metal, 1 field, 2 back, 3 wall, 4 and 5 the tops of the high and of the low shapes.
const FS = `#version 300 es
precision highp float; precision highp int; precision highp sampler2D;
in vec3 vP; centroid in vec3 vN; centroid in vec3 vO; centroid in float vI; in vec2 vD; flat in int vM; out vec4 o;
uniform mat3 R; uniform vec3 tint, enamel, bright; uniform ivec2 flags; uniform vec2 light;
uniform sampler2D front, frontLean, frontShade, back, backLean;
float sq(float v){ return v*v; }
vec3 line(vec3 c){ return pow(c,vec3(2.2)); }
float softbox(vec3 d,vec3 to,vec2 size,float soft){
  vec3 side=normalize(cross(vec3(0.,1.,0.),to)),up=cross(to,side); float f=dot(d,to);
  vec2 p=abs(vec2(dot(d,side),dot(d,up)))/max(f,.05),m=1.-smoothstep(size-soft,size+soft,p); return f>0.?m.x*m.y:0.;
}
float studio(vec3 d,vec3 pos,float rough){
  d=normalize(d+pos*vec3(.34,.34,.1)); float soft=.10+rough;
  return .05+.09*smoothstep(-.9,.9,d.y)+1.05*softbox(d,normalize(vec3(-.42,.62,.66)),vec2(.62,.50),soft+.22)
    +.85*softbox(d,normalize(vec3(.93,.16,.32)),vec2(.40,.85),soft)+.62*softbox(d,normalize(vec3(-.97,-.05,.10)),vec2(.28,.9),soft)
    +.42*softbox(d,normalize(vec3(.25,-.86,.40)),vec2(.9,.22),soft);
}
float daylight(vec3 n,vec3 pos){ return .22+.78*clamp(.35+.65*dot(n,normalize(vec3(-.34-pos.x*.22,.52-pos.y*.22,.78))),0.,1.); }
vec3 metal(vec3 n,vec3 view,vec3 pos,vec3 t,float rough,float shade){
  vec3 base=pow(t,vec3(2.75)),f=base+(1.-base)*.55*pow(1.-clamp(dot(n,view),0.,1.),5.);
  float seen=studio(reflect(-view,n),pos,rough);
  return f*seen*1.12*mix(vec3(.90,.98,1.12),vec3(1.),clamp(seen*1.4,0.,1.))*mix(shade,1.,.12)+base*.05*daylight(n,pos)*shade;
}
vec3 shown(vec3 c){
  float peak=max(c.r,max(c.g,c.b)),rolled=peak<.55?peak:.55+.45*(1.-exp(-(peak-.55)/.45));
  c*=rolled/max(peak,1e-4); c=mix(c,vec3(rolled),.35*smoothstep(.7,1.3,peak)); c=pow(max(c,0.),vec3(1./2.2));
  float dither=fract(52.9829189*fract(dot(floor(gl_FragCoord.xy),vec2(.06711056,.00583715))))-.5; return clamp(c+dither/255.,0.,1.);
}
void main(){
  vec3 n=normalize(vN),view=normalize(vec3(light,6.4)-vP); vec2 p=vO.xy; int m=vM; bool behind=m==2;
  vec2 dx=dFdx(p),dy=dFdy(p); float fine=fwidth(vI)+.0008;
  vec2 q=vD*vec2(.5,-.5)+.5; if(behind) q.x=1.-q.x;
  vec2 qx=dFdx(q),qy=dFdy(q); float step1=max(length(abs(qx)+abs(qy))*1024.*.7071,1e-3);
  if(m==0){
    vec3 at=normalize(transpose(R)*n); vec2 along=normalize(vec2(p.y,-p.x)); float turn=atan(p.x,p.y)/6.28318530718,shade=1.; bool face=at.z>.5&&vO.z>.05;
    float band=smoothstep(.034,.034+fine,vI)*(1.-smoothstep(.110-fine,.110,vI)),groove=exp(-sq((vI-.034)/.0022))+exp(-sq((vI-.110)/.0022));
    if(flags.y==1&&(face||vI<.03)){
      float wide=(abs(dot(along,dx))+abs(dot(along,dy)))*23./length(p),reeds=face?band:1.-smoothstep(0.,.22,abs(at.z));
      n=normalize(n+R*vec3(along*sin(turn*144.*6.28318530718)*.32*reeds*clamp(1.3-wide*2.6,0.,1.),0.)); if(face) shade=1.-.55*groove;
    }
    o=vec4(shown(metal(n,view,vP,tint,.16,shade)),1.); return;
  }
  if(m==3){ o=vec4(shown(metal(n,view,vP,tint,.22,.30+.62*smoothstep(0.,1.,vI))),1.); return; }
  if(behind){
    float cut=textureGrad(back,q,qx,qy).r; vec2 s=textureGrad(backLean,q,qx,qy).rg*4.; float across=max(length(qx),length(qy))*1024.; s*=min(1.,1.44/max(across*across,1e-3));
    float bend=min(.55,length(fwidth(s))*.55),shade=1.-.45*exp(-max(vI,0.)/.02);
    n=normalize(R*vec3(vec2(s.x,-s.y)*.5+p*.016,-1.)); vec3 c=metal(n,view,vP,tint,.34+bend,shade)+line(tint)*.10*shade; o=vec4(shown(c*mix(1.,.10,cut)),1.); return;
  }
  vec4 surface=textureGrad(front,q,qx,qy); float alpha=1.; bool raised=m>3;
  if(raised){ alpha=clamp(((m==4?surface.b:surface.a)-.5)*16./step1+1.,0.,1.); }
  vec2 s=textureGrad(frontLean,q,qx,qy).rg*4.,shades=textureGrad(frontShade,q,qx,qy).rg; float shade=raised?shades.r:shades.g;
  if(!raised){ float across=max(length(qx),length(qy))*1024.; s*=min(1.,1.44/max(across*across,1e-3))*smoothstep(2.6,4.6,(.5-max(surface.b,surface.a))*16.); }
  float bend=min(.55,length(fwidth(s))*.55); if(alpha<.02) discard;
  n=normalize(R*vec3(-s+p*.1,1.)); float tone=surface.g;
  if(raised){ o=vec4(shown(metal(n,view,vP,tint,.18+bend,shade)*mix(1.,clamp(tone/.62,.35,1.3),.55))*alpha,alpha); return; }
  vec3 even=normalize(R*vec3(p*.1,1.)),deep=line(enamel),lit=line(bright); float r=length(p),k=tone*2.;
  vec3 body=deep*(.28+.92*k*k)+lit*.30*smoothstep(.5,1.,tone); float glow=1.12-.42*smoothstep(0.,.95,length(p-vec2(-.08,.10)));
  vec3 over=reflect(-view,even); vec2 fan=r>.001?p/r:vec2(0.,1.),toward=normalize(vec2(.55,.83)+over.xy*1.4); glow*=1.+.16*(sq(sq(dot(fan,toward)))-.4)*smoothstep(0.,.5,r);
  if(flags.x==1){ float turn=atan(p.x,p.y)-over.x*1.14+.44*p.y; body+=mix(lit,lit.brg,.5+.5*cos(turn*3.))*exp(-sq((r-.8)/.26))*(.10+.06*sin(turn*4.)); }
  float wall=max(vI,0.); shade*=(1.-.58*exp(-wall/.010))*(1.-.46*exp(-wall/.085));
  vec3 c=body*glow*daylight(n,vP)*.85*shade+(.028+.5*pow(1.-clamp(dot(n,view),0.,1.),5.))*studio(reflect(-view,n),vP,.34)*shade*mix(vec3(1.),lit,.3);
  if(surface.r>.004) c=mix(c,metal(n,view,vP,tint,.42,mix(shade,1.,.5))*mix(1.,clamp(tone/.62,.35,1.25),.4),surface.r);
  o=vec4(shown(c),1.);
}`;
// Flare's ring of threads, as the app draws it.
const QS = `#version 300 es
in vec2 aP; void main(){ gl_Position=vec4(aP,0.,1.); }`;
const TS = `#version 300 es
precision highp float; out vec4 o; uniform vec3 color,lit; uniform vec4 how; uniform float side;
float hash(float n){ return fract(sin(n*91.345+47.853)*43758.5453); }
vec3 at(float t,float turns,float phase,float tube,float seed,float life){
  float swell=.78+.16*sin(2.*t+seed)+.14*sin(3.*t-1.7*seed),ds=.32*cos(2.*t+seed)+.42*cos(3.*t-1.7*seed);
  float a=turns*t+phase+.45*sin(2.*t+.6*seed),da=turns+.9*cos(2.*t+.6*seed),bend=.022*life*sin(4.*t+2.3*seed),db=.088*life*cos(4.*t+2.3*seed);
  return vec3(1.+bend+tube*swell*cos(a),db+tube*(ds*cos(a)-swell*sin(a)*da),sin(a));
}
void main(){
  float life=how.x,rad=how.y,px=how.z,seed=how.w; vec2 id=vec2(gl_FragCoord.x,side-gl_FragCoord.y),p=(id-side/2.)/(rad*px);
  float r=max(length(p),1e-4),t=atan(p.x,-p.y),tube=.012+.066*pow(life,1.3)+.034*pow(life,6.);
  vec3 lead=at(t,9.,seed,tube,seed,life);
  float mid=.965+mix(.10,.85,smoothstep(.72,.98,r))*(lead.x-1.)+.010*life*sin(5.*t+seed),d=r-mid,wide=.72+.36*life+.95*pow(life,6.);
  float body=exp(-pow(abs(d)/((d<0.?.235:.18)*wide),1.55))*(.40+.40*life+.16*pow(life,6.)); vec3 c=color*body; float a=body;
  float apart=mix(2.05,.60,smoothstep(.55,1.,life)),w0=max(.0125,.62/rad);
  for(int i=0;i<9;i++){
    float k=float(i),turns=i<3?9.:i<5?11.:i<7?7.:13.,phase=seed+(i<3?k*apart:k*1.77+.4*seed);
    vec3 s=at(t,turns,phase,tube*(i==0?1.12:i<3?.82:i<7?1.15:.7),seed+(i<3?.18*k:.31*k),life);
    float q=abs(r-s.x)/sqrt(1.+pow(s.y/r,2.)),w=w0*(i==0?1.55:i<3?.8:.5),near=.5+.5*s.z,show=i<3?1.:smoothstep(.10+.09*(k-3.),.30+.09*(k-3.),life);
    float line=exp(-pow(q/w,2.))*(i==0?.95:i<3?.6:.32)*(.38+.62*near)+.16*exp(-q/(w*3.2))*(i<3?1.:.4);
    line*=show*(.62+.38*life)*smoothstep(.55,.72,r); c=mix(c,mix(color,lit,.35+.65*near),min(1.,line)); a=a+(1.-a)*min(1.,line);
  }
  { vec3 s=at(t,5.,2.1*seed+.7,tube*.95,seed+1.9,life); float q=abs(r-s.x+.012)/sqrt(1.+pow(s.y/r,2.)),w=max(.0052,.40/rad),line=exp(-pow(q/w,2.))*(.44+.30*life)*smoothstep(.55,.72,r); c=mix(c,mix(lit,vec3(1.),.62),line); a+=(1.-a)*line; }
  int many=int(6.+104.*pow(life,1.5));
  for(int i=0;i<110;i++){ if(i>=many) break;
    float k=float(i)+floor(seed*13.7),group=(i&1)==1?floor(k/6.)+.5:k,an=6.2832*hash(group+.37)+.34*(hash(k+5.1)-.5),u=hash(k+9.7),far=u<.30?1.+.10*(hash(k+2.2)-.35):.985-.36*pow(hash(k+3.3),1.5)*(.55+.45*life);
    vec2 q=p-far*vec2(sin(an),-cos(an)); float m=hash(k+7.9),size=max(.0065+.019*pow(m,5.),.42/rad),l=length(q);
    float dt=(1.-smoothstep(size-.7/(rad*px),size+.7/(rad*px),l))*(.30+.70*hash(k+4.4)),glow=.34*exp(-pow(l/(size*2.1),2.))*m;
    c=mix(c,mix(lit,vec3(1.),.55),dt); a+=(1.-a)*dt; c+=lit*glow*(1.-dt); a=min(1.,a+glow*.8);
  }
  o=vec4(min(c,vec3(a)),a);
}`;
const hex = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16) / 255);
let gl, cv, prog = {}, cases = {}, quad, struck = new Map(), dead = false;

function program(vs, fs, names) {
  const p = gl.createProgram();
  for (const [t, s] of [[gl.VERTEX_SHADER, vs], [gl.FRAGMENT_SHADER, fs]]) { const h = gl.createShader(t); gl.shaderSource(h, s); gl.compileShader(h); gl.attachShader(p, h); }
  gl.bindAttribLocation(p, 0, 'aP'); gl.linkProgram(p);
  if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error([gl.getProgramInfoLog(p), ...gl.getAttachedShaders(p).map((h) => gl.getShaderInfoLog(h))].join('\n') || 'shader');
  const u = {}; for (const n of names) u[n] = gl.getUniformLocation(p, n);
  return { p, u };
}
function start() {
  if (gl || dead) return !!gl;
  cv = document.createElement('canvas');
  gl = cv.getContext('webgl2', { alpha: true, antialias: true, premultipliedAlpha: true, preserveDrawingBuffer: true });
  if (!gl) { dead = true; return false; }
  cv.addEventListener('webglcontextlost', (e) => { e.preventDefault(); gl = null; prog = {}; cases = {}; quad = null; struck.clear(); });
  return true;
}
/** A list of points as the graphics chip reads them: each `sizes` entry is one attribute. */
function shape(points, edges, sizes) {
  const vao = gl.createVertexArray(), a = gl.createBuffer(), e = edges && gl.createBuffer(), wide = sizes.reduce((x, y) => x + y) * 4; let at = 0;
  gl.bindVertexArray(vao); gl.bindBuffer(gl.ARRAY_BUFFER, a); gl.bufferData(gl.ARRAY_BUFFER, points, gl.STATIC_DRAW);
  sizes.forEach((n, i) => { if (n) { gl.enableVertexAttribArray(i); gl.vertexAttribPointer(i, n, gl.FLOAT, false, wide, at); at += n * 4; } });
  if (e) { gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, e); gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, edges, gl.STATIC_DRAW); }
  gl.bindVertexArray(null); return { vao, a, e, n: edges ? edges.length : 0 };
}

/** The case, turned from one cut: a round edge, a smooth frame and a field that is a low dome. `f`: the frame's width. */
function body(f) {
  const N = 256, RINGS = 14, v = [], e = [], line = [[f, .030], [f, .055], [f, .074]], top = .090, foot = -.085, lip = .007, brim = .020, ledge = .006, back = .1; let count = 0;
  const round = (inset, z, r, from, to, n) => { for (let i = 0; i <= n; i++) { const a = (from + (to - from) * i / n) * Math.PI / 180; line.push([inset - r * Math.cos(a), z + r * Math.sin(a)]); } };
  round(f - lip, top - lip, lip, 180, 93, 8); for (let i = 1; i < 12; i++) line.push([f - lip + (brim - f + lip) * i / 12, top + .0015 * Math.sin(i / 12 * Math.PI)]);
  round(brim, top - brim, brim, 87, 0, 12); line.push([0, 0]); round(brim, foot + brim, brim, 0, -90, 12); line.push([.055, foot], [back - ledge * 2, foot]); round(back - ledge, foot + ledge, ledge, -90, -180, 6); line.push([back, -.066]);
  const ring = (point, joined) => { for (let i = 0; i < N; i++) { const a = i / N * 2 * Math.PI, j = (i + 1) % N, o = count - N; v.push(...point(Math.sin(a), Math.cos(a))); if (joined) e.push(o + i, count + i, o + j, o + j, count + i, count + j); } count += N; };
  line.forEach((p, i) => { const q = line[Math.min(line.length - 1, i + 1)], b = line[Math.max(0, i - 1)], l = Math.hypot(q[0] - b[0], q[1] - b[1]), out = -(q[1] - b[1]) / l, up = -(q[0] - b[0]) / l; ring((s, c) => [s * (1 - p[0]), c * (1 - p[0]), p[1], s * out, c * out, up, 0, p[0]], i); });
  const disc = (inset, m, z, up) => { for (let k = 0; k <= RINGS; k++) { const t = 1 - k / RINGS, r = (1 - inset) * t; ring((s, c) => [s * r, c * r, z(r), 0, 0, up, m, (1 - t) * (1 - inset)], k); } };
  const from = e.length; disc(f, 1, (r) => .098 - .05 * r * r, 1); const to = e.length; disc(back, 2, (r) => -.078 + .008 * r * r, -1);
  return Object.assign(shape(new Float32Array(v), new Uint32Array(e), [3, 3, 2]), { from, to });
}
const FRAME = { chip: .137, coin: .107 }, mesh = (it) => it.chip ? 'chip' : 'coin';

/* ---- what is struck into a coin: red is metal, green light, blue relief ---- */
const INK = { metal: 'rgb(255,157,228)', bright: 'rgb(255,214,247)', quiet: 'rgb(174,123,147)', field: 'rgb(0,128,0)' };
const ink = (g, k) => { g.fillStyle = g.strokeStyle = INK[k]; };
const ring = (g, r, w) => { g.lineWidth = w; g.beginPath(); g.arc(0, 0, r, 0, 7); g.stroke(); };
const disc = (g, x, y, r) => { g.beginPath(); g.arc(x, y, r, 0, 7); g.fill(); };
/** One line about the middle, `y` below it, made smaller to fit `width`. */
function text(g, s, y, size, { serif = false, space = 0, width = y > 210 ? 405 : serif ? 530 : 614 } = {}) {
  g.save(); g.font = serif ? `400 ${size}px "Instrument Serif"` : `500 ${size}px Outfit`; g.textAlign = 'left'; g.textBaseline = 'alphabetic';
  const m = g.measureText(s), all = [...s], pens = []; let pen = 0, last;
  for (const ch of all) { last = g.measureText(ch); pens.push(pen); pen += last.width + space; }
  const left = space ? -g.measureText(all[0]).actualBoundingBoxLeft : -m.actualBoundingBoxLeft, right = space ? pens.at(-1) + last.actualBoundingBoxRight : m.actualBoundingBoxRight, k = Math.min(1, width / (right - left)), x = -(left + right) / 2, d = (m.actualBoundingBoxAscent - m.actualBoundingBoxDescent) / 2;
  g.translate(0, y); g.scale(k, k); if (space) all.forEach((ch, i) => g.fillText(ch, x + pens[i], d)); else g.fillText(s, x, d); g.restore();
}
function emblem(g, y, r) { ink(g, 'metal'); g.lineWidth = r * .24; g.lineCap = 'round'; g.beginPath(); g.arc(0, y, r, -Math.PI / 2 + .5, 1.5 * Math.PI - .5); g.stroke(); ink(g, 'bright'); disc(g, 0, y - r * 1.06, r * .165); }
function flourish(g, y, wide = 76) {
  ink(g, 'quiet'); g.lineWidth = 1.9; for (const x of [-1, 1]) { g.beginPath(); g.moveTo(x * wide * .43, y); g.lineTo(x * wide, y); g.stroke(); }
  ink(g, 'metal'); g.beginPath(); g.moveTo(0, y - 16); for (const [dx, dy] of [[12, 0], [0, 16], [-12, 0], [0, -16]]) g.quadraticCurveTo(0, y, dx, y + dy); g.fill();
}
function braid(g, mid, waves, lines, width) {
  ink(g, 'quiet'); g.lineWidth = 1.7;
  for (const s of [-1, 1]) { g.beginPath(); for (let i = 0; i <= 1440; i++) { const a = i / 1440 * 2 * Math.PI, r = mid + s * 9.5 * Math.sin(i / 1440 * waves * Math.PI); g.lineTo(r * Math.sin(a), -r * Math.cos(a)); } g.stroke(); }
  ink(g, 'field'); g.lineWidth = width + 16; g.lineCap = 'butt';
  for (let i = 1; i <= lines; i++) { const a = i / lines * 2 * Math.PI, s = Math.sin(a), c = -Math.cos(a); g.beginPath(); g.moveTo((mid - 16) * s, (mid - 16) * c); g.lineTo((mid + 16) * s, (mid + 16) * c); g.stroke(); }
}
function chipFront(g, c) {
  const inner = 351.232, outer = 396.288, n = c.lines, w = n <= 7 ? 17 : n <= 14 ? 13 : n <= 30 ? 10 : n <= 60 ? 7.5 : n <= 90 ? 6 : n <= 200 ? 4.4 : 3;
  ink(g, 'quiet'); ring(g, 403, 2); ring(g, 333, 1.4); ink(g, 'metal'); ring(g, inner * .977, 4);
  if (n <= 60) braid(g, (inner + outer) / 2, n > 14 ? 60 : 84, n, w);
  for (let i = 1; i <= n; i++) {
    const from = n <= 200 || i % 5 === 0 ? inner : inner + (outer - inner) * .45; g.save(); g.rotate(i / n * 2 * Math.PI); ink(g, 'metal');
    if (w > 5) { const t = w * .55; g.beginPath(); for (const [x, y] of [[0, from - 2], [w / 2, from + t], [w / 2, outer - t], [0, outer + 2], [-w / 2, outer - t], [-w / 2, from + t]]) g.lineTo(x, -y); g.fill(); ink(g, 'bright'); g.fillRect(-w * .36, -(outer - t), w * .36, outer - from - 2 * t); }
    else g.fillRect(-w / 2, -outer, w, outer - from);
    g.restore();
  }
  for (let i = 0; i < c.stones; i++) {
    const a = i / c.stones * 2 * Math.PI, d = inner * .977 - 1, x = d * Math.sin(a), y = -d * Math.cos(a), r = 16; ink(g, 'field'); disc(g, x, y, r + 3.5); ink(g, 'bright'); disc(g, x, y, r);
    g.fillStyle = 'rgb(0,255,89)'; disc(g, x, y, r * .74); g.fillStyle = 'rgb(102,255,179)'; disc(g, x - r * .08, y - r * .08, r * .52); g.fillStyle = '#fff'; disc(g, x - r * .2, y - r * .22, r * .24);
  }
  emblem(g, -245, 26); ink(g, 'metal'); text(g, c.n, -18, Math.min(377, 975 / c.n.length), { serif: true }); text(g, c.unit, 185, 42, { space: 13 }); flourish(g, 258);
}
const chord = (y, size) => 2 * Math.sqrt(Math.max(400, 342 ** 2 - (Math.abs(y) + size * .4) ** 2));
function chipBack(g, c) {
  ink(g, 'quiet'); ring(g, 409, 2); ring(g, 365, 2); braid(g, 387, 84, 0, 0); emblem(g, -290, 21); ink(g, 'metal'); text(g, 'AURA', -243, 21, { space: 7 });
  text(g, c.name, -78, 118, { serif: true, width: chord(-78, 118) }); flourish(g, 12, 110); ink(g, 'metal'); text(g, 'EARNED', 88, 27, { space: 6 }); text(g, new Date().toLocaleDateString('en-US', { month: 'long', day: 'numeric', year: 'numeric' }), 146, 54, { width: chord(146, 54) });
}
function medalBack(g, m) {
  ink(g, 'metal'); text(g, m.name, -56, 105, { serif: true }); text(g, 'TIER ' + ['I', 'II', 'III', 'IV', 'V'][m.tier - 1], 49, 32, { space: 6 }); g.lineWidth = 1.8; g.lineCap = 'round';
  for (const x of [-1, 1]) { g.beginPath(); g.moveTo(40 * x, 119); g.lineTo(131 * x, 119); g.stroke(); }
  g.beginPath(); g.moveTo(0, 102); for (const [x, y, u, v] of [[1.5, 117.3, 13, 119], [1.5, 120.7, 0, 136], [-1.5, 120.7, -13, 119], [-1.5, 117.3, 0, 102]]) g.quadraticCurveTo(x, y, u, v); g.fill();
  text(g, 'ENAMEL', 185, 21, { space: 6 }); text(g, m.finish, 241, 40, { space: 1 });
}
const CHIPS = [
  ['1', '24', 'HOURS', '1 day', 1, 0, '#344469', '#a2c6fc', '#ddc7ff', 'Moonstone enamel, lilac rim'], ['7', '7', 'DAYS', '7 days', 7, 0, '#164889', '#9a92ff', '#ddc7ff', 'Blue hour enamel, lilac rim'],
  ['30', '30', 'DAYS', '30 days', 30, 0, '#253f8e', '#8ddafa', '#ffe0a6', 'Sapphire enamel, gold rim'], ['90', '90', 'DAYS', '90 days', 90, 0, '#105849', '#76efd8', '#ecebf6', 'Jade enamel, silver rim'],
  ['365', '1', 'YEAR', '1 year', 365, 0, '#0d4134', '#74deb0', '#ffe0a6', 'Deep forest enamel, gold rim'], ['1825', '5', 'YEARS', '5 years', 365, 5, '#242953', '#42fbe1', '#b7f6df', 'Aurora enamel, pale green rim'],
].map(([id, n, unit, name, lines, stones, tone, light, tint, finish]) => ({ id: 'chip-' + id, chip: true, n, unit, name, lines, stones, tone, light, tint, finish, days: +id }));
const ITEMS = Object.fromEntries([...CHIPS, ...MEDALS].map((m) => [m.id, m]));

/* ---- what is loaded, each only when it is first needed ---- */
const once = {}, picture = (name) => once[name] ||= (async () => { const i = new Image(); i.src = `medals/${name}.webp?${V}`; await i.decode(); return i; })().catch((e) => { delete once[name]; throw e; });
const letters = () => Promise.all([document.fonts.load('400 100px "Instrument Serif"', '0123'), document.fonts.load('500 40px Outfit', 'ABC')]);
// Medals lying still, side by side in one picture.
const rows = {}, rowName = (it, side) => it.chip ? side < 200 ? 'row-coins-small' : 'row-coins' : 'row-medals', row = async (it, side) => { const n = rowName(it, side); return rows[n] = await picture(n); };
/** The medal's picture; on a `stage` as large as the medal itself stands there. */
function lying(c, id, stage, small) {
  const it = ITEMS[id], side = small ? 180 : 312, i = rows[rowName(it, side)], g = c.getContext('2d'), px = c.width, wide = stage ? px / (it.chip ? 1.09 : 1.07) : px; g.clearRect(0, 0, px, px); if (!i) return;
  g.imageSmoothingQuality = 'high'; g.drawImage(i, (it.chip ? CHIPS : MEDALS).indexOf(it) * side, 0, side, side, (px - wide) / 2, (px - wide) / 2, wide, wide);
}
let worker, asked = 0; const waits = new Map();
function relief(dots, n, engraved, rim) {
  if (!worker) { worker = new Worker('relief.js?' + V); worker.onmessage = ({ data }) => { waits.get(data.id)[0](data.r); waits.delete(data.id); }; worker.onerror = (e) => { e.preventDefault?.(); worker = null; for (const w of waits.values()) w[1](new Error('relief')); waits.clear(); }; }
  return new Promise((ok, no) => { waits.set(++asked, [ok, no]); worker.postMessage({ id: asked, dots, n, engraved, rim }, [dots.buffer]); });
}
let desk;
/** The dots of a flat picture, drawn at 1024 and read at `n`. */
function read(base, n, draw) {
  desk ||= [0, 0].map(() => { const c = document.createElement('canvas'); c.width = c.height = 1024; return c.getContext('2d', { willReadFrequently: true }); });
  const g = desk[0]; g.setTransform(1, 0, 0, 1, 0, 0); if (base) g.drawImage(base, 0, 0); else { g.fillStyle = INK.field; g.fillRect(0, 0, 1024, 1024); } g.translate(512, 512); draw?.(g); let from = g;
  if (n < 1024) { from = desk[1]; from.imageSmoothingQuality = 'high'; from.drawImage(g.canvas, 0, 0, n, n); }
  const d = from.getImageData(0, 0, n, n).data;
  // Some browsers blur what a page reads back by a step; bare enamel has no metal at all. Where they hide it whole, the still stays.
  if (d[0] > 8 || d[d.length - 4] > 8) throw new Error('unreadable');
  for (let i = 0; i < d.length; i += 4) if (d[i] < 3) d[i] = 0; else if (d[i] > 252) d[i] = 255;
  return d;
}
function texture(n, format, kind, type, levels) {
  const t = gl.createTexture(), any = gl.getExtension('EXT_texture_filter_anisotropic'); gl.bindTexture(gl.TEXTURE_2D, t); gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false); gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false); gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
  levels.forEach((d, i) => gl.texImage2D(gl.TEXTURE_2D, i, format, n >> i, n >> i, 0, kind, type, d)); if (levels.length === 1) gl.generateMipmap(gl.TEXTURE_2D);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR); for (const w of [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D, w, gl.CLAMP_TO_EDGE);
  if (any) gl.texParameterf(gl.TEXTURE_2D, any.TEXTURE_MAX_ANISOTROPY_EXT, 8); return t;
}
const upload = {
  face: (r, n) => ({ n, maps: [texture(n, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, [r.surface]), texture(n, gl.RG16F, gl.RG, gl.HALF_FLOAT, r.slopes), texture(n, gl.RG8, gl.RG, gl.UNSIGNED_BYTE, [r.shade])], walls: shape(r.points, r.edges, [2, 2, 2]), lifts: r.lifts }),
  back: (r, n) => ({ maps: [texture(n, gl.R8, gl.RED, gl.UNSIGNED_BYTE, [r.line]), texture(n, gl.RG16F, gl.RG, gl.HALF_FLOAT, r.slopes)] }),
};
function drop(s) { if (!s || !gl) return; s.maps.forEach((t) => gl.deleteTexture(t)); if (s.walls) { gl.deleteVertexArray(s.walls.vao); gl.deleteBuffer(s.walls.a); gl.deleteBuffer(s.walls.e); } }
/** Strikes a medal: from half the dots first, so it can be turned at once, then from all of them. */
async function strike(id, wanted, first, calm) {
  if (struck.get(id)?.face.n === 1024) return first(); const it = ITEMS[id], [base, behind] = await Promise.all([it.chip ? null : picture(id), it.chip ? null : picture('back'), letters()]);
  if (!start()) throw new Error('no WebGL2'); const rim = 1 - FRAME[mesh(it)] / 2, dots = (n) => read(base, n, it.chip && ((g) => chipFront(g, it)));
  const keep = (part) => { if (!start()) return; const s = struck.get(id) || {}; for (const k in part) { drop(s[k]); s[k] = part[k]; } struck.delete(id); struck.set(id, s); };
  if (!wanted()) return; const few = dots(512), most = dots(1024), [half, back] = await Promise.all([relief(few, 512, false, rim), relief(read(behind, 1024, (g) => it.chip ? chipBack(g, it) : medalBack(g, it)), 1024, true)]); if (!start()) return;
  keep({ face: upload.face(half, 512), back: upload.back(back, 1024) }); first();
  if (!wanted()) return; const all = await relief(most, 1024, false, rim); while (wanted() && !calm()) await new Promise((ok) => setTimeout(ok, 120));
  if (!start() || !struck.has(id)) return; keep({ face: upload.face(all, 1024) });
  // The ones not seen for the longest make room.
  for (const [k, s] of struck) { if (struck.size <= 4) break; if (performance.now() - (s.seen || 0) > 2000) { drop(s.face); drop(s.back); struck.delete(k); } }
}

/** Draws a medal on a plain canvas, turned by yaw and pitch. False when it is not struck yet. */
function draw(canvas, id, yaw, pitch, light) {
  const s = struck.get(id); if (!s?.face || !s.back || !gl) return false; s.seen = performance.now();
  const it = ITEMS[id], px = canvas.width, g2 = canvas.getContext('2d'), big = Math.min(1400, Math.round(px * (px < 500 ? 2 : 1.35)));
  prog.medal ||= program(VS, FS, ['R', 'kind', 'lift', 'tint', 'enamel', 'bright', 'flags', 'light', 'front', 'frontLean', 'frontShade', 'back', 'backLean']); const body1 = cases[mesh(it)] ||= body(FRAME[mesh(it)]);
  if (cv.width !== big) cv.width = cv.height = big;
  const { p, u } = prog.medal, c = Math.cos(yaw), n = Math.sin(yaw), f = Math.cos(pitch), d = Math.sin(pitch);
  gl.viewport(0, 0, big, big); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT); gl.enable(gl.DEPTH_TEST); gl.useProgram(p);
  gl.uniformMatrix3fv(u.R, false, [c, 0, -n, n * d, f, c * d, n * f, -d, c * f]);
  gl.uniform3fv(u.tint, hex(it.tint)); gl.uniform3fv(u.enamel, hex(it.tone)); gl.uniform3fv(u.bright, hex(it.light)); gl.uniform2i(u.flags, it.tier === 5 || it.stones ? 1 : 0, it.chip ? 1 : 0); gl.uniform2fv(u.light, light);
  [...s.face.maps, ...s.back.maps].forEach((t, i) => { gl.activeTexture(gl.TEXTURE0 + i); gl.bindTexture(gl.TEXTURE_2D, t); gl.uniform1i(u[['front', 'frontLean', 'frontShade', 'back', 'backLean'][i]], i); }); gl.activeTexture(gl.TEXTURE0);
  gl.uniform1i(u.kind, 0); gl.uniform1f(u.lift, 0); gl.bindVertexArray(body1.vao); gl.drawElements(gl.TRIANGLES, body1.n, gl.UNSIGNED_INT, 0);
  if (c * f > -.2) { // the raised shapes face the front only
    gl.uniform1i(u.kind, 1); gl.enable(gl.CULL_FACE); gl.bindVertexArray(s.face.walls.vao); gl.drawElements(gl.TRIANGLES, s.face.walls.n, gl.UNSIGNED_INT, 0); gl.disable(gl.CULL_FACE);
    gl.uniform1i(u.kind, 2); gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA); gl.bindVertexArray(body1.vao);
    for (const l of s.face.lifts) { gl.uniform1f(u.lift, l); gl.drawElements(gl.TRIANGLES, body1.to - body1.from, gl.UNSIGNED_INT, body1.from * 4); } gl.disable(gl.BLEND);
  }
  gl.bindVertexArray(null); g2.clearRect(0, 0, px, px); g2.imageSmoothingQuality = 'high'; g2.drawImage(cv, 0, 0, px, px); return true;
}
function threads(ctx, side, life, color, lit, seed) {
  if (!start()) return false;
  try { prog.thread ||= program(QS, TS, ['color', 'lit', 'how', 'side']); } catch (e) { console.warn(e); dead = true; gl = null; return false; }
  quad ||= shape(new Float32Array([-1, -1, 3, -1, -1, 3]), null, [2]);
  const px = ctx.canvas.width; if (cv.width !== px) cv.width = cv.height = px;
  const { p, u } = prog.thread, scale = px / side; gl.viewport(0, 0, px, px); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT); gl.disable(gl.DEPTH_TEST); gl.useProgram(p);
  gl.uniform3fv(u.color, hex(color)); gl.uniform3fv(u.lit, hex(lit)); gl.uniform4f(u.how, life, side * .36, scale, seed); gl.uniform1f(u.side, px);
  gl.bindVertexArray(quad.vao); gl.drawArrays(gl.TRIANGLES, 0, 3); gl.bindVertexArray(null);
  ctx.save(); ctx.setTransform(1, 0, 0, 1, 0, 0); ctx.drawImage(cv, 0, 0); ctx.restore(); return true;
}

const REST = [-.17, -.055];
/** A medal that turns under a finger: a width of travel is one turn, it settles on a face, a tap flips it. */
class Stage {
  constructor(canvas, id, { onTurn } = {}) {
    Object.assign(this, { c: canvas, id, yaw: REST[0], pitch: REST[1], light: [0, 0], turn: null, drag: null, onTurn, live: true });
    canvas.style.touchAction = 'none'; canvas.tabIndex = 0; canvas.setAttribute('role', 'img');
    const stop = (e) => { if (e.cancelable) e.preventDefault(); };
    canvas.addEventListener('touchstart', stop, { passive: false }); canvas.addEventListener('touchmove', stop, { passive: false });
    canvas.addEventListener('pointerdown', (e) => { if (this.drag) return; canvas.setPointerCapture(e.pointerId); this.turn = null; this.drag = { id: e.pointerId, yaw: this.yaw, pitch: this.pitch, x: e.clientX, y: e.clientY, lx: e.clientX, t: e.timeStamp, v: 0, moved: false }; e.stopPropagation(); });
    canvas.addEventListener('pointermove', (e) => {
      const b = canvas.getBoundingClientRect(), d = this.drag;
      if (!d) { if (e.pointerType === 'mouse' && !MOTION.matches) { this.light = [((e.clientX - b.left) / b.width - .5) * 2.4, -((e.clientY - b.top) / b.height - .5) * 2.4]; this.ask(); } return; }
      if (e.pointerId !== d.id) return; e.stopPropagation();
      const dx = e.clientX - d.x, dy = e.clientY - d.y; if (!d.moved && Math.hypot(dx, dy) < 5) return; if (!d.moved) { d.moved = true; this.onTurn?.(); }
      this.yaw = d.yaw + 2 * Math.PI * dx / b.width; this.pitch = Math.min(Math.PI / 10, Math.max(-Math.PI / 10, d.pitch + 1.5 * dy / b.width));
      const el = (e.timeStamp - d.t) / 1000; if (el >= .004) { d.v = Math.min(4.5, Math.max(-4.5, .65 * (e.clientX - d.lx) / el / b.width + .35 * d.v)); d.lx = e.clientX; d.t = e.timeStamp; } this.ask();
    });
    const up = (e, off) => {
      const d = this.drag; if (!d || e.pointerId !== d.id) return; this.drag = null; e.stopPropagation(); if (!off && !d.moved) { this.onTurn?.(); return this.flip(); }
      const coast = !off && e.timeStamp - d.t <= 86 && Math.abs(d.v) >= .18, to = Math.round((this.yaw + (coast ? d.v * .22 * 2 * Math.PI : 0)) / Math.PI) * Math.PI;
      this.turn = { yaw: this.yaw, pitch: this.pitch, to, start: performance.now(), ms: Math.min(870, 235 + 94 * Math.abs(to - this.yaw)), tap: false }; this.ask();
    };
    canvas.addEventListener('pointerup', (e) => up(e)); canvas.addEventListener('pointercancel', (e) => up(e, true)); canvas.addEventListener('click', (e) => e.stopPropagation());
    canvas.addEventListener('pointerleave', () => { if (!this.drag) { this.light = [0, 0]; this.ask(); } });
    canvas.addEventListener('keydown', (e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); this.flip(); this.onTurn?.(); } if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') { e.preventDefault(); this.yaw += e.key === 'ArrowLeft' ? -.25 : .25; this.ask(); } });
    this.show(id);
  }
  /** The still stands in until the medal itself is struck; the turn begins from the same pose. */
  show(id) {
    this.id = id; this.yaw = REST[0]; this.pitch = REST[1]; this.turn = null; const it = ITEMS[id], mine = () => this.live && this.id === id;
    this.c.setAttribute('aria-label', `${it.name} ${it.chip ? 'coin' : 'medal'}, ${it.finish}. Drag to turn it, press Enter to flip it.`);
    row(it, 312).then(() => mine() && this.ask()).catch(() => {});
    this.open = new Promise((ok) => strike(id, mine, () => { if (mine()) { this.c.dataset.ready = 1; this.ask(); } ok(); }, () => !this.drag && !this.turn).then(() => mine() && this.ask()).catch((e) => console.warn(e)));
  }
  flip() { const to = (Math.round(this.yaw / Math.PI) + 1) * Math.PI; if (MOTION.matches) { this.yaw = to; this.pitch = 0; return this.ask(); } this.turn = { yaw: this.yaw, pitch: this.pitch, to, start: performance.now(), ms: 615, tap: true }; this.ask(); }
  /** One look around when it comes into view, so it is plain that it turns. */
  async sway() { const id = this.id; await this.open; if (!this.live || this.id !== id || MOTION.matches || this.drag || this.turn) return; this.turn = { yaw: this.yaw - 1.1, pitch: -.16, to: -.17, start: performance.now(), ms: 1300, tap: false, rest: -.055 }; this.ask(); }
  ask() { if (!this.raf && this.live) this.raf = requestAnimationFrame((t) => { this.raf = 0; this.frame(t); }); }
  frame(now) {
    const t = this.turn;
    if (t) { const f = Math.max(0, (now - t.start) / t.ms); if (f >= 1) { this.yaw = t.to % (2 * Math.PI); this.pitch = t.rest || 0; this.turn = null; } else { const p = t.tap ? f * f * (3 - 2 * f) : 1 - Math.pow(1 - f, 3); this.yaw = t.yaw + (t.to - t.yaw) * p; this.pitch = t.pitch * (1 - p) + (t.tap ? .086 * Math.sin(Math.PI * f) : (t.rest || 0) * p); } this.ask(); }
    fit(this.c); if (!draw(this.c, this.id, this.yaw, this.pitch, this.light)) { lying(this.c, this.id, true); if (this.c.dataset.ready) { delete this.c.dataset.ready; this.show(this.id); } }
  }
  end() { this.live = false; cancelAnimationFrame(this.raf); }
}
const MOTION = matchMedia('(prefers-reduced-motion: reduce)');
function fit(c) { const b = c.getBoundingClientRect(), px = Math.round(b.width * Math.min(3, devicePixelRatio || 1)); if (px && c.width !== px) c.width = c.height = px; }
window.Medal = { CHIPS, MEDALS, ITEMS, Stage, threads, still: async (c, id) => { const small = c.clientWidth <= 60 && ITEMS[id].chip; try { await row(ITEMS[id], small ? 180 : 312); if (c.isConnected) { fit(c); if (c.width) lying(c, id, false, small); } } catch {} } };
})();
