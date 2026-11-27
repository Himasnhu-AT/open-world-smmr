extends Node3D
class_name IronvaleWorld
## Builds the whole game at startup from the baked world data: sky, terrain, water, vegetation, grass,
## settlements, NPCs, horses, player, camera and HUD.

@export var player_model: String = "res://assets/iv/characters/adventurer.glb"

var world: WorldData
var sky: SkyAndLight
var player: IronvalePlayer
var cam_rig: ThirdPersonAdventureCamera
var hud: AdventureHUD
var whud: WorldHUD
var npcs: NpcManager
var animals: AnimalManager


var loading: LoadingScreen
var game: GameState
var audio: AudioManager
var pause_menu: PauseMenu
var free_cam: FreeCamera
var _preloaded: Array = []


func _ready() -> void:
	loading = LoadingScreen.new()
	add_child(loading)
	_build()


## Builds the world in stages behind the loading screen, so models are in memory, impostors are baked,
## nearby towns/forests are streamed and shaders are warm before the player gets control.
func _build() -> void:
	var t0 := Time.get_ticks_msec()
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	_setup_viewport()
	await _step(0.02, "Reading the chronicles of the land")
	world = WorldData.new()
	world.name = "WorldData"
	add_child(world)
	world.load_world()

	# 1. preload every model and animation on background threads
	var paths := {}
	for key in world.catalog:
		paths[world.catalog[key].path] = true
	for p in HumanAnims.CLIPS.values():
		paths[p] = true
	for k in NpcManager.FOLK + NpcManager.GUARDS + NpcManager.NOBLES:
		paths["res://assets/iv/%s.glb" % k] = true
	paths[player_model] = true
	var list := paths.keys()
	for p in list:
		ResourceLoader.load_threaded_request(p, "", true)
	var done := 0
	while done < list.size():
		done = 0
		var frac := 0.0
		for p in list:
			var prog := []
			var st := ResourceLoader.load_threaded_get_status(p, prog)
			if st == ResourceLoader.THREAD_LOAD_LOADED or st == ResourceLoader.THREAD_LOAD_FAILED or st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				done += 1
				frac += 1.0
			elif not prog.is_empty():
				frac += float(prog[0])
		loading.set_progress(0.04 + 0.46 * frac / list.size(), "Gathering timber, stone and townsfolk  (%d / %d)" % [done, list.size()])
		await get_tree().process_frame
	for p in list:
		if ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_LOADED:
			_preloaded.append(ResourceLoader.load_threaded_get(p))

	await _step(0.52, "Teaching the townsfolk to walk")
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
	player.process_mode = Node.PROCESS_MODE_DISABLED
	_build_camera()

	await _step(0.58, "Raising hills and carving roads")
	var terrain := TerrainClipmap.new()
	terrain.name = "Terrain"
	add_child(terrain)
	terrain.setup(world, cam_rig.get_camera())
	var collider := TerrainCollider.new()
	collider.name = "TerrainCollider"
	add_child(collider)
	collider.setup(world, player)
	_build_water()

	await _step(0.62, "Planting the forests")
	var veg := VegetationStreamer.new()
	veg.name = "Vegetation"
	add_child(veg)
	veg.builds_per_frame = 40
	veg.setup(world, cam_rig.get_camera(), player)
	while not veg.ready_to_stream:
		await get_tree().process_frame
	var grass := GrassField.new()
	grass.name = "Grass"
	add_child(grass)
	grass.setup(world, player)
	var crops := CropField.new()
	crops.name = "Crops"
	add_child(crops)
	crops.setup(world, player)

	await _step(0.7, "Building towns and city walls")
	var towns := SettlementStreamer.new()
	towns.name = "Settlements"
	add_child(towns)
	towns.spawn_per_frame = 60
	towns.setup(world, player)
	npcs = NpcManager.new()
	npcs.name = "NPCs"
	add_child(npcs)
	npcs.setup(world, player)
	_build_horses(input)
	animals = AnimalManager.new()
	animals.name = "Animals"
	add_child(animals)
	animals.setup(world, player)
	whud = WorldHUD.new()
	whud.name = "WorldHUD"
	add_child(whud)
	whud.setup(world, cam_rig, player, sky)
	npcs.said.connect(whud.say)
	free_cam = FreeCamera.new()
	free_cam.name = "FreeCamera"
	add_child(free_cam)
	free_cam.setup(world, player, cam_rig)
	free_cam.toggled.connect(func(on): whud.set_mode_hint(free_cam.status_text() if on else ""))

	var lights := TownLights.new()
	lights.name = "TownLights"
	add_child(lights)
	lights.setup(world, player, sky)

	# the game layer: purse, tasks, errands, discovery, saving; then sound and the pause menu
	game = GameState.new()
	game.name = "Game"
	add_child(game)
	game.setup(world, player, sky, cam_rig)
	whud.game = game
	game.changed.connect(_on_game_changed)
	game.notify.connect(whud.show_place)
	audio = AudioManager.new()
	audio.name = "Audio"
	add_child(audio)
	audio.setup(world, player, sky)
	game.sfx.connect(audio.play_ui)
	game.apply_settings()
	pause_menu = PauseMenu.new()
	pause_menu.name = "PauseMenu"
	add_child(pause_menu)
	pause_menu.setup(game)
	# a saved game puts the player back where they left off (not when dev arguments place the camera or player)
	_apply_dev_args()
	if not _dev_placed:
		game.load_game()

	# 2. wait for the streamers to finish everything around the start
	var start_ms := Time.get_ticks_msec()
	var first := -1
	while Time.get_ticks_msec() - start_ms < 45000:
		var pending := towns.pending() + veg.pending() + npcs.pending() + animals.pending()
		if first < 0:
			first = maxi(pending, 1)
		loading.set_progress(0.72 + 0.22 * (1.0 - float(pending) / first), "Lighting hearths in the villages  (%d left)" % pending)
		if pending == 0 and veg.scanned and towns.scanned:
			break
		await get_tree().process_frame
	veg.builds_per_frame = 6
	towns.spawn_per_frame = 5

	# 3. render a few frames behind the curtain so shaders and pipelines are compiled
	for i in range(30):
		loading.set_progress(0.94 + 0.05 * i / 30.0, "Waiting for the morning mist to lift")
		await get_tree().process_frame
	if not free_cam.active:
		player.process_mode = Node.PROCESS_MODE_INHERIT
	game.begin()
	pause_menu.enabled = true
	if _dev_mount and has_node("Horses") and $Horses.get_child_count() > 0:
		var nearest: Horse = null
		for h: Node in $Horses.get_children():
			var horse := h as Horse
			if nearest == null or horse.global_position.distance_to(player.global_position) < nearest.global_position.distance_to(player.global_position):
				nearest = horse
		nearest.global_position = player.global_position + Vector3(0, 0.3, 0)
		nearest.set("_yaw", float(cam_rig.get("_yaw")) + PI)
		player.mount(nearest)
	print("[Ironvale] world built in %d ms" % (Time.get_ticks_msec() - t0))
	perf_text = "world built in %d ms" % (Time.get_ticks_msec() - t0)
	_log_perf()
	loading.finish()


