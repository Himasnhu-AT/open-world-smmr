// Ironvale world baker. Run: node tools/worldgen/bake.mjs   (from the project root)
// Produces world/height.r32, world/splat.rgba8, world/veg.bin, world/world.json, world/catalog.json, world/preview.png
import fs from 'fs';
import path from 'path';
import { execFileSync } from 'child_process';
import { makeSimplex, makeRng, fbm, ridged, smoothstep, lerp, clamp } from './noise.mjs';
import { buildCatalog } from './catalog.mjs';

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), '../..');
const OUT = ROOT + '/world';
const SEED = 1503;
const N = 2049, CELL = 2, HALF = 2048;
const WATER = 0.0;
const t0 = Date.now();
const log = (...a) => console.log(((Date.now() - t0) / 1000).toFixed(1) + 's', ...a);

const CAT = buildCatalog(OUT + '/asset_bounds.json', OUT + '/catalog.json');
const rng = makeRng(SEED);
const rand = (a = 0, b = 1) => a + (b - a) * rng();
const pick = (arr) => arr[Math.floor(rng() * arr.length)];
const nA = makeSimplex(SEED), nB = makeSimplex(SEED + 1), nC = makeSimplex(SEED + 2), nD = makeSimplex(SEED + 3), nE = makeSimplex(SEED + 4);

// ------------------------------------------------------------------ 1. raw terrain
const H = new Float32Array(N * N);
const ID = (i, j) => j * N + i;
const WX = (i) => i * CELL - HALF;
const LAKE = { x: 250, z: 1300, r: 560 };
const CASTLE = { id: 'castle', name: 'Burg Hernstein', kind: 'castle', x: 470, z: 380, r: 46 };

// Ironvale is an island: rolling hills and soft northern uplands (no high mountains), with a ragged coastline
// shelving down into the sea all around. Inland lakes and the castle hill stay.
function rawHeight(x, z) {
  const qx = x + 190 * fbm(nA, x / 1400 + 11, z / 1400 + 3, 3);
  const qz = z + 190 * fbm(nA, x / 1400 - 7, z / 1400 + 19, 3);
  const broad = 70 * fbm(nB, qx / 2600, qz / 2600, 3);
  const hills = 38 * fbm(nB, qx / 700, qz / 700, 5) + 12 * fbm(nC, qx / 210, qz / 210, 4);
  const north = smoothstep(-200, -1300, z);
  const upland = north * 85 * smoothstep(-0.25, 0.55, fbm(nD, qx / 1100, qz / 1100, 4));
  let h = 32 + broad + hills + upland;
  // island coast: rounded-square distance with a noisy shoreline, shelving to -38 m
  const sq = Math.pow(Math.pow(Math.abs(x), 3) + Math.pow(Math.abs(z), 3), 1 / 3);
  const coastR = 1730 + 170 * fbm(nE, x / 600 + 3, z / 600 - 5, 3);
  const land = 1 - smoothstep(coastR - 280, coastR + 60, sq);
  h = lerp(-38, h, land);
  // lake basin
  const dl = Math.hypot(x - LAKE.x, (z - LAKE.z) * 1.15);
  const lr = LAKE.r * (1 + 0.22 * fbm(nE, x / 500, z / 500, 3));
  const lm = 1 - smoothstep(0.5, 1.08, dl / lr);
  h = lerp(h, -22, lm);
  // castle hill
  const dc = Math.hypot(x - CASTLE.x, z - CASTLE.z);
  h += 48 * Math.exp(-((dc / 140) ** 2));
  return h;
}
for (let j = 0; j < N; j++) for (let i = 0; i < N; i++) H[ID(i, j)] = rawHeight(WX(i), WX(j));
log('raw terrain');

// thermal-ish smoothing (only steep parts) to settle valleys
function relax(iter, talus) {
  const tmp = new Float32Array(N * N);
  for (let it = 0; it < iter; it++) {
    tmp.set(H);
    for (let j = 1; j < N - 1; j++) for (let i = 1; i < N - 1; i++) {
      const k = ID(i, j), h = tmp[k];
      const avg = (tmp[k - 1] + tmp[k + 1] + tmp[k - N] + tmp[k + N]) * 0.25;
      if (Math.abs(h - avg) > talus) H[k] = lerp(h, avg, 0.35);
    }
  }
}
relax(8, 1.2);

function hAt(x, z) {
  const fx = clamp((x + HALF) / CELL, 0, N - 1.001), fz = clamp((z + HALF) / CELL, 0, N - 1.001);
  const i = Math.floor(fx), j = Math.floor(fz), tx = fx - i, tz = fz - j;
  const a = H[ID(i, j)], b = H[ID(i + 1, j)], c = H[ID(i, j + 1)], d = H[ID(i + 1, j + 1)];
  return lerp(lerp(a, b, tx), lerp(c, d, tx), tz);
}
function slopeAt(x, z) {
  const e = 2;
  const dx = (hAt(x + e, z) - hAt(x - e, z)) / (2 * e), dz = (hAt(x, z + e) - hAt(x, z - e)) / (2 * e);
  return Math.hypot(dx, dz);
}
// apply fn(i,j,x,z,k) to cells in a world-space box
function forBox(x0, z0, x1, z1, fn) {
  const i0 = clamp(Math.floor((x0 + HALF) / CELL), 0, N - 1), i1 = clamp(Math.ceil((x1 + HALF) / CELL), 0, N - 1);
  const j0 = clamp(Math.floor((z0 + HALF) / CELL), 0, N - 1), j1 = clamp(Math.ceil((z1 + HALF) / CELL), 0, N - 1);
  for (let j = j0; j <= j1; j++) for (let i = i0; i <= i1; i++) fn(i, j, WX(i), WX(j), ID(i, j));
}

// ------------------------------------------------------------------ 2. settlements
const SETTLEMENTS = [
  { id: 'hernsberg', name: 'Hernsberg', kind: 'city', x: 150, z: 640, r: 175 },
  { id: 'velmark', name: 'Velmark', kind: 'town', x: -1050, z: 250, r: 118 },
  { id: 'ostbruck', name: 'Ostbruck', kind: 'town', x: 1100, z: -100, r: 118 },
  { id: 'dornfeld', name: 'Dornfeld', kind: 'village', x: -250, z: 0, r: 70 },
  { id: 'ambach', name: 'Ambach', kind: 'village', x: -700, z: -650, r: 70 },
  { id: 'kiefer', name: 'Kieferbach', kind: 'village', x: 700, z: -700, r: 70 },
  { id: 'hochwald', name: 'Hochwald', kind: 'village', x: -100, z: -1150, r: 62 },
  { id: 'sankt_odil', name: 'Sankt Odil', kind: 'village', x: -1150, z: 1050, r: 68 },
  { id: 'lindau', name: 'Lindau', kind: 'village', x: 1250, z: 850, r: 68 },
];
// refine each site to the flattest dry spot near its anchor
for (const S of SETTLEMENTS) {
  let best = null;
  for (let dz = -140; dz <= 140; dz += 14) for (let dx = -140; dx <= 140; dx += 14) {
    const x = S.x + dx, z = S.z + dz; let mn = 1e9, mx = -1e9, sum = 0, n = 0;
    for (let a = 0; a < 16; a++) for (const rr of [0.25, 0.55, 0.85]) {
      const h = hAt(x + Math.cos(a / 16 * Math.PI * 2) * S.r * rr, z + Math.sin(a / 16 * Math.PI * 2) * S.r * rr);
      mn = Math.min(mn, h); mx = Math.max(mx, h); sum += h; n++;
    }
    if (mn < 6) continue;
    const score = (mx - mn) + Math.hypot(dx, dz) * 0.06;
    if (!best || score < best.score) best = { x, z, score, avg: sum / n };
  }
  if (best) { S.x = best.x; S.z = best.z; }
}
const ALL_SITES = [...SETTLEMENTS, CASTLE];
// flatten pads (keep a little natural undulation)
function flattenPad(S, keep, outer) {
  let sum = 0, n = 0;
  forBox(S.x - S.r * 0.6, S.z - S.r * 0.6, S.x + S.r * 0.6, S.z + S.r * 0.6, (i, j, x, z, k) => { if (Math.hypot(x - S.x, z - S.z) < S.r * 0.6) { sum += H[k]; n++; } });
  const target = Math.max(7, sum / n);
  S.y = target;
  forBox(S.x - S.r * outer, S.z - S.r * outer, S.x + S.r * outer, S.z + S.r * outer, (i, j, x, z, k) => {
    const d = Math.hypot(x - S.x, z - S.z);
    const w = 1 - smoothstep(S.r * 0.85, S.r * outer, d);
    if (w > 0) H[k] = lerp(H[k], target + (H[k] - target) * keep, w);
  });
}
for (const S of SETTLEMENTS) flattenPad(S, S.kind === 'city' ? 0.18 : 0.28, 1.45);
flattenPad(CASTLE, 0.0, 1.7);
log('settlements', SETTLEMENTS.map(s => s.id + '@' + s.x + ',' + s.z + ' y' + s.y.toFixed(0)).join(' '));

