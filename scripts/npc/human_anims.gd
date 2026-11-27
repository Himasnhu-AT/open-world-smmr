extends RefCounted
class_name HumanAnims
## Shared clip set for every Meshy-rigged human (same bone names, different rest poses). Each character model
## gets its own AnimationLibrary:
## - library clips are retargeted bone by bone in global space, corrected for the difference between the two
##   rigs' rest poses, so a model that rests with its arms down plays the same motion as one resting in a T-pose;
## - gait clips (walk, run) keep the clip's legs and pelvis, but the torso's average forward pitch is limited and
##   the run's arms are not taken from the clip: each arm swings from the opposite thigh's angle, so it is
##   always in step with the legs and stays close to the body (see GAIT);
## - the talk clips carry the arms far from the body, so their mean arm direction is brought down to the sides;
## - "idle" and "ride" are not clips: they are posed per skeleton from limb directions (see _pose).

const CLIPS := {
	"walk": "res://assets/iv/anims/walk_std.glb",
	"run": "res://assets/iv/anims/run_std.glb",
	"talk": "res://assets/iv/anims/talk.glb",
	"talk_angry": "res://assets/iv/anims/talk_angry.glb",
	"hammer": "res://assets/iv/anims/hammer.glb",
	"attack": "res://assets/iv/anims/attack.glb",
}
const LOOPING := ["walk", "run", "talk", "talk_angry", "hammer"]
const LIB := "iv"
## How far (0..1) each clip's mean upper-arm direction is moved toward hanging at the side.
const ARM_RELAX := {"talk": 0.7, "talk_angry": 0.5}
## Gait clips. lean_max: most the torso may pitch forward on average (degrees). arms: false keeps the clip's own
## arms (the walk's are natural); true replaces them (the run clip was made on a child-proportioned figure and
## throws its arms wide). Replaced arms: the upper arm's fore-aft
## angle is arm_base + arm_gain x (opposite thigh's angle about its mean); the elbow is bent elbow_base degrees
## plus elbow_gain x the forward part of the swing; abduct is how far the elbows sit out from the ribs and
## inward how far the forearm crosses toward the midline when it is forward (both as direction components).
const GAIT := {
	"walk": {"lean_max": 5.0, "arms": false},
	"run": {"lean_max": 10.0, "arms": true, "arm_base": -6.0, "arm_gain": 1.0, "elbow_base": 84.0, "elbow_gain": 0.4, "abduct": 0.22, "inward": 0.36},
}
## The child whose position gives a bone its direction. Only these bones get the rest-pose correction.
const AIM_CHILD := {
	"LeftArm": "LeftForeArm", "LeftForeArm": "LeftHand", "RightArm": "RightForeArm", "RightForeArm": "RightHand",
	"LeftUpLeg": "LeftLeg", "LeftLeg": "LeftFoot", "LeftFoot": "LeftToeBase",
	"RightUpLeg": "RightLeg", "RightLeg": "RightFoot", "RightFoot": "RightToeBase",
}
const LEGS := ["LeftUpLeg", "LeftLeg", "LeftFoot", "LeftToeBase", "RightUpLeg", "RightLeg", "RightFoot", "RightToeBase"]
const HEAD := ["Head", "head_end", "headfront"]
const FEET := ["LeftToeBase", "RightToeBase", "LeftFoot", "RightFoot"]
const IDLE_LENGTH := 6.0
const IDLE_STEP := 0.25
## Hip height (m) of the figures in the game; clip ground speeds are measured in hip heights per second.
const HIP_HEIGHT := 0.92
const ANALYSIS_SAMPLES := 48
## Marker for _pose: keep this bone at its rest orientation whatever its parents do (flat feet).
const KEEP := Vector3.ZERO

static var _clips: Dictionary = {}   # name -> clip record, see _ensure_clips
static var _libs: Dictionary = {}    # model path -> AnimationLibrary
static var _track_prefix: String = "Armature/Skeleton3D"


