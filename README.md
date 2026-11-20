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
| Release / recapture mouse | Esc / click |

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

## Performance (Apple M5 Pro, 1280×745 editor viewport)
~90–120 fps, 1.5–4.2 M triangles, 150–900 draw calls depending on view.
A periodic `[Ironvale] fps=...` line in the console reports live numbers.

## Exporting
The baked data in `world/` (`*.r32`, `*.rgba8`, `*.bin`, `*.json`) is read with FileAccess, so add
`world/*` to the export preset's "Filters to export non-resource files" before exporting.

## Notes
- `scenes/main.tscn` and `assets/third_person_adventure/` are leftovers from the starter template
  (its controller, camera, input and HUD scripts are reused).
- Asset sources and licenses: `assets/iv/ASSET_SOURCES.md`.
