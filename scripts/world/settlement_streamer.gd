extends Node3D
class_name SettlementStreamer
## Instances baked buildings, city walls and props per settlement (spread over frames), adds simple
## box/cylinder collision, sets visibility ranges, and builds procedural split-rail fences.

const PROP_RANGE := 320.0
const BUILDING_RANGE := 1900.0
const LANDMARK_RANGE := 3200.0
const NO_COLLIDE := ["props/barrel", "props/wine_barrel", "props/bucket", "props/lantern_wood", "props/spinning_wheel", "props/campfire"]

@export var spawn_per_frame: int = 5

var _world: WorldData
var _target: Node3D
var _groups: Array[Dictionary] = []
var _scenes: Dictionary = {}
var _timer: float = 0.0


func setup(world: WorldData, target: Node3D) -> void:
	_world = world
	_target = target
	var by_id := {}
	for s in world.data.settlements:
		var landmark: bool = s.kind == "city" or s.kind == "castle"
		var g := {"id": s.id, "center": Vector2(s.x, s.z), "load": 3000.0 if landmark else 1800.0, "range": LANDMARK_RANGE if landmark else BUILDING_RANGE, "items": [], "node": null, "cursor": 0}
		_groups.append(g)
		by_id[s.id] = g
	var loose := {}
	var all_items := []
	for b in world.data.buildings:
		all_items.append(["b", b])
	for w in world.data.walls:
		all_items.append(["w", w])
	for p in world.data.props:
		all_items.append(["p", p])
	for it in all_items:
		var d: Dictionary = it[1]
		var pos := Vector2(d.x, d.z)
		var best: Dictionary = {}
		var bd := INF
		for s in world.data.settlements:
			var dist := pos.distance_to(Vector2(s.x, s.z))
			if dist < float(s.r) + 160.0 and dist < bd:
				bd = dist
				best = by_id[s.id]
		if best.is_empty():
			var key := "%d:%d" % [int(floor(pos.x / 512.0)), int(floor(pos.y / 512.0))]
			if not loose.has(key):
				loose[key] = {"id": key, "center": pos, "load": 1700.0, "range": BUILDING_RANGE, "items": [], "node": null, "cursor": 0}
				_groups.append(loose[key])
			best = loose[key]
		best.items.append(it)
	_build_fences()


func _scene(key: String) -> PackedScene:
	if not _scenes.has(key):
		var c := _world.cat(key)
		_scenes[key] = load(c.path) if not c.is_empty() else null
	return _scenes[key]


func _process(delta: float) -> void:
	if _target == null:
		return
	_timer -= delta
	var p := Vector2(_target.global_position.x, _target.global_position.z)
	if _timer <= 0.0:
		_timer = 0.5
		for g in _groups:
			var d := p.distance_to(g.center)
			if g.node == null and d < g.load:
				var n := Node3D.new()
				n.name = "Group_" + str(g.id).replace(":", "_")
				add_child(n)
				g.node = n
				g.cursor = 0
			elif g.node != null and d > g.load + 300.0:
				(g.node as Node).queue_free()
				g.node = null
	# incremental instancing, nearest group first
	var budget := spawn_per_frame
	var pending := _groups.filter(func(g): return g.node != null and g.cursor < g.items.size())
	pending.sort_custom(func(a, b): return p.distance_to(a.center) < p.distance_to(b.center))
	for g in pending:
		while budget > 0 and g.cursor < g.items.size():
			_spawn(g, g.items[g.cursor])
			g.cursor += 1
			budget -= 1
		if budget <= 0:
			break


func _spawn(g: Dictionary, it: Array) -> void:
	var kind: String = it[0]
	var d: Dictionary = it[1]
	var key: String = d.m
	var ps := _scene(key)
	if ps == null:
		return
	var c := _world.cat(key)
	var s: float = float(d.get("s", 1.0))
	var yaw: float = float(d.r)
	var inst := ps.instantiate() as Node3D
	inst.transform = Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * float(c.scale) * s), Vector3(d.x, float(d.y) + float(c.yOff) * s, d.z))
	var vr: float = PROP_RANGE if kind == "p" else float(g.range)
	_set_ranges(inst, vr, kind == "p")
	(g.node as Node).add_child(inst)
	if kind == "p" and key in NO_COLLIDE:
		return
	var body := StaticBody3D.new()
	body.collision_layer = AdventureLayers.WORLD
	body.collision_mask = 0
	body.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(d.x, d.y, d.z))
	var cs := CollisionShape3D.new()
	var w := float(c.w) * s
	var h := float(c.h) * s
	var dd := float(c.d) * s
	if key == "castle/tower_round":
		var cyl := CylinderShape3D.new()
		cyl.radius = w * 0.46
		cyl.height = h
		cs.shape = cyl
		cs.position = Vector3(float(c.cx) * s, h * 0.5, float(c.cz) * s)
	else:
		var box := BoxShape3D.new()
		var shrink := 0.86 if kind == "b" else 0.95
		box.size = Vector3(w * shrink, h, dd * shrink)
		cs.shape = box
		cs.position = Vector3(float(c.cx) * s, h * 0.5, float(c.cz) * s)
	body.add_child(cs)
	(g.node as Node).add_child(body)


func _set_ranges(n: Node, range_end: float, is_prop: bool) -> void:
	if n is GeometryInstance3D:
		var gi := n as GeometryInstance3D
		gi.visibility_range_end = range_end
		gi.visibility_range_end_margin = 40.0
		gi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		if is_prop:
			gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for ch in n.get_children():
		_set_ranges(ch, range_end, is_prop)


func _build_fences() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	for line in _world.data.fences:
		var prev := Vector3.INF
		for pt in line:
			var p := Vector3(pt[0], _world.height_at(pt[0], pt[2]), pt[2])
			_box(st, p + Vector3(0, 0.62, 0), Vector3(0.14, 1.3, 0.14), rng.randf() * 0.3)
			if prev != Vector3.INF:
				for hgt in [0.55, 1.05]:
					var a := prev + Vector3(0, hgt, 0)
					var b := p + Vector3(0, hgt, 0)
					var mid := (a + b) * 0.5
					var dir := b - a
					var yaw := atan2(dir.x, dir.z)
					var pitch := -atan2(dir.y, Vector2(dir.x, dir.z).length())
					_box(st, mid, Vector3(0.09, 0.11, dir.length() + 0.1), yaw, pitch)
			prev = p
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.name = "Fences"
	mi.mesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.36, 0.28, 0.2)
	mat.roughness = 0.95
	mat.albedo_texture = load("res://assets/iv/textures/forest_color.jpg")
	mat.uv1_triplanar = true
	mat.uv1_scale = Vector3(2, 2, 2)
	mi.material_override = mat
	mi.visibility_range_end = 400.0
	add_child(mi)


func _box(st: SurfaceTool, c: Vector3, size: Vector3, yaw: float, pitch: float = 0.0) -> void:
	var b := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
	var h := size * 0.5
	var corners := []
	for z in [-1, 1]:
		for y in [-1, 1]:
			for x in [-1, 1]:
				corners.append(c + b * Vector3(h.x * x, h.y * y, h.z * z))
	var faces := [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]]
	for f in faces:
		st.add_vertex(corners[f[0]]); st.add_vertex(corners[f[1]]); st.add_vertex(corners[f[2]])
		st.add_vertex(corners[f[0]]); st.add_vertex(corners[f[2]]); st.add_vertex(corners[f[3]])
