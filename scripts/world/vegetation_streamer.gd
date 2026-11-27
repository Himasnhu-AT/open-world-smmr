extends Node3D
class_name VegetationStreamer
## Two-tier vegetation:
## - near tier: full tree meshes in 32 m cells within NEAR_R of the player (rebuilt as they move), casting shadows;
## - far tier: camera-facing impostor quads in 128 m cells out to each species' range (2 tris per tree);
##   the impostor shader collapses exactly the instances the near tier draws.
## Rocks keep real meshes (their import LODs decimate well). Plus a pool of trunk/rock colliders near the player.

const CELL := 128.0
const NEAR_CELL := 32.0
const NEAR_R := 40.0
const IMPOSTOR := ["nature/pine", "nature/scots_pine", "nature/spruce", "nature/oak", "nature/oak_b", "nature/pine_small", "nature/birch_small", "nature/bush", "nature/bush_b", "nature/fern", "nature/reeds", "nature/wildflowers"]
const RANGES := {
	"nature/pine": 1050.0, "nature/scots_pine": 1050.0, "nature/spruce": 1050.0, "nature/oak": 1000.0, "nature/oak_b": 1000.0, "nature/poplar": 1300.0,
	"nature/pine_small": 800.0, "nature/birch_small": 850.0, "nature/rock_cluster": 520.0, "nature/boulder": 380.0,
	"nature/bush": 340.0, "nature/bush_b": 400.0, "nature/fern": 110.0, "nature/reeds": 240.0, "nature/wildflowers": 100.0,
}
const COLLIDE := {
	"nature/pine": 0.09, "nature/scots_pine": 0.08, "nature/oak": 0.07, "nature/oak_b": 0.07,
	"nature/pine_small": 0.08, "nature/birch_small": 0.06, "nature/rock_cluster": 0.36, "nature/boulder": 0.38,
	"nature/spruce": 0.07, "nature/poplar": 0.09,
	# undergrowth is walked through, not round
	"nature/bush": 0.0, "nature/bush_b": 0.0, "nature/fern": 0.0, "nature/reeds": 0.0, "nature/wildflowers": 0.0,
}

@export var builds_per_frame: int = 6
@export var collider_count: int = 56
@export var collider_radius: float = 28.0

var _world: WorldData
var _camera: Camera3D
var _player: Node3D
var _types: Array[Dictionary] = []
var _active: Dictionary = {}       # far: "f:t:ck" -> Array[GeometryInstance3D]; near: "n:t:nk"
var _grid: int = 32
var _ngrid: int = 128
var _scan_timer: float = 0.0
var _queue: Array = []
var _colliders: Array[StaticBody3D] = []
var _col_timer: float = 0.0
var _near_center := Vector2(1e9, 1e9)
var _impostor_mats: Array[ShaderMaterial] = []
var ready_to_stream: bool = false
var scanned: bool = false


func setup(world: WorldData, camera: Camera3D, player: Node3D) -> void:
	_world = world
	_camera = camera
	_player = player
	_grid = int(ceil(world.half * 2.0 / CELL))
	_ngrid = int(ceil(world.half * 2.0 / NEAR_CELL))
	var stride := int(world.data.veg.stride)
	for t in world.data.veg.types:
		var key: String = t.m
		var c := world.cat(key)
		if c.is_empty():
			continue
		var parts := _extract_parts(c.path)
		if key in IMPOSTOR:
			parts = _with_foliage_material(parts)
		var cells := {}
		var ncells := {}
		var off := int(t.offset)
		for k in range(int(t.count)):
			var b := (off + k) * stride
			var x: float = world.veg_raw[b]
			var z: float = world.veg_raw[b + 2]
			var ck := int((z + world.half) / CELL) * _grid + int((x + world.half) / CELL)
			var nk := int((z + world.half) / NEAR_CELL) * _ngrid + int((x + world.half) / NEAR_CELL)
			if not cells.has(ck):
				cells[ck] = PackedInt32Array()
			cells[ck].append(off + k)
			if not ncells.has(nk):
				ncells[nk] = PackedInt32Array()
			ncells[nk].append(off + k)
		_types.append({"key": key, "cat": c, "parts": parts, "range": RANGES.get(key, 600.0), "cells": cells, "ncells": ncells, "stride": stride, "impostor": key in IMPOSTOR, "imp_mesh": null, "imp_mat": null})
	for i in range(collider_count):
		var body := StaticBody3D.new()
		body.collision_layer = AdventureLayers.WORLD
		body.collision_mask = 0
		var cs := CollisionShape3D.new()
		var shape := CylinderShape3D.new()
		shape.height = 6.0
		shape.radius = 0.4
		cs.shape = shape
		body.add_child(cs)
		body.position = Vector3(0, -1000, 0)
		add_child(body)
		_colliders.append(body)
	_bake_impostors()