// ------------------------------------------------------------------ 3. roads (A* on an 8 m grid)
const G = 8, GN = 4096 / G + 1;
const GID = (i, j) => j * GN + i;
const onRoad = new Uint8Array(GN * GN);
const gh = (i, j) => hAt(i * G - HALF, j * G - HALF);
const GH = new Float32Array(GN * GN);
for (let j = 0; j < GN; j++) for (let i = 0; i < GN; i++) GH[GID(i, j)] = gh(i, j);
const DIRS = [[1, 0], [1, 1], [0, 1], [-1, 1], [-1, 0], [-1, -1], [0, -1], [1, -1], [2, 1], [1, 2], [-1, 2], [-2, 1], [-2, -1], [-1, -2], [1, -2], [2, -1]];
function astar(si, sj, ti, tj) {
  const total = GN * GN; const g = new Float64Array(total).fill(Infinity); const from = new Int32Array(total).fill(-1);
  const closed = new Uint8Array(total);
  const heap = []; const push = (k, f) => { heap.push([f, k]); let c = heap.length - 1; while (c > 0) { const p = (c - 1) >> 1; if (heap[p][0] <= heap[c][0]) break; [heap[p], heap[c]] = [heap[c], heap[p]]; c = p; } };
  const pop = () => { const top = heap[0]; const last = heap.pop(); if (heap.length) { heap[0] = last; let c = 0; for (;;) { const l = 2 * c + 1, r = l + 1; let m = c; if (l < heap.length && heap[l][0] < heap[m][0]) m = l; if (r < heap.length && heap[r][0] < heap[m][0]) m = r; if (m === c) break; [heap[m], heap[c]] = [heap[c], heap[m]]; c = m; } } return top; };
  const s = GID(si, sj), t = GID(ti, tj); g[s] = 0; push(s, 0);
  while (heap.length) {
    const [, k] = pop(); if (closed[k]) continue; closed[k] = 1; if (k === t) break;
    const i = k % GN, j = (k / GN) | 0;
    for (const [di, dj] of DIRS) {
      const ni = i + di, nj = j + dj; if (ni < 2 || nj < 2 || ni >= GN - 2 || nj >= GN - 2) continue;
      const nk = GID(ni, nj); if (closed[nk]) continue;
      const x = ni * G - HALF, z = nj * G - HALF;
      if (Math.max(Math.abs(x), Math.abs(z)) > 1880) continue;
      const h1 = GH[k], h2 = GH[nk]; if (h2 < WATER + 2.5) continue;
      const d = Math.hypot(di, dj) * G; const sl = Math.abs(h2 - h1) / d;
      let c = d * (1 + 32 * sl * sl);
      if (sl > 0.13) c += d * (sl - 0.13) * 450;
      if (onRoad[k] && onRoad[nk]) c *= 0.4;
      const ng = g[k] + c;
      if (ng < g[nk]) { g[nk] = ng; from[nk] = k; push(nk, ng + Math.hypot(ni - ti, nj - tj) * G * 0.9); }
    }
  }
  const path = []; let k = t; if (from[k] < 0 && k !== s) return null;
  while (k >= 0) { path.push([(k % GN) * G - HALF, ((k / GN) | 0) * G - HALF]); if (k === s) break; k = from[k]; }
  return path.reverse();
}
const siteById = Object.fromEntries(ALL_SITES.map(s => [s.id, s]));
const ROAD_DEFS = [
  ['hernsberg', 'dornfeld', 6.5], ['hernsberg', 'velmark', 6.5], ['hernsberg', 'ostbruck', 6.5], ['hernsberg', 'castle', 5],
  ['dornfeld', 'ambach', 4.5], ['ambach', 'velmark', 4.5], ['dornfeld', 'ostbruck', 5], ['ostbruck', 'kiefer', 4.5],
  ['ambach', 'hochwald', 4], ['kiefer', 'hochwald', 4], ['velmark', 'sankt_odil', 4.5], ['sankt_odil', 'hernsberg', 4.5],
  ['ostbruck', 'lindau', 4.5], ['lindau', 'hernsberg', 4.5],
];
function chaikin(pts, it) { for (let n = 0; n < it; n++) { const o = [pts[0]]; for (let i = 0; i < pts.length - 1; i++) { const a = pts[i], b = pts[i + 1]; o.push([a[0] * 0.75 + b[0] * 0.25, a[1] * 0.75 + b[1] * 0.25], [a[0] * 0.25 + b[0] * 0.75, a[1] * 0.25 + b[1] * 0.75]); } o.push(pts[pts.length - 1]); pts = o; } return pts; }
function resample(pts, step) { const o = [pts[0]]; let acc = 0; for (let i = 1; i < pts.length; i++) { let a = o[o.length - 1]; const b = pts[i]; let d = Math.hypot(b[0] - a[0], b[1] - a[1]); while (acc + d >= step) { const t = (step - acc) / d; const p = [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]; o.push(p); a = p; d = Math.hypot(b[0] - a[0], b[1] - a[1]); acc = 0; } acc += d; } const last = pts[pts.length - 1]; if (Math.hypot(last[0] - o[o.length - 1][0], last[1] - o[o.length - 1][1]) > step * 0.3) o.push(last); return o; }
const ROADS = [];
for (const [a, b, w] of ROAD_DEFS) {
  const A = siteById[a], B = siteById[b];
  const toG = (v) => Math.round((v + HALF) / G);
  const p = astar(toG(A.x), toG(A.z), toG(B.x), toG(B.z));
  if (!p) { log('ROAD FAILED', a, b); continue; }
  for (const [x, z] of p) { const i = toG(x), j = toG(z); for (let dj = -1; dj <= 1; dj++) for (let di = -1; di <= 1; di++) onRoad[GID(i + di, j + dj)] = 1; }
  let pts = resample(chaikin(p, 3), 4);
  // heights: terrain, smoothed, grade-limited
  let hs = pts.map(([x, z]) => Math.max(hAt(x, z), WATER + 1.5));
  for (let pass = 0; pass < 4; pass++) { const o = hs.slice(); for (let i = 1; i < hs.length - 1; i++) { let s = 0, n = 0; for (let k = -6; k <= 6; k++) { const q = clamp(i + k, 0, hs.length - 1); s += hs[q]; n++; } o[i] = s / n; } hs = o; }
  const grade = 0.11, step = 4;
  for (let i = 1; i < hs.length; i++) hs[i] = clamp(hs[i], hs[i - 1] - grade * step, hs[i - 1] + grade * step);
  for (let i = hs.length - 2; i >= 0; i--) hs[i] = clamp(hs[i], hs[i + 1] - grade * step, hs[i + 1] + grade * step);
  ROADS.push({ a, b, w, pts: pts.map(([x, z], i) => [+x.toFixed(2), +hs[i].toFixed(2), +z.toFixed(2)]) });
}
// ------------------------------------------------------------------ 3b. town grids
// City and towns get a street grid aligned with their main road: long streets between rows of blocks, cross streets
// between columns, a back alley through every block plus a mid-block passage; the centre block is the market square,
// the next one along the axis is the church block. The city also gets a ring lane inside its wall.
const STREETS = []; // {site, w, kind: 1 cobble street | 2 alley | 3 dirt street, pts}
const GRIDS = {};
function polyPts(a, b, step = 6) { const L = Math.hypot(b[0] - a[0], b[1] - a[1]); const n = Math.max(1, Math.ceil(L / step)); const out = []; for (let i = 0; i <= n; i++) { const t = i / n; const x = a[0] + (b[0] - a[0]) * t, z = a[1] + (b[1] - a[1]) * t; out.push([+x.toFixed(2), +hAt(x, z).toFixed(2), +z.toFixed(2)]); } return out; }
function addStreet(S, a, b, w, kind) { STREETS.push({ site: S.id, w, kind, pts: polyPts(a, b) }); }
for (const S of SETTLEMENTS) {
  if (S.kind === 'village') continue;
  const city = S.kind === 'city';
  const cfg = city ? { L: 46, D: 31, SU: 6, SV: 7.5, alley: 3, mid: 2.6, lim: S.r - 24, ring: S.r - 13 } : { L: 40, D: 27, SU: 5, SV: 6.5, alley: 2.6, mid: 2.4, lim: S.r * 0.8, ring: S.r * 0.8 + 9 };
  let a = 0;
  const R0 = ROADS.find(R => R.a === S.id || R.b === S.id);
  if (R0) { const pts = R0.a === S.id ? R0.pts : [...R0.pts].reverse(); const p = pts.find(q => Math.hypot(q[0] - S.x, q[2] - S.z) > S.r * 0.8) || pts[pts.length - 1]; a = Math.atan2(p[0] - S.x, p[2] - S.z); }
  const u = [Math.sin(a), Math.cos(a)], v = [Math.cos(a), -Math.sin(a)];
  const P = (du, dv) => [S.x + u[0] * du + v[0] * dv, S.z + u[1] * du + v[1] * dv];
  const pu = cfg.L + cfg.SU, pv = cfg.D + cfg.SV;
  const n = Math.ceil(cfg.ring / Math.min(pu, pv)) + 1;
  const blocks = [];
  for (let i = -n; i <= n; i++) for (let j = -n; j <= n; j++) {
    const cu = i * pu, cv = j * pv;
    if (![[-1, -1], [1, -1], [1, 1], [-1, 1]].every(([s, t]) => Math.hypot(cu + s * cfg.L / 2, cv + t * cfg.D / 2) < cfg.lim)) continue;
    blocks.push({ i, j, cu, cv, plaza: i === 0 && j === 0, church: i === 1 && j === 0 });
  }
  for (let j = -n - 1; j <= n; j++) { const dv = (j + 0.5) * pv; if (Math.abs(dv) >= cfg.ring) continue; const X = Math.sqrt(cfg.ring ** 2 - dv ** 2); addStreet(S, P(-X, dv), P(X, dv), cfg.SV, city ? 1 : 3); }
  for (let i = -n - 1; i <= n; i++) { const du = (i + 0.5) * pu; if (Math.abs(du) >= cfg.ring) continue; const X = Math.sqrt(cfg.ring ** 2 - du ** 2); addStreet(S, P(du, -X), P(du, X), cfg.SU, city ? 1 : 3); }
  if (city) { const ringPts = []; for (let k = 0; k <= 96; k++) { const t = k / 96 * Math.PI * 2; const x = S.x + Math.sin(t) * cfg.ring, z = S.z + Math.cos(t) * cfg.ring; ringPts.push([+x.toFixed(2), +hAt(x, z).toFixed(2), +z.toFixed(2)]); } STREETS.push({ site: S.id, w: 5, kind: 1, pts: ringPts }); }
  for (const b of blocks) { if (b.plaza || b.church) continue; addStreet(S, P(b.cu - cfg.L / 2, b.cv), P(b.cu + cfg.L / 2, b.cv), cfg.alley, 2); addStreet(S, P(b.cu, b.cv - cfg.D / 2), P(b.cu, b.cv + cfg.D / 2), cfg.mid, 2); }
  GRIDS[S.id] = { u, v, P, cfg, blocks, a };
}
// Roads stop at the edge of a gridded town and join the nearest street.
for (const R of ROADS) {
  for (const end of ['a', 'b']) {
    const G = GRIDS[R[end]]; if (!G) continue; const S = siteById[R[end]];
    let pts = end === 'a' ? [...R.pts].reverse() : R.pts.slice();
    const k = pts.findIndex(p => Math.hypot(p[0] - S.x, p[2] - S.z) < G.cfg.ring + 2);
    if (k < 1) continue;
    pts = pts.slice(0, k);
    const last = pts[pts.length - 1]; let best = null, bd = 1e9;
    for (const st of STREETS) if (st.site === S.id && st.kind !== 2) for (const q of st.pts) { const d = Math.hypot(q[0] - last[0], q[2] - last[2]); if (d < bd) { bd = d; best = q; } }
    if (best && bd < 60) pts = pts.concat(polyPts([last[0], last[2]], [best[0], best[2]], 4).slice(1));
    R.pts = end === 'a' ? pts.reverse() : pts;
  }
}
log('grids', Object.keys(GRIDS).map(k => k + ':' + GRIDS[k].blocks.length + ' blocks').join(' '), 'streets', STREETS.length);
log('roads', ROADS.length, 'total km', (ROADS.reduce((s, r) => s + r.pts.length * 4, 0) / 1000).toFixed(1));

