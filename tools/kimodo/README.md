# Kimodo clips

`assets/iv/anims/kimodo_*.glb` are text-to-motion clips made with NVIDIA Kimodo (SOMA-RP v1.1 motion model, NVIDIA Open
Model License: commercial use allowed) run locally through kimodo.cpp (`~/codes/kimodo.cpp`, built with a local Metal
backend patch, `build/metal/kmd-generate`). `clips.json` lists each clip's prompt, seed, source take, length and loop flag.

Each GLB has the Meshy rig of `walk_std.glb` (same bone names and rest pose, `Armature` scaled 0.01, tracks
`Armature/Skeleton3D:<Bone>`), a one-triangle placeholder mesh so Godot builds the skeleton, rotation tracks for every bone
and a Hips position track. Locomotion is in place; loops end on their first frame.

Pipeline (Python 3 with numpy and scipy, e.g. `uv run --with numpy --with scipy --with matplotlib`):

1. Generate: `kmd-generate --server <motion.gguf> <text.gguf>` reads one job per line on stdin:
   `TRANSITION<TAB>STEPS<TAB>SEED<TAB>OUT_DIR<TAB>FRAMES<TAB>PROMPT.txt[<TAB>FRAMES<TAB>PROMPT.txt ...]` (we used 5, 100 steps,
   30 fps) and writes `root_positions.f32` and `local_rotations_xyzw.f32` into OUT_DIR.
2. Convert: `process.py GEN_DIR TEMPLATE.glb OUT_DIR QA_DIR '<jobs json>'` with jobs
   `[{"name", "src": take dir, "spec": see clips.json, "out": "kimodo_<name>"}]`. It cuts the loop or the one-shot,
   removes travel, retargets (`kimodo_to_ironvale.py`) and writes the GLB plus a stick-figure QA strip.
3. Check in Godot: `summer engine run-editor-script --source "$(cat kimodo_check.gd)" --wait` loads every clip and runs it
   through HumanAnims' analysis and retarget.

Retarget: every Meshy bone takes the world-space rotation of its SOMA joint (SOMA rests in a T-pose with identity
rotations), corrected for limbs and spine by the arc between the two rigs' rest bone directions; feet, toes and head keep
their own rest orientation. Hips height is mapped through the leg-length ratio (0.919) with the ankle as the ground
reference.