func _bake_impostors() -> void:
	var shader: Shader = load("res://shaders/spatial_veg_impostor.gdshader")
	for t in _types:
		if not t.impostor:
			continue
		var res: Dictionary = await ImpostorBaker.bake(self, t.parts, float(t.cat.scale), float(t.cat.yOff))
		var mat := ShaderMaterial.new()
		mat.shader = shader
		mat.set_shader_parameter("impostor_tex", res.texture)
		mat.set_shader_parameter("quad_size", res.size)
		mat.set_shader_parameter("near_cell", NEAR_CELL)
		mat.set_shader_parameter("near_radius", NEAR_R)
		var quad := ArrayMesh.new()
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.5, 0, 0), Vector3(0.5, 0, 0), Vector3(0.5, 1, 0), Vector3(-0.5, 1, 0)])
		arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
		arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK])
		arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
		quad.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		t.imp_mesh = quad
		t.imp_mat = mat
		_impostor_mats.append(mat)
	ready_to_stream = true


## Copies each tree mesh and swaps its materials for the wind/translucency foliage shader (keeps import LODs).
func _with_foliage_material(parts: Array) -> Array:
	var shader: Shader = load("res://shaders/spatial_veg_foliage.gdshader")
	var out := []
	for p in parts:
		var src: Mesh = p.mesh
		var mesh := src.duplicate() as Mesh
		var aabb := src.get_aabb()
		for s in range(mesh.get_surface_count()):
			var m := ShaderMaterial.new()
			m.shader = shader
			var sm := src.surface_get_material(s)
			if sm is BaseMaterial3D:
				var bm := sm as BaseMaterial3D
				m.set_shader_parameter("albedo_tex", bm.albedo_texture)
				m.set_shader_parameter("albedo_color", bm.albedo_color)
				m.set_shader_parameter("roughness_value", clampf(bm.roughness, 0.6, 1.0))
				if bm.normal_enabled and bm.normal_texture:
					m.set_shader_parameter("normal_tex", bm.normal_texture)
					m.set_shader_parameter("normal_strength", 0.8)
			m.set_shader_parameter("local_min_y", aabb.position.y)
			m.set_shader_parameter("local_height", maxf(aabb.size.y, 0.001))
			mesh.surface_set_material(s, m)
		out.append({"mesh": mesh, "xf": p.xf})
	return out


func _extract_parts(path: String) -> Array:
	var parts := []
	var ps := load(path) as PackedScene
	if ps == null:
		return parts
	var root := ps.instantiate()
	_collect(root, Transform3D.IDENTITY, parts, true)
	root.free()
	return parts


func _collect(n: Node, xf: Transform3D, parts: Array, is_root: bool) -> void:
	var t := xf
	if n is Node3D and not is_root:
		t = xf * (n as Node3D).transform
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		parts.append({"mesh": (n as MeshInstance3D).mesh, "xf": t})
	for c in n.get_children():
		_collect(c, t, parts, false)


func _process(delta: float) -> void:
	if _camera == null or not ready_to_stream:
		return
	_scan_timer -= delta
	if _scan_timer <= 0.0:
		_scan_timer = 0.2
		_scan()
		scanned = true
	var n := 0
	while n < builds_per_frame and not _queue.is_empty():
		var job: Array = _queue.pop_back()
		var key: String = job[0]
		if not _active.has(key):
			_active[key] = job[1].call()
		n += 1
	_col_timer -= delta
	if _col_timer <= 0.0:
		_col_timer = 0.3
		_update_colliders()


func pending() -> int:
	return _queue.size()