// distance field to roads
const RD = new Float32Array(N * N).fill(1e9), RH = new Float32Array(N * N), RW = new Float32Array(N * N), RK = new Uint8Array(N * N);
for (const R of [...ROADS, ...STREETS]) {
  const half = R.w / 2, reach = half + 34;
  for (let s = 0; s < R.pts.length - 1; s++) {
    const [ax, ay, az] = R.pts[s], [bx, by, bz] = R.pts[s + 1];
    const vx = bx - ax, vz = bz - az, L2 = vx * vx + vz * vz || 1;
    forBox(Math.min(ax, bx) - reach, Math.min(az, bz) - reach, Math.max(ax, bx) + reach, Math.max(az, bz) + reach, (i, j, x, z, k) => {
      const t = clamp(((x - ax) * vx + (z - az) * vz) / L2, 0, 1);
      const d = Math.hypot(x - (ax + vx * t), z - (az + vz * t));
      if (d < RD[k]) { RD[k] = d; RH[k] = ay + (by - ay) * t; RW[k] = half; RK[k] = R.kind || 0; }
    });
  }
}
// carve roads into terrain with embankment shoulders
for (let k = 0; k < N * N; k++) {
  const d = RD[k]; if (d > 40) continue;
  const core = RW[k] + 0.8; const delta = H[k] - RH[k];
  const shoulder = 7 + Math.min(24, Math.abs(delta) * 1.3);
  if (d <= core) H[k] = RH[k] - 0.06;
  else if (d < core + shoulder) H[k] = lerp(RH[k], H[k], smoothstep(core, core + shoulder, d));
}
const roadDist = (x, z) => { const i = clamp(Math.round((x + HALF) / CELL), 0, N - 1), j = clamp(Math.round((z + HALF) / CELL), 0, N - 1); return RD[ID(i, j)] - RW[ID(i, j)]; };
log('roads carved');

