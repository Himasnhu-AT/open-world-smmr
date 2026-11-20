# Ironvale — World Tech Plan (research notes)

Open-world third-person game set in a fictional 1500s Holy-Roman-Empire-style province.
Look: grounded, realistic late-medieval Europe — half-timbered towns, walled city with a hill castle,
stone churches, dirt roads between farmland and pine/oak forests, mountains to the north, a lake/coast to the south.
Inspired by the feel of big painterly open worlds (wide vistas, riding between settlements), not a recreation of any game.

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
