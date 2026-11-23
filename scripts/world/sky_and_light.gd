extends Node3D
class_name SkyAndLight
## Environment, sun, sky and a slow day/night cycle. T fast-forwards time.

@export var time_of_day: float = 7.8          # hours; low morning sun gives the long shadows the landscape wants
@export var minutes_per_game_day: float = 48.0
@export var paused: bool = false

var env: Environment
var sun: DirectionalLight3D
var sky_mat: ShaderMaterial


func _ready() -> void:
	sky_mat = ShaderMaterial.new()
	sky_mat.shader = load("res://shaders/sky_env_clouds.gdshader")
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.85
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX if "TONE_MAPPER_AGX" in Environment else Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.98
	env.ssao_enabled = true
	env.ssao_radius = 1.4
	env.ssao_intensity = 1.8
	env.ssao_power = 1.4
	env.ssao_detail = 0.6
	# screen-space indirect light: sunlit walls and grass bounce colour into shadowed areas
	env.ssil_enabled = true
	env.ssil_radius = 4.0
	env.ssil_intensity = 0.9
	# reflections on the lakes and wet cobbles
	env.ssr_enabled = true
	env.ssr_max_steps = 48
	env.ssr_fade_in = 0.2
	env.ssr_fade_out = 2.5
	env.ssr_depth_tolerance = 0.5
	env.glow_enabled = true
	env.glow_intensity = 0.3
	env.glow_bloom = 0.03
	env.glow_hdr_threshold = 1.1
	# Cheap quality tiers: half-res SSAO/SSIL, soft-low shadow filtering. Volumetric fog was measured at ~3 ms
	# for a subtle look, so valley haze comes from free height fog instead (see fog_height below).
	RenderingServer.environment_set_ssao_quality(RenderingServer.ENV_SSAO_QUALITY_LOW, true, 0.5, 2, 50, 300)
	RenderingServer.environment_set_ssil_quality(RenderingServer.ENV_SSIL_QUALITY_LOW, true, 0.5, 4, 50, 300)
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_LOW)
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.00024
	env.fog_light_color = Color(0.66, 0.74, 0.84)
	env.fog_sun_scatter = 0.22
	env.fog_aerial_perspective = 0.4
	env.fog_sky_affect = 0.15
	# low-lying haze in valleys and over the lakes
	env.fog_height = 40.0
	env.fog_height_density = 0.0012
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.08
	env.adjustment_contrast = 1.12
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 160.0
	sun.directional_shadow_split_1 = 0.06
	sun.directional_shadow_split_2 = 0.18
	sun.directional_shadow_split_3 = 0.45
	sun.directional_shadow_fade_start = 0.85
	sun.directional_shadow_blend_splits = true
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.2
	sun.light_angular_distance = 0.0
	add_child(sun)
	_apply()


func _process(delta: float) -> void:
	if Input.is_key_pressed(KEY_T):
		time_of_day += delta * 2.0
	elif not paused:
		time_of_day += delta * 24.0 / (minutes_per_game_day * 60.0)
	time_of_day = fposmod(time_of_day, 24.0)
	_apply()


func _apply() -> void:
	# Sun path: rises in the east (+X), sets in the west, peaks ~58 deg in the south.
	var t := (time_of_day - 6.0) / 12.0 * PI
	var elev := sin(t) * deg_to_rad(58.0)
	# phi: 0 = east (+X) at 6:00, PI/2 = south (+Z) at noon, PI = west at 18:00
	var phi := t
	var dir := Vector3(cos(phi) * cos(elev), sin(elev), sin(phi) * cos(elev)).normalized()
	if dir.y < -0.05:
		dir = Vector3(dir.x, -dir.y * 0.6, dir.z).normalized()  # moonlight from above at night
	sun.look_at_from_position(Vector3.ZERO, -dir, Vector3.UP if absf(dir.y) < 0.99 else Vector3.FORWARD)
	var day := smoothstep(-0.05, 0.25, sin(t))
	var golden := 1.0 - smoothstep(0.05, 0.45, sin(t))
	sun.light_energy = lerpf(0.08, 1.55, day)
	sun.light_color = Color(0.62, 0.7, 1.0).lerp(Color(1.0, 0.93, 0.84).lerp(Color(1.0, 0.68, 0.42), golden * 0.8), day)
	env.ambient_light_energy = lerpf(0.18, 1.0, day)
	env.fog_light_color = Color(0.08, 0.1, 0.16).lerp(Color(0.66, 0.74, 0.84).lerp(Color(0.86, 0.7, 0.55), golden * 0.6), day)