// ------------------------------------------------------------------ 4. settlement layouts
const BUILDINGS = [], WALLS = [], PROPS = [], FENCES = [], FIELDS = [], HORSES = [];
const rects = []; // occupied OBBs {x,z,yaw,hw,hd}
function obbOverlap(a, b) {
  const axes = [a.yaw, a.yaw + Math.PI / 2, b.yaw, b.yaw + Math.PI / 2];
  for (const ang of axes) {
    const ax = Math.sin(ang), az = Math.cos(ang);
    const proj = (r) => { const c = r.x * ax + r.z * az; const ex = Math.abs(Math.sin(r.yaw) * ax + Math.cos(r.yaw) * az) * r.hd + Math.abs(Math.cos(r.yaw) * ax - Math.sin(r.yaw) * az) * r.hw; return [c - ex, c + ex]; };
    const [a0, a1] = proj(a), [b0, b1] = proj(b); if (a1 < b0 || b1 < a0) return false;
  }
  return true;
}
function corners(r) { const c = Math.cos(r.yaw), s = Math.sin(r.yaw); const out = []; for (const [u, v] of [[-1, -1], [1, -1], [1, 1], [-1, 1], [0, 0]]) { const lx = u * r.hw, lz = v * r.hd; out.push([r.x + lx * c + lz * s, r.z - lx * s + lz * c]); } return out; }
function footprintOk(r, roadClear = 1.6, maxStep = 4.5) {
  for (const o of rects) if (obbOverlap(r, o)) return false;
  let mn = 1e9, mx = -1e9;
  for (const [x, z] of corners(r)) { if (roadDist(x, z) < roadClear) return false; const h = hAt(x, z); if (h < WATER + 1.5) return false; mn = Math.min(mn, h); mx = Math.max(mx, h); }
  // also sample edge midpoints vs road
  return mx - mn < maxStep;
}
function levelFootprint(r, margin = 4) {
  const cs = corners(r); let sum = 0; for (const [x, z] of cs) sum += hAt(x, z); const base = sum / cs.length;
  const reach = Math.max(r.hw, r.hd) + margin + 2;
  forBox(r.x - reach, r.z - reach, r.x + reach, r.z + reach, (i, j, x, z, k) => {
    const c = Math.cos(r.yaw), s = Math.sin(r.yaw); const dx = x - r.x, dz = z - r.z;
    const lx = dx * c - dz * s, lz = dx * s + dz * c;
    const ox = Math.max(0, Math.abs(lx) - r.hw), oz = Math.max(0, Math.abs(lz) - r.hd); const out = Math.hypot(ox, oz);
    const w = 1 - smoothstep(0, margin, out);
    if (w > 0 && RD[k] - RW[k] > 1.0) H[k] = lerp(H[k], base, w);
  });
  return base;
}
function addBuilding(m, x, z, yaw, S, extra = {}) {
  const c = CAT[m]; const r = extra.grid ? { x, z, yaw, hw: c.w / 2 + 0.1, hd: c.d / 2 + 0.1 } : { x, z, yaw, hw: c.w / 2 + 1.2, hd: c.d / 2 + 1.2 };
  if (!extra.grid && !footprintOk(r, extra.roadClear ?? 1.6, extra.maxStep ?? 4.5)) return null;
  if (extra.grid && hAt(x, z) < WATER + 1.5) return null;
  rects.push(r);
  const base = levelFootprint(r, extra.grid ? 1.5 : 4);
  const b = { m, x: +x.toFixed(2), y: +(base - 0.12).toFixed(2), z: +z.toFixed(2), r: +(yaw + c.front).toFixed(3), s: 1, site: S?.id };
  BUILDINGS.push(b);
  // door point in front (+Z local)
  b.door = [+(x + Math.sin(yaw) * (c.d / 2 + 2)).toFixed(2), +(z + Math.cos(yaw) * (c.d / 2 + 2)).toFixed(2)];
  return b;
}
function addProp(m, x, z, yaw, s = 1, list = PROPS) { const c = CAT[m]; const p = { m, x: +x.toFixed(2), y: +hAt(x, z).toFixed(2), z: +z.toFixed(2), r: +(yaw + (c?.front || 0)).toFixed(3), s }; list.push(p); return p; }
function weighted(table, counts) { const items = Object.entries(table).filter(([m, [w, max]]) => !max || (counts[m] || 0) < max); let tot = items.reduce((s, [, [w]]) => s + w, 0); let r = rng() * tot; for (const [m, [w]] of items) { r -= w; if (r <= 0) return m; } return items[0][0]; }
const MIX = {
  city: { 'buildings/house_corner': [3], 'buildings/house_long_hall': [3], 'buildings/house_twin_gable': [3], 'buildings/house_tower': [2], 'buildings/tudor_stone_house': [3], 'buildings/tavern': [1, 2], 'buildings/blacksmith': [1, 2], 'buildings/stone_cottage': [1] },
  town: { 'buildings/house_corner': [2], 'buildings/house_long_hall': [2], 'buildings/house_twin_gable': [2], 'buildings/house_tower': [1], 'buildings/tudor_stone_house': [2], 'buildings/tavern': [1, 1], 'buildings/blacksmith': [1, 1], 'buildings/stone_cottage': [2] },
  village: { 'buildings/stone_cottage': [3], 'buildings/house_long_hall': [2], 'buildings/house_corner': [2], 'buildings/blacksmith': [1, 1], 'buildings/tudor_stone_house': [2], 'buildings/house_twin_gable': [1] },
};
const TARGET = { city: 95, town: 28, village: 11 };
const PLAZA = { city: 30, town: 20, village: 13 };
function layoutGrid(S, G, counts, place) {
  const { u, v, P, cfg } = G;
  const rowDepth = (cfg.D - cfg.alley) / 2;
  const pool = S.kind === 'city'
    ? ['buildings/house_corner', 'buildings/house_long_hall', 'buildings/house_twin_gable', 'buildings/house_tower', 'buildings/tudor_stone_house', 'buildings/house_corner', 'buildings/house_twin_gable']
    : ['buildings/house_corner', 'buildings/house_long_hall', 'buildings/house_twin_gable', 'buildings/tudor_stone_house', 'buildings/stone_cottage', 'buildings/house_tower'];
  for (const b of G.blocks) {
    if (b.plaza) continue;
    if (b.church) { const cm = S.kind === 'city' ? 'buildings/church_florentine' : 'buildings/church_romanesque'; const c = P(b.cu, b.cv); place(cm, c[0], c[1], Math.atan2(-u[0], -u[1]), { grid: true }); continue; }
    const nearPlaza = Math.abs(b.i) + Math.abs(b.j) === 1;
    for (const s of [-1, 1]) {
      const yaw = Math.atan2(v[0] * s, v[1] * s);           // front (+Z) faces the street on this side
      for (const [from, to] of [[b.cu - cfg.L / 2, b.cu - cfg.mid / 2], [b.cu + cfg.mid / 2, b.cu + cfg.L / 2]]) {
        let cur = from + 0.2;
        for (let guard = 0; guard < 8; guard++) {
          const room = to - cur;
          let cands = pool.filter(m => CAT[m].w <= room && CAT[m].d <= rowDepth + 0.3);
          if (nearPlaza) { const sp = ['buildings/tavern', 'buildings/blacksmith'].filter(m => (counts[m] || 0) < (S.kind === 'city' ? 2 : 1) && CAT[m].w <= room && CAT[m].d <= rowDepth + 0.8); if (sp.length && rng() < 0.5) cands = sp; }
          if (!cands.length) break;
          const m = pick(cands); const c = CAT[m];
          const p = P(cur + c.w / 2, b.cv + s * (cfg.D / 2 - c.d / 2 - 0.3));
          place(m, p[0], p[1], yaw, { grid: true });
          cur += c.w + rand(0.1, 0.7);
        }
      }
    }
  }
}
const roadsNear = (S, rad) => ROADS.filter(R => R.pts.some(p => Math.hypot(p[0] - S.x, p[2] - S.z) < rad));

