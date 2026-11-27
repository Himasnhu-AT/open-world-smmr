extends Node
class_name HumanAnimDriver
## Drives the player's animation through an AnimationTree instead of switching clips:
##   BlendSpace1D (idle at 0, then walk, jog, run and sprint at the ground speeds HumanAnims measured from
##   their planted feet) -> TimeScale -> Transition between "loco", "ride", "air" and "talk" with a short
##   cross-fade -> OneShot for the landing after a jump.
## The gait clips have different cycle lengths, so a steady speed must not sit half-way between two of them (the
## legs would be averaged out of step). Each gait therefore owns a band of speeds in which the blend rests on
## that clip alone and its playback rate makes up the difference; the blend only moves between clips in the
## gaps between bands, which the player crosses while speeding up or slowing down.

const STATES := ["loco", "ride", "air", "talk"]
## Gait clips, slowest first, with the ground speed assumed when a clip cannot be measured.
const GAITS := [["k_walk", 1.2], ["k_jog", 2.0], ["k_run", 4.1], ["k_sprint_fast", 5.1]]
## Used when the Kimodo clips are missing.
const GAITS_FALLBACK := [["walk", 1.2], ["run", 3.2]]
const LAND_CLIP := "k_jump_land"
const IDLE_CLIP := "k_idle_upright"
const EXTRA_CLIPS := ["k_idle_upright", "k_walk", "k_jog", "k_run", "k_sprint_fast", "k_jump_land", "k_leap_air"]
## In the air: the posed frame for a jump on the spot, blending to the running-stride leap by this speed (m/s).
const LEAP_CLIP := "k_leap_air"
const LEAP_SPEED := 3.0
## Seconds off the ground before the airborne pose takes over (keeps it out of small steps and kerbs).
const AIR_DELAY := 0.18
## How fast the blend position and the playback rate follow the real speed (1/s).
const BLEND_FOLLOW := 9.0
const RATE_FOLLOW := 8.0
## A gait's band: from this fraction of its ground speed up to that one (the fastest gait has no upper end).
const BAND_LOW := 0.9
const BAND_HIGH := 1.3
## Fastest a gait is played; beyond it the legs would blur, so a flat-out sprint slides a little.
const RATE_MAX := 1.6
## The landing clip plays after at least this long in the air, when coming down nearly on the spot, and gives
## way as soon as the player moves off.
const LAND_MIN_AIR := 0.3
const LAND_MAX_SPEED := 1.5
const LAND_ABORT_SPEED := 2.2

var ap: AnimationPlayer
var tree: AnimationTree
var _gait_speeds: PackedFloat32Array = PackedFloat32Array()
var _blend: float = 0.0
var _rate: float = 1.0
var _state: String = ""
var _air_t: float = 0.0
var _has_land: bool = false
var _has_leap: bool = false
var _air_blend: float = 0.0
var _land_left: float = 0.0
var _land_length: float = 1.0


