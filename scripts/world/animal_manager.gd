extends Node3D
class_name AnimalManager
## Brings the baked animals to life near the player: cattle and sheep graze their paddocks, hens and geese
## scratch about the greens and farmyards, deer feed at the woodland edge and bolt when you come close.
## The models are unrigged, so the walk and the grazing dip are done by spatial_fauna_walk.gdshader; this
## script only moves each animal over the heightmap and feeds the shader its pose.

const SPAWN_R := 240.0
const DESPAWN_R := 300.0
const CELL := 128.0
const FLEE_R := 34.0
## Per species, as fractions of the model's height (leg, stride, graze) or length (neck).
const SPECIES := {
	"animals/cow": {"walk": 0.75, "run": 2.6, "leg": 0.42, "stride": 0.15, "graze": 0.5, "neck": 0.2, "grazes": 0.75},
	"animals/cow_brown": {"walk": 0.75, "run": 2.6, "leg": 0.42, "stride": 0.15, "graze": 0.5, "neck": 0.2, "grazes": 0.75},
	"animals/sheep": {"walk": 0.65, "run": 2.8, "leg": 0.36, "stride": 0.14, "graze": 0.42, "neck": 0.22, "grazes": 0.8},
	"animals/sheep_b": {"walk": 0.65, "run": 2.8, "leg": 0.36, "stride": 0.14, "graze": 0.42, "neck": 0.22, "grazes": 0.8},
	"animals/roe_deer": {"walk": 0.9, "run": 9.0, "leg": 0.42, "stride": 0.2, "graze": 0.5, "neck": 0.18, "grazes": 0.55},
	"animals/stag": {"walk": 0.9, "run": 9.5, "leg": 0.36, "stride": 0.2, "graze": 0.4, "neck": 0.18, "grazes": 0.4},
	"animals/hen": {"walk": 0.5, "run": 2.2, "leg": 0.3, "stride": 0.16, "graze": 0.5, "neck": 0.12, "grazes": 0.7},
	"animals/goose": {"walk": 0.5, "run": 1.8, "leg": 0.28, "stride": 0.12, "graze": 0.45, "neck": 0.12, "grazes": 0.5},
}

enum { IDLE, GRAZE, WALK, FLEE }

var _world: WorldData
var _player: Node3D
var _cells: Dictionary = {}       # cell key -> PackedInt32Array of animal indices
var _active: Dictionary = {}      # animal index -> state Dictionary
var _scenes: Dictionary = {}
var _materials: Dictionary = {}
var _queue: Array[int] = []
var _timer: float = 0.0
var _frame: int = 0
var _rng := RandomNumberGenerator.new()


func setup(world: WorldData, player: Node3D) -> void:
	_world = world
	_player = player
	_rng.seed = 1743
	var items: Array = world.data.get("animals", [])
	for i in range(items.size()):
		var key := _cell_key(float(items[i].x), float(items[i].z))
		if not _cells.has(key):
			_cells[key] = PackedInt32Array()
		_cells[key].append(i)


func pending() -> int:
	return _queue.size()


func _cell_key(x: float, z: float) -> int:
	return int(floor(z / CELL)) * 4096 + int(floor(x / CELL)) + 2048


func _process(delta: float) -> void:
	if _player == null:
		return
	_frame += 1
	var pp := _player.global_position
	_timer -= delta
	if _timer <= 0.0:
		_timer = 0.5
		_manage(pp)
	for n in range(3):
		if _queue.is_empty():
			break
		_spawn(_queue.pop_back())
	var p2 := Vector2(pp.x, pp.z)
	for idx in _active:
		var a: Dictionary = _active[idx]
		var dist: float = (a.pos as Vector2).distance_to(p2)
		# far animals are advanced every fourth frame with the time they missed
		a.owed += delta
		if dist > 120.0 and (_frame + int(idx)) % 4 != 0:
			continue
		_tick(a, a.owed, p2, dist)
		a.owed = 0.0


