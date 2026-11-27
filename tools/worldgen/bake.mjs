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
  // a country house with its home farm, formal forecourt and a poplar avenue
  { id: 'lindenhof', name: 'Schloss Lindenhof', kind: 'estate', x: -760, z: -230, r: 64 },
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
const BASTION_DEPTH = 24;
// radius that buildings/fields/trees outside a settlement must keep clear of (the city's bastions stick out)
const outerR = (S) => S.kind === 'city' ? S.r + BASTION_DEPTH + 4 : S.r;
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
for (const S of SETTLEMENTS) flattenPad(S, S.kind === 'city' ? 0.18 : S.kind === 'estate' ? 0.08 : 0.28, 1.45);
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
  ['ostbruck', 'lindau', 4.5], ['lindau', 'hernsberg', 4.5], ['lindenhof', 'dornfeld', 5],
];
function chaikin(pts, it) { for (let n = 0; n < it; n++) { const o = [pts[0]]; for (let i = 0; i < pts.length - 1; i++) { const a = pts[i], b = pts[i + 1]; o.push([a[0] * 0.75 + b[0] * 0.25, a[1] * 0.75 + b[1] * 0.25], [a[0] * 0.25 + b[0] * 0.75, a[1] * 0.25 + b[1] * 0.75]); } o.push(pts[pts.length - 1]); pts = o; } return pts; }
function resample(pts, step) { const o = [pts[0]]; let acc = 0; for (let i = 1; i < pts.length; i++) { let a = o[o.length - 1]; const b = pts[i]; let d = Math.hypot(b[0] - a[0], b[1] - a[1]); while (acc + d >= step) { const t = (step - acc) / d; const p = [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]; o.push(p); a = p; d = Math.hypot(b[0] - a[0], b[1] - a[1]); acc = 0; } acc += d; } const last = pts[pts.length - 1]; if (Math.hypot(last[0] - o[o.length - 1][0], last[1] - o[o.length - 1][1]) > step * 0.3) o.push(last); return o; }
const ROADS = [];
const RAW = [];
const laid = new Map();   // 16 m cell -> [[x, z, h], ...] of every road point laid so far
for (const [a, b, w] of ROAD_DEFS) {
  const A = siteById[a], B = siteById[b];
  const toG = (v) => Math.round((v + HALF) / G);
  const p = astar(toG(A.x), toG(A.z), toG(B.x), toG(B.z));
  if (!p) { log('ROAD FAILED', a, b); continue; }
  for (const [x, z] of p) onRoad[GID(toG(x), toG(z))] = 1;
  RAW.push({ a, b, w, p });
}
// The walls are planned before the roads are laid, so every road can be led square through its gateway arch.
const CITY_S = siteById.hernsberg, CITY_WALL_R = CITY_S.r - 4, CASTLE_WALL_R = 34, WALL_L = 14.56;
const fromSite = (S, r) => r.a === S.id ? r.p : r.b === S.id ? [...r.p].reverse() : null;
const distTo = (S, q) => Math.hypot(q[0] - S.x, q[1] - S.z);
const gateAngles = [];
for (const r of RAW) { const q = fromSite(CITY_S, r); if (!q) continue; const k = q.findIndex(v => distTo(CITY_S, v) > CITY_WALL_R); if (k > 0) gateAngles.push(Math.atan2(q[k][0] - CITY_S.x, q[k][1] - CITY_S.z)); }
const QUAY_SHORE = findShore(CITY_S, 320); if (QUAY_SHORE) gateAngles.push(QUAY_SHORE.ang);
const TRACE = planTrace(CITY_S, CITY_WALL_R, 7, BASTION_DEPTH, 0.17, gateAngles);
// the castle keeps its plain ring: the gate is the middle of whichever wall piece the road meets
function castleGate(ang) {
  const N = Math.max(8, Math.round(Math.PI * 2 * CASTLE_WALL_R / WALL_L)), Rr = WALL_L / (2 * Math.sin(Math.PI / N));
  const a = ((ang % (Math.PI * 2)) + Math.PI * 2) % (Math.PI * 2); const am = (Math.floor(a / (Math.PI * 2 / N)) + 0.5) * Math.PI * 2 / N; const ap = Rr * Math.cos(Math.PI / N);
  return { c: [CASTLE.x + Math.sin(am) * ap, CASTLE.z + Math.cos(am) * ap], n: [Math.sin(am), Math.cos(am)] };
}
// Replace the stretch of a route either side of the wall with a straight run through the gate.
function snapToGate(r, S, gateFn, R0) {
  const q = fromSite(S, r); if (!q) return;
  const k = q.findIndex(v => distTo(S, v) > R0); if (k < 1) return;
  const g = gateFn(Math.atan2(q[k][0] - S.x, q[k][1] - S.z)); const Rg = distTo(S, g.c);
  let i0 = q.findIndex(v => distTo(S, v) > Rg - 22); if (i0 < 0) return;
  let i1 = q.findIndex((v, i) => i >= i0 && distTo(S, v) > Rg + 22); if (i1 < 0) i1 = q.length;
  const run = [-14, -5, 0, 5, 14].map(t => [g.c[0] + g.n[0] * t, g.c[1] + g.n[1] * t]);
  const np = [...q.slice(0, i0), ...run, ...q.slice(i1)];
  r.p = r.a === S.id ? np : np.reverse();
}
for (const r of RAW) { snapToGate(r, CITY_S, TRACE.gateAt, CITY_WALL_R); snapToGate(r, CASTLE, castleGate, CASTLE_WALL_R); pushRoad(r.a, r.b, r.w, r.p); }
// Turns a rough path into a road: smoothed line, 4 m samples, terrain heights smoothed and grade-limited.
// Where a road runs close to one laid earlier (a shared stretch, or the approach to a junction) it takes that
// road's height, so the two are carved as one surface instead of two terraces with a bank between them.
function laidKey(x, z) { return Math.floor(x / 16) + ':' + Math.floor(z / 16); }
function laidNear(x, z) { let best = null, bd = 26; const cx = Math.floor(x / 16), cz = Math.floor(z / 16); for (let dz = -2; dz <= 2; dz++) for (let dx = -2; dx <= 2; dx++) for (const q of laid.get((cx + dx) + ':' + (cz + dz)) || []) { const d = Math.hypot(q[0] - x, q[1] - z); if (d < bd) { bd = d; best = q; } } return best ? [best[2], bd] : null; }
function pushRoad(a, b, w, p, extra = {}) {
  let pts = resample(chaikin(p, 3), 4);
  // heights: terrain, smoothed, grade-limited
  let hs = pts.map(([x, z]) => Math.max(hAt(x, z), WATER + 1.5));
  for (let pass = 0; pass < 4; pass++) { const o = hs.slice(); for (let i = 1; i < hs.length - 1; i++) { let s = 0, n = 0; for (let k = -6; k <= 6; k++) { const q = clamp(i + k, 0, hs.length - 1); s += hs[q]; n++; } o[i] = s / n; } hs = o; }
  const grade = 0.11, step = 4;
  for (let i = 1; i < hs.length; i++) hs[i] = clamp(hs[i], hs[i - 1] - grade * step, hs[i - 1] + grade * step);
  for (let i = hs.length - 2; i >= 0; i--) hs[i] = clamp(hs[i], hs[i + 1] - grade * step, hs[i + 1] + grade * step);
  for (let i = 0; i < hs.length; i++) { const n = laidNear(pts[i][0], pts[i][1]); if (n) hs[i] = lerp(hs[i], n[0], 1 - smoothstep(5, 26, n[1])); }
  for (let pass = 0; pass < 2; pass++) { const o = hs.slice(); for (let i = 1; i < hs.length - 1; i++) o[i] = (hs[i - 1] + hs[i] * 2 + hs[i + 1]) / 4; hs = o; }
  for (let i = 0; i < hs.length; i++) { const k = laidKey(pts[i][0], pts[i][1]); if (!laid.has(k)) laid.set(k, []); laid.get(k).push([pts[i][0], pts[i][1], hs[i]]); }
  ROADS.push({ a, b, w, ...extra, pts: pts.map(([x, z], i) => [+x.toFixed(2), +hs[i].toFixed(2), +z.toFixed(2)]) });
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
  if (S.kind === 'village' || S.kind === 'estate') continue;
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
    blocks.push({ i, j, cu, cv, plaza: i === 0 && j === 0, church: i === 1 && j === 0, wide: rng() < (city ? 0.45 : 0.2) });
  }
  for (let j = -n - 1; j <= n; j++) { const dv = (j + 0.5) * pv; if (Math.abs(dv) >= cfg.ring) continue; const X = Math.sqrt(cfg.ring ** 2 - dv ** 2); addStreet(S, P(-X, dv), P(X, dv), cfg.SV, city ? 1 : 3); }
  for (let i = -n - 1; i <= n; i++) { const du = (i + 0.5) * pu; if (Math.abs(du) >= cfg.ring) continue; const X = Math.sqrt(cfg.ring ** 2 - du ** 2); addStreet(S, P(du, -X), P(du, X), cfg.SU, city ? 1 : 3); }
  if (city) { const ringPts = []; for (let k = 0; k <= 96; k++) { const t = k / 96 * Math.PI * 2; const x = S.x + Math.sin(t) * cfg.ring, z = S.z + Math.cos(t) * cfg.ring; ringPts.push([+x.toFixed(2), +hAt(x, z).toFixed(2), +z.toFixed(2)]); } STREETS.push({ site: S.id, w: 5, kind: 1, pts: ringPts }); }
  for (const b of blocks) { if (b.plaza || b.church) continue; addStreet(S, P(b.cu - cfg.L / 2, b.cv), P(b.cu + cfg.L / 2, b.cv), cfg.alley, 2); if (!b.wide) addStreet(S, P(b.cu, b.cv - cfg.D / 2), P(b.cu, b.cv + cfg.D / 2), cfg.mid, 2); }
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
// ------------------------------------------------------------------ 3c. harbour and landing stages
// The city gets a quay road through a water gate down to the nearest open water; lakeside places get a footpath
// to a landing stage. Docks, boats and ships are placed in section 4.
const HARBOURS = [];
function findShore(S, maxR) {
  let best = null;
  for (let a = 0; a < 90; a++) {
    const ang = a / 90 * Math.PI * 2, dx = Math.sin(ang), dz = Math.cos(ang);
    for (let rr = S.r + 8; rr < S.r + maxR; rr += 3) {
      const x = S.x + dx * rr, z = S.z + dz * rr;
      if (hAt(x, z) < WATER - 0.6) { if (hAt(x + dx * 30, z + dz * 30) < WATER - 2.0 && hAt(x + dx * 60, z + dz * 60) < WATER - 2.0 && (!best || rr < best.rr)) best = { ang, rr, dx, dz, x, z }; break; }
    }
  }
  return best;
}
for (const S of SETTLEMENTS) {
  if (S.kind === 'estate') continue;
  const sh = findShore(S, S.kind === 'city' ? 320 : 170); if (!sh) continue;
  const city = S.kind === 'city';
  const line = [];
  if (city) { const g = TRACE.gateAt(sh.ang); for (const t of [-11, -5, 0, 5, 12]) line.push([g.c[0] + g.n[0] * t, g.c[1] + g.n[1] * t]); for (let rr = distTo(S, g.c) + 20; rr <= sh.rr - 5; rr += 8) line.push([S.x + sh.dx * rr, S.z + sh.dz * rr]); }
  else for (let rr = 0; rr <= sh.rr - 5; rr += 8) line.push([S.x + sh.dx * rr, S.z + sh.dz * rr]);
  line.push([S.x + sh.dx * (sh.rr - 5), S.z + sh.dz * (sh.rr - 5)]);
  if (city) pushRoad(S.id, 'harbour_' + S.id, 6, line, { quay: true });
  else if (GRIDS[S.id]) { const from = line.findIndex(p => Math.hypot(p[0] - S.x, p[1] - S.z) > GRIDS[S.id].cfg.ring - 4); for (let i = Math.max(1, from); i < line.length; i++) addStreet(S, line[i - 1], line[i], 3, 3); }
  else for (let i = Math.ceil(S.plaza ? 2 : 2); i < line.length; i++) addStreet(S, line[i - 1], line[i], 2.6, 3);
  HARBOURS.push({ S, ...sh, city });
  S.navR = sh.rr + 12;
}
log('harbours', HARBOURS.map(h => h.S.id + '@' + h.rr.toFixed(0) + 'm').join(' ') || 'none');
log('grids', Object.keys(GRIDS).map(k => k + ':' + GRIDS[k].blocks.length + ' blocks').join(' '), 'streets', STREETS.length);
log('roads', ROADS.length, 'total km', (ROADS.reduce((s, r) => s + r.pts.length * 4, 0) / 1000).toFixed(1));

