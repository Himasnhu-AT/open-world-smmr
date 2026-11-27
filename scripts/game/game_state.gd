extends Node
class_name GameState
## The game layer on top of the world: thalers, discovered places, the main task chain, courier errands taken from
## townsfolk, a journal, save/load (versioned JSON in user://) and player settings (ConfigFile in user://).

static var instance: GameState

signal changed
## Banner-worthy news: a place discovered, a task done, a payment.
signal notify(title: String, subtitle: String)
## Short UI sounds: "coin", "quest_done", "quest_new".
signal sfx(sound: String)

const SAVE_PATH := "user://ironvale_save.json"
const SETTINGS_PATH := "user://ironvale_settings.cfg"
const SAVE_VERSION := 1
const AUTOSAVE_SECONDS := 120.0
const MAX_ERRANDS := 2
const DISCOVER_REWARD := {"city": 10, "town": 8, "village": 5, "castle": 6, "estate": 6}

## The main task chain. reach = settlement id to arrive at; talk_in = settlement where any townsperson hands the
## task on; survey = visit every settlement.
const STAGES := [
	{"id": "ride", "text": "Find a horse and ride to Hernsberg.", "reach": "hernsberg", "reward": 10,
		"done": "You have reached Hernsberg"},
	{"id": "work", "text": "Ask for work in Hernsberg: speak with the townsfolk.", "talk_in": "hernsberg", "reward": 0,
		"line": "You have the look of someone who can ride. Here, a sealed letter for the magistrate's clerk at Ostbruck. He pays on delivery.",
		"done": "A letter for Ostbruck"},
	{"id": "letter", "text": "Carry the sealed letter to Ostbruck.", "reach": "ostbruck", "reward": 25,
		"done": "Letter delivered at Ostbruck"},
	{"id": "reply", "text": "Take the clerk's reply to Velmark.", "reach": "velmark", "reward": 30,
		"done": "Reply delivered at Velmark"},
	{"id": "survey", "text": "Survey the Margraviate: visit every settlement.", "survey": true, "reward": 100,
		"done": "The Margraviate is surveyed"},
	{"id": "free", "text": "Take errands from townsfolk to earn thalers."},
]

var world: WorldData
var player: IronvalePlayer
var sky: SkyAndLight
var cam_rig: ThirdPersonAdventureCamera

var thalers: int = 0
var discovered: Dictionary = {}        # settlement id -> true
var stage: int = 0
var errands: Array = []                # [{to, to_name, reward}]
var errands_done: int = 0
var journal: Array = []                # newest last
var play_seconds: float = 0.0

## Player settings (saved separately from progress).
var settings := {"mouse": 0.28, "master": 0.9, "music": 0.6, "render_scale": 0.75, "shadows": true, "fullscreen": false}

var _autosave_t: float = 0.0
var _check_t: float = 0.0
var _rng := RandomNumberGenerator.new()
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
	_rng.randomize()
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


# ------------------------------------------------------------------ tasks

func settlement(id: String) -> Dictionary:
	for s in world.data.settlements:
		if s.id == id:
			return s
	return {}


func stage_data() -> Dictionary:
	return STAGES[mini(stage, STAGES.size() - 1)]


## Text for the HUD's task panel.
func objective_text() -> String:
	var st := stage_data()
	var text: String = st.text
	if st.get("survey", false):
		text += "  (%d / %d)" % [discovered.size(), world.data.settlements.size()]
	for e in errands:
		text += "\nErrand: parcel for %s  (%d thalers)" % [e.to_name, int(e.reward)]
	return text


## World positions the compass and map should point at: [{pos: Vector2, label: String, main: bool}].
func targets() -> Array:
	var out := []
	var st := stage_data()
	var id: String = st.get("reach", st.get("talk_in", ""))
	if id != "":
		var s := settlement(id)
		if not s.is_empty():
			out.append({"pos": Vector2(s.x, s.z), "label": s.name, "main": true})
	for e in errands:
		var s := settlement(e.to)
		if not s.is_empty():
			out.append({"pos": Vector2(s.x, s.z), "label": "Parcel: " + str(s.name), "main": false})
	return out


func add_thalers(n: int) -> void:
	if n == 0:
		return
	thalers += n
	sfx.emit("coin")
	changed.emit()


func _log(line: String) -> void:
	journal.append(line)
	if journal.size() > 60:
		journal.pop_front()


