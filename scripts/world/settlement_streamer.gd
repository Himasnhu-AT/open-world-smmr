extends Node3D
class_name SettlementStreamer
## Draws baked buildings, city walls and props per settlement as batched MultiMeshes (one per model mesh piece
## per 96 m cell, so a whole street of houses costs a handful of draw calls), adds simple box/cylinder
## collision per object, sets visibility ranges, and builds procedural split-rail fences.

const PROP_RANGE := 320.0
const BUILDING_RANGE := 1900.0
const LANDMARK_RANGE := 3200.0
const BATCH_CELL := 192.0
const NO_COLLIDE := ["props/barrel", "props/wine_barrel", "props/bucket", "props/lantern_wood", "props/spinning_wheel", "props/campfire", "props/beehive", "props/wheat_sheaf", "props/gravestone", "props/rowboat"]
## Fraction of a landing stage's height taken up by the piles below the deck: the collision box stops at the deck.
const DOCK_DECK := 0.6
## The gateway arch (castle/wall_gate): the opening runs from GATE_PIER to GATE_LENGTH - GATE_PIER along its length.
const GATE_PIER := 1.95
const GATE_LENGTH := 7.41

@export var spawn_per_frame: int = 5

var _world: WorldData
var _target: Node3D
var _groups: Array[Dictionary] = []
var _scenes: Dictionary = {}
var _parts: Dictionary = {}       # model key -> [{mesh, xf}]
var _timer: float = 0.0
var scanned: bool = false


func setup(world: WorldData, target: Node3D) -> void:
	_world = world
	_target = target
	var by_id := {}
	for s in world.data.settlements:
		var landmark: bool = s.kind == "city" or s.kind == "castle"
		var g := {"id": s.id, "center": Vector2(s.x, s.z), "load": 3000.0 if landmark else 1800.0, "range": LANDMARK_RANGE if landmark else BUILDING_RANGE, "items": [], "node": null, "cursor": 0, "jobs": []}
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
				loose[key] = {"id": key, "center": pos, "load": 1700.0, "range": BUILDING_RANGE, "items": [], "node": null, "cursor": 0, "jobs": []}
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
		scanned = true
		for g in _groups:
			var d := p.distance_to(g.center)
			if g.node == null and d < g.load:
				var n := Node3D.new()
				n.name = "Group_" + str(g.id).replace(":", "_")
				add_child(n)
				g.node = n
				g.cursor = 0
				g.jobs = _batch_jobs(g)
			elif g.node != null and d > g.load + 300.0:
				(g.node as Node).queue_free()
				g.node = null
	# incremental instancing, nearest group first
	var budget := spawn_per_frame
	var todo := _groups.filter(func(g): return g.node != null and g.cursor < g.jobs.size())
	todo.sort_custom(func(a, b): return p.distance_to(a.center) < p.distance_to(b.center))
	for g in todo:
		while budget > 0 and g.cursor < g.jobs.size():
			_build_job(g, g.jobs[g.cursor])
			g.cursor += 1
			budget -= 1
		if budget <= 0:
			break


## Number of batch/collision jobs still waiting in loaded groups.
func pending() -> int:
	var n := 0
	for g in _groups:
		if g.node != null:
			n += g.jobs.size() - g.cursor
	return n


func _model_parts(key: String) -> Array:
	if _parts.has(key):
		return _parts[key]
	var parts := []
	var ps := _scene(key)
	if ps:
		var root := ps.instantiate()
		_collect(root, Transform3D.IDENTITY, parts, true)
		root.free()
	_parts[key] = parts
	return parts


func _collect(n: Node, xf: Transform3D, parts: Array, is_root: bool) -> void:
	var t := xf
	if n is Node3D and not is_root:
		t = xf * (n as Node3D).transform
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		parts.append({"mesh": (n as MeshInstance3D).mesh, "xf": t})
	for c in n.get_children():
		_collect(c, t, parts, false)


## Jobs: one per (model, 96 m cell) batch, plus one per collision body chunk.
func _batch_jobs(g: Dictionary) -> Array:
	var buckets := {}
	for it in g.items:
		var d: Dictionary = it[1]
		var key := "%s|%d|%d|%s" % [d.m, int(floor(float(d.x) / BATCH_CELL)), int(floor(float(d.z) / BATCH_CELL)), it[0]]
		if not buckets.has(key):
			buckets[key] = []
		buckets[key].append(it)
	var jobs := []
	for key in buckets:
		jobs.append(["batch", buckets[key]])
	for i in range(0, g.items.size(), 24):
		jobs.append(["collide", g.items.slice(i, i + 24)])
	return jobs