static func _ensure_clips() -> void:
	if not _clips.is_empty():
		return
	for name in CLIPS:
		var ps := load(CLIPS[name]) as PackedScene
		if ps == null:
			continue
		var inst := ps.instantiate()
		var ap := inst.get_node_or_null("AnimationPlayer") as AnimationPlayer
		var sk := inst.find_child("Skeleton3D", true, false) as Skeleton3D
		if ap and sk and not ap.get_animation_list().is_empty():
			var a := ap.get_animation(ap.get_animation_list()[0]).duplicate(true) as Animation
			var order: Array[String] = []
			var lorigin := {}
			for i in range(sk.get_bone_count()):
				order.append(sk.get_bone_name(i))
				lorigin[sk.get_bone_name(i)] = sk.get_bone_rest(i).origin
			var hips_track := -1
			for t in range(a.get_track_count()):
				if a.track_get_type(t) == Animation.TYPE_ROTATION_3D:
					_track_prefix = str(a.track_get_path(t)).get_slice(":", 0)
				elif a.track_get_type(t) == Animation.TYPE_POSITION_3D and str(a.track_get_path(t)).ends_with(":Hips"):
					hips_track = t
			var clip := {
				"anim": a, "hips": sk.get_bone_rest(sk.find_bone("Hips")).origin,
				"grest": _global_rests(sk), "gpos": _global_positions(sk), "parent": _parents(sk), "lrest": _local_rests(sk),
				"order": order, "lorigin": lorigin, "tracks": _rotation_tracks(a), "hips_track": hips_track,
				# filled in by _analyse:
				"relax": {}, "lean_fix": Quaternion.IDENTITY, "head_fix": Quaternion.IDENTITY, "thigh_mean": 0.0, "speed": 0.0, "lean": 0.0,
			}
			_analyse(clip, name)
			_clips[name] = clip
		inst.free()


## Adds (or reuses) the "iv" library on the model's AnimationPlayer. Returns the player.
static func attach(model: Node, model_path: String) -> AnimationPlayer:
	_ensure_clips()
	var ap := model.get_node_or_null("AnimationPlayer") as AnimationPlayer
	var sk := model.find_child("Skeleton3D", true, false) as Skeleton3D
	if ap == null or sk == null:
		return ap
	if not _libs.has(model_path):
		_libs[model_path] = _build_library(sk)
	if not ap.has_animation_library(LIB):
		ap.add_animation_library(LIB, _libs[model_path])
	return ap


## Speed over the ground (m/s) at which a gait clip's feet stop sliding when it plays at rate 1.
static func ground_speed(name: String, fallback: float) -> float:
	_ensure_clips()
	var v := float(_clips[name].speed) * HIP_HEIGHT if _clips.has(name) else 0.0
	return v if v > 0.1 else fallback


## One line per clip with what the analysis measured (dev aid, see tools/dev/anim_check.gd).
static func stats() -> String:
	_ensure_clips()
	var out := []
	for name in _clips:
		var c: Dictionary = _clips[name]
		out.append("%s: %.2fs speed=%.2f m/s lean=%.1f deg thigh_mean=%.1f deg" % [name, (c.anim as Animation).length, float(c.speed) * HIP_HEIGHT, rad_to_deg(float(c.lean)), rad_to_deg(float(c.thigh_mean))])
	return " | ".join(out)


static func _global_rests(sk: Skeleton3D) -> Dictionary:
	var g := {}
	for i in range(sk.get_bone_count()):
		g[sk.get_bone_name(i)] = sk.get_bone_global_rest(i).basis.get_rotation_quaternion()
	return g


static func _global_positions(sk: Skeleton3D) -> Dictionary:
	var g := {}
	for i in range(sk.get_bone_count()):
		g[sk.get_bone_name(i)] = sk.get_bone_global_rest(i).origin
	return g


static func _local_rests(sk: Skeleton3D) -> Dictionary:
	var g := {}
	for i in range(sk.get_bone_count()):
		g[sk.get_bone_name(i)] = sk.get_bone_rest(i).basis.get_rotation_quaternion()
	return g


static func _parents(sk: Skeleton3D) -> Dictionary:
	var p := {}
	for i in range(sk.get_bone_count()):
		var pi := sk.get_bone_parent(i)
		p[sk.get_bone_name(i)] = sk.get_bone_name(pi) if pi >= 0 else ""
	return p


