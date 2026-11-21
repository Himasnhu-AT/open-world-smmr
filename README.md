# Ironvale — a 1500s open world (Summer Engine)

Third-person open world set in a fictional late-medieval Central European margraviate (Anno 1503):
a walled free city on a lake with a hill castle, two market towns, six villages, farmland, forests,
mountain passes, scenic roads, townsfolk, travellers, gate guards and rideable horses.

## Controls
| Action | Keys |
|---|---|
| Move (jog) | W A S D |
| Sprint / gallop | Shift |
| Walk | Alt |
| Interact · talk · mount / dismount | E |
| Map | M |
| Pass time (hold) | T |
| Free camera on / drop player here | F |
| Free camera: fly · down/up · fast · slow · speed | WASD · Q/E · Shift · Alt · mouse wheel |
| Free camera: fly to a settlement | 1–9, 0 |
| Release / recapture mouse | Esc / click |

## Loading
The game opens on a loading screen while it preloads every model and animation on background threads, bakes tree
impostors, streams the towns and forests around the start and warms shaders (about 15–20 s on an M5 Pro); the player
only gets control once that is done.

## How the world is made
See `docs/WORLD_TECH.md` for the research and design. In short:
- `tools/worldgen/bake.mjs` (Node, ~5 s) bakes the whole world: heightmap, settlements (the city and towns are laid out
  on a street grid: streets, terraced house rows facing them, back alleys and mid-block passages, a market square,
  a church block, and a ring lane inside the city wall), A*-routed scenic roads that end at the town streets and are
  carved into the terrain, tree clearance from every road and street (the bake logs a count of trees on roads), fields, splat map, 50k trees/rocks, NPC waypoint graphs → `world/`.
  Re-run with `node tools/worldgen/bake.mjs` after changing it. `world/preview.png` is the map it draws.
- Runtime (`scripts/world/`): GPU clipmap terrain (7 rings, ~6 draw calls), 256 m heightfield collider
  that follows the player, two-tier vegetation (near meshes + far impostors baked at startup), wrapped GPU grass,
  per-settlement streaming of buildings/walls/props, sky with day/night cycle.
- People (`scripts/npc/`): Meshy-rigged villagers share one clip set, retargeted per rig at load
  (`HumanAnims`), wander waypoint graphs, talk when you press E; road travellers and gate guards.
- Horses (`scripts/horse/`): walk / trot / gallop with speed-dependent turning; camera pulls back at speed.

## Performance (Apple M5 Pro, offscreen test instance, 120 fps cap)
| View | fps | CPU ms | triangles |
|---|---|---|---|
| City streets | ~116 | ~15 | 3.1 M |
| Forest / hills | ~116 | ~13 | 1.8 M |
| Castle → lake vista | ~113 | ~13 | 2.2 M |
| Oak avenue at the start | ~84 | ~15 | 2.8 M |

Key techniques: FSR2 upscaling (75%), batched MultiMesh buildings per 192 m cell, near/far tree tiers with baked impostors,
tree shadows only within 30 m, half-res SSAO/SSIL, height fog instead of volumetric fog, aggressive mesh LOD.
Set `fx` on the root node at runtime (e.g. `"ssil=0,shadow=0"`) to toggle features while profiling.

## Look
AgX tonemapping, sky with drifting clouds and day/night, SSAO + SSIL bounce light, SSR lake reflections, valley height fog,
realistic oaks with a wind/translucency foliage shader, varied grass.

## Exporting
The baked data in `world/` (`*.r32`, `*.rgba8`, `*.bin`, `*.json`) is read with FileAccess, so add
`world/*` to the export preset's "Filters to export non-resource files" before exporting.

## Notes
- `scenes/main.tscn` and `assets/third_person_adventure/` are leftovers from the starter template
  (its controller, camera, input and HUD scripts are reused).
- Asset sources and licenses: `assets/iv/ASSET_SOURCES.md`.