func _scan() -> void:
	var active_cam := get_viewport().get_camera_3d()
	if active_cam:
		_camera = active_cam
	var cp := _camera.global_position
	var pp := _player.global_position if _player else cp
	var wanted := {}
	var jobs := []
	# near tier centre snaps to 16 m so rebuilds happen in steps
	var nc := Vector2(snappedf(pp.x, 16.0), snappedf(pp.z, 16.0))
	var near_changed := nc != _near_center
	for ti in range(_types.size()):
		var t: Dictionary = _types[ti]
		var r: float = t.range
		var rc := int(ceil(r / CELL)) + 1
		var ccx := int((cp.x + _world.half) / CELL)
		var ccz := int((cp.z + _world.half) / CELL)
		for cz in range(maxi(0, ccz - rc), mini(_grid, ccz + rc + 1)):
			for cx in range(maxi(0, ccx - rc), mini(_grid, ccx + rc + 1)):
				var ck := cz * _grid + cx
				if not t.cells.has(ck):
					continue
				var minx := cx * CELL - _world.half
				var minz := cz * CELL - _world.half
				var dx := maxf(0.0, maxf(minx - cp.x, cp.x - (minx + CELL)))
				var dz := maxf(0.0, maxf(minz - cp.z, cp.z - (minz + CELL)))
				var d := sqrt(dx * dx + dz * dz)
				var key := "f:%d:%d" % [ti, ck]
				if d < r + 40.0 or (d < r + 180.0 and _active.has(key)):
					wanted[key] = true
					if not _active.has(key):
						jobs.append([key, _build_far.bind(ti, ck), d])
		if t.impostor:
			# near tier: 32 m cells whose centre is within NEAR_R of the snapped player position
			var nr := int(ceil(NEAR_R / NEAR_CELL)) + 1
			var ncx := int((nc.x + _world.half) / NEAR_CELL)
			var ncz := int((nc.y + _world.half) / NEAR_CELL)
			for cz in range(ncz - nr, ncz + nr + 1):
				for cx in range(ncx - nr, ncx + nr + 1):
					var center := Vector2((cx + 0.5) * NEAR_CELL - _world.half, (cz + 0.5) * NEAR_CELL - _world.half)
					if center.distance_to(nc) > NEAR_R:
						continue
					var nk := cz * _ngrid + cx
					if not t.ncells.has(nk):
						continue
					var key := "n:%d:%d" % [ti, nk]
					wanted[key] = true
					if not _active.has(key):
						# near cells must exist the moment the impostors hide, so build them now
						_active[key] = _build_near(ti, nk)
	for key in _active.keys():
		if not wanted.has(key):
			for gi in _active[key]:
				(gi as Node).queue_free()
			_active.erase(key)
	if near_changed:
		_near_center = nc
		for m in _impostor_mats:
			m.set_shader_parameter("near_center", nc)
		for key in _active.keys():
			if str(key).begins_with("n:"):
				_update_near_shadows_for(int(str(key).get_slice(":", 2)), _active[key])
	jobs.sort_custom(func(a, b): return a[2] > b[2])
	_queue = jobs


func _xf_buffer(t: Dictionary, ids: PackedInt32Array, pxf: Transform3D) -> PackedFloat32Array:
	var stride: int = t.stride
	var base_scale: float = t.cat.scale
	var y_off: float = t.cat.yOff
	var buf := PackedFloat32Array()
	buf.resize(ids.size() * 12)
	for i in range(ids.size()):
		var b := ids[i] * stride
		var s: float = _world.veg_raw[b + 4]
		var rot := Basis(Vector3.UP, _world.veg_raw[b + 3]).scaled(Vector3.ONE * s * base_scale)
		var xf := Transform3D(rot, Vector3(_world.veg_raw[b], _world.veg_raw[b + 1] + y_off * s, _world.veg_raw[b + 2])) * pxf
		var o := i * 12
		buf[o] = xf.basis.x.x; buf[o + 1] = xf.basis.y.x; buf[o + 2] = xf.basis.z.x; buf[o + 3] = xf.origin.x
		buf[o + 4] = xf.basis.x.y; buf[o + 5] = xf.basis.y.y; buf[o + 6] = xf.basis.z.y; buf[o + 7] = xf.origin.y
		buf[o + 8] = xf.basis.x.z; buf[o + 9] = xf.basis.y.z; buf[o + 10] = xf.basis.z.z; buf[o + 11] = xf.origin.z
	return buf


func _mmi(mesh: Mesh, buf: PackedFloat32Array, count: int) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count
	mm.buffer = buf
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	add_child(mmi)
	return mmi


