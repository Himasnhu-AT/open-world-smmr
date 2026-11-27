extends Node3D
class_name TownLights
## Lamplight after dusk: a soft additive glow on every street lantern in the world (one MultiMesh, billboarded),
## and real warm lights on the few lanterns nearest the player, so squares and streets are pools of light at night.

const LAMP_MODEL := "props/street_lantern"
const POOL := 12
const LIGHT_RANGE := 22.0
const REACH := 90.0

var _world: WorldData
var _player: Node3D
var _sky: SkyAndLight
var _lamps: PackedVector3Array = PackedVector3Array()
var _lights: Array[OmniLight3D] = []
var _glow_mat: StandardMaterial3D
var _t: float = 0.0


func setup(world: WorldData, player: Node3D, sky: SkyAndLight) -> void:
	_world = world
	_player = player
	_sky = sky
	var c := world.cat(LAMP_MODEL)
	var lamp_h := float(c.get("h", 3.0)) * 0.86
	for p in world.data.props:
		if p.m == LAMP_MODEL:
			_lamps.append(Vector3(p.x, float(p.y) + lamp_h * float(p.get("s", 1.0)), p.z))
	if _lamps.is_empty():
		return
	# glow sprites
	var quad := QuadMesh.new()
	quad.size = Vector2(1.5, 1.5)
	_glow_mat = StandardMaterial3D.new()
	_glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_glow_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_glow_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_glow_mat.billboard_keep_scale = true
	_glow_mat.no_depth_test = false
	_glow_mat.disable_receive_shadows = true
	var grad := Gradient.new()
	grad.set_color(0, Color(1.0, 0.82, 0.5, 1.0))
	grad.set_color(1, Color(1.0, 0.6, 0.2, 0.0))
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.width = 64
	tex.height = 64
	_glow_mat.albedo_texture = tex
	_glow_mat.albedo_color = Color(1, 1, 1, 0.0)
	quad.material = _glow_mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = quad
	mm.instance_count = _lamps.size()
	for i in range(_lamps.size()):
		mm.set_instance_transform(i, Transform3D(Basis(), _lamps[i]))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)
	for i in range(POOL):
		var l := OmniLight3D.new()
		l.light_color = Color(1.0, 0.74, 0.42)
		l.omni_range = LIGHT_RANGE
		l.omni_attenuation = 1.0
		l.shadow_enabled = false
		l.light_energy = 0.0
		l.visible = false
		add_child(l)
		_lights.append(l)


func _process(delta: float) -> void:
	if _lamps.is_empty() or _sky == null:
		return
	# lamps are lit from dusk (night_amount ~0.35) and burn steadily through the night
	var lit := smoothstep(0.3, 0.7, _sky.night_amount)
	_glow_mat.albedo_color = Color(1, 1, 1, lit * 0.85)
	_t -= delta
	if _t > 0.0:
		for l in _lights:
			if l.visible:
				l.light_energy = lerpf(l.light_energy, 4.5 * lit, 1.0 - exp(-3.0 * delta))
		return
	_t = 0.5
	if lit < 0.01:
		for l in _lights:
			l.visible = false
		return
	var pp := _player.global_position
	var near := []
	for i in range(_lamps.size()):
		var d := _lamps[i].distance_squared_to(pp)
		if d < REACH * REACH:
			near.append([d, i])
	near.sort_custom(func(a, b): return a[0] < b[0])
	for k in range(_lights.size()):
		var l := _lights[k]
		if k < near.size():
			var target: Vector3 = _lamps[near[k][1]]
			if not l.visible or l.global_position.distance_squared_to(target) > 0.01:
				l.global_position = target
				l.light_energy = 0.0 if not l.visible else l.light_energy * 0.3
			l.visible = true
		else:
			l.visible = false
