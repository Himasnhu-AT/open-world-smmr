# Ironvale — World Tech Plan (research notes)

Open-world third-person game set in a fictional 1500s Holy-Roman-Empire-style province.
Look: grounded, realistic late-medieval Europe — half-timbered towns, walled city with a hill castle,
stone churches, dirt roads between farmland and pine/oak forests, mountains to the north, a lake/coast to the south.
Inspired by the feel of big painterly open worlds (wide vistas, riding between settlements), not a recreation of any game.

## 0. What changed for the 1700s (2026-11-23)

The sections below are the original 1500s research notes; where they disagree with this section, this one is current.

- **Era:** Anno 1743. The island has no mountains (rolling hills, uplands in the north, a southern bay).
- **Field map** (`world/field.rgba8`, same grid as the heightmap): R = crop id × 20, G = coverage (soft edges),
  B = row direction, A = per-field tint. The splat map's B channel now holds the signed distance to the nearest road
  centre line (±8 m), which the terrain shader uses to draw the two wheel ruts and the grassy crown of a cart road.
  The terrain, grass and crop shaders all sample these through `spatial_env_terrain_common.gdshaderinc`
  (`WorldData.bind_maps`).
- **Open fields:** furlongs of parallel strips instead of scattered rectangles; 12 land uses (ploughed, wheat, barley,
  rye, oats, flax, rape, clover, turnips, stubble with sheaves, hay meadow, fenced pasture). `CropField` draws the
  standing crop within 62 m; beyond that the terrain shader's per-strip colour carries the view.
- **Forests:** candidates on a 6.5 m grid (one tree per ~45 m² in closed woodland), conifer and broadleaf stands chosen
  by a slow noise plus altitude, an understory of ferns and bushes, wildflowers in the meadows, reeds in the shallows.
  Forest starts 10 m beyond the farm belt and is full 170 m in. The road rule is enforced by a final filter over every
  plant and a hard failure in the bake.
- **Settlements:** baroque/brick terraces within one block of the square, mixed in the next ring, half-timbered beyond;
  some blocks have no mid-block passage so terraces run unbroken; trees on unbuilt plots; street lanterns; a baroque
  fountain in the city square. The city wall is a bastioned trace (7 points, guns on the bastions, round towers at
  every angle) built from the same wall modules, walked in module-length steps so it closes. The wall is planned before
  the roads are laid, so each road is led square through its gate: the kit's gateway arch, scaled 1.25, between two
  towers. The centre of the city (the square and the blocks facing it) is paved wall to wall, the rest is trodden
  earth, and a row of old houses lines the inside of the ring lane. Villages get a chapel
  with a graveyard; 25 farmsteads (house, barn, cart, hives, poultry) stand along the roads; Schloss Lindenhof is a
  country house with a gravel forecourt, home farm, clipped garden and an oak avenue.
- **Harbour:** the nearest open water to each lakeside settlement gets a landing stage; the city gets a quay road
  through a water gate, three stages, rowboats, three ships at anchor, guns and waterfront buildings.
- **Animals:** baked positions (pens, greens, farmyards, woodland edge), spawned within 240 m, moved over the
  heightmap by `AnimalManager`; `spatial_fauna_walk.gdshader` swings the legs and dips the neck using per-instance
  uniforms, because the library animals have no skeleton.
- **Budgets measured:** see README. Model textures are VRAM-compressed and size-limited; heavy library models are
  decimated (targets in `assets/iv/ASSET_SOURCES.md`).

## 1. Landscape (how the terrain is made)

**Offline bake (Node, `tools/worldgen/`)** → `world/` data files the game loads in milliseconds:
- 4096 m × 4096 m world, 2049² float32 heightmap (2 m spacing).
- Height = domain-warped FBM (rolling hills) + ridged multifractal masked to the north (mountains up to ~650 m)
  + a southern basin that dips under sea level (lake shore / coast) + a mountain rim at the edges (natural world border).
