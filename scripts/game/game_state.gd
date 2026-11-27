extends Node
class_name GameState
## The persistence layer on top of the world: discovered places, save/load (versioned JSON in user://) and player
## settings (ConfigFile in user://).

static var instance: GameState

signal changed
## Banner-worthy news: a place discovered.
signal notify(title: String, subtitle: String)

const SAVE_PATH := "user://ironvale_save.json"
const SETTINGS_PATH := "user://ironvale_settings.cfg"
const SAVE_VERSION := 2
const AUTOSAVE_SECONDS := 120.0
const KIND_NAMES := {"city": "Free Imperial City", "town": "Market Town", "village": "Village", "castle": "Seat of the Margrave", "estate": "Country Estate"}

var world: WorldData
var player: IronvalePlayer
var sky: SkyAndLight
var cam_rig: ThirdPersonAdventureCamera

var discovered: Dictionary = {}        # settlement id -> true
var play_seconds: float = 0.0

## Player settings (saved separately from progress).
var settings := {"mouse": 0.28, "master": 0.9, "music": 0.6, "render_scale": 0.75, "shadows": true, "fullscreen": false}

var _autosave_t: float = 0.0
var _check_t: float = 0.0
var _ready_to_play: bool = false


## False in test runs (--nosave): nothing is written to user://, so a test can never change the player's save.
var persist: bool = true


func _enter_tree() -> void:
	instance = self


func _exit_tree() -> void:
	if instance == self:
		instance = null


func setup(p_world: WorldData, p_player: IronvalePlayer, p_sky: SkyAndLight, p_cam: ThirdPersonAdventureCamera) -> void:
	world = p_world
	player = p_player
	sky = p_sky
	cam_rig = p_cam
	load_settings()
	apply_settings()
	get_tree().set_auto_accept_quit(false)


## Called once the loading screen is done; before that nothing is discovered or saved.
func begin() -> void:
	_ready_to_play = true
	changed.emit()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if _ready_to_play:
			save_game()
		get_tree().quit()


func _process(delta: float) -> void:
	if not _ready_to_play or player == null:
		return
	play_seconds += delta
	_check_t -= delta
	if _check_t <= 0.0:
		_check_t = 0.4
		_check_places()
	_autosave_t += delta
	if _autosave_t >= AUTOSAVE_SECONDS:
		save_game()


# ------------------------------------------------------------------ places

func settlement(id: String) -> Dictionary:
	for s in world.data.settlements:
		if s.id == id:
			return s
	return {}


func _check_places() -> void:
	var here := world.settlement_near(player.global_position, 0.0)
	if here.is_empty() or discovered.has(here.id):
		return
	discovered[here.id] = true
	notify.emit(str(here.name), "Discovered  ·  " + str(KIND_NAMES.get(here.kind, "")))
	changed.emit()
	save_game()


# ------------------------------------------------------------------ save / load

func has_save() -> bool:
	return FileAccess.file_exists(SAVE_PATH)


func build_save() -> Dictionary:
	var pos := player.global_position
	return {
		"version": SAVE_VERSION,
		"discovered": discovered.keys(),
		"play_seconds": play_seconds,
		"pos": [pos.x, pos.y, pos.z],
		"yaw": float(cam_rig.get("_yaw")) if cam_rig else 0.0,
		"time_of_day": sky.time_of_day if sky else 9.0,
	}


func save_game() -> bool:
	_autosave_t = 0.0
	if not persist or not _ready_to_play or player == null:
		return false
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		push_error("save failed: %s" % FileAccess.get_open_error())
		return false
	f.store_string(JSON.stringify(build_save(), "\t"))
	f.close()
	return true


func load_game() -> bool:
	if not has_save():
		return false
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if f == null:
		return false
	var data: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(data) != TYPE_DICTIONARY:
		return false
	_apply_save(_migrate(data))
	return true


func _migrate(data: Dictionary) -> Dictionary:
	# version 1 also carried a purse, a task chain, errands and a journal; those are gone and simply ignored
	data["version"] = SAVE_VERSION
	return data


func _apply_save(data: Dictionary) -> void:
	discovered = {}
	for id in data.get("discovered", []):
		discovered[str(id)] = true
	play_seconds = float(data.get("play_seconds", 0.0))
	var p: Array = data.get("pos", [])
	if p.size() == 3 and player:
		if player.horse != null:
			player.dismount()
		var x := float(p[0])
		var z := float(p[2])
		player.global_position = Vector3(x, maxf(float(p[1]), world.height_at(x, z)) + 0.3, z)
		player.velocity = Vector3.ZERO
	if cam_rig:
		cam_rig.set("_yaw", float(data.get("yaw", 0.0)))
	if sky:
		sky.time_of_day = float(data.get("time_of_day", sky.time_of_day))
	changed.emit()


func delete_save() -> void:
	if has_save():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))


# ------------------------------------------------------------------ settings

func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	for key in settings.keys():
		settings[key] = cfg.get_value("settings", key, settings[key])


func save_settings() -> void:
	if not persist:
		return
	var cfg := ConfigFile.new()
	for key in settings.keys():
		cfg.set_value("settings", key, settings[key])
	cfg.save(SETTINGS_PATH)


func apply_settings() -> void:
	if cam_rig:
		cam_rig.mouse_sensitivity = float(settings.mouse)
	AudioServer.set_bus_volume_db(0, linear_to_db(clampf(float(settings.master), 0.0001, 1.0)))
	var music := AudioServer.get_bus_index("Music")
	if music >= 0:
		AudioServer.set_bus_volume_db(music, linear_to_db(clampf(float(settings.music), 0.0001, 1.0)))
	var vp := get_viewport()
	if vp:
		vp.scaling_3d_scale = clampf(float(settings.render_scale), 0.5, 1.0)
	if sky and sky.sun:
		sky.sun.shadow_enabled = bool(settings.shadows)
	var want := DisplayServer.WINDOW_MODE_FULLSCREEN if bool(settings.fullscreen) else DisplayServer.WINDOW_MODE_WINDOWED
	if DisplayServer.window_get_mode() != want and (bool(settings.fullscreen) or DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN):
		DisplayServer.window_set_mode(want)
