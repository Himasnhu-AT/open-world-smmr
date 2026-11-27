extends Node
class_name WorldData
## Loads the baked world (tools/worldgen/bake.mjs output) and answers height queries on the CPU.

static var instance: WorldData

var n: int = 0
var cell: float = 2.0
var half: float = 2048.0
var water: float = 0.0
var heights: PackedFloat32Array
var height_tex: ImageTexture
var splat_tex: ImageTexture
var field_tex: ImageTexture
var data: Dictionary = {}
var catalog: Dictionary = {}
var veg_raw: PackedFloat32Array
var map_tex: Texture2D


func _enter_tree() -> void:
	instance = self


func _exit_tree() -> void:
	if instance == self:
		instance = null


func load_world() -> void:
	data = JSON.parse_string(FileAccess.get_file_as_string("res://world/world.json"))
	catalog = JSON.parse_string(FileAccess.get_file_as_string("res://world/catalog.json"))
	n = int(data.n)
	cell = float(data.cell)
	half = float(data.half)
	water = float(data.water)
	var hb := FileAccess.get_file_as_bytes("res://world/height.r32")
	heights = hb.to_float32_array()
	var himg := Image.create_from_data(n, n, false, Image.FORMAT_RF, hb)
	height_tex = ImageTexture.create_from_image(himg)
	var sb := FileAccess.get_file_as_bytes("res://world/splat.rgba8")
	var simg := Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, sb)
	simg.generate_mipmaps()
	splat_tex = ImageTexture.create_from_image(simg)
	var fb := FileAccess.get_file_as_bytes("res://world/field.rgba8")
	var fimg := Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, fb)
	fimg.generate_mipmaps()
	field_tex = ImageTexture.create_from_image(fimg)
	veg_raw = FileAccess.get_file_as_bytes("res://world/veg.bin").to_float32_array()
	if ResourceLoader.exists("res://world/preview.png"):
		map_tex = load("res://world/preview.png")


## Gives a material every baked map the terrain include (spatial_env_terrain_common.gdshaderinc) samples.
func bind_maps(mat: ShaderMaterial) -> void:
	mat.set_shader_parameter("heightmap", height_tex)
	mat.set_shader_parameter("splatmap", splat_tex)
	mat.set_shader_parameter("fieldmap_ids", field_tex)
	mat.set_shader_parameter("fieldmap_cover", field_tex)
	mat.set_shader_parameter("world_half", half)
	mat.set_shader_parameter("hm_cell", cell)
	mat.set_shader_parameter("hm_n", float(n))


func height_at(x: float, z: float) -> float:
	var fx := clampf((x + half) / cell, 0.0, n - 1.001)
	var fz := clampf((z + half) / cell, 0.0, n - 1.001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - i
	var tz := fz - j
	var k := j * n + i
	var a := heights[k]
	var b := heights[k + 1]
	var c := heights[k + n]
	var d := heights[k + n + 1]
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)


func normal_at(x: float, z: float) -> Vector3:
	var e := cell
	var hl := height_at(x - e, z)
	var hr := height_at(x + e, z)
	var hd := height_at(x, z - e)
	var hu := height_at(x, z + e)
	return Vector3(hl - hr, 2.0 * e, hd - hu).normalized()


## Sample count per side and spacing let callers build HeightMapShape3D windows.
func height_index(i: int, j: int) -> float:
	i = clampi(i, 0, n - 1)
	j = clampi(j, 0, n - 1)
	return heights[j * n + i]


func cat(key: String) -> Dictionary:
	return catalog.get(key, {})


func settlement_near(p: Vector3, pad: float = 0.0) -> Dictionary:
	var best: Dictionary = {}
	var bd := INF
	for s in data.settlements:
		var d := Vector2(p.x - s.x, p.z - s.z).length()
		if d < float(s.r) + pad and d < bd:
			bd = d
			best = s
	return best
