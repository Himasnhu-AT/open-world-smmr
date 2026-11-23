extends MultiMeshInstance3D
class_name GrassField
## Blade clumps in one MultiMesh, wrapped around the player by spatial_env_grass.gdshader.

@export var radius: float = 34.0
@export var spacing: float = 0.3
@export var blades_per_clump: int = 12

var _target: Node3D
var _mat: ShaderMaterial


func setup(world: WorldData, target: Node3D) -> void:
	_target = target
	_mat = ShaderMaterial.new()
	_mat.shader = load("res://shaders/spatial_env_grass.gdshader")
	world.bind_maps(_mat)
	_mat.set_shader_parameter("radius", radius)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _clump_mesh()
	var side := int(radius * 2.0 / spacing)
	mm.instance_count = side * side
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var buf := PackedFloat32Array()
	buf.resize(mm.instance_count * 12)
	for j in range(side):
		for i in range(side):
			var k := j * side + i
			var x := (i + rng.randf()) * spacing
			var z := (j + rng.randf()) * spacing
			var s := rng.randf_range(0.7, 1.35)
			var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * rng.randf_range(0.7, 1.15), s))
			var o := k * 12
			buf[o] = b.x.x; buf[o + 1] = b.y.x; buf[o + 2] = b.z.x; buf[o + 3] = x
			buf[o + 4] = b.x.y; buf[o + 5] = b.y.y; buf[o + 6] = b.z.y; buf[o + 7] = 0.0
			buf[o + 8] = b.x.z; buf[o + 9] = b.y.z; buf[o + 10] = b.z.z; buf[o + 11] = z
	mm.buffer = buf
	multimesh = mm
	material_override = _mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	custom_aabb = AABB(Vector3(-5000, -100, -5000), Vector3(10000, 1400, 10000))


func _clump_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for b in range(blades_per_clump):
		var ang := rng.randf() * TAU
		# one slim triangle per blade: many fine blades read as turf, a few fat ones read as plastic
		var off := Vector3(cos(ang), 0, sin(ang)) * rng.randf_range(0.0, 0.2)
		var dir := Vector3(cos(ang + 1.3), 0, sin(ang + 1.3))
		var lean := Vector3(rng.randf_range(-0.1, 0.1), 0, rng.randf_range(-0.1, 0.1))
		var hgt := rng.randf_range(0.09, 0.24)
		var w := rng.randf_range(0.009, 0.016)
		var verts := [[off - dir * w, 0.0], [off + dir * w, 0.0], [off + Vector3.UP * hgt + lean, 1.0]]
		var tris := [[0, 1, 2]]
		for tri in tris:
			for vi in tri:
				st.set_uv(Vector2(0.5, verts[vi][1]))
				st.set_normal(Vector3.UP)
				st.add_vertex(verts[vi][0])
	return st.commit()


func _process(_delta: float) -> void:
	if _target:
		_mat.set_shader_parameter("player_pos", _target.global_position)