func _manage(pp: Vector3) -> void:
	var items: Array = _world.data.get("animals", [])
	var reach := int(ceil(SPAWN_R / CELL))
	var cx := int(floor(pp.x / CELL))
	var cz := int(floor(pp.z / CELL))
	for z in range(cz - reach, cz + reach + 1):
		for x in range(cx - reach, cx + reach + 1):
			var key := z * 4096 + x + 2048
			if not _cells.has(key):
				continue
			for idx in _cells[key]:
				if _active.has(idx) or _queue.has(idx):
					continue
				var d: Dictionary = items[idx]
				if Vector2(float(d.x) - pp.x, float(d.z) - pp.z).length() < SPAWN_R:
					_queue.append(idx)
	for idx in _active.keys():
		var a: Dictionary = _active[idx]
		if (a.pos as Vector2).distance_to(Vector2(pp.x, pp.z)) > DESPAWN_R:
			(a.node as Node).queue_free()
			_active.erase(idx)


func _spawn(idx: int) -> void:
	var d: Dictionary = _world.data.animals[idx]
	var key: String = d.m
	var c := _world.cat(key)
	if c.is_empty() or not SPECIES.has(key):
		return
	if not _scenes.has(key):
		_scenes[key] = load(c.path)
	var ps := _scenes[key] as PackedScene
	if ps == null:
		return
	var sp: Dictionary = SPECIES[key]
	var size_scale := float(d.s)
	var node := Node3D.new()
	var model := ps.instantiate() as Node3D
	model.scale = Vector3.ONE * float(c.scale) * size_scale
	model.position.y = float(c.yOff) * size_scale
	model.rotation.y = float(c.front)
	node.add_child(model)
	var height := float(c.h) * size_scale
	var length := maxf(float(c.w), float(c.d)) * size_scale
	var meshes: Array[MeshInstance3D] = []
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		mi.material_override = _material(key, mi, sp, height, length)
		mi.visibility_range_end = DESPAWN_R
		meshes.append(mi)
	add_child(node)
	var a := {
		"node": node, "meshes": meshes, "sp": sp, "def": d,
		"pos": Vector2(float(d.x), float(d.z)), "yaw": float(d.r), "want_yaw": float(d.r),
		"home": Vector2(float(d.home[0]), float(d.home[1])) if d.has("home") else Vector2(float(d.x), float(d.z)),
		"state": GRAZE if _rng.randf() < float(sp.grazes) else IDLE, "timer": _rng.randf_range(2.0, 14.0),
		"target": Vector2.ZERO, "speed": 0.0, "phase": _rng.randf() * TAU, "stride": 0.0, "graze": 0.0,
		"stride_len": float(sp.stride) * height, "owed": 0.0,
	}
	_active[idx] = a
	_place(a)


## One material per species (and per mesh surface texture): the model's own albedo on the gait shader.
func _material(key: String, mi: MeshInstance3D, sp: Dictionary, height: float, length: float) -> ShaderMaterial:
	if _materials.has(key):
		return _materials[key]
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/spatial_fauna_walk.gdshader")
	var src := mi.mesh.surface_get_material(0) if mi.mesh and mi.mesh.get_surface_count() > 0 else null
	if src is BaseMaterial3D:
		mat.set_shader_parameter("albedo_tex", (src as BaseMaterial3D).albedo_texture)
		mat.set_shader_parameter("albedo_color", (src as BaseMaterial3D).albedo_color)
	mat.set_shader_parameter("leg_height", float(sp.leg) * height)
	mat.set_shader_parameter("stride_reach", float(sp.stride) * height)
	mat.set_shader_parameter("hoof_lift", 0.045 * height)
	mat.set_shader_parameter("neck_start", float(sp.neck) * length)
	mat.set_shader_parameter("neck_length", 0.22 * length)
	mat.set_shader_parameter("graze_drop", float(sp.graze) * height)
	_materials[key] = mat
	return mat