## Direction a bone points in at rest (toward its aim child), in skeleton space. ZERO when it has no aim child.
static func _rest_dir(gpos: Dictionary, bone: String) -> Vector3:
	var child: String = AIM_CHILD.get(bone, "")
	if child == "" or not gpos.has(child) or not gpos.has(bone):
		return Vector3.ZERO
	return ((gpos[child] as Vector3) - (gpos[bone] as Vector3)).normalized()


static func _rotation_tracks(a: Animation) -> Dictionary:
	var tracks := {}
	for t in range(a.get_track_count()):
		if a.track_get_type(t) == Animation.TYPE_ROTATION_3D:
			tracks[str(a.track_get_path(t)).get_slice(":", 1)] = t
	return tracks


## The clip rig's pose at time t in skeleton space: {"g": bone -> global rotation, "p": bone -> position}.
static func _clip_fk(clip: Dictionary, t: float) -> Dictionary:
	var a: Animation = clip.anim
	var g := {}
	var p := {}
	for bone: String in clip.order:
		var parent: String = clip.parent[bone]
		var local: Quaternion = clip.lrest[bone]
		if clip.tracks.has(bone):
			local = a.rotation_track_interpolate(clip.tracks[bone], t)
		var origin: Vector3 = clip.lorigin[bone]
		if bone == "Hips" and int(clip.hips_track) >= 0:
			origin = a.position_track_interpolate(clip.hips_track, t)
		var pg: Quaternion = g[parent] if g.has(parent) else Quaternion.IDENTITY
		var pp: Vector3 = p[parent] if p.has(parent) else Vector3.ZERO
		g[bone] = pg * local
		p[bone] = pp + pg * origin
	return {"g": g, "p": p}


## Fore-aft angle of a thigh (radians, positive = knee forward of the hip).
static func _thigh_angle(p: Dictionary, side: String) -> float:
	var d: Vector3 = (p[side + "Leg"] as Vector3) - (p[side + "UpLeg"] as Vector3)
	return atan2(d.z, -d.y)


## Measures a clip once: ground speed from the planted feet, the torso's average pitch and the correction that
## limits it, the thighs' mean angle (the arms swing about it), and the arm relaxation for the talk clips.
static func _analyse(clip: Dictionary, name: String) -> void:
	var a: Animation = clip.anim
	var n := ANALYSIS_SAMPLES
	var dt := a.length / n
	var up_sum := Vector3.ZERO
	var gaze_sum := Vector3.ZERO
	var thigh_sum := 0.0
	var arm_sum := {"LeftArm": Vector3.ZERO, "RightArm": Vector3.ZERO}
	var foot_y := {"Left": [], "Right": []}
	var foot_z := {"Left": [], "Right": []}
	var grest: Dictionary = clip.grest
	for k in range(n):
		var fk := _clip_fk(clip, k * dt)
		var p: Dictionary = fk.p
		var g: Dictionary = fk.g
		up_sum += ((p["neck"] as Vector3) - (p["Hips"] as Vector3)).normalized()
		gaze_sum += ((g["Head"] as Quaternion) * (grest["Head"] as Quaternion).inverse()) * Vector3.BACK
		for side: String in ["Left", "Right"]:
			thigh_sum += _thigh_angle(p, side)
			foot_y[side].append((p[side + "Foot"] as Vector3).y)
			foot_z[side].append((p[side + "Foot"] as Vector3).z - (p["Hips"] as Vector3).z)
			var arm: String = side + "Arm"
			arm_sum[arm] += ((g[arm] as Quaternion) * (grest[arm] as Quaternion).inverse()) * _rest_dir(clip.gpos, arm)
	clip.thigh_mean = thigh_sum / (2.0 * n)
	# ground speed: how fast a foot travels backward under the hips while it is on the ground
	var hip_height: float = (clip.gpos["Hips"] as Vector3).y - (clip.gpos["LeftToeBase"] as Vector3).y
	var v_sum := 0.0
	var v_count := 0
	for side: String in ["Left", "Right"]:
		var ys: Array = foot_y[side]
		var zs: Array = foot_z[side]
		var y_min: float = ys.min()
		for k in range(n):
			if float(ys[k]) > y_min + 0.07 * hip_height:
				continue
			var v := -(float(zs[(k + 1) % n]) - float(zs[(k - 1 + n) % n])) / (2.0 * dt)
			if v > 0.0:
				v_sum += v
				v_count += 1
	clip.speed = (v_sum / v_count / hip_height) if v_count > 0 else 0.0
	var mean_up := up_sum.normalized()
	clip.lean = mean_up.angle_to(Vector3.UP)
	if GAIT.has(name):
		var max_lean := deg_to_rad(float(GAIT[name].lean_max))
		if float(clip.lean) > max_lean:
			clip.lean_fix = Quaternion(mean_up, mean_up.slerp(Vector3.UP, 1.0 - max_lean / float(clip.lean)).normalized())
		# the head looks where the figure is going, a little below level
		var gaze := gaze_sum.normalized()
		clip.head_fix = Quaternion(gaze, Vector3(gaze.x, clampf(gaze.y, -0.12, 0.0), maxf(gaze.z, 0.2)).normalized())
	var strength := float(ARM_RELAX.get(name, 0.0))
	if strength > 0.0:
		for side in [["LeftArm", 1.0], ["RightArm", -1.0]]:
			var mean: Vector3 = (arm_sum[side[0]] as Vector3).normalized()
			# left is +X, forward is +Z; keep the clip's own forward bias, drop the sideways hold
			var want := Vector3(float(side[1]) * 0.17, -0.98, clampf(mean.z, -0.05, 0.2)).normalized()
			clip.relax[side[0]] = Quaternion.IDENTITY.slerp(Quaternion(mean, want), strength)