// distance field to roads
const RD = new Float32Array(N * N).fill(1e9), RH = new Float32Array(N * N), RW = new Float32Array(N * N), RK = new Uint8Array(N * N);
const RS = new Float32Array(N * N).fill(99); // signed lateral distance to the nearest road centre line (m)
for (const R of [...ROADS, ...STREETS]) {
  const half = R.w / 2, reach = half + 34;
  for (let s = 0; s < R.pts.length - 1; s++) {
    const [ax, ay, az] = R.pts[s], [bx, by, bz] = R.pts[s + 1];
    const vx = bx - ax, vz = bz - az, L2 = vx * vx + vz * vz || 1;
    forBox(Math.min(ax, bx) - reach, Math.min(az, bz) - reach, Math.max(ax, bx) + reach, Math.max(az, bz) + reach, (i, j, x, z, k) => {
      const t = clamp(((x - ax) * vx + (z - az) * vz) / L2, 0, 1);
      const d = Math.hypot(x - (ax + vx * t), z - (az + vz * t));
      if (d < RD[k]) { RD[k] = d; RH[k] = ay + (by - ay) * t; RW[k] = half; RK[k] = R.kind || 0; RS[k] = ((x - ax) * vz - (z - az) * vx) >= 0 ? d : -d; }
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
  village: { 'buildings/stone_cottage': [3], 'buildings/cottage_glenpine': [3], 'buildings/farmhouse_stone': [2, 3], 'buildings/house_long_hall': [1], 'buildings/house_corner': [1], 'buildings/blacksmith': [1, 1], 'buildings/tudor_stone_house': [1], 'buildings/barn_timber': [1, 2] },
};
// Old half-timbered quarters on the outside, baroque and brick terraces around the squares.
const OLD_TOWN = ['buildings/house_corner', 'buildings/house_long_hall', 'buildings/house_twin_gable', 'buildings/house_tower', 'buildings/tudor_stone_house', 'buildings/house_corner', 'buildings/house_twin_gable'];
const NEW_TOWN = ['buildings/townhouse_baroque_a', 'buildings/townhouse_baroque_b', 'buildings/townhouse_baroque_a', 'buildings/townhouse_baroque_b', 'buildings/harbour_inn', 'buildings/townhouse_row', 'buildings/townhouse_row'];
const TARGET = { city: 95, town: 28, village: 11 };
const PLAZA = { city: 30, town: 20, village: 13, estate: 15 };
// Country house: the drive arrives at a gravel forecourt with a fountain; the house closes the far side, the
// home farm (barn, steward's house, cottages) flanks it, and a clipped garden lies behind.
const AVENUES = [];   // [x, z] of formal avenue trees (poplars)
const GARDEN = [];    // [x, z] of clipped garden shrubs
function layoutEstate(S, place) {
  const R0 = ROADS.find(R => R.a === S.id || R.b === S.id);
  const pts = R0 ? (R0.a === S.id ? R0.pts : [...R0.pts].reverse()) : [[S.x, 0, S.z], [S.x, 0, S.z + 100]];
  const far = pts.find(q => Math.hypot(q[0] - S.x, q[2] - S.z) > 40) || pts[pts.length - 1];
  const a = Math.atan2(far[0] - S.x, far[2] - S.z);               // direction the drive leaves in
  const u = [Math.sin(a), Math.cos(a)], v = [Math.cos(a), -Math.sin(a)];
  const P = (du, dv) => [S.x + u[0] * du + v[0] * dv, S.z + u[1] * du + v[1] * dv];
  S.axis = a;
  const ch = CAT['buildings/chateau'];
  const hp = P(-(PLAZA.estate + ch.d / 2 + 6), 0);
  if (!place('buildings/chateau', hp[0], hp[1], a, { maxStep: 14, roadClear: -50 })) log('WARNING: chateau not placed');
  for (const [m, du, dv, yaw] of [['buildings/barn_timber', 4, 34, a - Math.PI / 2], ['buildings/farmhouse_stone', 4, -34, a + Math.PI / 2], ['buildings/cottage_glenpine', 26, 34, a - Math.PI / 2], ['buildings/cottage_glenpine', 26, -35, a + Math.PI / 2]]) { const q = P(du, dv); place(m, q[0], q[1], yaw, { maxStep: 7 }); }
  // poplar avenue down the drive
  for (let i = 0; i < pts.length; i += 3) { const [x, , z] = pts[i]; const d = Math.hypot(x - S.x, z - S.z); if (d < PLAZA.estate + 6 || d > 330) continue; const j = Math.min(pts.length - 1, i + 1), k = Math.max(0, i - 1); const tx = pts[j][0] - pts[k][0], tz = pts[j][2] - pts[k][2]; const tl = Math.hypot(tx, tz) || 1; for (const s of [-1, 1]) AVENUES.push([x + tz / tl * s * (R0.w / 2 + 3.2), z - tx / tl * s * (R0.w / 2 + 3.2)]); }
  // garden behind the house: two rows of shrubs either side of a walk, and a ring round the forecourt
  for (let du = -(PLAZA.estate + ch.d + 14); du >= -(PLAZA.estate + ch.d + 58); du -= 4.5) for (const dv of [-14, -5, 5, 14]) GARDEN.push(P(du, dv));
  for (let k = 0; k < 20; k++) { const t = k / 20 * Math.PI * 2; const q = [S.x + Math.sin(t) * (PLAZA.estate + 1.5), S.z + Math.cos(t) * (PLAZA.estate + 1.5)]; if (roadDist(q[0], q[1]) > 2.5) GARDEN.push(q); }
  for (const s of [-1, 1]) { const q = P(6, s * 9); addProp('props/street_lantern', q[0], q[1], 0); }
  const c1 = P(10, 12); addProp('props/farm_cart', c1[0], c1[1], a + 0.6);
}
function layoutGrid(S, G, counts, place) {
  const { u, v, P, cfg } = G;
  const rowDepth = (cfg.D - cfg.alley) / 2;
  const city = S.kind === 'city';
  for (const b of G.blocks) {
    if (b.plaza) continue;
    if (b.church) { const cm = city ? 'buildings/church_baroque' : 'buildings/church_classical'; const c = P(b.cu, b.cv); place(cm, c[0], c[1], Math.atan2(-u[0], -u[1]), { grid: true }); continue; }
    const ringD = Math.max(Math.abs(b.i), Math.abs(b.j));
    const pool = city ? (ringD <= 1 ? NEW_TOWN : ringD === 2 ? [...NEW_TOWN, ...OLD_TOWN] : [...OLD_TOWN, 'buildings/stone_cottage'])
      : (ringD <= 1 ? ['buildings/townhouse_baroque_b', 'buildings/harbour_inn', 'buildings/tudor_stone_house', 'buildings/house_twin_gable', 'buildings/townhouse_baroque_a'] : [...OLD_TOWN, 'buildings/stone_cottage', 'buildings/cottage_glenpine']);
    const nearPlaza = Math.abs(b.i) + Math.abs(b.j) === 1;
    for (const s of [-1, 1]) {
      const yaw = Math.atan2(v[0] * s, v[1] * s);           // front (+Z) faces the street on this side
      for (const [from, to] of (b.wide ? [[b.cu - cfg.L / 2, b.cu + cfg.L / 2]] : [[b.cu - cfg.L / 2, b.cu - cfg.mid / 2], [b.cu + cfg.mid / 2, b.cu + cfg.L / 2]])) {
        let cur = from + 0.2;
        for (let guard = 0; guard < 12; guard++) {
          const room = to - cur;
          let cands = pool.filter(m => CAT[m].w <= room && CAT[m].d <= rowDepth + 0.3);
          if (nearPlaza) { const sp = ['buildings/tavern', 'buildings/blacksmith', 'buildings/tavern_timber'].filter(m => (counts[m] || 0) < (S.kind === 'city' ? 2 : 1) && CAT[m].w <= room && CAT[m].d <= rowDepth + 0.8); if (sp.length && rng() < 0.5) cands = sp; }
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
  rects.push({ x: S.x, z: S.z, yaw: 0, hw: S.kind === 'estate' ? pr * 0.6 : pr, hd: S.kind === 'estate' ? pr * 0.6 : pr });
  const place = (m, x, z, yaw, opts) => { const b = addBuilding(m, x, z, yaw, S, opts); if (b) { counts[m] = (counts[m] || 0) + 1; S.buildings.push(b); } return b; };
  const G = GRIDS[S.id];
  const estate = S.kind === 'estate';
  if (G) layoutGrid(S, G, counts, place);
  if (G && S.kind === 'city') {
    // a row of old houses along the inside of the ring lane fills the ground between the street grid and the wall
    let ang = rand(0, 0.2);
    while (ang < Math.PI * 2) {
      const m = pick([...OLD_TOWN, 'buildings/stone_cottage', 'buildings/cottage_glenpine']); const c = CAT[m];
      const rr = G.cfg.ring - 5.2 - c.d / 2; const x = S.x + Math.sin(ang) * rr, z = S.z + Math.cos(ang) * rr;
      let clear = true; const cs = Math.cos(ang), sn = Math.sin(ang);
      for (let lx = -c.w / 2; lx <= c.w / 2 && clear; lx += 2) for (let lz = -c.d / 2; lz <= c.d / 2; lz += 2) if (roadDist(x + lx * cs + lz * sn, z - lx * sn + lz * cs) < 0.8) { clear = false; break; }
      const bd = clear ? place(m, x, z, ang, { roadClear: 0.8, maxStep: 5 }) : null;
      ang += (bd ? c.w + rand(1.0, 3.5) : 5) / rr;
    }
  }
  if (estate) layoutEstate(S, place);
  // every village has its church on the green (the old stone one at Sankt Odil, timber chapels elsewhere) with a graveyard
  if (S.kind === 'village') {
    const cm = S.id === 'sankt_odil' ? 'buildings/church_romanesque' : 'buildings/chapel_wood';
    for (let a = 0; a < 40; a++) {
      const ang = rand(0, Math.PI * 2); const c = CAT[cm]; const rr = pr + c.d / 2 + 4; const x = S.x + Math.sin(ang) * rr, z = S.z + Math.cos(ang) * rr;
      const ch = place(cm, x, z, ang + Math.PI, { maxStep: 6 }); if (!ch) continue;
      for (let g = 0; g < 9; g++) { const ga = ang + rand(-0.5, 0.5), gr = rr + c.d / 2 + rand(2.5, 9); const gx = S.x + Math.sin(ga) * gr, gz = S.z + Math.cos(ga) * gr; if (roadDist(gx, gz) > 2 && !rects.some(o => obbOverlap({ x: gx, z: gz, yaw: 0, hw: 0.6, hd: 0.6 }, o))) addProp('props/gravestone', gx, gz, ang + Math.PI + rand(-0.2, 0.2), rand(0.8, 1.15)); }
      break;
    }
  }
  // frontage along roads (villages)
  const halfR = S.r;
  for (const R of (G || estate ? [] : roadsNear(S, S.r))) {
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
  for (let a = 0; a < (G || estate ? 0 : 12); a++) { const ang = a / 14 * Math.PI * 2 + rand(-0.1, 0.1); const m = weighted(MIX[S.kind], counts); const c = CAT[m]; const rr = pr + c.d / 2 + 5; place(m, S.x + Math.sin(ang) * rr, S.z + Math.cos(ang) * rr, ang + Math.PI); }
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
  if (S.kind === 'city') addProp('props/fountain_baroque', S.x, S.z, rand(0, 6));
  else if (S.kind === 'town' || estate) addProp('props/fountain_stone', S.x, S.z, rand(0, 6));
  else addProp('props/well', S.x, S.z, rand(0, 6));
  S.pois.push([S.x + 4, S.z + 4]);
  if (estate) { /* dressed by layoutEstate */ }
  else if (S.kind !== 'village') {
    const ns = S.kind === 'city' ? 8 : 4;
    for (let k = 0; k < ns; k++) { const ang = k / ns * Math.PI * 2 + 0.3; const rr = G ? Math.min(G.cfg.D / 2 - 2, pr - 6) : pr - 6; const x = S.x + Math.sin(ang) * rr, z = S.z + Math.cos(ang) * rr; addProp('props/market_stall', x, z, ang + Math.PI); S.pois.push([S.x + Math.sin(ang) * (rr - 3), S.z + Math.cos(ang) * (rr - 3)]); }
    // street lanterns at the corners of the square and along the streets leading off it
    if (G) for (let i = -2; i <= 1; i++) for (let j = -2; j <= 1; j++) { const du = (i + 0.5) * (G.cfg.L + G.cfg.SU) + G.cfg.SU / 2 - 0.6, dv = (j + 0.5) * (G.cfg.D + G.cfg.SV) + G.cfg.SV / 2 - 0.6; if (Math.hypot(du, dv) > G.cfg.lim) continue; const q = G.P(du, dv); addProp('props/street_lantern', q[0], q[1], rand(0, 6)); }
  } else {
    addProp('props/campfire', S.x + 7, S.z - 5, 0); S.pois.push([S.x + 5, S.z - 3]);
    addProp('props/spinning_wheel', S.x - 6, S.z + 4, rand(0, 6));
    addProp('props/farm_cart', S.x - 8, S.z - 7, rand(0, 6));
    const hb = S.buildings.length ? pick(S.buildings) : null;
    if (hb) for (let k = 0; k < 4; k++) addProp('props/beehive', hb.door[0] + 5 + k * 1.1, hb.door[1] + 4 + rand(-0.3, 0.3), rand(0, 6));
  }
  for (const b of S.buildings) {
    S.pois.push(b.door);
    if (/tavern|blacksmith/.test(b.m)) for (let k = 0; k < 3; k++) addProp(pick(['props/barrel', 'props/wine_barrel']), b.door[0] + rand(-2.5, 2.5), b.door[1] + rand(-2.5, 2.5), rand(0, 6));
    else if (rng() < 0.3) addProp(pick(['props/barrel', 'props/bucket']), b.door[0] + rand(-2, 2), b.door[1] + rand(-2, 2), rand(0, 6));
  }
  // wagon near plaza edge
  if (!estate) addProp('props/covered_wagon', S.x + Math.sin(1.2) * (pr + 2), S.z + Math.cos(1.2) * (pr + 2), rand(0, 6));
  // horses at the edge of town
  const hn = S.kind === 'city' ? 3 : S.kind === 'town' || estate ? 2 : 1;
  for (let k = 0; k < hn; k++) { const ang = rand(0, 6.28); const rr = S.r * 0.9 + 10; HORSES.push({ x: +(S.x + Math.sin(ang) * rr).toFixed(1), z: +(S.z + Math.cos(ang) * rr).toFixed(1), r: +rand(0, 6.28).toFixed(2) }); }
  S.y = +hAt(S.x, S.z).toFixed(2);
}
// Lived-in edges: a fenced kitchen garden behind each village house, fruit and shade trees among the houses,
// trees on the unbuilt plots inside the town grids and a ragged belt of them round the edge of each town.
const TOWN_TREES = [];   // [x, z, kind] kind: 0 standard tree, 1 shrub
for (const S of SETTLEMENTS) {
  if (S.kind === 'estate') continue;
  const G = GRIDS[S.id];
  if (!G) for (const bd of S.buildings) {
    if (/church|chapel|barn/.test(bd.m)) continue;
    const c = CAT[bd.m]; const yaw = bd.r - c.front; const gd = rand(7, 11), gw = Math.min(c.w, 11) / 2;
    const cx = bd.x - Math.sin(yaw) * (c.d / 2 + gd / 2 + 1), cz = bd.z - Math.cos(yaw) * (c.d / 2 + gd / 2 + 1);
    const r = { x: cx, z: cz, yaw, hw: gw, hd: gd / 2 };
    if (!footprintOk(r, 1.5, 3)) continue;
    rects.push(r);
    const cs = corners(r).slice(0, 4); const gate = [(cs[0][0] * 0.65 + cs[1][0] * 0.35), (cs[0][1] * 0.65 + cs[1][1] * 0.35)];
    fenceLine(cs[0][0], cs[0][1], gate[0], gate[1]); fenceLine(cs[1][0], cs[1][1], cs[2][0], cs[2][1]); fenceLine(cs[2][0], cs[2][1], cs[3][0], cs[3][1]); fenceLine(cs[3][0], cs[3][1], cs[0][0], cs[0][1]);
    TOWN_TREES.push([cx + rand(-gw * 0.5, gw * 0.5), cz + rand(-2, 2), 1]);
    if (rng() < 0.6) TOWN_TREES.push([cs[2][0] * 0.8 + cs[0][0] * 0.2, cs[2][1] * 0.8 + cs[0][1] * 0.2, 0]);
  }
  const want = S.kind === 'city' ? 150 : S.kind === 'town' ? 70 : 26; let got = 0;
  const maxR = S.kind === 'city' ? G.cfg.ring - 6 : S.r + 18;
  for (let t = 0; t < want * 30 && got < want; t++) {
    const ang = rand(0, 6.283), rr = Math.sqrt(rng()) * maxR; const x = S.x + Math.sin(ang) * rr, z = S.z + Math.cos(ang) * rr;
    if (rr < S.plaza + 3 || roadDist(x, z) < 4.2 || hAt(x, z) < WATER + 1.5) continue;
    // nothing is planted on the paved centre (the square, the church block and, in the city, the blocks facing them)
    if (G) { const du = (x - S.x) * G.u[0] + (z - S.z) * G.u[1], dv = (x - S.x) * G.v[0] + (z - S.z) * G.v[1], pu = G.cfg.L + G.cfg.SU, pv = G.cfg.D + G.cfg.SV; const cityS = S.kind === 'city'; if (du > (cityS ? -1.5 : -0.5) * pu - 3 && du < 1.5 * pu + 3 && Math.abs(dv) < (cityS ? 1.5 : 0.5) * pv + 3) continue; }
    if (rects.some(o => obbOverlap({ x, z, yaw: 0, hw: 3.2, hd: 3.2 }, o))) continue;
    if (TOWN_TREES.some(q => Math.hypot(q[0] - x, q[1] - z) < 5.5)) continue;
    TOWN_TREES.push([x, z, rng() < 0.3 ? 1 : 0]); got++;
  }
}
log('buildings', BUILDINGS.length, SETTLEMENTS.map(s => s.id + ':' + s.buildings.length).join(' '));

// city walls + gates
const GATE_SCALE = 1.25;
// A gate is the kit's gateway arch, scaled up to stand above the curtain wall, between two round towers.
function placeGate(S, mid, dir) {
  const g = CAT['castle/wall_gate'], tw = CAT['castle/tower_round'];
  const half = g.d * GATE_SCALE / 2, yaw = Math.atan2(dir[0], dir[1]);
  const lx = Math.cos(yaw), lz = -Math.sin(yaw), off = -g.cx * GATE_SCALE;      // centre the arch's thickness on the wall line
  WALLS.push({ m: 'castle/wall_gate', x: +(mid[0] - dir[0] * half + lx * off).toFixed(2), y: +(hAt(mid[0], mid[1]) - 0.25).toFixed(2), z: +(mid[1] - dir[1] * half + lz * off).toFixed(2), r: +yaw.toFixed(4), s: GATE_SCALE });
  for (const sgn of [-1, 1]) { const t = half + tw.w / 2 - 0.6; const p = [mid[0] + dir[0] * sgn * t, mid[1] + dir[1] * sgn * t]; WALLS.push({ m: 'castle/tower_round', x: +p[0].toFixed(2), y: +(hAt(p[0], p[1]) - 1.2).toFixed(2), z: +p[1].toFixed(2), r: 0, s: 1 }); }
  const out = [lx, lz].map(v => v * (lx * (mid[0] - S.x) + lz * (mid[1] - S.z) > 0 ? 1 : -1));
  addProp('props/street_lantern', mid[0] + out[0] * 7 + dir[0] * 5.5, mid[1] + out[1] * 7 + dir[1] * 5.5, yaw);
  S.gates.push(mid);
}
function wallRing(S, R, towersEvery, sink) {
  const L = WALL_L; const Nseg = Math.max(8, Math.round(Math.PI * 2 * R / L)); const Rr = L / (2 * Math.sin(Math.PI / Nseg));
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
    if (isGate) { placeGate(S, [(p0[0] + p1[0]) / 2, (p0[1] + p1[1]) / 2], [dx / L, dz / L]); continue; }
    const thick = 4.17; const ox = Math.cos(yaw) * -thick / 2, oz = -Math.sin(yaw) * -thick / 2;
    WALLS.push({ m: rng() < 0.5 ? 'castle/wall_thick' : 'castle/wall_thick_loopholes', x: +(p0[0] + ox).toFixed(2), y: +y.toFixed(2), z: +(p0[1] + oz).toFixed(2), r: +yaw.toFixed(4), s: 1 });
    if (k % towersEvery === 0) WALLS.push({ m: 'castle/tower_round', x: +p0[0].toFixed(2), y: +(hAt(p0[0], p0[1]) - 1.2).toFixed(2), z: +p0[1].toFixed(2), r: 0, s: 1 });
  }
}
// The city's medieval ring was rebuilt as an artillery fortress: straight curtains between pointed bastions.
// planTrace works out the outline (walked in steps of one wall module so the pieces meet end to end) and which
// pieces are gates; buildTrace places the masonry once the ground has its final shape.
function planTrace(S, R0, nB, depth, halfW, gates) {
  const L = WALL_L, TWO = Math.PI * 2, wrap = (a) => Math.atan2(Math.sin(a), Math.cos(a));
  // turn the star so no gate sits in a bastion
  let phase = 0, best = -1;
  for (let t = 0; t < 60; t++) { const ph = t / 60 * TWO / nB; let mn = 9; for (const g of gates) for (let k = 0; k < nB; k++) mn = Math.min(mn, Math.abs(wrap(g - ph - k * TWO / nB))); if (mn > best) { best = mn; phase = ph; } }
  // a bastion that would stand in the water is left out
  const deep = []; for (let k = 0; k < nB; k++) { const a = phase + k * TWO / nB; let dry = true; for (const rr of [R0 + depth * 0.5, R0 + depth + 6]) for (const da of [-halfW, 0, halfW]) if (hAt(S.x + Math.sin(a + da) * rr, S.z + Math.cos(a + da) * rr) < WATER + 1.2) dry = false; deep.push(dry ? depth : 0); }
  const outline = (Rb) => {
    const Rf = (a) => { let add = 0; for (let k = 0; k < nB; k++) { const d = Math.abs(wrap(a - phase - k * TWO / nB)); if (d < halfW) add = Math.max(add, deep[k] * (1 - d / halfW)); } return Rb + add; };
    const pt = (a) => [S.x + Math.sin(a) * Rf(a), S.z + Math.cos(a) * Rf(a)];
    const pts = [pt(0)]; let ang = 0;
    for (let guard = 0; guard < 400; guard++) { let lo = ang, hi = ang + 0.3; const last = pts[pts.length - 1]; for (let it = 0; it < 32; it++) { const mid = (lo + hi) / 2; const q = pt(mid); if (Math.hypot(q[0] - last[0], q[1] - last[1]) < L) lo = mid; else hi = mid; } ang = hi; if (ang >= TWO) break; pts.push(pt(ang)); }
    return { pts, gap: Math.hypot(pts[0][0] - pts[pts.length - 1][0], pts[0][1] - pts[pts.length - 1][1]) };
  };
  let o = null; for (let dR = -3; dR <= 3; dR += 0.02) { const c = outline(R0 + dR); if (!o || Math.abs(c.gap - L) < Math.abs(o.gap - L)) o = c; }
  const pts = o.pts, n = pts.length;
  const mids = pts.map((p, k) => { const q = pts[(k + 1) % n]; return [(p[0] + q[0]) / 2, (p[1] + q[1]) / 2]; });
  const midAng = mids.map(m => Math.atan2(m[0] - S.x, m[1] - S.z));
  const nearestSeg = (g, pool) => { let bk = -1, bd = 9; for (const k of pool) { const d = Math.abs(wrap(g - midAng[k])); if (d < bd) { bd = d; bk = k; } } return bk; };
  const all = mids.map((_, k) => k);
  const gateSeg = new Set(gates.map(g => nearestSeg(g, all)));
  const gateAt = (ang) => { const k = nearestSeg(ang, [...gateSeg]); const p0 = pts[k], p1 = pts[(k + 1) % n]; let nx = (p1[1] - p0[1]) / L, nz = -(p1[0] - p0[0]) / L; if (nx * (mids[k][0] - S.x) + nz * (mids[k][1] - S.z) < 0) { nx = -nx; nz = -nz; } return { c: mids[k], n: [nx, nz], k }; };
  log('wall plan: bastions', deep.filter(Boolean).length, 'of', nB, '| pieces', n, '| closing gap', (o.gap - L).toFixed(2), '| gates', gateSeg.size);
  return { S, R0, nB, depth, phase, deep, pts, mids, gateSeg, gateAt };
}
function buildTrace(T, sink) {
  const { S, pts, mids, gateSeg, deep, nB, R0, depth, phase } = T; const L = WALL_L, n = pts.length, TWO = Math.PI * 2;
  const wrap = (a) => Math.atan2(Math.sin(a), Math.cos(a));
  const yawOf = (k) => { const p0 = pts[k], p1 = pts[(k + 1) % n]; return Math.atan2(p1[0] - p0[0], p1[1] - p0[1]); };
  const tower = (p) => WALLS.push({ m: 'castle/tower_round', x: +p[0].toFixed(2), y: +(hAt(p[0], p[1]) - 1.2).toFixed(2), z: +p[1].toFixed(2), r: 0, s: 1 });
  S.gates = [];
  for (let k = 0; k < n; k++) {
    const p0 = pts[k], p1 = pts[(k + 1) % n], yaw = yawOf(k);
    if (gateSeg.has(k)) { placeGate(S, mids[k], [(p1[0] - p0[0]) / L, (p1[1] - p0[1]) / L]); continue; }
    const turn = Math.abs(wrap(yaw - yawOf((k + n - 1) % n)));
    const y = Math.min(hAt(p0[0], p0[1]), hAt(p1[0], p1[1]), hAt(mids[k][0], mids[k][1])) - sink;
    const thick = 4.17; const ox = Math.cos(yaw) * -thick / 2, oz = -Math.sin(yaw) * -thick / 2;
    WALLS.push({ m: rng() < 0.5 ? 'castle/wall_thick' : 'castle/wall_thick_loopholes', x: +(p0[0] + ox).toFixed(2), y: +y.toFixed(2), z: +(p0[1] + oz).toFixed(2), r: +yaw.toFixed(4), s: 1 });
    // a tower at every salient and re-entrant angle (the gate towers already cover the corners next to a gate)
    if (turn > 0.3 && !gateSeg.has((k + n - 1) % n)) tower(p0);
  }
  // guns on the bastion points
  for (let k = 0; k < nB; k++) { if (!deep[k]) continue; const a = phase + k * TWO / nB; for (const da of [-0.045, 0.045]) { const rr = R0 + depth * 0.45; addProp('props/cannon', S.x + Math.sin(a + da) * rr, S.z + Math.cos(a + da) * rr, a + da * 6); } }
}
const CITY = siteById.hernsberg;
buildTrace(TRACE, 1.6);
// castle: small ring of walls + keep
wallRing(CASTLE, CASTLE_WALL_R, 2, 1.0);
{
  const S = CASTLE; S.pois = [[S.x, S.z]]; S.buildings = [];
  const keep = addBuilding('buildings/house_tower', S.x - 6, S.z - 4, rand(0, 6), S, { maxStep: 8 }); if (keep) S.buildings.push(keep);
  const hall = addBuilding('buildings/house_long_hall', S.x + 10, S.z + 9, rand(0, 6), S, { maxStep: 8 }); if (hall) S.buildings.push(hall);
  addProp('props/well', S.x + 8, S.z - 10, 0);
  S.y = +hAt(S.x, S.z).toFixed(2);
}
// harbour dressing: landing stages out into the water, moored boats, ships at anchor, an inn and stores on the quay.
// Docks and ships go in WALLS so they are drawn at building range (they are landmarks from across the bay).
for (const Hb of HARBOURS) {
  const { S, dx, dz, x, z, city } = Hb;      // x, z: first wet point on the line from the centre
  const tx = dz, tz = -dx;                   // along the shore
  const yawOut = Math.atan2(dx, dz);
  const nd = city ? 3 : 1;
  for (let k = 0; k < nd; k++) {
    const off = (k - (nd - 1) / 2) * 15;
    const sx = x - dx * 14 + tx * off, sz = z - dz * 14 + tz * off; let t = 0;
    while (t < 44 && hAt(sx + dx * t, sz + dz * t) > WATER + 0.25) t += 1;
    const c = CAT['props/dock']; const cx0 = sx + dx * (t + c.d / 2 - 3), cz0 = sz + dz * (t + c.d / 2 - 3);
    WALLS.push({ m: 'props/dock', x: +cx0.toFixed(2), y: WATER - 1.6, z: +cz0.toFixed(2), r: +yawOut.toFixed(3), s: 1 });
    for (const sd of [-1, 1]) if (rng() < 0.8) { const bx = cx0 + tx * sd * 4.4 + dx * rand(-3, 5), bz = cz0 + tz * sd * 4.4 + dz * rand(-3, 5); if (hAt(bx, bz) < WATER - 0.3) PROPS.push({ m: 'props/rowboat', x: +bx.toFixed(2), y: WATER - 0.2, z: +bz.toFixed(2), r: +(yawOut + rand(-0.4, 0.4)).toFixed(3), s: 1 }); }
  }
  if (!city) { S.pois.push([x - dx * 5, z - dz * 5]); continue; }
  const ships = [];
  for (let t = 0; t < 400 && ships.length < 3; t++) {
    const out = rand(55, 240), lat = rand(-170, 170); const px = x + dx * out + tx * lat, pz = z + dz * out + tz * lat;
    if (hAt(px, pz) > -5 || ships.some(p => Math.hypot(p.x - px, p.z - pz) < 70)) continue;
    const sp = { m: ships.length === 0 ? 'props/ship_b' : 'props/ship_a', x: +px.toFixed(2), y: WATER - 1.4, z: +pz.toFixed(2), r: +rand(0, 6.28).toFixed(3), s: ships.length === 2 ? 0.75 : 1 };
    ships.push(sp); WALLS.push(sp);
  }
  // the quay is narrow under the walls, so each waterfront building takes the first spot along the shore with room
  for (const m of ['buildings/harbour_inn', 'buildings/house_long_hall', 'buildings/tavern_timber', 'buildings/house_long_hall']) {
    let done = false;
    for (let lat = 16; lat <= 150 && !done; lat += 9) for (const sgn of [1, -1]) {
      if (done) break;
      // slide along the shore, then find the waterline on that line and step back from it
      const ox = S.x + tx * lat * sgn, oz = S.z + tz * lat * sgn; let rr = 0; while (rr < 400 && hAt(ox + dx * rr, oz + dz * rr) > WATER + 0.6) rr += 2;
      const back = CAT[m].d / 2 + 7; const bx = ox + dx * (rr - back), bz = oz + dz * (rr - back);
      if (Math.hypot(bx - S.x, bz - S.z) < outerR(S) + CAT[m].d / 2 + 3) continue;
      const bb = addBuilding(m, bx, bz, yawOut, S, { maxStep: 5 }); if (bb) { S.buildings.push(bb); done = true; }
    }
  }
  for (const lat of [-8, 8]) {
    const px = x - dx * 7 + tx * lat, pz = z - dz * 7 + tz * lat; if (hAt(px, pz) > WATER + 0.4) addProp('props/cannon', px, pz, yawOut);
    addProp('props/street_lantern', x - dx * 12 + tx * lat * 0.6, z - dz * 12 + tz * lat * 0.6, 0);
  }
  for (let k = 0; k < 8; k++) { const px = x - dx * rand(6, 13) + tx * rand(-14, 14), pz = z - dz * rand(6, 13) + tz * rand(-14, 14); if (roadDist(px, pz) > 0.8 && hAt(px, pz) > WATER + 0.4) addProp(pick(['props/barrel', 'props/wine_barrel']), px, pz, rand(0, 6)); }
  S.pois.push([x - dx * 8 + tx * 3, z - dz * 8 + tz * 3], [x - dx * 13 + tx * 9, z - dz * 13 + tz * 9], [x - dx * 13 - tx * 9, z - dz * 13 - tz * 9]);
  log('harbour', S.id, 'ships', ships.length);
}
log('walls', WALLS.length);

// ------------------------------------------------------------------ 5. farmland belts (+ fence lines, hedgerows)
// Land use follows distance from each settlement: a belt of long strip fields and fenced pastures around it,
// a ~260 m transition of meadows and hedgerows, then forest. farmR is where the farmland belt ends.
const FARM_R = { city: 640, town: 440, village: 300, castle: 90, estate: 300 };
for (const S of ALL_SITES) S.farmR = FARM_R[S.kind];
const farmDist = (x, z) => { let m = 1e9; for (const S of ALL_SITES) m = Math.min(m, Math.hypot(x - S.x, z - S.z) - S.farmR); return m; };

// Farmsteads along the roads through the farm belts: a farmhouse facing the road, a barn beside it, a cart and hives.
const FARMSTEADS = [];
for (const R of ROADS) {
  if (R.quay) continue;
  let next = rand(110, 240), acc = 0;
  for (let i = 3; i < R.pts.length - 3; i++) {
    acc += 4; if (acc < next) continue;
    const [x, , z] = R.pts[i];
    if (farmDist(x, z) > -40 || ALL_SITES.some(S => Math.hypot(x - S.x, z - S.z) < outerR(S) + 75)) continue;
    const tx = R.pts[i + 1][0] - R.pts[i - 1][0], tz = R.pts[i + 1][2] - R.pts[i - 1][2]; const tl = Math.hypot(tx, tz) || 1; const ux = tx / tl, uz = tz / tl, nx = uz, nz = -ux;
    const side = rng() < 0.5 ? -1 : 1; const m = pick(['buildings/farmhouse_stone', 'buildings/farmhouse_stone', 'buildings/cottage_glenpine']);
    const off = R.w / 2 + 9 + CAT[m].d / 2; const bx = x + nx * side * off, bz = z + nz * side * off;
    if (FARMSTEADS.some(f => Math.hypot(f.x - bx, f.z - bz) < 170)) continue;
    const yaw = Math.atan2(-nx * side, -nz * side);
    if (!addBuilding(m, bx, bz, yaw, null, { maxStep: 4 })) continue;
    acc = 0; next = rand(230, 420);
    addBuilding('buildings/barn_timber', bx + ux * 21 + nx * side * 5, bz + uz * 21 + nz * side * 5, yaw + (rng() < 0.5 ? Math.PI / 2 : 0), null, { maxStep: 4 });
    const yx = bx - ux * 11 + nx * side * 2, yz = bz - uz * 11 + nz * side * 2;
    if (roadDist(yx, yz) > 2) addProp('props/farm_cart', yx, yz, rand(0, 6));
    for (let k = 0; k < 3; k++) { const hx = bx - ux * (14 + k * 1.2) + nx * side * 9, hz = bz - uz * (14 + k * 1.2) + nz * side * 9; if (roadDist(hx, hz) > 2) addProp('props/beehive', hx, hz, rand(0, 6)); }
    FARMSTEADS.push({ x: bx, z: bz, yard: [bx - ux * 9 + nx * side * 4, bz - uz * 9 + nz * side * 4] });
  }
}
log('farmsteads', FARMSTEADS.length);

// Open fields. Each settlement's belt is cut into furlongs (~240 m squares); a furlong is ploughed as a set of
// parallel strips ~20 m wide and ~220 m long, each strip its own crop, and neighbouring furlongs run at right
// angles, as in an unenclosed 18th-century field system. Some furlongs are fenced pasture (four paddocks).
const fieldRects = [];
const HEDGES = [], SHEAVES = [], WORKERS = [], PENS = [];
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
// kind -> id written to the field map (shaders and the crop renderer key off it)
const FIELD_ID = { plowed: 1, wheat: 2, barley: 3, rye: 4, oats: 5, flax: 6, rape: 7, clover: 8, turnip: 9, stubble: 10, hay: 11, pasture: 12 };
const FIELD_KINDS = [['plowed', 0.09], ['wheat', 0.24], ['barley', 0.12], ['rye', 0.1], ['oats', 0.09], ['flax', 0.05], ['rape', 0.06], ['clover', 0.08], ['turnip', 0.06], ['stubble', 0.06], ['hay', 0.05]];
const pickKind = () => { let r = rng(); for (const [k, w] of FIELD_KINDS) { r -= w; if (r <= 0) return k; } return 'wheat'; };
function fenceLine(ax, az, bx, bz) { const L = Math.hypot(bx - ax, bz - az); const n = Math.max(1, Math.round(L / 3)); const line = []; for (let k = 0; k <= n; k++) { const t = k / n; const px = ax + (bx - ax) * t, pz = az + (bz - az) * t; line.push([+px.toFixed(2), +hAt(px, pz).toFixed(2), +pz.toFixed(2)]); } FENCES.push(line); }
function tryParcel(S, r, step) {
  const { x, z, yaw, hw, hd } = r;
  const cs = corners(r).slice(0, 4);
  if (cs.some(([cx, cz]) => Math.hypot(cx - S.x, cz - S.z) < outerR(S) + 18)) { REJ.town++; return false; }
  if (Math.hypot(x - S.x, z - S.z) > S.farmR) { REJ.far++; return false; }
  if (ALL_SITES.some(o => o !== S && cs.some(([cx, cz]) => Math.hypot(cx - o.x, cz - o.z) < outerR(o) + 18))) { REJ.other++; return false; }
  let mn = 1e9, mx = -1e9; const c = Math.cos(yaw), s = Math.sin(yaw);
  for (let uu = -1; uu <= 1; uu += 0.5) for (let vv = -1; vv <= 1; vv += 0.125) {
    const px = x + uu * hw * c + vv * hd * s, pz = z - uu * hw * s + vv * hd * c;
    const h = hAt(px, pz); if (h < WATER + 1.5) { REJ.water++; return false; } if (roadDist(px, pz) < 2.5) { REJ.road++; return false; } mn = Math.min(mn, h); mx = Math.max(mx, h);
  }
  if (mx - mn > step) { REJ.slope++; return false; }
  if (rects.some(o => obbOverlap({ ...r, hw: hw + 3, hd: hd + 3 }, o))) { REJ.building++; return false; }
  let taken = 0, total = 0; rectCells(r, 0, (k) => { total++; if (fieldMask[k]) taken++; });
  if (taken > total * 0.1) { REJ.taken++; return false; }
  return true;
}
function commitParcel(r, kind) {
  const { x, z, yaw, hw, hd } = r;
  rectCells(r, 0, (k) => { fieldMask[k] = kind === 'pasture' ? 2 : 1; });
  r.kind = kind; r.tint = rng(); fieldRects.push(r);
  FIELDS.push({ x: +x.toFixed(1), z: +z.toFixed(1), yaw: +yaw.toFixed(3), hw: +hw.toFixed(1), hd: +hd.toFixed(1), kind });
  const c = Math.cos(yaw), s = Math.sin(yaw);
  const P = (lx, lz) => [x + lx * c + lz * s, z - lx * s + lz * c];
  if (kind === 'pasture') {
    // fenced all round, with a gate gap at one corner
    const e = 1.2, A = P(-hw - e, -hd - e), Bp = P(hw + e, -hd - e), C = P(hw + e, hd + e), D = P(-hw - e, hd + e), G0 = P(-hw - e + 5, -hd - e);
    fenceLine(G0[0], G0[1], Bp[0], Bp[1]); fenceLine(Bp[0], Bp[1], C[0], C[1]); fenceLine(C[0], C[1], D[0], D[1]); fenceLine(D[0], D[1], A[0], A[1]);
    PENS.push({ x: +x.toFixed(1), z: +z.toFixed(1), yaw: +yaw.toFixed(3), hw: +(hw - 3).toFixed(1), hd: +(hd - 3).toFixed(1) });
  }
  if (kind === 'stubble') {
    // stooks of sheaves standing in rows along the strip
    for (let lz = -hd + 6; lz <= hd - 6; lz += rand(9, 13)) for (const lx of [-hw * 0.5, hw * 0.5]) if (rng() < 0.85) { const q = P(lx + rand(-1, 1), lz + rand(-1.5, 1.5)); SHEAVES.push([q[0], q[1], rand(0, 6.28), rand(0.85, 1.1)]); }
  }
  if (kind !== 'pasture' && kind !== 'plowed' && rng() < 0.16) {
    // a labourer walking the balk beside the strip
    const a0 = P(-hw - 1.6, -hd * 0.8), a1 = P(-hw - 1.6, hd * 0.8);
    if (roadDist(a0[0], a0[1]) > 2 && roadDist(a1[0], a1[1]) > 2) WORKERS.push({ pts: [[+a0[0].toFixed(1), +a0[1].toFixed(1)], [+a1[0].toFixed(1), +a1[1].toFixed(1)]] });
  }
}
for (const S of [...SETTLEMENTS, CASTLE]) {
  // the field system follows the town grid, or the main road through the village
  let a = GRIDS[S.id] ? GRIDS[S.id].a : (S.axis ?? 0);
  if (!GRIDS[S.id] && S.axis === undefined) { const R0 = ROADS.find(R => R.a === S.id || R.b === S.id); if (R0) { const pts = R0.a === S.id ? R0.pts : [...R0.pts].reverse(); const p = pts.find(q => Math.hypot(q[0] - S.x, q[2] - S.z) > S.r) || pts[pts.length - 1]; a = Math.atan2(p[0] - S.x, p[2] - S.z); } }
  const u = [Math.sin(a), Math.cos(a)], v = [Math.cos(a), -Math.sin(a)];
  const F = 244, STRIP = 24.5, LEN = 226;         // furlong pitch, strip pitch, strip length
  const nF = Math.ceil(S.farmR / F) + 1;
  for (let fj = -nF; fj <= nF; fj++) for (let fi = -nF; fi <= nF; fi++) {
    const cu = fi * F, cv = fj * F;
    const fx = S.x + u[0] * cu + v[0] * cv, fz = S.z + u[1] * cu + v[1] * cv;
    if (Math.hypot(cu, cv) > S.farmR + F * 0.7) continue;
    const turned = ((fi + fj) & 1) === 1;
    const yaw = a + (turned ? Math.PI / 2 : 0);          // strips run along local +Z of this yaw
    const c = Math.cos(yaw), s = Math.sin(yaw);
    const L = (lx, lz) => [fx + lx * c + lz * s, fz - lx * s + lz * c];
    if (rng() < 0.24) {
      // pasture furlong: four paddocks
      for (const [qx, qz] of [[-1, -1], [1, -1], [1, 1], [-1, 1]]) {
        const hw = F / 4 - 7 + rand(-2, 0), hd = F / 4 - 7 + rand(-2, 0); const q = L(qx * F / 4, qz * F / 4);
        const r = { x: q[0], z: q[1], yaw, hw, hd };
        if (tryParcel(S, r, 30)) commitParcel(r, 'pasture');
        else { const r2 = { x: q[0], z: q[1], yaw, hw: hw * 0.55, hd: hd * 0.55 }; if (tryParcel(S, r2, 20)) commitParcel(r2, 'pasture'); }
      }
      continue;
    }
    const nS = Math.floor((F - 14) / STRIP);
    for (let k = 0; k < nS; k++) {
      const lx = (k - (nS - 1) / 2) * STRIP;
      const hw = STRIP / 2 - rand(1.3, 2.2);
      // one full-length strip; where a road, shore or steep bank is in the way, two half strips; failing that, quarters
      const tries = [[[0, LEN / 2 - rand(0, 6)]], [[-LEN / 4 - 1, LEN / 4 - 4], [LEN / 4 + 1, LEN / 4 - 4]], [[-LEN * 3 / 8, LEN / 8 - 3], [-LEN / 8, LEN / 8 - 3], [LEN / 8, LEN / 8 - 3], [LEN * 3 / 8, LEN / 8 - 3]]];
      const steps = [36, 22, 14];
      for (let t = 0; t < tries.length; t++) {
        const made = [];
        for (const [lz, hd] of tries[t]) { const q = L(lx, lz); const r = { x: q[0], z: q[1], yaw, hw, hd }; if (tryParcel(S, r, steps[t])) made.push(r); }
        if (!made.length) continue;
        const kind = pickKind();
        for (const r of made) commitParcel(r, t === 0 || rng() < 0.6 ? kind : pickKind());
        break;
      }
    }
    // a hedgerow with standard trees along one side of the furlong
    if (rng() < 0.6) { const side = rng() < 0.5 ? -1 : 1; for (let lz = -F / 2 + 6; lz <= F / 2 - 6; lz += rand(5, 9)) { const q = L(side * (F / 2 - 3.2), lz); HEDGES.push([q[0], q[1]]); } }
  }
  // windmill on village/town outskirts
  if (S.kind === 'town' || S.kind === 'village') if (rng() < 0.7) for (let t = 0; t < 60; t++) { const ang = rand(0, 6.28), rr = S.r + rand(25, 70); const b = addBuilding('buildings/windmill', S.x + Math.sin(ang) * rr, S.z + Math.cos(ang) * rr, rand(0, 6.28), S, { maxStep: 3 }); if (b) { S.buildings.push(b); break; } }
}
for (const id of ['kiefer', 'hochwald', 'velmark']) { const S = siteById[id]; for (let t = 0; t < 60; t++) { const ang = rand(0, 6.28), rr = S.r + rand(20, 60); const b = addBuilding('buildings/sawmill', S.x + Math.sin(ang) * rr, S.z + Math.cos(ang) * rr, rand(0, 6.28), S, { maxStep: 4 }); if (b) { S.buildings.push(b); break; } } }
// watchtowers on high road points between settlements
for (const R of ROADS) { if (R.pts.length < 120) continue; let bi = -1, bh = -1e9; for (let i = 30; i < R.pts.length - 30; i++) if (R.pts[i][1] > bh) { bh = R.pts[i][1]; bi = i; } const [x, , z] = R.pts[bi]; const tx = R.pts[bi + 1][0] - R.pts[bi - 1][0], tz = R.pts[bi + 1][2] - R.pts[bi - 1][2]; const tl = Math.hypot(tx, tz); const nx = tz / tl, nz = -tx / tl; addBuilding('buildings/watchtower', x + nx * (R.w / 2 + 9), z + nz * (R.w / 2 + 9), Math.atan2(-nx, -nz), null, { maxStep: 6 }); }
for (const [x, z, yaw, sc] of SHEAVES) addProp('props/wheat_sheaf', x, z, yaw, +sc.toFixed(2));
// milestones every ~480 m along the roads
for (const R of ROADS) { if (R.quay) continue; for (let i = 60; i < R.pts.length - 20; i += 120) { const [x, , z] = R.pts[i]; if (ALL_SITES.some(S => Math.hypot(x - S.x, z - S.z) < S.r + 20)) continue; const tx = R.pts[i + 1][0] - R.pts[i - 1][0], tz = R.pts[i + 1][2] - R.pts[i - 1][2]; const tl = Math.hypot(tx, tz) || 1; addProp('props/milestone', x + tz / tl * (R.w / 2 + 1.3), z - tx / tl * (R.w / 2 + 1.3), Math.atan2(-tz, tx)); } }
const kindCount = {}; for (const f of FIELDS) kindCount[f.kind] = (kindCount[f.kind] || 0) + 1;
log('fields', FIELDS.length, JSON.stringify(kindCount), 'fences', FENCES.length, 'hedge pts', HEDGES.length, 'sheaves', SHEAVES.length, 'workers', WORKERS.length, 'rejected', JSON.stringify(REJ));

// ------------------------------------------------------------------ 6. splat map (R road dirt, G cobble, B signed distance to the road centre line, A forest floor)
// and field map (R crop id * 20, G coverage, B row direction, A per-field tint)
const SPL = new Uint8Array(N * N * 4);
// Forest density: zero in farmland belts, ramps up over ~260 m beyond them, with natural clearings and a treeline.
const forestDensity = (x, z, h) => {
  const ramp = smoothstep(10, 170, farmDist(x, z));
  const clearing = smoothstep(0.33, 0.46, fbm(nC, x / 700 + 40, z / 700 - 20, 4));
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
    if (S.kind === 'estate') { dirt = Math.max(dirt, plaza * 0.9); }
    else if (S.kind === 'village') { dirt = Math.max(dirt, plaza, (1 - smoothstep(S.r * 0.5, S.r, d)) * smoothstep(0.1, 0.5, fbm(nE, x / 25, z / 25, 2)) * 0.7); }
    else {
      const G = GRIDS[S.id]; let sq = plaza;
      if (G) {
        // the square, the church block and (in the city) every block that faces the square are paved wall to wall
        const du = (x - S.x) * G.u[0] + (z - S.z) * G.u[1], dv = (x - S.x) * G.v[0] + (z - S.z) * G.v[1]; const pu = G.cfg.L + G.cfg.SU, pv = G.cfg.D + G.cfg.SV, e = jit * 1.6;
        const city = S.kind === 'city'; const u0 = city ? -1.5 * pu : -0.5 * pu, u1 = 1.5 * pu, hv = city ? 1.5 * pv : 0.5 * pv;
        sq = smoothstep(u0 - 1, u0 + 1, du + e) * (1 - smoothstep(u1 - 1, u1 + 1, du + e)) * (1 - smoothstep(hv - 1, hv + 1, Math.abs(dv) + e));
      }
      cobble = Math.max(cobble, sq);
      // everywhere else inside the town the ground is trodden earth (yards, lanes, the foot of the wall)
      const inside = S.kind === 'city' ? 1 - smoothstep(S.r - 9, S.r + 1, d) : 1 - smoothstep(S.r * 0.72, S.r * 0.98, d);
      dirt = Math.max(dirt * (1 - sq), inside * (0.6 + 0.3 * smoothstep(-0.2, 0.5, fbm(nE, x / 16, z / 16, 2))) * (1 - sq));
    }
  }
  { const d = Math.hypot(x - CASTLE.x, z - CASTLE.z); cobble = Math.max(cobble, 1 - smoothstep(28, 32, d + jit)); }
  SPL[k * 4] = Math.round(clamp(dirt, 0, 1) * 255); SPL[k * 4 + 1] = Math.round(clamp(cobble, 0, 1) * 255);
  // cart-track profile needs to know how far left/right of the centre line a pixel is: +-8 m packed into 0..1
  const rs = (rk === 0 || rk === 3) && RD[k] < 1e8 ? clamp(RS[k], -8, 8) : 8;
  SPL[k * 4 + 2] = Math.round((0.5 + rs / 16) * 255);
  SPL[k * 4 + 3] = Math.round(forestDensity(x, z, H[k]) * 255);
}
const FLD = new Uint8Array(N * N * 4);
for (const f of fieldRects) {
  const reach = Math.max(f.hw, f.hd) + 3; const c = Math.cos(f.yaw), s = Math.sin(f.yaw);
  const id = FIELD_ID[f.kind] * 20, rowDir = Math.round((((f.yaw % Math.PI) + Math.PI) % Math.PI) / Math.PI * 255), tint = Math.round(f.tint * 255);
  forBox(f.x - reach, f.z - reach, f.x + reach, f.z + reach, (i, j, x, z, k) => {
    const dx = x - f.x, dz = z - f.z; const lx = dx * c - dz * s, lz = dx * s + dz * c; const e = Math.max(Math.abs(lx) - f.hw, Math.abs(lz) - f.hd);
    const w = 1 - smoothstep(-1.4, 0.6, e); if (w <= 0) return;
    const wb = Math.round(w * 255);
    if (wb >= FLD[k * 4 + 1]) { FLD[k * 4] = id; FLD[k * 4 + 1] = wb; FLD[k * 4 + 2] = rowDir; FLD[k * 4 + 3] = tint; }
    SPL[k * 4 + 3] = Math.round(SPL[k * 4 + 3] * (1 - w));
  });
}
for (let pass = 0; pass < 2; pass++) {
  const src = FLD.slice();
  for (let j = 1; j < N - 1; j++) for (let i = 1; i < N - 1; i++) {
    const k = ID(i, j) * 4; if (src[k]) continue;
    let bw = -1, bk = -1; for (const d of [-1, 1, -N, N, -N - 1, -N + 1, N - 1, N + 1]) { const q = k + d * 4; if (src[q] && src[q + 1] > bw) { bw = src[q + 1]; bk = q; } }
    if (bk >= 0) { FLD[k] = src[bk]; FLD[k + 2] = src[bk + 2]; FLD[k + 3] = src[bk + 3]; }
  }
}
log('splat');

// ------------------------------------------------------------------ 7. vegetation + rocks
const VEG = { 'nature/pine': [], 'nature/scots_pine': [], 'nature/spruce': [], 'nature/oak': [], 'nature/oak_b': [], 'nature/pine_small': [], 'nature/birch_small': [], 'nature/bush': [], 'nature/bush_b': [], 'nature/fern': [], 'nature/reeds': [], 'nature/wildflowers': [], 'nature/rock_cluster': [], 'nature/boulder': [] };
const SMALL = new Set(['nature/bush', 'nature/bush_b', 'nature/fern', 'nature/reeds', 'nature/wildflowers']);
const ROCKS = new Set(['nature/rock_cluster', 'nature/boulder']);
const inField = (x, z, pad) => fmAt(x, z) || (pad > 0 && (fmAt(x + pad, z) || fmAt(x - pad, z) || fmAt(x, z + pad) || fmAt(x, z - pad)));
const nearSite = (x, z, pad) => ALL_SITES.some(S => Math.hypot(x - S.x, z - S.z) < outerR(S) + pad);
// building lookup on a 32 m grid
const BG = 32, BGN = 4096 / BG; const bgrid = Array.from({ length: BGN * BGN }, () => []);
for (const r of rects) { const reach = r.hw + r.hd + 6; for (let gz = Math.floor((r.z - reach + HALF) / BG); gz <= Math.floor((r.z + reach + HALF) / BG); gz++) for (let gx = Math.floor((r.x - reach + HALF) / BG); gx <= Math.floor((r.x + reach + HALF) / BG); gx++) if (gx >= 0 && gz >= 0 && gx < BGN && gz < BGN) bgrid[gz * BGN + gx].push(r); }
const nearBuilding = (x, z, pad = 2.5) => { const gx = Math.floor((x + HALF) / BG), gz = Math.floor((z + HALF) / BG); if (gx < 0 || gz < 0 || gx >= BGN || gz >= BGN) return false; for (const r of bgrid[gz * BGN + gx]) if (obbOverlap({ x, z, yaw: 0, hw: pad, hd: pad }, r)) return true; return false; };
// Forest: one candidate per ~6.5 m cell, so a closed wood stands at roughly one tree per 45 m2. Stands lean
// conifer or broadleaf by a slow noise so the woods read as spruce/pine blocks and oak/birch groves.
const TC = 6.5;
for (let gz = -HALF + 40; gz < HALF - 40; gz += TC) for (let gx = -HALF + 40; gx < HALF - 40; gx += TC) {
  const x = gx + rand(0, TC), z = gz + rand(0, TC); const h = hAt(x, z); if (h < WATER + 1.2) continue;
  const sl = slopeAt(x, z); if (sl > 0.95) continue;
  const fd = forestDensity(x, z, h);
  const p = fd * 0.95;
  const meadowTree = 0.0035 * (1 - fd);
  if (rng() > p + meadowTree) continue;
  if (nearSite(x, z, 25) || inField(x, z, 5)) continue;
  const stand = fbm(nD, x / 330 + 9, z / 330 - 4, 3) + (h - 90) / 260;      // > 0 conifer, < 0 broadleaf
  let m; const r = rng();
  if (p < 0.05) m = r < 0.6 ? 'nature/oak' : 'nature/oak_b';
  else if (stand > 0.18) m = r < 0.4 ? 'nature/spruce' : r < 0.64 ? 'nature/pine_small' : r < 0.82 ? 'nature/pine' : 'nature/scots_pine';
  else if (stand > -0.08) m = r < 0.26 ? 'nature/spruce' : r < 0.46 ? 'nature/pine_small' : r < 0.66 ? 'nature/oak' : r < 0.82 ? 'nature/oak_b' : r < 0.92 ? 'nature/scots_pine' : 'nature/pine';
  else m = r < 0.44 ? 'nature/oak' : r < 0.86 ? 'nature/oak_b' : r < 0.95 ? 'nature/spruce' : 'nature/pine_small';
  VEG[m].push([x, h - 0.15, z, rand(0, 6.283), rand(0.8, 1.3)]);
}
// understory and meadow plants
for (let gz = -HALF + 40; gz < HALF - 40; gz += 6) for (let gx = -HALF + 40; gx < HALF - 40; gx += 6) {
  const x = gx + rand(0, 6), z = gz + rand(0, 6); const h = hAt(x, z);
  if (h < WATER - 0.5) continue;
  const lake = Math.hypot(x, z) < 1500;
  // reeds stand in the shallows and on the wet margin of the lakes
  if (h < WATER + 0.55) { if (lake && h > WATER - 0.45 && fbm(nB, x / 60 + 3, z / 60, 2) > 0.05 && rng() < 0.55 && !nearSite(x, z, 4)) VEG['nature/reeds'].push([x, Math.max(h, WATER - 0.35) - 0.1, z, rand(0, 6.283), rand(0.75, 1.25)]); continue; }
  if (h < WATER + 1.4 || slopeAt(x, z) > 0.8 || nearSite(x, z, 12) || inField(x, z, 2)) continue;
  const fd = forestDensity(x, z, h); const r = rng();
  if (fd > 0.45) { if (r < 0.2) VEG['nature/fern'].push([x, h - 0.05, z, rand(0, 6.283), rand(0.8, 1.5)]); else if (r < 0.225) VEG[rng() < 0.5 ? 'nature/bush' : 'nature/bush_b'].push([x, h - 0.1, z, rand(0, 6.283), rand(0.7, 1.2)]); }
  else if (fd > 0.04) { if (r < 0.07) VEG[rng() < 0.6 ? 'nature/bush' : 'nature/bush_b'].push([x, h - 0.1, z, rand(0, 6.283), rand(0.7, 1.25)]); else if (r < 0.11) VEG['nature/wildflowers'].push([x, h - 0.02, z, rand(0, 6.283), rand(0.9, 1.6)]); }
  else if (r < 0.05 * smoothstep(0.0, 0.3, fbm(nC, x / 90 - 7, z / 90 + 2, 2))) VEG['nature/wildflowers'].push([x, h - 0.02, z, rand(0, 6.283), rand(0.9, 1.6)]);
}
// hedgerows between furlongs: bushes with a standard oak or birch every so often
for (const [x, z] of HEDGES) { if (inField(x, z, 0)) continue; const r = rng(); const m = r < 0.14 ? 'nature/oak' : r < 0.22 ? 'nature/oak_b' : r < 0.6 ? 'nature/bush' : 'nature/bush_b'; VEG[m].push([x, hAt(x, z) - 0.15, z, rand(0, 6.28), SMALL.has(m) ? rand(0.9, 1.4) : rand(0.75, 1.05)]); }
// formal planting at the country house
for (const [x, z] of AVENUES) VEG['nature/oak_b'].push([x, hAt(x, z) - 0.15, z, rand(0, 6.28), rand(0.92, 1.0)]);
// trees and shrubs in and around the settlements
for (const [x, z, kind] of TOWN_TREES) { const r = rng(); const m = kind ? (r < 0.6 ? 'nature/bush' : 'nature/bush_b') : (r < 0.55 ? 'nature/oak' : 'nature/oak_b'); VEG[m].push([x, hAt(x, z) - 0.15, z, rand(0, 6.28), kind ? rand(0.8, 1.3) : rand(0.55, 0.9)]); }
for (const [x, z] of GARDEN) VEG['nature/bush'].push([x, hAt(x, z) - 0.1, z, rand(0, 6.28), rand(0.62, 0.72)]);
// avenues along the highways: poplars through the farmland (a chaussee), oaks and birches elsewhere
for (const R of ROADS) {
  if (R.w < 4.5 || R.quay) continue;
  for (let i = 6; i < R.pts.length - 6; i += 3) {
    const [x, , z] = R.pts[i]; if (nearSite(x, z, 50)) continue;
    const farm = farmDist(x, z) < 0 && R.w >= 6;
    if (!farm && (i % 2 || fbm(nE, x / 400, z / 400, 2) < 0.12)) continue;
    if (farm && fbm(nE, x / 500 + 5, z / 500, 2) < -0.2) continue;
    const tx = R.pts[i + 1][0] - R.pts[i - 1][0], tz = R.pts[i + 1][2] - R.pts[i - 1][2]; const tl = Math.hypot(tx, tz); const nx = tz / tl, nz = -tx / tl;
    for (const side of [-1, 1]) {
      if (rng() < (farm ? 0.06 : 0.2)) continue;
      // through the farmland the highway is a planted avenue: one kind of tree, evenly sized, evenly spaced
      const am = farm ? 'nature/oak_b' : 'nature/oak'; const sc = farm ? rand(0.88, 0.98) : rand(0.85, 1.05);
      const off = R.w / 2 + 3.0 + CAT[am].w * sc * 0.42; const px = x + nx * side * off, pz = z + nz * side * off;
      if (inField(px, pz, 0)) continue;
      VEG[am].push([px, hAt(px, pz) - 0.15, pz, rand(0, 6.28), sc]);
    }
  }
}
// rocks
for (let gz = -HALF + 30; gz < HALF - 30; gz += 22) for (let gx = -HALF + 30; gx < HALF - 30; gx += 22) {
  const x = gx + rand(0, 22), z = gz + rand(0, 22); const h = hAt(x, z); if (h < WATER + 0.5) continue; const sl = slopeAt(x, z);
  const p = smoothstep(0.35, 0.85, sl) * 0.45 + smoothstep(240, 420, h) * 0.12 + 0.003;
  if (rng() > p) continue; if (nearSite(x, z, 10) || inField(x, z, 3)) continue;
  VEG[rng() < 0.55 ? 'nature/rock_cluster' : 'nature/boulder'].push([x, h - 0.4, z, rand(0, 6.28), rand(0.5, 1.5)]);
}
// Hard rule: nothing grows on a road, street or lane, or inside a building. Trunks keep 3.2 m (+ girth) from
// the road edge, small plants 1.3 m, rocks 5 m.
{ let dropped = 0;
  for (const [m, arr] of Object.entries(VEG)) {
    const keep = arr.filter(t => { const need = SMALL.has(m) ? 1.3 : ROCKS.has(m) ? 5 : 3.2 + CAT[m].w * t[4] * 0.06; return roadDist(t[0], t[2]) >= need && !nearBuilding(t[0], t[2], SMALL.has(m) ? 1 : 2.5); });
    dropped += arr.length - keep.length; VEG[m] = keep;
  }
  log('veg cleared from roads/buildings:', dropped);
}
log('veg', Object.entries(VEG).map(([k, v]) => k.split('/')[1] + ':' + v.length).join(' '));

// ------------------------------------------------------------------ 7b. animals
// Cattle and sheep in the paddocks, poultry in the village greens and farmyards, deer at the woodland edge.
const ANIMALS = [];
const addAnimal = (m, x, z, o = {}) => { if (hAt(x, z) < WATER + 0.6) return; ANIMALS.push({ m, x: +x.toFixed(1), z: +z.toFixed(1), r: +rand(0, 6.28).toFixed(2), s: +rand(0.88, 1.1).toFixed(2), roam: 12, ...o }); };
PENS.forEach((pen, pi) => {
  const cattle = rng() < 0.55; const n = Math.round(rand(4, 8) * (cattle ? 1 : 1.5));
  const c = Math.cos(pen.yaw), s = Math.sin(pen.yaw);
  const gx = rand(-pen.hw * 0.5, pen.hw * 0.5), gz = rand(-pen.hd * 0.5, pen.hd * 0.5);   // the herd keeps loosely together
  for (let k = 0; k < n; k++) { const lx = clamp(gx + rand(-18, 18), -pen.hw, pen.hw), lz = clamp(gz + rand(-18, 18), -pen.hd, pen.hd); addAnimal(cattle ? (rng() < 0.5 ? 'animals/cow' : 'animals/cow_brown') : (rng() < 0.6 ? 'animals/sheep' : 'animals/sheep_b'), pen.x + lx * c + lz * s, pen.z - lx * s + lz * c, { pen: pi }); }
});
for (const S of SETTLEMENTS) {
  if (S.kind === 'city') continue;
  const n = S.kind === 'town' ? 5 : 7;
  for (let k = 0; k < n; k++) { const ang = rand(0, 6.28), rr = rand(4, S.plaza + 8); const x = S.x + Math.sin(ang) * rr, z = S.z + Math.cos(ang) * rr; if (!nearBuilding(x, z, 1)) addAnimal('animals/hen', x, z, { roam: 9, home: [S.x, S.z] }); }
  if (S.kind !== 'town') for (let k = 0; k < 3; k++) { const x = S.x + rand(-9, 9) - 12, z = S.z + rand(-9, 9) + 10; if (!nearBuilding(x, z, 1)) addAnimal('animals/goose', x, z, { roam: 8, home: [S.x - 12, S.z + 10] }); }
}
for (const f of FARMSTEADS) {
  for (let k = 0; k < 5; k++) addAnimal('animals/hen', f.yard[0] + rand(-5, 5), f.yard[1] + rand(-5, 5), { roam: 7, home: f.yard });
  if (rng() < 0.5) for (let k = 0; k < 2; k++) addAnimal('animals/goose', f.yard[0] + rand(-6, 6), f.yard[1] + rand(-6, 6), { roam: 8, home: f.yard });
}
{ let groups = 0;
  for (let t = 0; t < 6000 && groups < 46; t++) {
    const x = rand(-1700, 1700), z = rand(-1700, 1700); const h = hAt(x, z); if (h < WATER + 3) continue;
    const fd = forestDensity(x, z, h); if (fd < 0.12 || fd > 0.75 || nearSite(x, z, 160) || roadDist(x, z) < 40 || inField(x, z, 10)) continue;
    if (ANIMALS.some(a => a.wild && Math.hypot(a.x - x, a.z - z) < 170)) continue;
    const stag = rng() < 0.22; const n = stag ? 1 : Math.round(rand(2, 4));
    for (let k = 0; k < n; k++) addAnimal(stag ? 'animals/stag' : 'animals/roe_deer', x + rand(-9, 9), z + rand(-9, 9), { roam: 45, home: [+x.toFixed(1), +z.toFixed(1)], wild: 1 });
    groups++;
  }
}
{ const c = {}; for (const a of ANIMALS) c[a.m.split('/')[1]] = (c[a.m.split('/')[1]] || 0) + 1; log('animals', ANIMALS.length, JSON.stringify(c), 'pens', PENS.length); }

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
      if (Math.hypot(x - S.x, z - S.z) > (S.navR || S.r * 1.05)) { prev = -1; continue; }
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
{ let bad = 0, near = 0; for (const [m, arr] of Object.entries(VEG)) { if (SMALL.has(m)) continue; for (const t of arr) { const d = roadDist(t[0], t[2]); if (d < 0.5) bad++; if (d < 3) near++; } } log('trees on roads:', bad, '| trunks within 3 m of a road edge:', near); if (bad || near) throw new Error('vegetation on roads'); }

// ------------------------------------------------------------------ 9. outputs
fs.mkdirSync(OUT, { recursive: true });
fs.writeFileSync(OUT + '/height.r32', Buffer.from(H.buffer));
fs.writeFileSync(OUT + '/splat.rgba8', Buffer.from(SPL.buffer));
fs.writeFileSync(OUT + '/field.rgba8', Buffer.from(FLD.buffer));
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
  version: 2, seed: SEED, size: 4096, n: N, cell: CELL, half: HALF, water: WATER,
  settlements: [...SETTLEMENTS, CASTLE].map(clean), roads: ROADS, streets: STREETS, fields: FIELDS, fences: FENCES,
  buildings: BUILDINGS.map(({ door, ...b }) => b), walls: WALLS, props: PROPS, horses: HORSES, playerStart,
  animals: ANIMALS, pens: PENS, workers: WORKERS, fieldIds: FIELD_ID,
  veg: { stride: 5, types: vegTypes },
};
fs.writeFileSync(OUT + '/world.json', JSON.stringify(world));
log('wrote world', (fs.statSync(OUT + '/world.json').size / 1e6).toFixed(2) + 'MB json,', total, 'veg');

// The in-game map, drawn the way an 18th-century surveyor would: parchment, sepia hill shading, water lining
// along the shores, woods as a green wash with tree marks, strip fields tinted by crop, roads in brown ink and
// every building in carmine. 1024 px; labels and the title are added by the HUD.
try {
  const P = 1024, img = new Uint8Array(P * P * 3); const sc = N / P;
  const mixc = (a, b, t) => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];
  const CROP = { 1: [176, 150, 118], 2: [214, 190, 120], 3: [205, 196, 138], 4: [190, 188, 140], 5: [196, 200, 146], 6: [168, 184, 196], 7: [220, 204, 110], 8: [168, 186, 130], 9: [160, 180, 140], 10: [208, 192, 150], 11: [186, 196, 140], 12: [178, 192, 142] };
  for (let y = 0; y < P; y++) for (let x = 0; x < P; x++) {
    const i = Math.min(N - 2, Math.floor(x * sc)), j = Math.min(N - 2, Math.floor(y * sc)); const k = ID(i, j); const h = H[k];
    const wx = WX(i), wz = WX(j);
    const grain = 0.5 + 0.5 * fbm(nA, wx / 240, wz / 240, 4), speck = fbm(nE, wx / 9, wz / 9, 2);
    let c = mixc([236, 224, 192], [222, 205, 168], grain);
    if (h < WATER) {
      const d = WATER - h;
      c = mixc([196, 208, 200], [168, 190, 192], clamp(d / 30, 0, 1));
      const line = d < 11 ? (((d / 1.9) % 1) < 0.2 ? 1 : 0) * (1 - d / 11) : 0;      // water lining
      c = mixc(c, [92, 110, 122], line * 0.75);
      if (d < 0.5) c = [70, 78, 84];                                                  // shoreline in ink
    } else {
      const dx = H[k + 1] - H[k], dz = H[k + N] - H[k];
      const shade = clamp((dx + dz) * 0.2, -1, 1);                                    // light from the north-west
      const f = SPL[k * 4 + 3] / 255; c = mixc(c, [150, 166, 118], f * 0.75);
      const fw = FLD[k * 4 + 1] / 255; if (fw > 0.3) { const kind = Math.round(FLD[k * 4] / 20); const ang = FLD[k * 4 + 2] / 255 * Math.PI; const rowc = wx * Math.cos(ang) - wz * Math.sin(ang); c = mixc(c, CROP[kind] || c, 0.8 * fw); if (((rowc / 7) % 1 + 1) % 1 < 0.22) c = mixc(c, [120, 104, 70], 0.3); }
      c = shade > 0 ? mixc(c, [92, 70, 44], shade * 0.55) : mixc(c, [250, 242, 216], -shade * 0.35);
      const g = SPL[k * 4 + 1] / 255; c = mixc(c, [200, 190, 170], g * 0.8);
      const r = SPL[k * 4] / 255; c = mixc(c, [110, 78, 44], clamp(r * 1.3, 0, 1) * 0.9);
    }
    c = mixc(c, [150, 130, 96], clamp(speck, 0, 1) * 0.08);
    const o = (y * P + x) * 3; img[o] = clamp(c[0], 0, 255); img[o + 1] = clamp(c[1], 0, 255); img[o + 2] = clamp(c[2], 0, 255);
  }
  const px = (wx) => (wx + HALF) / CELL / sc;
  const blend = (X, Y, col, a) => { X = Math.round(X); Y = Math.round(Y); if (X < 0 || Y < 0 || X >= P || Y >= P) return; const o = (Y * P + X) * 3; for (let q = 0; q < 3; q++) img[o + q] = img[o + q] + (col[q] - img[o + q]) * a; };
  const dot = (wx, wz, col, r = 1, a = 1) => { for (let dy = -r; dy <= r; dy++) for (let dx = -r; dx <= r; dx++) blend(px(wx) + dx, px(wz) + dy, col, a); };
  // woods: a small tree mark for every few trees
  for (const [m, v] of Object.entries(VEG)) { if (SMALL.has(m) || ROCKS.has(m)) continue; for (let q = 0; q < v.length; q += 5) { const X = px(v[q][0]), Y = px(v[q][2]); blend(X, Y, [70, 96, 56], 0.75); blend(X, Y + 1, [70, 96, 56], 0.4); blend(X + 1, Y + 1, [96, 80, 50], 0.25); } }
  // roads in ink (main roads heavier)
  for (const R of ROADS) for (let q = 1; q < R.pts.length; q++) { const a = R.pts[q - 1], b = R.pts[q]; for (let t = 0; t <= 1; t += 0.25) { const X = px(a[0] + (b[0] - a[0]) * t), Y = px(a[2] + (b[2] - a[2]) * t); blend(X, Y, [96, 62, 30], 0.85); if (R.w >= 6) { blend(X + 1, Y, [96, 62, 30], 0.5); blend(X, Y + 1, [96, 62, 30], 0.5); } } }
  for (const b of BUILDINGS) dot(b.x, b.z, [176, 52, 40], 1, 0.9);
  for (const w of WALLS) if (!w.m.startsWith('props/')) dot(w.x, w.z, [60, 48, 40], 1, 0.9);
  for (const w of WALLS) if (w.m.startsWith('props/ship')) { dot(w.x, w.z, [60, 48, 40], 1, 0.9); dot(w.x, w.z - 6, [60, 48, 40], 0, 0.9); }
  // neat line (double frame) and a north arrow
  for (let t = 0; t < P; t++) for (const e of [6, 7, 11]) { blend(t, e, [70, 54, 36], 0.8); blend(t, P - 1 - e, [70, 54, 36], 0.8); blend(e, t, [70, 54, 36], 0.8); blend(P - 1 - e, t, [70, 54, 36], 0.8); }
  { const cx = P - 70, cy = 84; for (let t = -34; t <= 34; t++) { blend(cx, cy + t, [70, 54, 36], 0.9); if (Math.abs(t) < 22) blend(cx + t, cy, [70, 54, 36], 0.7); } for (let t = 0; t < 12; t++) { blend(cx - t * 0.5, cy - 34 + t, [70, 54, 36], 0.9); blend(cx + t * 0.5, cy - 34 + t, [70, 54, 36], 0.9); } for (let t = 0; t < 360; t += 3) { const a = t / 180 * Math.PI; blend(cx + Math.cos(a) * 18, cy + Math.sin(a) * 18, [70, 54, 36], 0.6); } }
  fs.writeFileSync(OUT + '/preview.ppm', Buffer.concat([Buffer.from('P6 ' + P + ' ' + P + ' 255\n'), Buffer.from(img)]));
  execFileSync('magick', [OUT + '/preview.ppm', OUT + '/preview.png']); fs.unlinkSync(OUT + '/preview.ppm');
} catch (e) { console.warn('preview skipped:', e.message); }
log('done');