func _tick(a: Dictionary, delta: float, player: Vector2, dist: float) -> void:
	var sp: Dictionary = a.sp
	var d: Dictionary = a.def
	if d.has("wild") and dist < FLEE_R and a.state != FLEE:
		var away: Vector2 = ((a.pos as Vector2) - player).normalized()
		a.target = (a.pos as Vector2) + away.rotated(_rng.randf_range(-0.5, 0.5)) * _rng.randf_range(70.0, 110.0)
		a.state = FLEE
		a.speed = float(sp.run)
		a.timer = 14.0
	match a.state:
		IDLE, GRAZE:
			a.timer -= delta
			if a.timer <= 0.0:
				if _rng.randf() < 0.55:
					a.target = _wander_target(a)
					a.state = WALK
					a.speed = float(sp.walk) * _rng.randf_range(0.85, 1.15)
				else:
					a.state = GRAZE if _rng.randf() < float(sp.grazes) else IDLE
					a.timer = _rng.randf_range(5.0, 18.0)
					a.want_yaw = float(a.yaw) + _rng.randf_range(-0.7, 0.7)
		WALK, FLEE:
			var to: Vector2 = (a.target as Vector2) - (a.pos as Vector2)
			var step: float = float(a.speed) * delta
			a.timer -= delta
			var np: Vector2 = (a.pos as Vector2) + to.normalized() * step
			var blocked := _world.height_at(np.x, np.y) < _world.water + 0.5
			if to.length() <= step + 0.1 or blocked or (a.state == FLEE and a.timer <= 0.0):
				a.state = GRAZE if _rng.randf() < float(sp.grazes) and a.state == WALK else IDLE
				a.timer = _rng.randf_range(4.0, 16.0)
			else:
				a.pos = np
				a.want_yaw = atan2(to.x, to.y)
				a.phase = float(a.phase) + step * PI / maxf(2.0 * float(a.stride_len), 0.05)
	var moving: bool = a.state == WALK or a.state == FLEE
	a.stride = move_toward(float(a.stride), 1.0 if moving else 0.0, delta * 3.0)
	a.graze = move_toward(float(a.graze), 1.0 if a.state == GRAZE else 0.0, delta * 1.3)
	a.yaw = lerp_angle(float(a.yaw), float(a.want_yaw), 1.0 - exp(-(5.0 if moving else 2.0) * delta))
	_place(a)


## A point to amble to: inside the paddock for penned stock, within roaming distance of home otherwise.
func _wander_target(a: Dictionary) -> Vector2:
	var d: Dictionary = a.def
	if d.has("pen"):
		var pen: Dictionary = _world.data.pens[int(d.pen)]
		var lx := _rng.randf_range(-float(pen.hw), float(pen.hw))
		var lz := _rng.randf_range(-float(pen.hd), float(pen.hd))
		var c := cos(float(pen.yaw))
		var s := sin(float(pen.yaw))
		var goal := Vector2(float(pen.x) + lx * c + lz * s, float(pen.z) - lx * s + lz * c)
		# amble a little way toward it rather than marching across the whole paddock
		return (a.pos as Vector2) + (goal - (a.pos as Vector2)).limit_length(_rng.randf_range(4.0, 16.0))
	var roam := float(d.get("roam", 10.0))
	return (a.home as Vector2) + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(1.0, roam)


func _place(a: Dictionary) -> void:
	var p: Vector2 = a.pos
	var y := _world.height_at(p.x, p.y)
	var node: Node3D = a.node
	node.position = Vector3(p.x, y, p.y)
	node.rotation.y = float(a.yaw)
	var place := Vector4(p.x, y, p.y, float(a.phase))
	var gait := Vector4(sin(float(a.yaw)), cos(float(a.yaw)), float(a.stride), float(a.graze))
	for mi in a.meshes:
		(mi as MeshInstance3D).set_instance_shader_parameter("pose_place", place)
		(mi as MeshInstance3D).set_instance_shader_parameter("pose_gait", gait)
