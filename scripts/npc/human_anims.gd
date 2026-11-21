extends RefCounted
class_name HumanAnims
## Shared clip set for every Meshy-rigged human (same bone names). Each character model gets its own
## AnimationLibrary copy with the Hips height re-based to that model's rest pose, plus a procedural "ride" pose.

const CLIPS := {
	"idle": "res://assets/iv/anims/idle.glb",
	"walk": "res://assets/iv/anims/walk.glb",
	"run": "res://assets/iv/anims/run.glb",
	"talk": "res://assets/iv/anims/talk.glb",
	"talk_angry": "res://assets/iv/anims/talk_angry.glb",
	"discuss": "res://assets/iv/anims/discuss.glb",
	"hammer": "res://assets/iv/anims/hammer.glb",
	"carry": "res://assets/iv/anims/carry.glb",
	"attack": "res://assets/iv/anims/attack.glb",
}
const LOOPING := ["idle", "walk", "run", "talk", "talk_angry", "discuss", "hammer", "carry"]
const LIB := "iv"

static var _clips: Dictionary = {}   # name -> {anim, hips}
static var _libs: Dictionary = {}    # model path -> AnimationLibrary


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
			var hips := sk.get_bone_rest(sk.find_bone("Hips")).origin
			_clips[name] = {"anim": a, "hips": hips, "grest": _global_rests(sk), "parent": _parents(sk), "lrest": _local_rests(sk)}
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


static func _global_rests(sk: Skeleton3D) -> Dictionary:
	var g := {}
	for i in range(sk.get_bone_count()):
		g[sk.get_bone_name(i)] = sk.get_bone_global_rest(i).basis.get_rotation_quaternion()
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


## Clip-rig global rotation of a bone at time t (memoised per call).
static func _clip_global(bone: String, t: float, a: Animation, tracks: Dictionary, clip: Dictionary, memo: Dictionary) -> Quaternion:
	if bone == "":
		return Quaternion.IDENTITY
	if memo.has(bone):
		return memo[bone]
	var local: Quaternion = clip.lrest.get(bone, Quaternion.IDENTITY)
	if tracks.has(bone):
		local = a.rotation_track_interpolate(tracks[bone], t)
	var g := _clip_global(clip.parent.get(bone, ""), t, a, tracks, clip, memo) * local
	memo[bone] = g
	return g


## Retarget every rotation key from the clip rig's rest frames to the target rig's rest frames through
## global-space deltas (both rigs rest in the same T-pose but their bone axes differ).
static func _retarget(a: Animation, clip: Dictionary, tgrest: Dictionary, tparent: Dictionary) -> void:
	var src := a.duplicate(true) as Animation
	var tracks := {}
	for t in range(src.get_track_count()):
		if src.track_get_type(t) == Animation.TYPE_ROTATION_3D:
			tracks[str(src.track_get_path(t)).get_slice(":", 1)] = t
	for bone in tracks:
		if not tgrest.has(bone) or not clip.grest.has(bone):
			continue
		var ti: int = tracks[bone]
		var parent: String = tparent.get(bone, "")
		for k in range(src.track_get_key_count(ti)):
			var time := src.track_get_key_time(ti, k)
			var memo := {}
			var gc := _clip_global(bone, time, src, tracks, clip, memo)
			var delta: Quaternion = gc * (clip.grest[bone] as Quaternion).inverse()
			var gt: Quaternion = delta * (tgrest[bone] as Quaternion)
			var gpt := Quaternion.IDENTITY
			if parent != "" and clip.grest.has(parent):
				var gcp := _clip_global(parent, time, src, tracks, clip, memo)
				gpt = (gcp * (clip.grest[parent] as Quaternion).inverse()) * (tgrest[parent] as Quaternion)
			a.track_set_key_value(ti, k, (gpt.inverse() * gt).normalized())


static func _build_library(sk: Skeleton3D) -> AnimationLibrary:
	var lib := AnimationLibrary.new()
	var hips_bone := sk.find_bone("Hips")
	var rest_hips := sk.get_bone_rest(hips_bone).origin
	var tgrest := _global_rests(sk)
	var tparent := _parents(sk)
	for name in _clips:
		var a := (_clips[name].anim as Animation).duplicate(true) as Animation
		_retarget(a, _clips[name], tgrest, tparent)
		var clip_hips: Vector3 = _clips[name].hips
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
	if lib.has_animation("idle"):
		lib.add_animation("ride", _ride_pose(sk, lib.get_animation("idle")))
	return lib


## Seated riding pose built from the T-pose rest: thighs forward and apart, knees bent, hands forward on the reins.
static func _ride_pose(sk: Skeleton3D, idle: Animation) -> Animation:
	var a := idle.duplicate(true) as Animation
	a.loop_mode = Animation.LOOP_LINEAR
	# model space: character faces +Z, left = +X, up = +Y
	var deltas := {
		"LeftUpLeg": Quaternion(Vector3.FORWARD, deg_to_rad(-30)) * Quaternion(Vector3.RIGHT, deg_to_rad(-55)),
		"RightUpLeg": Quaternion(Vector3.FORWARD, deg_to_rad(30)) * Quaternion(Vector3.RIGHT, deg_to_rad(-55)),
		"LeftLeg": Quaternion(Vector3.RIGHT, deg_to_rad(62)),
		"RightLeg": Quaternion(Vector3.RIGHT, deg_to_rad(62)),
		"Spine02": Quaternion(Vector3.RIGHT, deg_to_rad(9)),
		"Spine01": Quaternion(Vector3.RIGHT, deg_to_rad(5)),
		"LeftArm": Quaternion(Vector3.UP, deg_to_rad(-55)) * Quaternion(Vector3.FORWARD, deg_to_rad(62)),
		"RightArm": Quaternion(Vector3.UP, deg_to_rad(55)) * Quaternion(Vector3.FORWARD, deg_to_rad(-62)),
		"LeftForeArm": Quaternion(Vector3.UP, deg_to_rad(-50)),
		"RightForeArm": Quaternion(Vector3.UP, deg_to_rad(50)),
	}
	var global_new := {}
	var local_out := {}
	for i in range(sk.get_bone_count()):
		var bname := sk.get_bone_name(i)
		var parent := sk.get_bone_parent(i)
		var rest_local := sk.get_bone_rest(i).basis.get_rotation_quaternion()
		var parent_g: Quaternion = global_new.get(parent, Quaternion.IDENTITY) if parent >= 0 else Quaternion.IDENTITY
		var g := parent_g * rest_local
		if deltas.has(bname):
			g = (deltas[bname] as Quaternion) * g
			local_out[bname] = parent_g.inverse() * g
		global_new[i] = g
	for t in range(a.get_track_count()):
		var path := str(a.track_get_path(t))
		var bone := path.get_slice(":", 1)
		if a.track_get_type(t) == Animation.TYPE_ROTATION_3D and local_out.has(bone):
			var q: Quaternion = local_out[bone]
			for k in range(a.track_get_key_count(t)):
				a.track_set_key_value(t, k, q)
	return a
