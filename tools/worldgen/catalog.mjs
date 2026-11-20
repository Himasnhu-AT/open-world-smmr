// Builds world/catalog.json: per-model scale, ground offset and footprint, from the engine-measured
// bounds in world/asset_bounds.json plus the real-world size each model should have.
import fs from 'fs';
// target: {h: height m} or {w: largest horizontal extent m} or {s: fixed scale}. front: extra yaw (rad) so the door faces +Z.
export const TARGETS = {
  'buildings/house_corner': { s: 1 }, 'buildings/house_long_hall': { s: 1 }, 'buildings/house_twin_gable': { s: 1 },
  'buildings/house_tower': { s: 1 }, 'buildings/blacksmith': { s: 1 }, 'buildings/tavern': { s: 1 }, 'buildings/sawmill': { s: 1 },
  'buildings/tudor_stone_house': { h: 10.5 }, 'buildings/stone_cottage': { w: 7.5 }, 'buildings/thatched_cottage': { w: 10.5 },
  'buildings/church_florentine': { w: 30 }, 'buildings/church_romanesque': { w: 26 }, 'buildings/windmill': { h: 17 },
  'buildings/watchtower': { h: 15 },
  'castle/tower_round': { s: 0.8 }, 'castle/wall_thick': { s: 1 }, 'castle/wall_thick_loopholes': { s: 1 }, 'castle/wall_thin': { s: 1 },
  'castle/wall_thin_loopholes': { s: 1 }, 'castle/wall_gate': { s: 1 }, 'castle/wall_corner': { s: 1 }, 'castle/wall_walkway': { s: 1 },
  'castle/gothic_statue': { h: 3.2 }, 'castle/iron_gate': { s: 1 }, 'castle/castle_door': { s: 1 },
  'props/well': { w: 2.6 }, 'props/market_stall': { w: 3.6 }, 'props/covered_wagon': { w: 4.6 }, 'props/fence_rail': { w: 3.0 },
  'props/barrel': { h: 1.0 }, 'props/wine_barrel': { h: 0.95 }, 'props/bucket': { h: 0.45 }, 'props/lantern_post': { h: 2.6 },
  'props/lantern_wood': { h: 0.55 }, 'props/campfire': { w: 1.6 }, 'props/spinning_wheel': { h: 1.0 },
  'nature/pine': { h: 20 }, 'nature/scots_pine': { h: 17 }, 'nature/oak': { h: 13 }, 'nature/oak_b': { h: 12 },
  'nature/pine_small': { h: 9 }, 'nature/birch_small': { h: 11 }, 'nature/rock_cluster': { w: 4 }, 'nature/boulder': { w: 3 },
  'characters/horse': { s: 1.0 },
};
export function buildCatalog(boundsPath, outPath) {
  const B = JSON.parse(fs.readFileSync(boundsPath, 'utf8'));
  const cat = {};
  for (const [key, t] of Object.entries(TARGETS)) {
    const b = B[key]; if (!b) { console.warn('no bounds for', key); continue; }
    const [sx, sy, sz] = b.size; const [px, py, pz] = b.pos;
    let s = t.s ?? (t.h ? t.h / sy : t.w / Math.max(sx, sz));
    cat[key] = {
      path: 'res://assets/iv/' + key + '.glb', scale: +s.toFixed(4),
      yOff: +(-py * s).toFixed(3),
      w: +(sx * s).toFixed(2), h: +(sy * s).toFixed(2), d: +(sz * s).toFixed(2),
      cx: +((px + sx / 2) * s).toFixed(2), cz: +((pz + sz / 2) * s).toFixed(2),
      front: t.front ?? 0,
    };
  }
  fs.writeFileSync(outPath, JSON.stringify(cat, null, 1));
  return cat;
}