func _build_far(ti: int, ck: int) -> Array:
	var t: Dictionary = _types[ti]
	var ids: PackedInt32Array = t.cells[ck]
	var out := []
	if t.impostor:
		# impostor transforms: position + uniform scale only (the quad is generated in the shader)
		var stride: int = t.stride
		var buf := PackedFloat32Array()
		buf.resize(ids.size() * 12)
		for i in range(ids.size()):
			var b := ids[i] * stride
			var s: float = _world.veg_raw[b + 4]
			var o := i * 12
			buf[o] = s; buf[o + 1] = 0; buf[o + 2] = 0; buf[o + 3] = _world.veg_raw[b]
			buf[o + 4] = 0; buf[o + 5] = s; buf[o + 6] = 0; buf[o + 7] = _world.veg_raw[b + 1]
			buf[o + 8] = 0; buf[o + 9] = 0; buf[o + 10] = s; buf[o + 11] = _world.veg_raw[b + 2]
		var mmi := _mmi(t.imp_mesh, buf, ids.size())
		mmi.material_override = t.imp_mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = t.range
		mmi.visibility_range_end_margin = 60.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		mmi.custom_aabb = AABB(Vector3(-2048, -50, -2048), Vector3(4096, 900, 4096)).intersection(AABB(Vector3(ck % _grid * CELL - _world.half - 20, -50, int(ck / float(_grid)) * CELL - _world.half - 20), Vector3(CELL + 40, 900, CELL + 40)))
		out.append(mmi)
	else:
		for part in t.parts:
			var mmi := _mmi(part.mesh, _xf_buffer(t, ids, part.xf), ids.size())
			mmi.visibility_range_end = t.range
			mmi.visibility_range_end_margin = 50.0
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			out.append(mmi)
	return out


const NEAR_SHADOW_R := 30.0


func _build_near(ti: int, nk: int) -> Array:
	var t: Dictionary = _types[ti]
	var ids: PackedInt32Array = t.ncells[nk]
	var out := []
	for part in t.parts:
		var mmi := _mmi(part.mesh, _xf_buffer(t, ids, part.xf), ids.size())
		out.append(mmi)
	_update_near_shadows_for(nk, out)
	return out


## Only near cells close to the player cast tree shadows (alpha-tested double-sided shadows are expensive).
func _update_near_shadows_for(nk: int, mmis: Array) -> void:
	var cx := nk % _ngrid
	var cz := int(nk / float(_ngrid))
	var center := Vector2((cx + 0.5) * NEAR_CELL - _world.half, (cz + 0.5) * NEAR_CELL - _world.half)
	var on := center.distance_to(_near_center if _near_center.x < 1e8 else Vector2(_player.global_position.x, _player.global_position.z)) <= NEAR_SHADOW_R
	for m in mmis:
		(m as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if on else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _update_colliders() -> void:
	if _player == null:
		return
	var p := _player.global_position
	var cands := []
	var ccx := int((p.x + _world.half) / CELL)
	var ccz := int((p.z + _world.half) / CELL)
	var r2 := collider_radius * collider_radius
	for t in _types:
		var frac: float = COLLIDE.get(t.key, 0.08)
		if frac <= 0.0:
			continue
		var c: Dictionary = t.cat
		for cz in range(ccz - 1, ccz + 2):
			for cx in range(ccx - 1, ccx + 2):
				var ck := cz * _grid + cx
				if not t.cells.has(ck):
					continue
				for id in t.cells[ck]:
					var b: int = id * int(t.stride)
					var dx: float = _world.veg_raw[b] - p.x
					var dz: float = _world.veg_raw[b + 2] - p.z
					var d2 := dx * dx + dz * dz
					if d2 < r2:
						var s: float = _world.veg_raw[b + 4]
						cands.append([d2, _world.veg_raw[b], _world.veg_raw[b + 1], _world.veg_raw[b + 2], maxf(0.2, float(c.w) * s * frac), float(c.h) * s])
	cands.sort_custom(func(a, b): return a[0] < b[0])
	for i in range(_colliders.size()):
		var body := _colliders[i]
		if i < cands.size():
			var cd: Array = cands[i]
			var shape := (body.get_child(0) as CollisionShape3D).shape as CylinderShape3D
			shape.radius = cd[4]
			shape.height = clampf(cd[5], 1.0, 8.0)
			body.global_position = Vector3(cd[1], cd[2] + shape.height * 0.5, cd[3])
		else:
			body.global_position = Vector3(0, -1000, 0)
