# Ironvale audit — 2026-11-24

Method: the game was driven in an offscreen test instance with scripted input and frame-stamped probes
(Summer `agent-playtesting`), not judged from the editor.

## What already worked
| Area | Evidence |
|---|---|
| Boot | Loading screen to player control in ~6.6 s, 0 runtime errors |
| Movement | Held forward: steady 4.0 m/s for the whole hold, stops on release |
| Horse | Mount (rider set on both sides), ride, dismount |
| Talking | E on a townsperson shows a 1740s line |
| Map, free camera | Survey map on M; F flies, 1-9 jump to settlements |
| Performance | City square 113 fps / 6.4 M triangles; start road ~89 fps (before this pass, machine otherwise idle) |

## Gaps found, and what this pass did
| Gap | Status |
|---|---|
| No game loop: the task text never changed | **Added** `GameState`: a 5-step task chain (reach Hernsberg, get work, carry a letter to Ostbruck, the reply to Velmark, survey every settlement), courier errands offered by townsfolk, discovery rewards, thalers, a journal |
| No saving | **Added** versioned JSON save in `user://` (autosave every 2 min, on discoveries and task steps, on quit); loads on start |
| No pause menu or settings | **Added** Esc menu: Resume, Journal, Save, Settings (mouse, master/music volume, render scale, shadows, fullscreen), New Game, Quit |
| Silence | **Added** `AudioManager`: ambience layers by place and time, footsteps (dirt/stone), hooves, music playlist, UI chimes |
| Clips switched abruptly; no airborne pose | **Added** player AnimationTree (idle/walk/run blend space + rate, cross-faded ride/air states) and an airborne pose |
| Townsfolk never looked at you | **Added** neck/head turn toward the player inside 6.5 m |
| Night was a blue-tinted day | **Fixed** sky (it read the moon light as the sun); stars, moon, readable moonlight; **added** lantern glow and light in towns |
| Loading screen said 1503 | **Fixed** (1743) |
| A leftover empty dev-args file disabled loading | **Fixed** (only arguments that place the player or camera skip the load) |

## Verified in the playtest (frame numbers from the probes)
- Discovery + first task: purse 0, stage 0 at frame 244 -> purse 20, stage 1, Hernsberg discovered at frame 424.
- Talk task: stage 1 at frame 1867 -> stage 2 at frame 1957 (the letter line was shown).
- Delivery: stage 3 and purse 53 after arriving in Ostbruck (8 discovery + 25 letter).
- Save/load: purse set to 999 and player moved, then `load_game()` restored purse 53 and the Ostbruck position.
- Blend tree: blend position 0 at idle -> 3.14 with rate 1.28 at a 4 m/s jog; airborne pose seen in a mid-jump frame.
- Pause menu: Esc opens (`is_open` true), journal and settings pages render, Esc closes.
- Audio: all six ambience players playing with volumes following their targets; music playing. Not listened to.
- Night: stars, moonlit square, warm lantern light on facades; lights on vs off measured the same frame rate.

## Fixed after the first play (2026-11-24)
- **The character grew and shrank when starting, walking and stopping.** The library walk clip scales its figure by
  1.18 and carries its own limb lengths; idle and run do not, so every blend through the walk changed the body's size.
  Measured head height before: 158 cm standing, 179-184 cm walking, 151-182 cm through a start and stop. After:
  158 cm standing, 155-160 cm walking, 157-159 cm through a stop. The same fix applies to every townsperson.
- Test runs now use `--nosave`, so they can no longer leave a save behind for the player.
- **Kimodo clips wired (13 of 34).** Player: walk, jog and sprint in the blend space, each owning a band of speeds
  (Alt walk rests on the walk clip at rate 1.2, the jog and sprint on the sprint clip at 1.4 and 1.6), and a landing
  one-shot after a jump on the spot (seen active for about 0.8 s after touchdown). Townsfolk: 34 of 55 near Hernsberg
  were set to the Kimodo walk; two extra talk clips are picked at random (not yet watched in the game).
  A second batch added four upright idles: the player stands on the relaxed one, townsfolk pick among it, hands on
  hips, arms folded, a glance round and the posed idle each time they stop (seen in use around Hernsberg).
  A third batch added a run (4.3 m/s) and a fast sprint (5.2 m/s), made from the sprint by a mild stride stretch
  and a contact-time warp, and a running-stride airborne loop: the jog now plays at 0.94x and the sprint at 1.15x
  (before: 1.4x and a capped 1.6x with foot slide), and a jump at speed blends from the posed frame to the leap.
  Left out on purpose: the first idle (head bowed), sweep and hammer (read as bowing without a tool), sitting and leaning
  (need seats and walls placed), starts, stops and turns (2 s clips that would take control from the player), riding
  (the posed seat fits the saddle better).

## Not verified / known limits
- The villager head turn was confirmed by its weight reaching 1.0 near the player, not by a close-up image.
- Sound levels and the choice of clips need a human ear.
- Frame rates measured during this pass are not comparable with earlier ones: another GPU job was running.
- Errands are deliver-on-arrival only; there is nothing to spend thalers on yet.

## Suggested next steps (in order)
1. Something to spend thalers on: buying a horse of your own, inn rest (pass time), a better coat.
2. More task variety: escort a traveller, find a strayed animal, time-limited deliveries.
3. Jump, start/stop and turn clips (requested from the game-cc session via NVIDIA Kimodo) wired into the tree.
4. Lit windows at night; chimney smoke; weather.
5. Denser city blocks (narrower houses, corner buildings).