func setup(model: Node, model_path: String) -> void:
	ap = HumanAnims.attach(model, model_path, EXTRA_CLIPS)
	if ap == null:
		return
	var gaits: Array = GAITS if ap.has_animation(_full(GAITS[0][0])) else GAITS_FALLBACK
	var bt := AnimationNodeBlendTree.new()
	var loco := AnimationNodeBlendSpace1D.new()
	loco.min_space = 0.0
	loco.max_space = 20.0
	loco.sync = true
	# standing: the Kimodo idle when it is there, else the posed one
	loco.add_blend_point(_clip(IDLE_CLIP if ap.has_animation(_full(IDLE_CLIP)) else "idle"), 0.0, -1, &"idle")
	var top := 0.0
	for gait: Array in gaits:
		var clip_name: String = gait[0]
		if not ap.has_animation(_full(clip_name)):
			continue
		top = maxf(HumanAnims.ground_speed(clip_name, float(gait[1])), top + 0.3)
		loco.add_blend_point(_clip(clip_name), top, -1, StringName(clip_name))
		_gait_speeds.append(top)
	loco.max_space = maxf(top, 0.1)
	bt.add_node("loco", loco, Vector2(-600, 0))
	bt.add_node("rate", AnimationNodeTimeScale.new(), Vector2(-380, 0))
	bt.connect_node("rate", 0, "loco")
	var state := AnimationNodeTransition.new()
	state.xfade_time = 0.22
	state.input_count = STATES.size()
	for i in range(STATES.size()):
		state.set_input_name(i, STATES[i])
	bt.add_node("state", state, Vector2(-120, 0))
	bt.connect_node("state", 0, "rate")
	for i in range(1, STATES.size()):
		var state_clip: String = STATES[i]
		var state_node: AnimationNode = _clip(state_clip)
		if state_clip == "air" and ap.has_animation(_full(LEAP_CLIP)):
			var air := AnimationNodeBlendSpace1D.new()
			air.min_space = 0.0
			air.max_space = LEAP_SPEED
			air.add_blend_point(_clip("air"), 0.0, -1, &"spot")
			air.add_blend_point(_clip(LEAP_CLIP), LEAP_SPEED, -1, &"leap")
			state_node = air
			_has_leap = true
		bt.add_node(state_clip, state_node, Vector2(-380, 140 * i))
		bt.connect_node("state", i, state_clip)
	var last := "state"
	_has_land = ap.has_animation(_full(LAND_CLIP))
	if _has_land:
		_land_length = ap.get_animation(_full(LAND_CLIP)).length
		var land := AnimationNodeOneShot.new()
		land.fadein_time = 0.08
		land.fadeout_time = 0.3
		bt.add_node("land", land, Vector2(100, 0))
		bt.add_node("land_clip", _clip(LAND_CLIP), Vector2(-120, 300))
		bt.connect_node("land", 0, "state")
		bt.connect_node("land", 1, "land_clip")
		last = "land"
	bt.connect_node("output", 0, last)
	tree = AnimationTree.new()
	tree.name = "AnimationTree"
	model.add_child(tree)
	tree.anim_player = tree.get_path_to(ap)
	tree.tree_root = bt
	tree.active = true
	_set_state("loco")


func _full(clip_name: String) -> String:
	return "%s/%s" % [HumanAnims.LIB, clip_name]


func _clip(clip_name: String) -> AnimationNodeAnimation:
	var n := AnimationNodeAnimation.new()
	n.animation = StringName(_full(clip_name))
	return n


func _set_state(state_name: String) -> void:
	if tree == null or _state == state_name:
		return
	_state = state_name
	tree.set("parameters/state/transition_request", state_name)


## Named poses and one-off states. Locomotion names fall back to the blend space.
func play(anim_name: String, _speed_scale: float = 1.0, _blend_time: float = 0.2) -> void:
	_set_state(anim_name if anim_name in STATES else "loco")


func current_state() -> String:
	return _state


func set_locomotion(horizontal_speed: float, on_floor: bool) -> void:
	if tree == null:
		return
	var delta := get_physics_process_delta_time()
	var air_before := _air_t
	_air_t = 0.0 if on_floor else _air_t + delta
	if _air_t > AIR_DELAY:
		_set_state("air")
	else:
		_set_state("loco")
	if _has_leap:
		_air_blend = lerpf(_air_blend, minf(horizontal_speed, LEAP_SPEED), 1.0 - exp(-BLEND_FOLLOW * delta))
		tree.set("parameters/air/blend_position", _air_blend)
	_update_landing(horizontal_speed, on_floor, air_before, delta)
	# the gait whose band holds this speed, if any; otherwise blend between the neighbours at rate 1
	var top := _gait_speeds[-1] if not _gait_speeds.is_empty() else 0.0
	var want := minf(horizontal_speed, top)
	var rate := 1.0
	for i in range(_gait_speeds.size()):
		var v := _gait_speeds[i]
		var fastest := i == _gait_speeds.size() - 1
		if horizontal_speed >= v * BAND_LOW and (fastest or horizontal_speed <= v * BAND_HIGH):
			want = v
			rate = clampf(horizontal_speed / v, BAND_LOW, RATE_MAX)
	_blend = lerpf(_blend, want, 1.0 - exp(-BLEND_FOLLOW * delta))
	_rate = lerpf(_rate, rate, 1.0 - exp(-RATE_FOLLOW * delta))
	tree.set("parameters/loco/blend_position", _blend)
	tree.set("parameters/rate/scale", _rate)


func _update_landing(horizontal_speed: float, on_floor: bool, air_before: float, delta: float) -> void:
	if not _has_land:
		return
	if on_floor and air_before > LAND_MIN_AIR and horizontal_speed < LAND_MAX_SPEED:
		tree.set("parameters/land/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)
		_land_left = _land_length
	elif _land_left > 0.0:
		_land_left -= delta
		if horizontal_speed > LAND_ABORT_SPEED or not on_floor:
			tree.set("parameters/land/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FADE_OUT)
			_land_left = 0.0