func _build_job(g: Dictionary, job: Array) -> void:
	if job[0] == "collide":
		for it in job[1]:
			_add_collision(g, it)
		return
	var items: Array = job[1]
	var kind: String = items[0][0]
	var key: String = items[0][1].m
	var c := _world.cat(key)
	if c.is_empty():
		return
	var vr: float = PROP_RANGE if kind == "p" else float(g.range)
	for part in _model_parts(key):
		var buf := PackedFloat32Array()
		buf.resize(items.size() * 12)
		for i in range(items.size()):
			var d: Dictionary = items[i][1]
			var s: float = float(d.get("s", 1.0))
			var xf := Transform3D(Basis(Vector3.UP, float(d.r)).scaled(Vector3.ONE * float(c.scale) * s), Vector3(d.x, float(d.y) + float(c.yOff) * s, d.z)) * (part.xf as Transform3D)
			var o := i * 12
			buf[o] = xf.basis.x.x; buf[o + 1] = xf.basis.y.x; buf[o + 2] = xf.basis.z.x; buf[o + 3] = xf.origin.x
			buf[o + 4] = xf.basis.x.y; buf[o + 5] = xf.basis.y.y; buf[o + 6] = xf.basis.z.y; buf[o + 7] = xf.origin.y
			buf[o + 8] = xf.basis.x.z; buf[o + 9] = xf.basis.y.z; buf[o + 10] = xf.basis.z.z; buf[o + 11] = xf.origin.z
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = part.mesh
		mm.instance_count = items.size()
		mm.buffer = buf
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.visibility_range_end = vr
		mmi.visibility_range_end_margin = 40.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		(g.node as Node).add_child(mmi)


func _add_collision(g: Dictionary, it: Array) -> void:
	var kind: String = it[0]
	var d: Dictionary = it[1]
	var key: String = d.m
	var c := _world.cat(key)
	if c.is_empty():
		return
	var s: float = float(d.get("s", 1.0))
	var yaw: float = float(d.r)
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
	if key == "castle/wall_gate":
		for z0 in [0.0, GATE_LENGTH - GATE_PIER]:
			var pier := CollisionShape3D.new()
			var pbox := BoxShape3D.new()
			pbox.size = Vector3(w, h, GATE_PIER * s)
			pier.shape = pbox
			pier.position = Vector3(float(c.cx) * s, h * 0.5, (z0 + GATE_PIER * 0.5) * s)
			body.add_child(pier)
		(g.node as Node).add_child(body)
		return
	if key == "castle/tower_round":
		var cyl := CylinderShape3D.new()
		cyl.radius = w * 0.46
		cyl.height = h
		cs.shape = cyl
		cs.position = Vector3(float(c.cx) * s, h * 0.5, float(c.cz) * s)
	else:
		var box := BoxShape3D.new()
		var shrink := 0.86 if kind == "b" else 0.95
		if key == "props/dock":
			h *= DOCK_DECK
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


## Split-rail fences, one mesh per 256 m chunk so distant chunks are culled by their own view distance.
func _build_fences() -> void:
	var chunks := {}
	for line in _world.data.fences:
		if line.is_empty():
			continue
		var key := "%d:%d" % [int(floor(float(line[0][0]) / 256.0)), int(floor(float(line[0][2]) / 256.0))]
		if not chunks.has(key):
			chunks[key] = []
		chunks[key].append(line)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.36, 0.28, 0.2)
	mat.roughness = 0.95
	mat.albedo_texture = load("res://assets/iv/textures/forest_color.jpg")
	mat.uv1_triplanar = true
	mat.uv1_scale = Vector3(2, 2, 2)
	for key in chunks:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(key)
		for line in chunks[key]:
			var prev := Vector3.INF
			for pt in line:
				var p := Vector3(pt[0], _world.height_at(pt[0], pt[2]), pt[2])
				_box(st, p + Vector3(0, 0.62, 0), Vector3(0.14, 1.3, 0.14), rng.randf() * 0.3)
				if prev != Vector3.INF:
					for hgt in [0.55, 1.05]:
						var a := prev + Vector3(0, hgt, 0)
						var b := p + Vector3(0, hgt, 0)
						var dir := b - a
						_box(st, (a + b) * 0.5, Vector3(0.09, 0.11, dir.length() + 0.1), atan2(dir.x, dir.z), -atan2(dir.y, Vector2(dir.x, dir.z).length()))
				prev = p
		st.generate_normals()
		var mi := MeshInstance3D.new()
		mi.name = "Fences_" + str(key).replace(":", "_")
		mi.mesh = st.commit()
		mi.material_override = mat
		mi.visibility_range_end = 380.0
		mi.visibility_range_end_margin = 30.0
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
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