## Points a target bone along want (model space) in a pose of target global rotations.
static func _aim(pose: Dictionary, bone: String, want: Vector3, tgrest: Dictionary, tgpos: Dictionary) -> void:
	var rest_dir := _rest_dir(tgpos, bone)
	if rest_dir != Vector3.ZERO and tgrest.has(bone):
		pose[bone] = Quaternion(rest_dir, want.normalized()) * (tgrest[bone] as Quaternion)


## Target rig's global rotation for every bone at clip time t.
static func _target_pose(clip: Dictionary, t: float, gait: Dictionary, base: Dictionary, tgrest: Dictionary, tgpos: Dictionary) -> Dictionary:
	var fk := _clip_fk(clip, t)
	var out := {}
	for bone: String in clip.order:
		if base.has(bone):
			out[bone] = (fk.g[bone] as Quaternion) * (base[bone] as Quaternion)
	for arm: String in clip.relax:
		var side := arm.trim_suffix("Arm")
		for bone: String in [arm, side + "ForeArm", side + "Hand"]:
			if out.has(bone):
				out[bone] = (clip.relax[arm] as Quaternion) * (out[bone] as Quaternion)
	if gait.is_empty():
		return out
	# torso: take out the pitch beyond lean_max; legs keep the clip's motion, the head its own correction
	for bone: String in out.keys():
		if bone in HEAD:
			out[bone] = (clip.head_fix as Quaternion) * (out[bone] as Quaternion)
		elif not bone in LEGS:
			out[bone] = (clip.lean_fix as Quaternion) * (out[bone] as Quaternion)
	if not bool(gait.get("arms", true)):
		return out
	# arms: each swings with the opposite leg
	for pair in [["Left", 1.0, "Right"], ["Right", -1.0, "Left"]]:
		var side: String = pair[0]
		var s: float = pair[1]
		var swing := _thigh_angle(fk.p, pair[2]) - float(clip.thigh_mean)
		var upper_angle := deg_to_rad(float(gait.arm_base)) + float(gait.arm_gain) * swing
		var fore_angle := upper_angle + deg_to_rad(float(gait.elbow_base)) + float(gait.elbow_gain) * maxf(swing, 0.0)
		var abduct := float(gait.abduct)
		var across := abduct - float(gait.inward) * clampf(fore_angle / (PI * 0.5), 0.0, 1.0)
		_aim(out, side + "Arm", Vector3(s * abduct, -cos(upper_angle), sin(upper_angle)), tgrest, tgpos)
		_aim(out, side + "ForeArm", Vector3(s * across, -cos(fore_angle), sin(fore_angle)), tgrest, tgpos)
		if out.has(side + "Hand") and out.has(side + "ForeArm"):
			# the hand stays in line with the forearm
			out[side + "Hand"] = (out[side + "ForeArm"] as Quaternion) * ((tgrest[side + "ForeArm"] as Quaternion).inverse() * (tgrest[side + "Hand"] as Quaternion))
	return out


