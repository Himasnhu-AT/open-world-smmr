extends Node
class_name HumanAnimDriver
## Drives the player's animation through an AnimationTree instead of switching clips:
##   BlendSpace1D (idle at 0, walk and run at the ground speeds HumanAnims measured from their planted feet)
##   -> TimeScale (only speeds the run up once the player outruns the clip)
##   -> Transition between "loco", "ride", "air" and "talk" with a short cross-fade.
## Speed changes therefore blend continuously (no pop between walk and run), and the feet keep covering the
## ground at the body's real speed.

const STATES := ["loco", "ride", "air", "talk"]
## Seconds off the ground before the airborne pose takes over (keeps it out of small steps and kerbs).
const AIR_DELAY := 0.18
## How fast the blend position follows the real speed (1/s).
const BLEND_FOLLOW := 9.0

var ap: AnimationPlayer
var tree: AnimationTree
var _walk_speed: float = 1.2
var _run_speed: float = 3.2
var _blend: float = 0.0
var _state: String = ""
var _air_t: float = 0.0


func setup(model: Node, model_path: String) -> void:
	ap = HumanAnims.attach(model, model_path)
	if ap == null:
		return
	_walk_speed = HumanAnims.ground_speed("walk", 1.2)
	_run_speed = maxf(HumanAnims.ground_speed("run", 3.2), _walk_speed + 0.5)
	var bt := AnimationNodeBlendTree.new()
	var loco := AnimationNodeBlendSpace1D.new()
	loco.min_space = 0.0
	loco.max_space = _run_speed
	loco.sync = true
	loco.add_blend_point(_clip("idle"), 0.0, -1, &"idle")
	loco.add_blend_point(_clip("walk"), _walk_speed, -1, &"walk")
	loco.add_blend_point(_clip("run"), _run_speed, -1, &"run")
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
		var clip_name: String = STATES[i]
		bt.add_node(clip_name, _clip(clip_name), Vector2(-380, 140 * i))
		bt.connect_node("state", i, clip_name)
	bt.connect_node("output", 0, "state")
	tree = AnimationTree.new()
	tree.name = "AnimationTree"
	model.add_child(tree)
	tree.anim_player = tree.get_path_to(ap)
	tree.tree_root = bt
	tree.active = true
	_set_state("loco")


func _clip(clip_name: String) -> AnimationNodeAnimation:
	var n := AnimationNodeAnimation.new()
	n.animation = StringName("%s/%s" % [HumanAnims.LIB, clip_name])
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
	_air_t = 0.0 if on_floor else _air_t + delta
	if _air_t > AIR_DELAY:
		_set_state("air")
	else:
		_set_state("loco")
	var want := clampf(horizontal_speed, 0.0, _run_speed)
	_blend = lerpf(_blend, want, 1.0 - exp(-BLEND_FOLLOW * delta))
	tree.set("parameters/loco/blend_position", _blend)
	# past the run clip's own ground speed the legs turn over faster; beyond 1.6x they would blur, so a sprint slides a little
	var rate := clampf(horizontal_speed / _run_speed, 1.0, 1.6) if horizontal_speed > _run_speed else 1.0
	tree.set("parameters/rate/scale", rate)
