extends Node3D
class_name IronvaleWorld
## Builds the whole game at startup from the baked world data: sky, terrain, water, vegetation, grass,
## settlements, NPCs, horses, player, camera and HUD.

@export var player_model: String = "res://assets/iv/characters/player_longswordsman.glb"

var world: WorldData
var sky: SkyAndLight
var player: IronvalePlayer
var cam_rig: ThirdPersonAdventureCamera
var hud: AdventureHUD
var whud: WorldHUD
var npcs: NpcManager


func _ready() -> void:
	var t0 := Time.get_ticks_msec()
	world = WorldData.new()
	world.name = "WorldData"
	add_child(world)
	world.load_world()

	HumanAnims._ensure_clips()
	sky = SkyAndLight.new()
	sky.name = "SkyAndLight"
	add_child(sky)

	var input := AdventureInputReader.new()
	input.name = "InputReader"
	add_child(input)
	var inv := AdventureInventory.new()
	inv.name = "Inventory"
	add_child(inv)
	hud = AdventureHUD.new()
	hud.name = "HUD"
	add_child(hud)

	_build_player()
	_build_camera()

	var terrain := TerrainClipmap.new()
	terrain.name = "Terrain"
	add_child(terrain)
	terrain.setup(world, cam_rig.get_camera())

	var collider := TerrainCollider.new()
	collider.name = "TerrainCollider"
	add_child(collider)
	collider.setup(world, player)

	_build_water()

	var veg := VegetationStreamer.new()
	veg.name = "Vegetation"
	add_child(veg)
	veg.setup(world, cam_rig.get_camera(), player)

	var grass := GrassField.new()
	grass.name = "Grass"
	add_child(grass)
	grass.setup(world, player)

	var towns := SettlementStreamer.new()
	towns.name = "Settlements"
	add_child(towns)
	towns.setup(world, player)

	npcs = NpcManager.new()
	npcs.name = "NPCs"
	add_child(npcs)
	npcs.setup(world, player)

	_build_horses(input)

	whud = WorldHUD.new()
	whud.name = "WorldHUD"
	add_child(whud)
	whud.setup(world, cam_rig, player, sky)
	npcs.said.connect(whud.say)
	hud.set_objective("Explore the Margraviate. Find a horse and ride to Hernsberg.")
	print("[Ironvale] world built in %d ms" % (Time.get_ticks_msec() - t0))


var _perf_t: float = 0.0


func _process(delta: float) -> void:
	_perf_t += delta
	if _perf_t >= 4.0:
		_perf_t = 0.0
		print("[Ironvale] fps=%d frame_ms=%.1f draws=%d prims=%dk objects=%d vram=%dMB pos=%s" % [
			Engine.get_frames_per_second(),
			Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000.0),
			Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
			int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0),
			str(player.global_position.snapped(Vector3.ONE)) if player else "-"])


func _build_player() -> void:
	var ps: Dictionary = world.data.playerStart
	player = IronvalePlayer.new()
	player.name = "Player"
	player.camera_path = ^"../CameraRig"
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.8
	col.shape = cap
	col.position = Vector3(0, 0.9, 0)
	player.add_child(col)
	var pivot := Node3D.new()
	pivot.name = "SkinPivot"
	player.add_child(pivot)
	var model := (load(player_model) as PackedScene).instantiate() as Node3D
	# Meshy characters face +Z; the controller turns the pivot's -Z toward the movement direction.
	model.rotation.y = PI
	pivot.add_child(model)
	var sensor := Area3D.new()
	sensor.name = "InteractSensor"
	var scs := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = 1.4
	scs.shape = sph
	scs.position = Vector3(0, 1.0, 0)
	sensor.add_child(scs)
	player.add_child(sensor)
	var y := world.height_at(ps.x, ps.z) + 0.6
	player.position = Vector3(ps.x, y, ps.z)
	add_child(player)
	pivot.rotation.y = float(ps.yaw) + PI
	player.driver = HumanAnimDriver.new()
	player.add_child(player.driver)
	player.driver.setup(model, player_model)


func _build_camera() -> void:
	cam_rig = ThirdPersonAdventureCamera.new()
	cam_rig.name = "CameraRig"
	cam_rig.target_path = ^"../Player"
	cam_rig.spring_length = 4.6
	cam_rig.height_offset = 1.6
	var pitch := Node3D.new()
	pitch.name = "PitchPivot"
	var arm := SpringArm3D.new()
	arm.name = "SpringArm3D"
	var cam := Camera3D.new()
	cam.name = "Camera3D"
	cam.fov = 70.0
	cam.near = 0.15
	cam.far = 6000.0
	arm.add_child(cam)
	pitch.add_child(arm)
	cam_rig.add_child(pitch)
	add_child(cam_rig)
	# face the start direction (toward the city)
	cam_rig.set("_yaw", float(world.data.playerStart.yaw) + PI)
	player.camera = cam_rig


func _build_water() -> void:
	var mi := MeshInstance3D.new()
	mi.name = "Water"
	var pm := PlaneMesh.new()
	pm.size = Vector2(4200, 4200)
	pm.subdivide_depth = 0
	pm.subdivide_width = 0
	mi.mesh = pm
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/spatial_env_water.gdshader")
	mat.set_shader_parameter("heightmap", world.height_tex)
	mat.set_shader_parameter("splatmap", world.splat_tex)
	mi.material_override = mat
	mi.position = Vector3(0, world.water, 0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _build_horses(input: AdventureInputReader) -> void:
	var holder := Node3D.new()
	holder.name = "Horses"
	add_child(holder)
	for h in world.data.horses:
		var horse := Horse.new()
		horse.position = Vector3(h.x, world.height_at(h.x, h.z) + 0.3, h.z)
		holder.add_child(horse)
		horse.setup(world, input, cam_rig, float(h.r))