func _on_game_changed() -> void:
	hud.set_objective(game.objective_text())
	whud.refresh_purse()


## Debug arguments after "--" on the command line, for looking at a spot without walking there:
##   --tod=17.5                      freeze the clock at that hour
##   --at=x,z,yaw_deg                start the player there
##   --cam=x,h,z,tx,th,tz            free camera at (x, z), h metres above the ground, looking at (tx, tz) th above ground;
##                                   repeat the argument for several views, N steps to the next one
##   --tour=<cam>;<cam>;...          the same list in one argument
##   --perflog=/abs/path.txt         append the 4-second performance line to a file
##   --hud=0                         hide the HUD (clean screenshots)
##   --mount                         bring the nearest horse to the player and start in the saddle
const DEV_ARGS_FILE := "res://.summer/local/dev_args.txt"
var _tour: Array = []
var _tour_i: int = -1
var _perf_path: String = ""
var _dev_mount: bool = false
## True when a dev argument put the player or camera somewhere (then the saved game is not loaded over it).
var _dev_placed: bool = false


func _apply_dev_args() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	# the same arguments, one per line, in a local file (not in git): for runs started from the editor
	if FileAccess.file_exists(DEV_ARGS_FILE):
		for line in FileAccess.get_file_as_string(DEV_ARGS_FILE).split("\n", false):
			args.append(line.strip_edges())
	for a: String in args:
		var val := a.get_slice("=", 1)
		if a.begins_with("--tod="):
			sky.time_of_day = float(val)
			sky.paused = true
		elif a.begins_with("--at="):
			_dev_placed = true
			var v := val.split_floats(",")
			if v.size() >= 2:
				player.global_position = Vector3(v[0], world.height_at(v[0], v[1]) + 0.6, v[1])
				if v.size() >= 3:
					cam_rig.set("_yaw", deg_to_rad(v[2]))
		elif a.begins_with("--cam="):
			_dev_placed = true
			_tour.append(val.split_floats(","))
		elif a.begins_with("--tour="):
			_dev_placed = true
			for part in val.split(";", false):
				_tour.append(part.split_floats(","))
		elif a.begins_with("--perflog="):
			_perf_path = val
		elif a == "--mount":
			_dev_mount = true
			_dev_placed = true
		elif a == "--nosave":
			_dev_placed = true
			if game:
				game.persist = false
		elif a == "--bench":
			bench_mode = true
		elif a.begins_with("--fx="):
			fx = val
		elif a == "--hud=0":
			hud.visible = false
			whud.visible = false
	if not _tour.is_empty():
		_tour_next()


