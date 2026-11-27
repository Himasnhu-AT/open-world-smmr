# Ironvale — a 1700s open world (Summer Engine)

Third-person open world set on a fictional Central European island margraviate (Anno 1743):
a bastioned harbour city with a baroque square, a ruined hill castle, two market towns, six villages, a country house
with its home farm, open strip fields with standing crops, fenced pastures with cattle and sheep, dense forest with
deer, rutted cart roads planted as avenues, townsfolk, field hands, travellers, gate sentries and rideable horses.

![Survey map](docs/map_annotated.png)

## Controls
| Action | Keys |
|---|---|
| Move (jog) | W A S D |
| Sprint / gallop | Shift |
| Walk | Alt |
| Interact · talk · mount / dismount | E |
| Map | M |
| Pause menu: journal, save, settings | Esc |
| Pass time (hold) | T |
| Free camera on / drop player here | F |
| Free camera: fly · down/up · fast · slow · speed | WASD · Q/E · Shift · Alt · mouse wheel |
| Free camera: fly to a settlement | 1–9, 0 |
| Release / recapture mouse | Esc / click |

## The game
- **Tasks:** a short chain starts you off (reach Hernsberg, find work, carry a letter to Ostbruck and the reply to
  Velmark, then survey every settlement). Townsfolk also hand out courier errands. The task panel, a gold diamond on the
  compass and a ring on the map point at where to go.
- **Thalers and discovery:** every settlement you first enter pays a few thalers; tasks and errands pay more.
- **Journal:** in the pause menu: purse, current task, places known, a log.
- **Saving:** automatic (every 2 minutes, on discoveries and task steps, and on quit) to `user://ironvale_save.json`;
  the game resumes there on start. New Game in the pause menu starts over.
- **Sound:** ambience that follows place and time of day, footsteps, hooves, a quiet music playlist.
- **Night:** stars and moonlight; street lanterns light up in the towns after dusk.
See `docs/AUDIT.md` for the playtest behind this and what is still missing.

## Loading
The game opens on a loading screen while it preloads every model and animation on background threads, bakes tree
impostors, streams the towns and forests around the start and warms shaders (about 15–20 s on an M5 Pro); the player
only gets control once that is done.

## How the world is made
See `docs/WORLD_TECH.md` for the research and design. In short:
- `tools/worldgen/bake.mjs` (Node, ~9 s) bakes the whole world → `world/`:
  - heightmap; settlements (the city and towns on a street grid with baroque terraces round the square and
    half-timbered quarters behind; villages along their road with a chapel, graveyard and green; a country house with
    forecourt, home farm, garden and avenue; farmsteads along the roads);
  - the city's bastioned wall, its water gate, quay, landing stages, moored boats and ships at anchor;
  - A*-routed roads carved into the terrain; a later road reuses the line and height of an earlier one where they
    meet, so shared stretches are one road;
  - open fields: each settlement's belt is cut into ~240 m furlongs of parallel strips (~22 × 220 m), one crop per
    strip, neighbouring furlongs at right angles, about a quarter of them fenced pasture; hedgerows, sheaves on the
    stubble, field hands;
  - ~63k trees (closed spruce/pine and oak stands that begin at the edge of the farmland), ~22k undergrowth plants,
    reeds on the lake shores, rocks;
  - ~420 animals (cattle and sheep in the paddocks, hens and geese in the villages and farmyards, deer at the
    woodland edge), NPC waypoint graphs, the splat map and the field map.
  - **Nothing grows on a road:** after planting, every plant is tested against the road distance field (trunks keep
    3.2 m plus girth from the road edge, undergrowth 1.3 m, rocks 5 m) and against building footprints; the bake fails
    if a trunk is left within 3 m of a road.
  Re-run with `node tools/worldgen/bake.mjs` after changing it. `world/preview.png` is the survey map it draws
  (shown in game with M).
- Runtime (`scripts/world/`): GPU clipmap terrain (7 rings, ~6 draw calls) that reads the field map (soil and rows
  up close, one colour per strip from afar) and draws wheel ruts and a grassy crown on the cart roads; 256 m
  heightfield collider that follows the player; two-tier vegetation (near meshes + far impostors baked at startup);
  wrapped GPU grass (short on pasture, dark under trees); wrapped GPU crops (`CropField`: stalks and ears per crop,
  wind waves); per-settlement streaming of buildings/walls/props; animals (`AnimalManager`: wander, graze, deer bolt;
  the models are unrigged, so the gait is a vertex shader); sky with day/night cycle.
