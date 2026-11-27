extends Node3D
class_name Villager
## Lightweight townsperson: walks a settlement's waypoint graph (or a road), idles/talks at points of interest.
## No physics: ground height comes from the heightmap. Animation is advanced manually at a distance-based rate.

enum State { IDLE, WALK, TALK }

var world: WorldData
var manager: Node
var ap: AnimationPlayer
var role: String = "folk"
var display_name: String = "Townsfolk"
var nodes: Array = []
var adj: Array = []
var road: Array = []           # traveller mode: [[x,y,z], ...]
var road_i: int = 0
var road_dir: int = 1
var path: Array[Vector2] = []
var state: int = State.IDLE
var timer: float = 0.0
var speed: float = 1.25
var home_yaw: float = 0.0
var walk_anim: String = "walk"
var _anim_accum: float = 0.0
var _cur: String = ""
var _yaw: float = 0.0
var _rng := RandomNumberGenerator.new()
## What the head turns toward when it is near (the player's head marker). Set by NpcManager.
var look_target: Node3D
var _skel: Skeleton3D
var _head: int = -1
var _neck: int = -1
var _look: float = 0.0
## The head starts to turn inside this distance and is fully attentive well inside it.
const LOOK_RANGE := 6.5
const LOOK_YAW_LIMIT := 1.15
const LOOK_PITCH_LIMIT := 0.4
## Clips beyond the shared set that townsfolk use (see HumanAnims.attach).
const EXTRA_CLIPS := ["k_walk", "k_talk", "k_talk_animated", "k_idle_upright", "k_idle_hands_hips", "k_idle_arms_folded", "k_idle_glance"]
## Ways of standing about; each townsperson picks one whenever they stop.
const IDLE_CLIPS := ["idle", "k_idle_upright", "k_idle_upright", "k_idle_glance", "k_idle_hands_hips", "k_idle_arms_folded"]
const TALK_CLIPS := ["talk", "k_talk", "k_talk_animated"]


func init(p_world: WorldData, p_manager: Node, model: Node3D, model_path: String, p_role: String, p_name: String, seed_value: int) -> void:
	world = p_world
	manager = p_manager
	role = p_role
	display_name = p_name
	_rng.seed = seed_value
	speed = _rng.randf_range(1.05, 1.4)
	add_child(model)
	ap = HumanAnims.attach(model, model_path, EXTRA_CLIPS)
	if ap:
		ap.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		# two walks are in use, so a street is not one gait repeated
		if seed_value % 2 == 0 and ap.has_animation("%s/k_walk" % HumanAnims.LIB):
			walk_anim = "k_walk"
	_skel = model.find_child("Skeleton3D", true, false) as Skeleton3D
	if _skel:
		_head = _skel.find_bone("Head")
		_neck = _skel.find_bone("neck")
	var area := AdventureInteractable.new()
	area.display_name = display_name
	area.prompt_text = "E  Talk to %s" % display_name
	var cs := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = 1.6
	cs.shape = sph
	cs.position = Vector3(0, 1.0, 0)
	area.add_child(cs)
	add_child(area)
	timer = _rng.randf_range(0.5, 6.0)
	_play(_idle_clip())


func set_graph(p_nodes: Array, p_adj: Array) -> void:
	nodes = p_nodes
	adj = p_adj


func place_at(p: Vector2, yaw: float) -> void:
	position = Vector3(p.x, world.height_at(p.x, p.y), p.y)
	_yaw = yaw
	home_yaw = yaw
	rotation.y = yaw


func _play(anim_name: String, blend: float = 0.25) -> void:
	if ap == null or _cur == anim_name:
		return
	var full := "%s/%s" % [HumanAnims.LIB, anim_name]
	if ap.has_animation(full):
		ap.play(full, blend)
		if anim_name == "walk" or anim_name == "k_walk":
			ap.speed_scale = speed / HumanAnims.ground_speed(anim_name, 1.2)
		else:
			ap.speed_scale = 1.0
		_cur = anim_name


func tick(delta: float, dist: float, frame: int) -> void:
	_behave(delta)
	if dist > 150.0:
		if visible:
			visible = false
		return
	if not visible:
		visible = true
	_anim_accum += delta
	var every := 1 if dist < 45.0 else (2 if dist < 80.0 else 4)
	if ap and (frame + get_instance_id()) % every == 0:
		ap.advance(_anim_accum)
		_look_at_target(dist, _anim_accum)
		_anim_accum = 0.0


## Turns the neck and head toward look_target on top of the clip that was just applied. The animation is advanced
## by hand (see tick), so writing the two bone poses straight after it does not fight anything.
func _look_at_target(dist: float, delta: float) -> void:
	if _skel == null or _head < 0 or look_target == null:
		return
	var want := 0.0
	if dist < LOOK_RANGE:
		want = clampf((LOOK_RANGE - dist) / 2.0, 0.0, 1.0)
		if state == State.TALK:
			want = 1.0
	_look = lerpf(_look, want, 1.0 - exp(-5.0 * delta))
	if _look < 0.01:
		return
	var head_world := global_position + Vector3.UP * 1.6
	var to := global_transform.basis.inverse() * (look_target.global_position - head_world)
	var flat := Vector2(to.x, to.z).length()
	if flat < 0.05:
		return
	var yaw := atan2(to.x, to.z)
	if absf(yaw) > 2.2:      # behind: do not crane round, let the eyes rest forward
		return
	yaw = clampf(yaw, -LOOK_YAW_LIMIT, LOOK_YAW_LIMIT) * _look
	var pitch := clampf(-atan2(to.y, flat), -LOOK_PITCH_LIMIT, LOOK_PITCH_LIMIT) * _look
	_turn_bone(_neck, yaw * 0.4, pitch * 0.3)
	_turn_bone(_head, yaw * 0.6, pitch * 0.7)