for (const S of SETTLEMENTS) {
  const counts = {}; const pr = PLAZA[S.kind]; S.plaza = pr; S.pois = []; S.buildings = [];
  // reserve plaza
  rects.push({ x: S.x, z: S.z, yaw: 0, hw: pr, hd: pr });
  const place = (m, x, z, yaw, opts) => { const b = addBuilding(m, x, z, yaw, S, opts); if (b) { counts[m] = (counts[m] || 0) + 1; S.buildings.push(b); } return b; };
  const G = GRIDS[S.id];
  if (G) layoutGrid(S, G, counts, place);
  // church on the village green
  if (!G && S.id === 'sankt_odil') {
    const cm = S.kind === 'city' ? 'buildings/church_florentine' : 'buildings/church_romanesque';
    for (let a = 0; a < 24; a++) { const ang = rand(0, Math.PI * 2); const c = CAT[cm]; const rr = pr + c.d / 2 + 4; const x = S.x + Math.sin(ang) * rr, z = S.z + Math.cos(ang) * rr; if (place(cm, x, z, ang + Math.PI, { maxStep: 6 })) break; }
  }
  // frontage along roads (villages)
  const halfR = S.r;
  for (const R of (G ? [] : roadsNear(S, S.r))) {
    let acc = rand(0, 8);
    for (let i = 1; i < R.pts.length - 1; i++) {
      const [x, , z] = R.pts[i]; const d = Math.hypot(x - S.x, z - S.z); if (d < pr + 6 || d > halfR) continue;
      acc += 4; if (acc < 15) continue; acc = rand(-1, 1);
      const tx = R.pts[i + 1][0] - R.pts[i - 1][0], tz = R.pts[i + 1][2] - R.pts[i - 1][2]; const tl = Math.hypot(tx, tz); const nx = tz / tl, nz = -tx / tl;
      for (const side of [-1, 1]) {
        if (rng() < 0.12) continue;
        const m = weighted(MIX[S.kind], counts); const c = CAT[m]; const off = R.w / 2 + 3 + c.d / 2;
        const bx = x + nx * side * off, bz = z + nz * side * off; if (Math.hypot(bx - S.x, bz - S.z) > halfR) continue;
        place(m, bx, bz, Math.atan2(-nx * side, -nz * side));
      }
    }
  }
  // ring around the village green
  for (let a = 0; a < (G ? 0 : 12); a++) { const ang = a / 14 * Math.PI * 2 + rand(-0.1, 0.1); const m = weighted(MIX[S.kind], counts); const c = CAT[m]; const rr = pr + c.d / 2 + 5; place(m, S.x + Math.sin(ang) * rr, S.z + Math.cos(ang) * rr, ang + Math.PI); }
  // (no random fill: towns use the grid, villages stay on their roads and green)
  for (let tries = 0; tries < 0; tries++) {
    const ang = rand(0, Math.PI * 2), rr = Math.sqrt(rng()) * halfR; const x = S.x + Math.sin(ang) * rr, z = S.z + Math.cos(ang) * rr;
    // face nearest road point or centre
    let best = null, bd = 1e9; for (const R of roadsNear(S, S.r + 20)) for (const p of R.pts) { const d = Math.hypot(p[0] - x, p[2] - z); if (d < bd) { bd = d; best = p; } }
    const fx = (bd < 45 ? best[0] : S.x) - x, fz = (bd < 45 ? best[2] : S.z) - z;
    place(weighted(MIX[S.kind], counts), x, z, Math.atan2(fx, fz));
  }
  // plaza dressing
  const yc = hAt(S.x, S.z);
  if (S.kind === 'city') addProp('castle/gothic_statue', S.x, S.z, rand(0, 6));
  else addProp('props/well', S.x, S.z, rand(0, 6));
  S.pois.push([S.x + 3, S.z + 3]);
  if (S.kind !== 'village') {
    const ns = S.kind === 'city' ? 8 : 4;
    for (let k = 0; k < ns; k++) { const ang = k / ns * Math.PI * 2 + 0.3; const rr = G ? Math.min(G.cfg.D / 2 - 2, pr - 6) : pr - 6; const x = S.x + Math.sin(ang) * rr, z = S.z + Math.cos(ang) * rr; addProp('props/market_stall', x, z, ang + Math.PI); S.pois.push([S.x + Math.sin(ang) * (rr - 3), S.z + Math.cos(ang) * (rr - 3)]); }
    for (let k = 0; k < 4; k++) { const ang = k / 4 * Math.PI * 2 + Math.PI / 4; addProp('props/lantern_post', S.x + Math.sin(ang) * (pr - 1), S.z + Math.cos(ang) * (pr - 1), ang); }
  } else {
    addProp('props/campfire', S.x + 7, S.z - 5, 0); S.pois.push([S.x + 5, S.z - 3]);
    addProp('props/spinning_wheel', S.x - 6, S.z + 4, rand(0, 6));
  }
  for (const b of S.buildings) {
    S.pois.push(b.door);
    if (/tavern|blacksmith/.test(b.m)) for (let k = 0; k < 3; k++) addProp(pick(['props/barrel', 'props/wine_barrel']), b.door[0] + rand(-2.5, 2.5), b.door[1] + rand(-2.5, 2.5), rand(0, 6));
    else if (rng() < 0.3) addProp(pick(['props/barrel', 'props/bucket']), b.door[0] + rand(-2, 2), b.door[1] + rand(-2, 2), rand(0, 6));
  }
  // wagon near plaza edge
  addProp('props/covered_wagon', S.x + Math.sin(1.2) * (pr + 2), S.z + Math.cos(1.2) * (pr + 2), rand(0, 6));
  // horses at the edge of town
  const hn = S.kind === 'city' ? 3 : S.kind === 'town' ? 2 : 1;
  for (let k = 0; k < hn; k++) { const ang = rand(0, 6.28); const rr = S.r * 0.9 + 10; HORSES.push({ x: +(S.x + Math.sin(ang) * rr).toFixed(1), z: +(S.z + Math.cos(ang) * rr).toFixed(1), r: +rand(0, 6.28).toFixed(2) }); }
  S.y = +hAt(S.x, S.z).toFixed(2);
}
log('buildings', BUILDINGS.length, SETTLEMENTS.map(s => s.id + ':' + s.buildings.length).join(' '));

// city walls + gates
function wallRing(S, R, towersEvery, sink) {
  const L = 14.56; const Nseg = Math.max(8, Math.round(Math.PI * 2 * R / L)); const Rr = L / (2 * Math.sin(Math.PI / Nseg));
  // gate angles where roads cross the ring
  const gates = [];
  for (const Rd of ROADS) { if (Rd.a !== S.id && Rd.b !== S.id) continue; for (let i = 1; i < Rd.pts.length; i++) { const d0 = Math.hypot(Rd.pts[i - 1][0] - S.x, Rd.pts[i - 1][2] - S.z), d1 = Math.hypot(Rd.pts[i][0] - S.x, Rd.pts[i][2] - S.z); if ((d0 - Rr) * (d1 - Rr) <= 0) { gates.push(Math.atan2(Rd.pts[i][0] - S.x, Rd.pts[i][2] - S.z)); break; } } }
  S.gates = [];
  for (let k = 0; k < Nseg; k++) {
    const a0 = k / Nseg * Math.PI * 2, a1 = (k + 1) / Nseg * Math.PI * 2, am = (a0 + a1) / 2;
    const p0 = [S.x + Math.sin(a0) * Rr, S.z + Math.cos(a0) * Rr], p1 = [S.x + Math.sin(a1) * Rr, S.z + Math.cos(a1) * Rr];
    const isGate = gates.some(g => Math.abs(Math.atan2(Math.sin(g - am), Math.cos(g - am))) < Math.PI / Nseg * 1.05);
    const dx = p1[0] - p0[0], dz = p1[1] - p0[1]; const yaw = Math.atan2(dx, dz);
    const y = Math.min(hAt(p0[0], p0[1]), hAt(p1[0], p1[1]), hAt((p0[0] + p1[0]) / 2, (p0[1] + p1[1]) / 2)) - sink;
    if (isGate) {
      S.gates.push([(p0[0] + p1[0]) / 2, (p0[1] + p1[1]) / 2]);
      for (const p of [p0, p1]) WALLS.push({ m: 'castle/tower_round', x: +p[0].toFixed(2), y: +(hAt(p[0], p[1]) - 1.2).toFixed(2), z: +p[1].toFixed(2), r: 0, s: 1 });
      addProp('props/lantern_post', (p0[0] + p1[0]) / 2 + Math.sin(am) * 6 + Math.cos(am) * 4, (p0[1] + p1[1]) / 2 + Math.cos(am) * 6 - Math.sin(am) * 4, yaw);
      continue;
    }
    const thick = 4.17; const ox = Math.cos(yaw) * -thick / 2, oz = -Math.sin(yaw) * -thick / 2;
    WALLS.push({ m: rng() < 0.5 ? 'castle/wall_thick' : 'castle/wall_thick_loopholes', x: +(p0[0] + ox).toFixed(2), y: +y.toFixed(2), z: +(p0[1] + oz).toFixed(2), r: +yaw.toFixed(4), s: 1 });
    if (k % towersEvery === 0) WALLS.push({ m: 'castle/tower_round', x: +p0[0].toFixed(2), y: +(hAt(p0[0], p0[1]) - 1.2).toFixed(2), z: +p0[1].toFixed(2), r: 0, s: 1 });
  }
}
const CITY = siteById.hernsberg;
wallRing(CITY, CITY.r - 4, 5, 1.6);
// castle: small ring of walls + keep
wallRing(CASTLE, 34, 2, 1.0);
{
  const S = CASTLE; S.pois = [[S.x, S.z]]; S.buildings = [];
  const keep = addBuilding('buildings/house_tower', S.x - 6, S.z - 4, rand(0, 6), S, { maxStep: 8 }); if (keep) S.buildings.push(keep);
  const hall = addBuilding('buildings/house_long_hall', S.x + 10, S.z + 9, rand(0, 6), S, { maxStep: 8 }); if (hall) S.buildings.push(hall);
  addProp('props/well', S.x + 8, S.z - 10, 0);
  S.y = +hAt(S.x, S.z).toFixed(2);
}
log('walls', WALLS.length);

