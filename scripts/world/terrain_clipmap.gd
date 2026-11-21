extends Node3D
class_name TerrainClipmap
## GPU geometry clipmap: nested grid rings centred on the camera, displaced from the heightmap in the shader.

@export var levels: int = 7
@export var grid_cells: int = 128
@export var base_cell: float = 1.0
@export var albedo_array_path: String = "res://world/terrain_albedo.res"
@export var normal_array_path: String = "res://world/terrain_normal.res"

var _meshes: Array[MeshInstance3D] = []
var _materials: Array[ShaderMaterial] = []
var _camera: Camera3D


func setup(world: WorldData, camera: Camera3D) -> void:
	_camera = camera
	var shader: Shader = load("res://shaders/spatial_env_terrain.gdshader")
	var albedo: Texture2DArray = load(albedo_array_path) if ResourceLoader.exists(albedo_array_path) else null
	var normal: Texture2DArray = load(normal_array_path) if ResourceLoader.exists(normal_array_path) else null
	for l in range(levels):
		var c := base_cell * pow(2.0, l)
		var mat := ShaderMaterial.new()
		mat.shader = shader
		mat.set_shader_parameter("heightmap", world.height_tex)
		mat.set_shader_parameter("splatmap", world.splat_tex)
		mat.set_shader_parameter("albedo_layers", albedo)
		mat.set_shader_parameter("normal_layers", normal)
		mat.set_shader_parameter("world_half", world.half)
		mat.set_shader_parameter("hm_cell", world.cell)
		mat.set_shader_parameter("hm_n", float(world.n))
		mat.set_shader_parameter("cell_size", c)
		mat.set_shader_parameter("grass_tint", Color(0.78, 0.86, 0.7))
		mat.set_shader_parameter("level_extent", grid_cells * 0.5 * c)
		var mi := MeshInstance3D.new()
		mi.name = "Level%d" % l
		mi.mesh = _build_level_mesh(c, l > 0)
		mi.material_override = mat
		mi.custom_aabb = AABB(Vector3(-5000, -200, -5000), Vector3(10000, 1400, 10000))
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if l < 5 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		_meshes.append(mi)
		_materials.append(mat)
	_update(true)


func _build_level_mesh(c: float, ring: bool) -> ArrayMesh:
	var m := grid_cells
	var verts := PackedVector3Array()
	verts.resize((m + 1) * (m + 1))
	for j in range(m + 1):
		for i in range(m + 1):
			verts[j * (m + 1) + i] = Vector3((i - m * 0.5) * c, 0.0, (j - m * 0.5) * c)
	var idx := PackedInt32Array()
	var lo := int(m / 4.0) + 1
	var hi := int(3.0 * m / 4.0) - 1
	for j in range(m):
		for i in range(m):
			if ring and i >= lo and i < hi and j >= lo and j < hi:
				continue
			var a := j * (m + 1) + i
			var b := a + 1
			var d := a + (m + 1)
			var e := d + 1
			idx.append_array([a, b, d, b, e, d])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _process(_delta: float) -> void:
	_update(false)


func _update(_force: bool) -> void:
	var active_cam := get_viewport().get_camera_3d()
	if active_cam:
		_camera = active_cam
	if _camera == null:
		return
	var cp := _camera.global_position
	for l in range(_materials.size()):
		var snap := base_cell * pow(2.0, l) * 2.0
		var o := Vector2(floorf(cp.x / snap) * snap, floorf(cp.z / snap) * snap)
		_materials[l].set_shader_parameter("level_origin", o)
