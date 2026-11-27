extends MultiMeshInstance3D
class_name CropField
## Standing crops for the strip fields: stalk clumps in one MultiMesh, wrapped around the player by
## spatial_env_crops.gdshader, which reads the baked field map to decide what (if anything) grows at each clump.

@export var radius: float = 62.0
@export var spacing: float = 0.6
@export var stalks_per_clump: int = 7
## Clumps nearer than this are left to a denser tile (0 = this is the near tile).
@export var inner_radius: float = 0.0
## Horizontal widening of each clump (far tiles use fewer, broader tufts).
@export var clump_scale: float = 1.0

var _target: Node3D
var _mat: ShaderMaterial


func setup(world: WorldData, target: Node3D) -> void:
	_target = target
	_mat = ShaderMaterial.new()
	_mat.shader = load("res://shaders/spatial_env_crops.gdshader")
	world.bind_maps(_mat)
	_mat.set_shader_parameter("radius", radius)
	_mat.set_shader_parameter("inner_radius", inner_radius)
	_mat.set_shader_parameter("clump_scale", clump_scale)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _clump_mesh()
	var side := int(radius * 2.0 / spacing)
	mm.instance_count = side * side
	var rng := RandomNumberGenerator.new()
	rng.seed = 1743
	var buf := PackedFloat32Array()
	buf.resize(mm.instance_count * 12)
	for j in range(side):
		for i in range(side):
			var o := (j * side + i) * 12
			var b := Basis(Vector3.UP, rng.randf() * TAU)
			buf[o] = b.x.x; buf[o + 1] = b.y.x; buf[o + 2] = b.z.x; buf[o + 3] = (i + rng.randf()) * spacing
			buf[o + 4] = b.x.y; buf[o + 5] = b.y.y; buf[o + 6] = b.z.y; buf[o + 7] = 0.0
			buf[o + 8] = b.x.z; buf[o + 9] = b.y.z; buf[o + 10] = b.z.z; buf[o + 11] = (j + rng.randf()) * spacing
	mm.buffer = buf
	multimesh = mm
	material_override = _mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	custom_aabb = AABB(Vector3(-5000, -100, -5000), Vector3(10000, 1400, 10000))


## One clump, 1 m tall (the shader scales it to the crop's height): slender leaning stalks, each topped by a
## small ear. UV.y runs 0 at the root to 1 at the tip; UV2.x is 1 on ear vertices.
func _clump_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	for s in range(stalks_per_clump):
		var ang := rng.randf() * TAU
		var root := Vector3(cos(ang), 0, sin(ang)) * rng.randf_range(0.02, 0.26)
		var face := Vector3(cos(ang + 1.1), 0, sin(ang + 1.1))
		var lean := Vector3(rng.randf_range(-0.07, 0.07), 0, rng.randf_range(-0.07, 0.07))
		var top := rng.randf_range(0.82, 1.0)
		var w := rng.randf_range(0.018, 0.03)
		var mid := root + Vector3.UP * top * 0.5 + lean * 0.35
		var tip := root + Vector3.UP * top * 0.86 + lean
		# stalk: tapered strip, root to the base of the ear
		_tri(st, root - face * w, 0.0, 0.0, root + face * w, 0.0, 0.0, mid - face * w * 0.8, 0.5, 0.0)
		_tri(st, root + face * w, 0.0, 0.0, mid + face * w * 0.8, 0.5, 0.0, mid - face * w * 0.8, 0.5, 0.0)
		_tri(st, mid - face * w * 0.8, 0.5, 0.0, mid + face * w * 0.8, 0.5, 0.0, tip, 0.86, 0.0)
		# ear: a slim diamond, slightly nodding
		var ew := w * 1.7
		var e1 := tip + Vector3.UP * top * 0.07 + lean * 0.3
		var e2 := tip + Vector3.UP * top * 0.14 + lean * 0.7
		_tri(st, tip, 0.86, 1.0, e1 + face * ew, 0.93, 1.0, e1 - face * ew, 0.93, 1.0)
		_tri(st, e1 - face * ew, 0.93, 1.0, e1 + face * ew, 0.93, 1.0, e2, 1.0, 1.0)
	return st.commit()


func _tri(st: SurfaceTool, a: Vector3, ta: float, ea: float, b: Vector3, tb: float, eb: float, c: Vector3, tc: float, ec: float) -> void:
	for v in [[a, ta, ea], [b, tb, eb], [c, tc, ec]]:
		st.set_uv(Vector2(0.5, v[1]))
		st.set_uv2(Vector2(v[2], 0.0))
		st.set_normal(Vector3.UP)
		st.add_vertex(v[0])


func _process(_delta: float) -> void:
	if _target:
		_mat.set_shader_parameter("player_pos", _target.global_position)