// ------------------------------------------------------------------ 5. farmland belts (+ fence lines, hedgerows)
// Land use follows distance from each settlement: a belt of long strip fields and fenced pastures around it,
// a ~260 m transition of meadows and hedgerows, then forest. farmR is where the farmland belt ends.
const FARM_R = { city: 620, town: 420, village: 280, castle: 90 };
for (const S of ALL_SITES) S.farmR = FARM_R[S.kind];
const farmDist = (x, z) => { let m = 1e9; for (const S of ALL_SITES) m = Math.min(m, Math.hypot(x - S.x, z - S.z) - S.farmR); return m; };
const fieldRects = [];
const HEDGES = [];
const REJ = { town: 0, far: 0, other: 0, water: 0, road: 0, slope: 0, building: 0, taken: 0 };
const FG = 8, FGN = 4096 / FG;
const fieldMask = new Uint8Array(FGN * FGN);   // 0 none, 1 crop field, 2 pasture
const fmAt = (x, z) => { const i = Math.floor((x + HALF) / FG), j = Math.floor((z + HALF) / FG); return (i < 0 || j < 0 || i >= FGN || j >= FGN) ? 0 : fieldMask[j * FGN + i]; };
function rectCells(r, pad, fn) {
  const reach = Math.max(r.hw, r.hd) + pad; const c = Math.cos(r.yaw), s = Math.sin(r.yaw);
  for (let z = r.z - reach; z <= r.z + reach; z += FG) for (let x = r.x - reach; x <= r.x + reach; x += FG) {
    const dx = x - r.x, dz = z - r.z; const lx = dx * c - dz * s, lz = dx * s + dz * c;
    if (Math.abs(lx) <= r.hw + pad && Math.abs(lz) <= r.hd + pad) { const i = Math.floor((x + HALF) / FG), j = Math.floor((z + HALF) / FG); if (i >= 0 && j >= 0 && i < FGN && j < FGN) fn(j * FGN + i); }
  }
}
const FIELD_KINDS = [['plowed', 0.24], ['wheat', 0.32], ['green', 0.2], ['pasture', 0.24]];
const pickKind = () => { let r = rng(); for (const [k, w] of FIELD_KINDS) { r -= w; if (r <= 0) return k; } return 'wheat'; };
function fenceLine(ax, az, bx, bz) { const L = Math.hypot(bx - ax, bz - az); const n = Math.max(1, Math.round(L / 3)); const line = []; for (let k = 0; k <= n; k++) { const t = k / n; const px = ax + (bx - ax) * t, pz = az + (bz - az) * t; line.push([+px.toFixed(2), +hAt(px, pz).toFixed(2), +pz.toFixed(2)]); } FENCES.push(line); }
for (const S of [...SETTLEMENTS, CASTLE]) {
  // field grid follows the town grid, or the main road through the village
  let a = GRIDS[S.id] ? GRIDS[S.id].a : 0;
  if (!GRIDS[S.id]) { const R0 = ROADS.find(R => R.a === S.id || R.b === S.id); if (R0) { const pts = R0.a === S.id ? R0.pts : [...R0.pts].reverse(); const p = pts.find(q => Math.hypot(q[0] - S.x, q[2] - S.z) > S.r) || pts[pts.length - 1]; a = Math.atan2(p[0] - S.x, p[2] - S.z); } }
  const u = [Math.sin(a), Math.cos(a)], v = [Math.cos(a), -Math.sin(a)];
  const W = 30, L = 128, GAPW = 5, GAPL = 7;
  const pu = L + GAPL, pv = W + GAPW;
  const nU = Math.ceil(S.farmR / pu) + 1, nV = Math.ceil(S.farmR / pv) + 1;
  for (let j = -nV; j <= nV; j++) {
    const stagger = rand(-pu / 2, pu / 2);
    for (let i = -nU; i <= nU; i++) {
      const du0 = i * pu + stagger, dv = j * pv;
      // try one long strip; if a road, lake shore or slope blocks it, try two half-length strips in the slot
      const full = { du: du0, hw: rand(11, 16), hd: rand(48, 64), step: 24 };
      const halves = [-1, 1].map(sgn => ({ du: du0 + sgn * pu / 4, hw: rand(10, 15), hd: rand(24, 30), step: 15 }));
      const tryParcel = (cand) => {
      const du = cand.du, hw = cand.hw, hd = cand.hd;
      const x = S.x + u[0] * du + v[0] * dv, z = S.z + u[1] * du + v[1] * dv;
      const yaw = a; // long side along u
      const r = { x, z, yaw, hw, hd };
      const cs = corners(r).slice(0, 4);
      if (cs.some(([cx, cz]) => Math.hypot(cx - S.x, cz - S.z) < S.r + 18)) { REJ.town++; return null; }
      if (Math.hypot(x - S.x, z - S.z) > S.farmR) { REJ.far++; return null; }
      if (ALL_SITES.some(o => o !== S && cs.some(([cx, cz]) => Math.hypot(cx - o.x, cz - o.z) < o.r + 18))) { REJ.other++; return null; }
      let mn = 1e9, mx = -1e9;
      for (let uu = -1; uu <= 1; uu += 0.5) for (let vv = -1; vv <= 1; vv += 0.5) {
        const c = Math.cos(yaw), s = Math.sin(yaw); const px = x + uu * hw * c + vv * hd * s, pz = z - uu * hw * s + vv * hd * c;
        const h = hAt(px, pz); if (h < WATER + 1.5) { REJ.water++; return null; } if (roadDist(px, pz) < 2.5) { REJ.road++; return null; } mn = Math.min(mn, h); mx = Math.max(mx, h);
      }
      if (mx - mn > cand.step) { REJ.slope++; return null; }
      if (rects.some(o => obbOverlap({ ...r, hw: hw + 3, hd: hd + 3 }, o))) { REJ.building++; return null; }
      let taken = 0, total = 0; rectCells(r, 0, (k) => { total++; if (fieldMask[k]) taken++; });
      if (taken > total * 0.1) { REJ.taken++; return null; }
      return r;
      };
      const fullR = tryParcel(full);
      let made = fullR ? [fullR] : halves.map(tryParcel).filter(Boolean);
      for (const r of made) {
      const { x, z, yaw, hw, hd } = r;
      const kind = pickKind();
      rectCells(r, 0, (k) => { fieldMask[k] = kind === 'pasture' ? 2 : 1; });
      r.kind = kind; fieldRects.push(r);
      FIELDS.push({ x: +x.toFixed(1), z: +z.toFixed(1), yaw: +yaw.toFixed(3), hw: +hw.toFixed(1), hd: +hd.toFixed(1), kind });
      const c = Math.cos(yaw), s = Math.sin(yaw);
      const P = (lx, lz) => [x + lx * c + lz * s, z - lx * s + lz * c];
      if (kind === 'pasture') {
        // fence on three sides, leaving one short side open as the gate
        const e = 1.2, A = P(-hw - e, -hd - e), Bp = P(hw + e, -hd - e), C = P(hw + e, hd + e), D = P(-hw - e, hd + e);
        fenceLine(A[0], A[1], Bp[0], Bp[1]); fenceLine(Bp[0], Bp[1], C[0], C[1]); fenceLine(D[0], D[1], A[0], A[1]);
      } else if (rng() < 0.3) {
        // hedgerow of oaks/birches along one long edge
        const side = rng() < 0.5 ? -1 : 1;
        for (let lz = -hd; lz <= hd; lz += rand(9, 15)) { if (rng() < 0.3) continue; const q = P(side * (hw + 3.5), lz); if (roadDist(q[0], q[1]) < 6) continue; HEDGES.push([q[0], q[1]]); }
      }
      }
    }
  }
  // windmill on village/town outskirts
  if (S.kind === 'town' || S.kind === 'village') if (rng() < 0.7) for (let t = 0; t < 60; t++) { const ang = rand(0, 6.28), rr = S.r + rand(25, 70); const b = addBuilding('buildings/windmill', S.x + Math.sin(ang) * rr, S.z + Math.cos(ang) * rr, rand(0, 6.28), S, { maxStep: 3 }); if (b) { S.buildings.push(b); break; } }
}
for (const id of ['kiefer', 'hochwald', 'velmark']) { const S = siteById[id]; for (let t = 0; t < 60; t++) { const ang = rand(0, 6.28), rr = S.r + rand(20, 60); const b = addBuilding('buildings/sawmill', S.x + Math.sin(ang) * rr, S.z + Math.cos(ang) * rr, rand(0, 6.28), S, { maxStep: 4 }); if (b) { S.buildings.push(b); break; } } }
// watchtowers on high road points between settlements
for (const R of ROADS) { if (R.pts.length < 120) continue; let bi = -1, bh = -1e9; for (let i = 30; i < R.pts.length - 30; i++) if (R.pts[i][1] > bh) { bh = R.pts[i][1]; bi = i; } const [x, , z] = R.pts[bi]; const tx = R.pts[bi + 1][0] - R.pts[bi - 1][0], tz = R.pts[bi + 1][2] - R.pts[bi - 1][2]; const tl = Math.hypot(tx, tz); const nx = tz / tl, nz = -tx / tl; addBuilding('buildings/watchtower', x + nx * (R.w / 2 + 9), z + nz * (R.w / 2 + 9), Math.atan2(-nx, -nz), null, { maxStep: 6 }); }
log('fields', FIELDS.length, Object.fromEntries(FIELD_KINDS.map(([k]) => [k, FIELDS.filter(f => f.kind === k).length])), 'fences', FENCES.length, 'hedge trees', HEDGES.length, 'rejected', JSON.stringify(REJ));