- Thermal-erosion-lite smoothing pass so slopes settle like real valleys.
- Settlement pads flattened, roads carved (see §2), building footprints levelled.
- Bakes: `height.r32` (raw float32), `splat.png` (R=road dirt, G=cobble/paving, B=farmland, A=forest floor), 
  `world.json` (settlements, buildings, roads, props, NPC waypoints), `veg_*.bin` (tree/rock instances).

**Runtime rendering — GPU geometry clipmap** (`scripts/world/clipmap_terrain.gd`):
- 6 nested ring meshes (cell 1 m → 32 m, 128 cells/side) centred on the camera, snapped to their own grid
  so nothing swims. Height and normals are read from the heightmap texture in the vertex shader, so the CPU
  never builds terrain meshes; ~6 draw calls for the whole 4 km landscape.
- Vertex morphing at each ring's outer edge hides LOD seams.
- Splat shader: grass/meadow, dirt road, cobble, plowed field, forest floor, rock on slopes, snow on peaks,
  with height-blend + macro variation noise to kill tiling. CC0 PBR textures from ambientCG (1K).
- Collision: one HeightMapShape3D (256 m window) around the player, rebuilt when the player moves 48 m.
  NPCs never use physics for ground: they sample the heightmap directly.

## 2. Scenic roads

1. Road graph: city ↔ towns ↔ villages (minimum spanning tree + a few loops so routes feel like a network).
2. Each edge routed with A* on an 8 m grid. Cost = distance × (1 + k·slope²), hard penalty on >20 % grade,
   water forbidden, and **existing roads cost 40 %** so branches merge into trunk roads like real roads do.
   The slope cost makes roads follow valleys, contour around hills and switch back on climbs — which is
   exactly what makes them look scenic instead of ruler-straight.
3. Path → Ramer-Douglas-Peucker simplify → Catmull-Rom resample every 4 m → height smoothed along the path
   (moving average + max grade clamp).
4. Carve: terrain within half-width is set to road height, then a smoothstep shoulder blends back over ~8 m
   (cuts into hills, fills dips = believable embankments).
5. Paint: road mask with noisy edges + a centre "wheel rut" stripe; cobble inside city/towns.
6. Dress: forest cleared 6 m from road, tree avenues on farm stretches, split-rail fences along fields,
   wayside crosses/shrines at junctions, lanterns near gates, carts and travellers on the road.

## 3. Settlements

- City (walled, castle keep on the hill, church, market square, ~45 buildings), 2 towns (~20), 5 villages (~8),
  farm hamlets on roads.
- Sites picked by score: low slope, near roads, above water, spread apart. Pad flattened in the bake.
- Layout: plaza (well/market/church) → buildings fronting the roads that enter the settlement, facing the road,
  footprint-overlap rejected, each footprint levelled. City wall = ring of realistic wall modules with round towers,
  gateways where roads cross the wall.

## 4. People and horses

- Villagers: Meshy-rigged realistic peasants/townsfolk/nobles/guards share one skeleton, so one clip set
  (idle/walk/talk) drives all of them. Schedules: wander between POIs (well, market, doors), stop to idle/talk.
- Travellers walk the roads between settlements. Guards patrol city gates.
- Horses: grazing horses near stables; walk up and press E to mount. Walk / trot / gallop (14 m/s),
  camera pulls back and widens FOV at speed.

## 5. Performance budget (target 60 fps @1080p on Apple Silicon)

- Terrain: 6 draw calls, no CPU meshing.
- Vegetation: MultiMesh per 128 m cell per species, streamed by distance (built a few cells per frame),
  import-generated mesh LODs, visibility ranges (trees 900 m, rocks 500 m, props 350 m); depth fog hides the edge.
- Grass: one MultiMesh of blade clusters that follows the camera; height/density/wind computed in the vertex shader.
- Buildings: instanced only within 1.2 km, visibility ranges with fade, simple box colliders.
- NPCs: full animation < 60 m, throttled animation 60–140 m, frozen + hidden beyond; capped active count.
- Shadows: 4-split directional, 250 m distance. No SDFGI/volumetrics by default; SSAO + glow + filmic tonemap.