## Rewrites every rotation key of a (a copy of the clip's animation) for the target rig. Where a bone has a
## direction (limbs, feet) the rotation is corrected by the arc between the two rigs' rest directions, so the
## target bone points where the clip's bone points even when the rest poses differ.
static func _retarget(a: Animation, clip: Dictionary, gait: Dictionary, tgrest: Dictionary, tgpos: Dictionary, tparent: Dictionary) -> void:
	# per bone: (clip rest)^-1, the rest-direction correction, then the target's rest
	var base := {}
	for bone: String in tgrest:
		if not clip.grest.has(bone):
			continue
		var fix := Quaternion.IDENTITY
		var cd := _rest_dir(clip.gpos, bone)
		var td := _rest_dir(tgpos, bone)
		if cd != Vector3.ZERO and td != Vector3.ZERO:
			fix = Quaternion(td, cd)
		base[bone] = (clip.grest[bone] as Quaternion).inverse() * fix * (tgrest[bone] as Quaternion)
	var poses := {}   # key time -> pose, shared by all bone tracks
	var tracks := _rotation_tracks(a)
	for bone: String in tracks:
		if not base.has(bone):
			continue
		var ti: int = tracks[bone]
		var parent: String = tparent.get(bone, "")
		for k in range(a.track_get_key_count(ti)):
			var time := a.track_get_key_time(ti, k)
			if not poses.has(time):
				poses[time] = _target_pose(clip, time, gait, base, tgrest, tgpos)
			var pose: Dictionary = poses[time]
			var parent_g: Quaternion = pose[parent] if pose.has(parent) else Quaternion.IDENTITY
			a.track_set_key_value(ti, k, (parent_g.inverse() * (pose[bone] as Quaternion)).normalized())


static func _build_library(sk: Skeleton3D) -> AnimationLibrary:
	var lib := AnimationLibrary.new()
	var hips_bone := sk.find_bone("Hips")
	var rest_hips := sk.get_bone_rest(hips_bone).origin
	var tgrest := _global_rests(sk)
	var tgpos := _global_positions(sk)
	var tparent := _parents(sk)
	for name in _clips:
		var clip: Dictionary = _clips[name]
		var a := (clip.anim as Animation).duplicate(true) as Animation
		_retarget(a, clip, GAIT.get(name, {}), tgrest, tgpos, tparent)
		var clip_hips: Vector3 = clip.hips
		for t in range(a.get_track_count()):
			if a.track_get_type(t) != Animation.TYPE_POSITION_3D:
				continue
			if not str(a.track_get_path(t)).ends_with(":Hips"):
				continue
			var first: Vector3 = a.track_get_key_value(t, 0)
			for k in range(a.track_get_key_count(t)):
				var v: Vector3 = a.track_get_key_value(t, k)
				# keep vertical bob + small sway, drop drift, re-base to this model's hip height
				var nv := Vector3(rest_hips.x + (v.x - first.x) * 0.3, rest_hips.y + (v.y - clip_hips.y), rest_hips.z + (v.z - first.z) * 0.3)
				a.track_set_key_value(t, k, nv)
		a.loop_mode = Animation.LOOP_LINEAR if name in LOOPING else Animation.LOOP_NONE
		lib.add_animation(name, a)
	lib.add_animation("idle", _idle(sk))
	lib.add_animation("ride", _ride(sk))
	lib.add_animation("air", _air(sk))
	return lib