// ------------------------------------------------------------------ 6. splat map (R road dirt, G cobble, B field (0.5 plowed / 1 crop), A forest floor)
const SPL = new Uint8Array(N * N * 4);
// Forest density: zero in farmland belts, ramps up over ~260 m beyond them, with natural clearings and a treeline.
const forestDensity = (x, z, h) => {
  const ramp = smoothstep(0, 260, farmDist(x, z));
  const clearing = smoothstep(0.28, 0.42, fbm(nC, x / 700 + 40, z / 700 - 20, 4));
  return ramp * (1 - 0.85 * clearing) * (1 - smoothstep(380, 450, h));
};
for (let j = 0; j < N; j++) for (let i = 0; i < N; i++) {
  const k = ID(i, j), x = WX(i), z = WX(j);
  const jit = fbm(nE, x / 6, z / 6, 2) * 0.9;
  const road = RW[k] > 0 ? 1 - smoothstep(RW[k] - 0.7, RW[k] + 0.9, RD[k] + jit) : 0;
  const rk = RK[k];
  let cobble = rk === 1 ? road : 0, dirt = rk === 1 ? 0 : road * (rk === 2 ? 0.85 : 1);
  for (const S of SETTLEMENTS) {
    const d = Math.hypot(x - S.x, z - S.z); if (d > S.r * 1.2) continue;
    const plaza = 1 - smoothstep(S.plaza - 1, S.plaza + 1.5, d + jit * 1.5);
    if (S.kind === 'village') { dirt = Math.max(dirt, plaza, (1 - smoothstep(S.r * 0.5, S.r, d)) * smoothstep(0.1, 0.5, fbm(nE, x / 25, z / 25, 2)) * 0.7); }
    else { const G = GRIDS[S.id]; let sq = plaza; if (G) { const du = (x - S.x) * G.u[0] + (z - S.z) * G.u[1], dv = (x - S.x) * G.v[0] + (z - S.z) * G.v[1]; sq = (1 - smoothstep(G.cfg.L / 2 + G.cfg.SU - 1, G.cfg.L / 2 + G.cfg.SU, Math.abs(du))) * (1 - smoothstep(G.cfg.D / 2 + G.cfg.SV - 1, G.cfg.D / 2 + G.cfg.SV, Math.abs(dv))); } cobble = Math.max(cobble, sq); dirt = Math.max(dirt * (1 - sq), (1 - smoothstep(S.r * 0.75, S.r * 1.0, d)) * (0.32 + 0.4 * smoothstep(0.0, 0.5, fbm(nE, x / 20, z / 20, 2)))); }
  }
  { const d = Math.hypot(x - CASTLE.x, z - CASTLE.z); cobble = Math.max(cobble, 1 - smoothstep(28, 32, d + jit)); }
  SPL[k * 4] = Math.round(clamp(dirt, 0, 1) * 255); SPL[k * 4 + 1] = Math.round(clamp(cobble, 0, 1) * 255);
  SPL[k * 4 + 3] = Math.round(forestDensity(x, z, H[k]) * 255);
}
for (const f of fieldRects) {
  const reach = Math.max(f.hw, f.hd) + 3; const c = Math.cos(f.yaw), s = Math.sin(f.yaw);
  forBox(f.x - reach, f.z - reach, f.x + reach, f.z + reach, (i, j, x, z, k) => { const dx = x - f.x, dz = z - f.z; const lx = dx * c - dz * s, lz = dx * s + dz * c; const e = Math.max(Math.abs(lx) - f.hw, Math.abs(lz) - f.hd); const w = 1 - smoothstep(-1.5, 1.0, e); if (w > 0) { const code = { plowed: 85, green: 158, wheat: 255, pasture: 0 }[f.kind]; if (code) SPL[k * 4 + 2] = Math.max(SPL[k * 4 + 2], Math.round(w * code)); SPL[k * 4 + 3] = Math.round(SPL[k * 4 + 3] * (1 - w)); } });
}
log('splat');

// ------------------------------------------------------------------ 7. vegetation + rocks
const VEG = { 'nature/pine': [], 'nature/scots_pine': [], 'nature/oak': [], 'nature/oak_b': [], 'nature/pine_small': [], 'nature/birch_small': [], 'nature/rock_cluster': [], 'nature/boulder': [] };
const inField = (x, z, pad) => fmAt(x, z) || (pad > 0 && (fmAt(x + pad, z) || fmAt(x - pad, z) || fmAt(x, z + pad) || fmAt(x, z - pad)));
const nearSite = (x, z, pad) => ALL_SITES.some(S => Math.hypot(x - S.x, z - S.z) < S.r + pad);
const nearBuilding = (x, z) => rects.some(r => Math.abs(x - r.x) < r.hw + r.hd + 3 && Math.abs(z - r.z) < r.hw + r.hd + 3 && obbOverlap({ x, z, yaw: 0, hw: 2.5, hd: 2.5 }, r));
const TC = 9;
for (let gz = -HALF + 40; gz < HALF - 40; gz += TC) for (let gx = -HALF + 40; gx < HALF - 40; gx += TC) {
  const x = gx + rand(0, TC), z = gz + rand(0, TC); const h = hAt(x, z); if (h < WATER + 1.2) continue;
  const sl = slopeAt(x, z); if (sl > 0.95) continue;
  const tl = 1 - smoothstep(380, 450, h);
  const fd = forestDensity(x, z, h);
  let p = fd * 0.92;
  const meadowTree = 0.006 * (1 - fd) * tl;
  if (rng() > p + meadowTree) continue;
  if (nearSite(x, z, 25) || inField(x, z, 5)) continue;
  let m; const r = rng();
  if (p < 0.05) m = r < 0.6 ? 'nature/oak' : r < 0.85 ? 'nature/oak_b' : 'nature/birch_small';
  else if (h > 230) m = r < 0.5 ? 'nature/pine_small' : r < 0.8 ? 'nature/pine' : 'nature/scots_pine';
  else if (h > 110) m = r < 0.35 ? 'nature/pine_small' : r < 0.6 ? 'nature/birch_small' : r < 0.75 ? 'nature/pine' : r < 0.88 ? 'nature/scots_pine' : 'nature/oak';
  else m = r < 0.35 ? 'nature/birch_small' : r < 0.55 ? 'nature/pine_small' : r < 0.72 ? 'nature/oak' : r < 0.85 ? 'nature/oak_b' : 'nature/scots_pine';
  const sc = rand(0.8, 1.25);
  if (roadDist(x, z) < 3 + CAT[m].w * sc * 0.42) continue;
  VEG[m].push([x, h - 0.15, z, rand(0, 6.283), sc]);
}
// hedgerows between fields
for (const [x, z] of HEDGES) { const m = rng() < 0.6 ? 'nature/oak' : 'nature/birch_small'; const sc = rand(0.75, 1.05); if (inField(x, z, 0)) continue; VEG[m].push([x, hAt(x, z) - 0.15, z, rand(0, 6.28), sc]); }
// avenues along roads between settlements
for (const R of ROADS) { if (R.w < 4.5) continue; for (let i = 6; i < R.pts.length - 6; i += 4) { const [x, , z] = R.pts[i]; if (nearSite(x, z, 50)) continue; if (fbm(nE, x / 400, z / 400, 2) < 0.12) continue; const tx = R.pts[i + 1][0] - R.pts[i - 1][0], tz = R.pts[i + 1][2] - R.pts[i - 1][2]; const tl = Math.hypot(tx, tz); const nx = tz / tl, nz = -tx / tl; for (const side of [-1, 1]) { if (rng() < 0.2) continue; const am = rng() < 0.7 ? 'nature/oak' : 'nature/birch_small'; const sc = rand(0.85, 1.05); const off = R.w / 2 + 2.5 + CAT[am].w * sc * 0.42; const px = x + nx * side * off, pz = z + nz * side * off; if (inField(px, pz, 0) || roadDist(px, pz) < 2 + CAT[am].w * sc * 0.4) continue; VEG[am].push([px, hAt(px, pz) - 0.15, pz, rand(0, 6.28), sc]); } } }
// rocks
for (let gz = -HALF + 30; gz < HALF - 30; gz += 22) for (let gx = -HALF + 30; gx < HALF - 30; gx += 22) {
  const x = gx + rand(0, 22), z = gz + rand(0, 22); const h = hAt(x, z); if (h < WATER + 0.5) continue; const sl = slopeAt(x, z);
  const p = smoothstep(0.35, 0.85, sl) * 0.45 + smoothstep(240, 420, h) * 0.12 + 0.003;
  if (rng() > p) continue; if (roadDist(x, z) < 6 || nearSite(x, z, 10) || inField(x, z, 3)) continue;
  VEG[rng() < 0.55 ? 'nature/rock_cluster' : 'nature/boulder'].push([x, h - 0.4, z, rand(0, 6.28), rand(0.6, 2.4)]);
}
log('veg', Object.entries(VEG).map(([k, v]) => k.split('/')[1] + ':' + v.length).join(' '));