func _advance(title: String) -> void:
	var st := stage_data()
	var reward: int = st.get("reward", 0)
	_log(title + (" (+%d thalers)" % reward if reward > 0 else ""))
	stage = mini(stage + 1, STAGES.size() - 1)
	notify.emit(title, ("+%d thalers" % reward) if reward > 0 else "A new task is in your journal")
	sfx.emit("quest_done")
	add_thalers(reward)
	changed.emit()
	save_game()


func _check_places() -> void:
	var pp := player.global_position
	var here := world.settlement_near(pp, 0.0)
	if not here.is_empty():
		var id: String = here.id
		if not discovered.has(id):
			discovered[id] = true
			var reward: int = DISCOVER_REWARD.get(here.kind, 5)
			_log("Discovered %s (+%d thalers)" % [here.name, reward])
			notify.emit(str(here.name), "Discovered  ·  +%d thalers" % reward)
			add_thalers(reward)
			changed.emit()
			save_game()
	var st := stage_data()
	if st.has("reach"):
		var s := settlement(st.reach)
		if not s.is_empty() and Vector2(pp.x - s.x, pp.z - s.z).length() < float(s.r) * 0.7:
			_advance(st.get("done", "Task complete"))
	elif st.get("survey", false) and discovered.size() >= world.data.settlements.size():
		_advance(st.get("done", "Task complete"))
	for i in range(errands.size() - 1, -1, -1):
		var e: Dictionary = errands[i]
		var s := settlement(e.to)
		if not s.is_empty() and Vector2(pp.x - s.x, pp.z - s.z).length() < float(s.r) * 0.7:
			errands.remove_at(i)
			errands_done += 1
			_log("Parcel delivered at %s (+%d thalers)" % [s.name, int(e.reward)])
			notify.emit("Parcel delivered", "%s  ·  +%d thalers" % [s.name, int(e.reward)])
			sfx.emit("quest_done")
			add_thalers(int(e.reward))
			save_game()


## A townsperson was spoken to. Returns the line they say when it belongs to a task or an errand, or "" to let
## them say one of their ordinary lines.
func on_talk(where: Dictionary) -> String:
	var st := stage_data()
	if st.has("talk_in") and where.get("id", "") == st.talk_in:
		var line: String = st.get("line", "")
		_advance(st.get("done", "Task complete"))
		return line
	if stage >= 2 and not where.is_empty() and errands.size() < MAX_ERRANDS and _rng.randf() < 0.45:
		var options := []
		for s in world.data.settlements:
			if s.id == where.id or s.kind == "castle":
				continue
			var busy := false
			for e in errands:
				if e.to == s.id:
					busy = true
			if not busy:
				options.append(s)
		if options.is_empty():
			return ""
		var to: Dictionary = options[_rng.randi() % options.size()]
		var dist := Vector2(float(to.x) - float(where.x), float(to.z) - float(where.z)).length()
		var reward := 6 + int(dist / 90.0)
		errands.append({"to": to.id, "to_name": to.name, "reward": reward})
		_log("Took a parcel for %s" % to.name)
		sfx.emit("quest_new")
		changed.emit()
		return "Going by way of %s? Take this parcel along. There are %d thalers in it for you." % [to.name, reward]
	return ""


# ------------------------------------------------------------------ save / load

func has_save() -> bool:
	return FileAccess.file_exists(SAVE_PATH)


func build_save() -> Dictionary:
	var pos := player.global_position
	return {
		"version": SAVE_VERSION,
		"thalers": thalers,
		"discovered": discovered.keys(),
		"stage_id": stage_data().id,
		"errands": errands,
		"errands_done": errands_done,
		"journal": journal,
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
	var v := int(data.get("version", 0))
	if v < 1:
		data["errands"] = data.get("errands", [])
		data["version"] = 1
	return data


func _apply_save(data: Dictionary) -> void:
	thalers = int(data.get("thalers", 0))
	discovered = {}
	for id in data.get("discovered", []):
		discovered[str(id)] = true
	stage = 0
	var sid := str(data.get("stage_id", "ride"))
	for i in range(STAGES.size()):
		if STAGES[i].id == sid:
			stage = i
	errands = []
	for e in data.get("errands", []):
		if typeof(e) == TYPE_DICTIONARY and not settlement(str(e.get("to", ""))).is_empty():
			errands.append({"to": str(e.to), "to_name": str(e.get("to_name", "")), "reward": int(e.get("reward", 5))})
	errands_done = int(data.get("errands_done", 0))
	journal = data.get("journal", [])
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