## Poses a skeleton from directions. dirs: bone -> the model-space direction it should point in (the character
## faces +Z, its left is +X), or KEEP to hold the bone's rest orientation. lean: bone -> extra model-space
## rotation. Bones in neither follow their parent. Returns {"rot": bone -> local rotation, "drop": how far the
## lowest foot ends up below where it stands at rest, in skeleton units}.
static func _pose(sk: Skeleton3D, dirs: Dictionary, lean: Dictionary) -> Dictionary:
	var count := sk.get_bone_count()
	var gpos := _global_positions(sk)
	var g_new: Array[Quaternion] = []
	var p_new: Array[Vector3] = []
	g_new.resize(count)
	p_new.resize(count)
	var rot := {}
	var rest_low := INF
	var new_low := INF
	for i in range(count):
		var bname := sk.get_bone_name(i)
		var parent := sk.get_bone_parent(i)
		var rest := sk.get_bone_rest(i)
		var pg := g_new[parent] if parent >= 0 else Quaternion.IDENTITY
		var pp := p_new[parent] if parent >= 0 else Vector3.ZERO
		var g := pg * rest.basis.get_rotation_quaternion()
		if dirs.has(bname):
			var rest_g := sk.get_bone_global_rest(i).basis.get_rotation_quaternion()
			var rest_dir := _rest_dir(gpos, bname)
			var want: Vector3 = dirs[bname]
			if want == KEEP or rest_dir == Vector3.ZERO:
				g = rest_g
			else:
				g = Quaternion(rest_dir, want.normalized()) * rest_g
		if lean.has(bname):
			g = (lean[bname] as Quaternion) * g
		g_new[i] = g
		p_new[i] = pp + pg * rest.origin
		rot[bname] = (pg.inverse() * g).normalized()
		if bname in FEET:
			rest_low = minf(rest_low, sk.get_bone_global_rest(i).origin.y)
			new_low = minf(new_low, p_new[i].y)
	return {"rot": rot, "drop": (rest_low - new_low) if rest_low < INF else 0.0}


static func _add_pose_key(a: Animation, tracks: Dictionary, time: float, rot: Dictionary) -> void:
	for bone in rot:
		if not tracks.has(bone):
			var t := a.add_track(Animation.TYPE_ROTATION_3D)
			a.track_set_path(t, NodePath("%s:%s" % [_track_prefix, bone]))
			tracks[bone] = t
		a.rotation_track_insert_key(tracks[bone], time, rot[bone])


## Standing at ease: arms hanging by the sides, feet under the hips, slow breathing, a slight shift of weight
## and an unhurried look from side to side.
static func _idle(sk: Skeleton3D) -> Animation:
	var a := Animation.new()
	a.length = IDLE_LENGTH
	a.loop_mode = Animation.LOOP_LINEAR
	var tracks := {}
	var hips_track := a.add_track(Animation.TYPE_POSITION_3D)
	a.track_set_path(hips_track, NodePath("%s:Hips" % _track_prefix))
	var rest_hips := sk.get_bone_rest(sk.find_bone("Hips")).origin
	var hips_scale := rest_hips.length()        # skeleton units per ~1 m of hip height
	var steps := int(IDLE_LENGTH / IDLE_STEP)
	for k in range(steps + 1):
		var time := k * IDLE_STEP
		var breathe := sin(TAU * time / (IDLE_LENGTH / 2.0))
		var sway := sin(TAU * time / IDLE_LENGTH)
		var look := sin(TAU * time / IDLE_LENGTH + 1.2)
		var dirs := {
			"LeftUpLeg": Vector3(0.07, -1.0, 0.02), "RightUpLeg": Vector3(-0.07, -1.0, 0.02),
			"LeftLeg": Vector3(0.05, -1.0, -0.03), "RightLeg": Vector3(-0.05, -1.0, -0.03),
			"LeftFoot": KEEP, "RightFoot": KEEP,
			"LeftArm": Vector3(0.17 + 0.012 * breathe, -0.98, 0.03 + 0.02 * sway),
			"RightArm": Vector3(-0.17 - 0.012 * breathe, -0.98, 0.03 - 0.02 * sway),
			"LeftForeArm": Vector3(0.10, -0.96, 0.24 + 0.02 * sway),
			"RightForeArm": Vector3(-0.10, -0.96, 0.24 - 0.02 * sway),
		}
		var lean := {
			"Hips": Quaternion(Vector3.BACK, deg_to_rad(0.9 * sway)),
			"Spine01": Quaternion(Vector3.RIGHT, deg_to_rad(-0.9 * breathe)),
			"neck": Quaternion(Vector3.UP, deg_to_rad(6.0 * look)),
		}
		var pose := _pose(sk, dirs, lean)
		_add_pose_key(a, tracks, time, pose.rot)
		a.position_track_insert_key(hips_track, time, rest_hips + Vector3(0.008 * hips_scale * sway, float(pose.drop) + 0.003 * hips_scale * breathe, 0.0))
	return a


