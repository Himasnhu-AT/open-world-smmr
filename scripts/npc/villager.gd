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


func init(p_world: WorldData, p_manager: Node, model: Node3D, model_path: String, p_role: String, p_name: String, seed_value: int) -> void:
	world = p_world
	manager = p_manager
	role = p_role
	display_name = p_name
	_rng.seed = seed_value
	speed = _rng.randf_range(1.05, 1.4)
	add_child(model)
	ap = HumanAnims.attach(model, model_path)
	if ap:
		ap.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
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
	_play("idle")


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
		if anim_name == "walk" or anim_name == "carry":
			ap.speed_scale = speed / 1.25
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
		_anim_accum = 0.0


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
				_play("idle")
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
	_play("walk")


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
					_play("hammer" if _rng.randf() < 0.6 else "idle")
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
		_play("discuss")
	else:
		_play("idle")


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
	_play("talk_angry" if role == "guard" else "talk")
	if manager and manager.has_method("speak"):
		manager.speak(self)