// ------------------------------------------------------------------ 8. NPC nav graphs per settlement
// Nodes every ~8 m along the streets/alleys/roads of a settlement, merged where lines cross; doors, stalls and the
// square hang off their nearest node. Villagers path over this graph so they stay on streets and alleys.
for (const S of [...SETTLEMENTS, CASTLE]) {
  const nodes = []; const edges = []; const grid = new Map();
  const cellKey = (x, z) => Math.round(x / 4) + ',' + Math.round(z / 4);
  const nodeAt = (x, z) => { const kx = Math.round(x / 4), kz = Math.round(z / 4); for (let dx = -1; dx <= 1; dx++) for (let dz = -1; dz <= 1; dz++) { for (const id of grid.get((kx + dx) + ',' + (kz + dz)) || []) if (Math.hypot(nodes[id][0] - x, nodes[id][1] - z) < 3.5) return id; } nodes.push([+x.toFixed(2), +z.toFixed(2)]); const ck = cellKey(x, z); if (!grid.has(ck)) grid.set(ck, []); grid.get(ck).push(nodes.length - 1); return nodes.length - 1; };
  nodeAt(S.x, S.z);
  const lines = [...STREETS.filter(st => st.site === S.id), ...ROADS.filter(R => R.pts.some(p => Math.hypot(p[0] - S.x, p[2] - S.z) < S.r))];
  for (const L of lines) {
    let prev = -1;
    for (let i = 0; i < L.pts.length; i++) {
      const [x, , z] = L.pts[i];
      if (Math.hypot(x - S.x, z - S.z) > S.r * 1.05) { prev = -1; continue; }
      if (prev >= 0 && i < L.pts.length - 1 && Math.hypot(x - nodes[prev][0], z - nodes[prev][1]) < 7) continue;
      const id = nodeAt(x, z); if (prev >= 0 && prev !== id) edges.push([prev, id]); prev = id;
    }
  }
  // link crossings: nodes from different lines that sit close together
  for (let i = 0; i < nodes.length; i++) for (let j = i + 1; j < nodes.length; j++) if (Math.hypot(nodes[i][0] - nodes[j][0], nodes[i][1] - nodes[j][1]) < 6.5) edges.push([i, j]);
  const nearest = (x, z) => { let b = 0, bd = 1e9; for (let i = 0; i < nodes.length; i++) { const d = Math.hypot(nodes[i][0] - x, nodes[i][1] - z); if (d < bd) { bd = d; b = i; } } return b; };
  const base = nodes.length;
  for (let i = 0; i < base; i++) if (i && Math.hypot(nodes[i][0] - S.x, nodes[i][1] - S.z) < 26) edges.push([0, i]);
  for (const p of S.pois) { const b = nearest(p[0], p[1]); nodes.push([+p[0].toFixed(2), +p[1].toFixed(2)]); edges.push([nodes.length - 1, b]); }
  S.nav = { nodes, edges };
}

// sanity: trees must not stand on any road or street
{ let bad = 0; for (const [m, arr] of Object.entries(VEG)) for (const t of arr) if (roadDist(t[0], t[2]) < 0.5) bad++; log('trees on roads:', bad); }

// ------------------------------------------------------------------ 9. outputs
fs.mkdirSync(OUT, { recursive: true });
fs.writeFileSync(OUT + '/height.r32', Buffer.from(H.buffer));
fs.writeFileSync(OUT + '/splat.rgba8', Buffer.from(SPL.buffer));
const vegTypes = []; let total = 0; for (const v of Object.values(VEG)) total += v.length;
const VB = new Float32Array(total * 5); let off = 0;
for (const [m, arr] of Object.entries(VEG)) { vegTypes.push({ m, offset: off, count: arr.length }); for (const a of arr) { VB.set(a, off * 5); off++; } }
fs.writeFileSync(OUT + '/veg.bin', Buffer.from(VB.buffer));
// player start: on the Dornfeld road ~350 m from the city, facing the city
const startRoad = ROADS.find(r => r.a === 'hernsberg' && r.b === 'dornfeld');
let si = startRoad.pts.findIndex(p => Math.hypot(p[0] - CITY.x, p[2] - CITY.z) > 380); if (si < 0) si = 10;
const sp = startRoad.pts[si]; const prev = startRoad.pts[Math.max(0, si - 3)];
const playerStart = { x: sp[0], y: sp[1] + 1, z: sp[2], yaw: +Math.atan2(prev[0] - sp[0], prev[2] - sp[2]).toFixed(3) };
HORSES.push({ x: +(sp[0] + 5).toFixed(1), z: +(sp[2] + 3).toFixed(1), r: 0.5, start: true });
for (const h of HORSES) h.y = +hAt(h.x, h.z).toFixed(2);
const clean = (S) => ({ id: S.id, name: S.name, kind: S.kind, x: S.x, y: S.y, z: S.z, r: S.r, plaza: S.plaza || 0, gates: S.gates || [], pois: S.pois, nav: S.nav, buildingCount: (S.buildings || []).length });
const world = {
  version: 1, seed: SEED, size: 4096, n: N, cell: CELL, half: HALF, water: WATER,
  settlements: [...SETTLEMENTS, CASTLE].map(clean), roads: ROADS, streets: STREETS, fields: FIELDS, fences: FENCES,
  buildings: BUILDINGS.map(({ door, ...b }) => b), walls: WALLS, props: PROPS, horses: HORSES, playerStart,
  veg: { stride: 5, types: vegTypes },
};
fs.writeFileSync(OUT + '/world.json', JSON.stringify(world));
log('wrote world', (fs.statSync(OUT + '/world.json').size / 1e6).toFixed(2) + 'MB json,', total, 'veg');

// preview (dev aid): hillshade + water + splat + buildings + trees, 1024 px
try {
  const P = 1024, img = new Uint8Array(P * P * 3); const sc = N / P;
  for (let y = 0; y < P; y++) for (let x = 0; x < P; x++) {
    const i = Math.min(N - 2, Math.floor(x * sc)), j = Math.min(N - 2, Math.floor(y * sc)); const k = ID(i, j); const h = H[k];
    const dx = H[k + 1] - H[k], dz = H[k + N] - H[k]; const shade = clamp(0.75 + (-dx - dz) * 0.18, 0.25, 1.3);
    let c = h < WATER ? [40, 80, 120] : h > 420 ? [235, 235, 240] : h > 250 ? [120, 115, 105] : [92, 130, 70];
    if (h >= WATER) { const f = SPL[k * 4 + 3] / 255; c = c.map((v, q) => lerp(v, [40, 70, 40][q], f * 0.7)); const fl = SPL[k * 4 + 2] / 255; c = c.map((v, q) => lerp(v, [150, 120, 70][q], fl)); const r = SPL[k * 4] / 255; c = c.map((v, q) => lerp(v, [170, 140, 100][q], r)); const g = SPL[k * 4 + 1] / 255; c = c.map((v, q) => lerp(v, [140, 140, 140][q], g)); }
    const o = (y * P + x) * 3; img[o] = clamp(c[0] * shade, 0, 255); img[o + 1] = clamp(c[1] * shade, 0, 255); img[o + 2] = clamp(c[2] * shade, 0, 255);
  }
  const dot = (wx, wz, col, r = 1) => { const px = Math.round((wx + HALF) / CELL / sc), py = Math.round((wz + HALF) / CELL / sc); for (let a = -r; a <= r; a++) for (let b = -r; b <= r; b++) { const X = px + a, Y = py + b; if (X < 0 || Y < 0 || X >= P || Y >= P) continue; const o = (Y * P + X) * 3; img[o] = col[0]; img[o + 1] = col[1]; img[o + 2] = col[2]; } };
  for (const v of Object.values(VEG)) for (let q = 0; q < v.length; q += 3) dot(v[q][0], v[q][2], [20, 50, 25], 0);
  for (const b of BUILDINGS) dot(b.x, b.z, [190, 40, 30], 2);
  for (const w of WALLS) dot(w.x, w.z, [230, 220, 200], 1);
  for (const h of HORSES) dot(h.x, h.z, [250, 200, 0], 2);
  dot(playerStart.x, playerStart.z, [255, 0, 255], 3);
  fs.writeFileSync(OUT + '/preview.ppm', Buffer.concat([Buffer.from('P6 ' + P + ' ' + P + ' 255\n'), Buffer.from(img)]));
  execFileSync('magick', [OUT + '/preview.ppm', OUT + '/preview.png']); fs.unlinkSync(OUT + '/preview.ppm');
} catch (e) { console.warn('preview skipped:', e.message); }
log('done');