func _tour_next() -> void:
	_tour_i = (_tour_i + 1) % _tour.size()
	var v: PackedFloat64Array = _tour[_tour_i]
	if v.size() < 6:
		return
	free_cam.set_active(true)
	var pos := Vector3(v[0], world.height_at(v[0], v[2]) + v[1], v[2])
	free_cam.look_from(pos, Vector3(v[3], world.height_at(v[3], v[5]) + v[4], v[5]))


func _unhandled_key_input(event: InputEvent) -> void:
	if not _tour.is_empty() and event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).keycode == KEY_N:
		_tour_next()


func _step(p: float, text: String) -> void:
	loading.set_progress(p, text)
	await get_tree().process_frame
	await get_tree().process_frame


var _perf_t: float = 0.0
var perf_text: String = ""
## Debug/bench: comma list like "ssil=0,ssr=0,vol=0,fsr=0,ssao=0,shadow=0" toggles rendering features live.
var fx: String = "":
	set(v):
		fx = v
		var env := sky.env if sky else null
		for kv in v.split(",", false):
			var on := kv.ends_with("=1")
			match kv.get_slice("=", 0):
				"ssil": env.ssil_enabled = on
				"ssr": env.ssr_enabled = on
				"vol": env.volumetric_fog_enabled = on
				"ssao": env.ssao_enabled = on
				"glow": env.glow_enabled = on
				"shadow": sky.sun.shadow_enabled = on
				"fsr": get_viewport().scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2 if on else Viewport.SCALING_3D_MODE_BILINEAR
				"grass": get_node("Grass").visible = on
				"crops": get_node("Crops").visible = on
				"veg": get_node("Vegetation").visible = on
				"towns": get_node("Settlements").visible = on
				"npc": get_node("NPCs").visible = on

## Benchmark helper: uncaps the frame rate (vsync off) so fps reflects real GPU/CPU cost.
var bench_mode: bool = false:
	set(v):
		bench_mode = v
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED if v else DisplayServer.VSYNC_ENABLED)
		Engine.max_fps = 0 if v else 120


func _process(delta: float) -> void:
	if free_cam and free_cam.active and whud:
		whud.set_mode_hint(free_cam.status_text())
	_perf_t += delta
	if _perf_t >= 4.0:
		_perf_t = 0.0
		var vp_rid := get_viewport().get_viewport_rid()
		RenderingServer.viewport_set_measure_render_time(vp_rid, true)
		perf_text = ("fps=%d gpu_ms=%.2f cpu_ms=%.2f draws=%d prims=%dk objects=%d vram=%dMB pos=%s" % [
			Engine.get_frames_per_second(),
			RenderingServer.viewport_get_measured_render_time_gpu(vp_rid),
			RenderingServer.viewport_get_measured_render_time_cpu(vp_rid) + Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000.0),
			Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
			int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0),
			str(player.global_position.snapped(Vector3.ONE)) if player else "-"])
		print("[Ironvale] " + perf_text)
		_log_perf()


func _log_perf() -> void:
	if _perf_path == "":
		return
	var f := FileAccess.open(_perf_path, FileAccess.READ_WRITE) if FileAccess.file_exists(_perf_path) else FileAccess.open(_perf_path, FileAccess.WRITE)
	if f:
		f.seek_end()
		f.store_line(perf_text)
		f.close()


## FSR2 upscaling renders 3D at 75% and reconstructs with temporal AA: cheaper and far less shimmering foliage.
func _setup_viewport() -> void:
	var vp := get_viewport()
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
	vp.scaling_3d_scale = 0.75
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.use_taa = false
	vp.mesh_lod_threshold = 2.0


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
	var look := Node3D.new()
	look.name = "LookTarget"
	look.position = Vector3(0, 1.6, 0)
	player.add_child(look)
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
	cam.far = 12000.0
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
	pm.size = Vector2(24000, 24000)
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