- People (`scripts/npc/`): 18 Meshy-rigged townsfolk, countrywomen, gentry and officers share one clip set
  (`HumanAnims`). Library clips are retargeted per rig at load, corrected for each model's rest pose. On top of the
  library set there are 34 clips generated with NVIDIA Kimodo (`assets/iv/anims/kimodo_*.glb`, made by
  `tools/kimodo`): the player stands, walks, jogs, runs and sprints on them, leaps in a running stride and has a
  landing after a jump on the spot; townsfolk use
  the Kimodo walk for half of them, four more ways of standing about (relaxed, hands on hips, arms folded, glancing
  round) and two more ways of talking. The rest (starts, stops, turns, sitting, leaning,
  sweeping, carrying) are registered but not used yet. The library walk is Meshy's standard walk as it comes. The run keeps the clip's legs but limits its forward pitch to 10 degrees and
  drives the arms from the opposite thigh, because the clip was made on a child-proportioned figure. Each gait clip's
  ground speed is measured from its planted feet and playback is matched to it (Kimodo walk 1.16, jog 1.9, run 4.3,
  fast sprint 5.2 m/s at rate 1; the player walks at 1.4, jogs at 4.0 and sprints at 6.0 m/s, so those play at
  1.2x, 0.94x and 1.15x). A model keeps its own size in every clip: clip scale tracks and
  limb position tracks are dropped, hip travel is converted to the model's size, and each clip is stood on the ground. Standing idle and the riding seat are posed per skeleton from
  limb directions instead of clips. `tools/dev/anim_check.tscn` lines the models up playing any clip beside the rig
  it was made on. They wander waypoint graphs, talk when you press E (lines are of the 1740s:
  turnpikes, recruiting sergeants, potatoes, coffee on the quay); field hands walk the balks; road travellers and
  gate sentries.
- Horses (`scripts/horse/`): walk / trot / gallop with speed-dependent turning; camera pulls back at speed.

## Performance (Apple M5 Pro, offscreen test instance, 1080p, uncapped with `-- --bench`, measured 2026-11-23)
| View | fps | triangles | draw calls |
|---|---|---|---|
| City square (Hernsberg) | ~94 | 8.4 M | ~1550 |
| Dense forest | ~81 | 7.3 M | ~1410 |
| Fields and lake vista from the air | 120 (the instance's limit) | 4.0 M | ~810 |

Video memory is about 1.5 GB. Key techniques: FSR2 upscaling (75%), VRAM-compressed model textures (before this the
game held 9.3 GB of uncompressed textures), batched MultiMesh buildings per 192 m cell, near/far tree tiers with baked
impostors, tree shadows only within 30 m, half-res SSAO/SSIL, height fog instead of volumetric fog, aggressive mesh
LOD, decimated library models. Set `fx` on the root node at runtime (e.g. `"ssil=0,shadow=0"`) to toggle features
while profiling.

## Look
AgX tonemapping, sky with drifting clouds and day/night (the day starts in low morning light), SSAO + SSIL bounce
light, SSR lake reflections, light valley haze, oaks and spruces with a wind/translucency foliage shader, patchy turf,
standing crops that move in the wind.

## Looking at a spot without walking there
Arguments after `--` on the command line (see `_apply_dev_args` in `scripts/world/world_root.gd`):
`--tod=17` freezes the clock, `--at=x,z,yaw` moves the start, `--cam=x,h,z,tx,th,tz` (repeatable; N steps through
them) puts the free camera somewhere, `--hud=0` hides the HUD, `--bench` uncaps the frame rate, `--nosave` neither loads nor writes the save (test runs),
`--perflog=/path.txt` writes the 4-second performance line to a file. `tools/dev/asset_probe.gd` measures any model
that `world/asset_bounds.json` does not know yet and saves two views of it.

## Exporting
The baked data in `world/` (`*.r32`, `*.rgba8` including `field.rgba8`, `*.bin`, `*.json`) is read with FileAccess, so add
`world/*` to the export preset's "Filters to export non-resource files" before exporting.

## Notes
- `scenes/main.tscn` and `assets/third_person_adventure/` are leftovers from the starter template
  (its controller, camera, input and HUD scripts are reused).
- Asset sources and licenses: `assets/iv/ASSET_SOURCES.md`.
