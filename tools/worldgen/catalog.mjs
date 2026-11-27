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
  // --- 1700s additions. sink: metres the model is pushed into the ground (hides a base plate).
  'buildings/townhouse_baroque_a': { h: 14.5, sink: 0.65 }, 'buildings/townhouse_baroque_b': { h: 13.5, sink: 0.65 },
  'buildings/townhouse_row': { h: 13 }, 'buildings/harbour_inn': { h: 11.5 }, 'buildings/tavern_timber': { h: 10.5 },
  'buildings/church_baroque': { h: 28 }, 'buildings/church_classical': { h: 24 }, 'buildings/chapel_wood': { h: 13 },
  'buildings/chateau': { w: 34, sink: 0.4 }, 'buildings/farmhouse_stone': { h: 8.5 }, 'buildings/cottage_glenpine': { h: 6.2 },
  'buildings/barn_timber': { h: 7.5 },
  'props/fountain_baroque': { h: 5.2 }, 'props/fountain_stone': { w: 5 }, 'props/farm_cart': { w: 3.4 }, 'props/beehive': { h: 0.7 },
  'props/wheat_sheaf': { h: 1.5 }, 'props/gravestone': { h: 1.25 }, 'props/cannon': { s: 1 }, 'props/street_lantern': { h: 3.6 },
  'props/rowboat': { w: 4.4 }, 'props/dock': { w: 16 }, 'props/ship_a': { w: 24 }, 'props/ship_b': { w: 30 }, 'props/milestone': { h: 1.4, sink: 0.1 },
  'nature/spruce': { h: 18 }, 'nature/bush': { h: 2.2 }, 'nature/bush_b': { h: 3.0 },
  'nature/fern': { h: 0.85, sink: 0.12 }, 'nature/reeds': { h: 1.9 }, 'nature/wildflowers': { h: 0.6, sink: 0.05 },
  // animals: front turns the model so its head points along +Z
  'animals/cow': { h: 1.45 }, 'animals/cow_brown': { h: 1.4 }, 'animals/sheep': { h: 0.95, front: -Math.PI / 2 }, 'animals/sheep_b': { h: 1.0 },
  'animals/hen': { h: 0.42, front: Math.PI / 2 }, 'animals/goose': { h: 0.8 }, 'animals/roe_deer': { h: 1.2 }, 'animals/stag': { h: 2.0 },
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
      yOff: +(-py * s - (t.sink ?? 0)).toFixed(3),
      w: +(sx * s).toFixed(2), h: +(sy * s).toFixed(2), d: +(sz * s).toFixed(2),
      cx: +((px + sx / 2) * s).toFixed(2), cz: +((pz + sz / 2) * s).toFixed(2),
      front: t.front ?? 0,
    };
  }
  fs.writeFileSync(outPath, JSON.stringify(cat, null, 1));
  return cat;
}