## Off the ground (a jump or a drop): one knee leading, the other leg trailing, arms out from the body for
## balance, a slight forward lean. Held as one pose; the tree cross-fades into and out of it.
static func _air(sk: Skeleton3D) -> Animation:
	var a := Animation.new()
	a.length = 1.0
	a.loop_mode = Animation.LOOP_LINEAR
	var dirs := {
		"LeftUpLeg": Vector3(0.08, -0.90, 0.42), "RightUpLeg": Vector3(-0.08, -0.98, -0.16),
		"LeftLeg": Vector3(0.04, -0.86, -0.50), "RightLeg": Vector3(-0.04, -0.84, -0.54),
		"LeftFoot": KEEP, "RightFoot": KEEP,
		"LeftArm": Vector3(0.62, -0.74, 0.20), "RightArm": Vector3(-0.62, -0.76, -0.10),
		"LeftForeArm": Vector3(0.48, -0.62, 0.60), "RightForeArm": Vector3(-0.50, -0.70, 0.48),
	}
	var lean := {"Spine02": Quaternion(Vector3.RIGHT, deg_to_rad(8.0)), "Spine01": Quaternion(Vector3.RIGHT, deg_to_rad(4.0))}
	var pose := _pose(sk, dirs, lean)
	var tracks := {}
	for time in [0.0, 1.0]:
		_add_pose_key(a, tracks, time, pose.rot)
	var hips_track := a.add_track(Animation.TYPE_POSITION_3D)
	a.track_set_path(hips_track, NodePath("%s:Hips" % _track_prefix))
	var rest_hips := sk.get_bone_rest(sk.find_bone("Hips")).origin
	for time in [0.0, 1.0]:
		a.position_track_insert_key(hips_track, time, rest_hips)
	return a


## Seated in the saddle: thighs forward and apart round the horse, shins down, toes forward, a slight forward
## lean, upper arms close to the body and forearms forward with the hands low over the withers.
static func _ride(sk: Skeleton3D) -> Animation:
	var a := Animation.new()
	a.length = 1.0
	a.loop_mode = Animation.LOOP_LINEAR
	var dirs := {
		"LeftUpLeg": Vector3(0.44, -0.52, 0.73), "RightUpLeg": Vector3(-0.44, -0.52, 0.73),
		"LeftLeg": Vector3(0.10, -0.97, -0.22), "RightLeg": Vector3(-0.10, -0.97, -0.22),
		"LeftFoot": Vector3(0.12, -0.22, 0.97), "RightFoot": Vector3(-0.12, -0.22, 0.97),
		"LeftArm": Vector3(0.26, -0.88, 0.40), "RightArm": Vector3(-0.26, -0.88, 0.40),
		"LeftForeArm": Vector3(-0.22, -0.30, 0.93), "RightForeArm": Vector3(0.22, -0.30, 0.93),
	}
	var lean := {"Spine02": Quaternion(Vector3.RIGHT, deg_to_rad(7.0)), "Spine01": Quaternion(Vector3.RIGHT, deg_to_rad(4.0))}
	var pose := _pose(sk, dirs, lean)
	var tracks := {}
	for time in [0.0, 1.0]:
		_add_pose_key(a, tracks, time, pose.rot)
	var hips_track := a.add_track(Animation.TYPE_POSITION_3D)
	a.track_set_path(hips_track, NodePath("%s:Hips" % _track_prefix))
	var rest_hips := sk.get_bone_rest(sk.find_bone("Hips")).origin
	for time in [0.0, 1.0]:
		a.position_track_insert_key(hips_track, time, rest_hips)
	return a