## Rotates one bone by a yaw about the model's up axis and a pitch about its right axis, in model space.
func _turn_bone(bone: int, yaw: float, pitch: float) -> void:
	if bone < 0:
		return
	var parent := _skel.get_bone_parent(bone)
	var parent_g := _skel.get_bone_global_pose(parent).basis.get_rotation_quaternion() if parent >= 0 else Quaternion.IDENTITY
	var g := _skel.get_bone_global_pose(bone).basis.get_rotation_quaternion()
	var turned := Quaternion(Vector3.UP, yaw) * Quaternion(Vector3.RIGHT, pitch) * g
	_skel.set_bone_pose_rotation(bone, (parent_g.inverse() * turned).normalized())


func _behave(delta: float) -> void:
	match state:
		State.IDLE:
			timer -= delta
			if timer <= 0.0 and role != "guard":
				_choose_destination()
			elif timer <= 0.0:
				timer = _rng.randf_range(6.0, 14.0)
				_yaw = home_yaw + _rng.randf_range(-0.6, 0.6)
		State.TALK:
			timer -= delta
			if timer <= 0.0:
				state = State.IDLE
				timer = _rng.randf_range(2.0, 5.0)
				_play(_idle_clip())
		State.WALK:
			_walk(delta)
	rotation.y = lerp_angle(rotation.y, _yaw, 1.0 - exp(-6.0 * delta))


func _choose_destination() -> void:
	if not road.is_empty():
		state = State.WALK
		_play(walk_anim)
		return
	if nodes.is_empty():
		timer = 5.0
		return
	var start := _nearest_node(Vector2(position.x, position.z))
	var goal := _rng.randi() % nodes.size()
	path = _bfs(start, goal)
	if path.is_empty():
		timer = 3.0
		return
	state = State.WALK
	_play(walk_anim)


func _walk(delta: float) -> void:
	var target: Vector2
	if not road.is_empty():
		var rp: Array = road[road_i]
		target = Vector2(rp[0], rp[2])
	else:
		if path.is_empty():
			_arrive()
			return
		target = path[0]
	var here := Vector2(position.x, position.z)
	var to := target - here
	var step := speed * delta
	if to.length() <= step + 0.05:
		position.x = target.x
		position.z = target.y
		if not road.is_empty():
			road_i += road_dir
			if road_i < 0 or road_i >= road.size():
				road_dir = -road_dir
				road_i = clampi(road_i + road_dir, 0, road.size() - 1)
				if role == "farmer":
					# stop at the end of the strip and work a while before walking back
					state = State.IDLE
					timer = _rng.randf_range(8.0, 20.0)
					_play("hammer" if _rng.randf() < 0.6 else _idle_clip())
		else:
			path.remove_at(0)
			if path.is_empty():
				_arrive()
	else:
		var dir := to.normalized()
		position.x += dir.x * step
		position.z += dir.y * step
		_yaw = atan2(dir.x, dir.y)
	position.y = world.height_at(position.x, position.z)


func _arrive() -> void:
	state = State.IDLE
	timer = _rng.randf_range(4.0, 14.0)
	var r := _rng.randf()
	if role == "smith" and r < 0.7:
		_play("hammer")
	elif r < 0.3:
		_play(_talk_clip())
	else:
		_play(_idle_clip())


func _idle_clip() -> String:
	var pick: String = IDLE_CLIPS[_rng.randi() % IDLE_CLIPS.size()]
	return pick if ap and ap.has_animation("%s/%s" % [HumanAnims.LIB, pick]) else "idle"


func _talk_clip() -> String:
	var pick: String = TALK_CLIPS[_rng.randi() % TALK_CLIPS.size()]
	return pick if ap and ap.has_animation("%s/%s" % [HumanAnims.LIB, pick]) else "talk"


func _nearest_node(p: Vector2) -> int:
	var best := 0
	var bd := INF
	for i in range(nodes.size()):
		var d := p.distance_squared_to(Vector2(nodes[i][0], nodes[i][1]))
		if d < bd:
			bd = d
			best = i
	return best


func _bfs(a: int, b: int) -> Array[Vector2]:
	var prev := {a: -1}
	var q := [a]
	while not q.is_empty():
		var cur: int = q.pop_front()
		if cur == b:
			break
		for nb in adj[cur]:
			if not prev.has(nb):
				prev[nb] = cur
				q.append(nb)
	var out: Array[Vector2] = []
	if not prev.has(b):
		return out
	var k := b
	while k != -1:
		var jitter := Vector2(_rng.randf_range(-0.8, 0.8), _rng.randf_range(-0.8, 0.8))
		out.push_front(Vector2(nodes[k][0], nodes[k][1]) + jitter)
		k = prev[k]
	return out


func on_interacted_by(by: Node) -> void:
	if by is Node3D:
		var d := (by as Node3D).global_position - global_position
		_yaw = atan2(d.x, d.z)
	state = State.TALK
	timer = 4.5
	_play("talk_angry" if role == "guard" else _talk_clip())
	if manager and manager.has_method("speak"):
		manager.speak(self)
