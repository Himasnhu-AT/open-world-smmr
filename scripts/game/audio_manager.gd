extends Node
class_name AudioManager
## All sound: layered ambience that follows where the player is (countryside, birds by day, wind, town murmur,
## market, shore), footsteps on dirt or stone timed by distance walked, hooves when riding, a quiet music
## playlist with pauses between pieces, and UI chimes. Buses: Music, Ambience, SFX (all into Master).

const DIR := "res://assets/iv/audio/"
const MUSIC := ["music_pastoral", "music_harpsichord", "music_lute", "music_daytime"]
const STEPS := {"dirt": ["step_dirt_1", "step_dirt_3", "step_dirt_4"], "stone": ["step_stone_1", "step_stone_2", "step_stone_3", "step_stone_4"]}
const HOOVES := ["hoof_1", "hoof_2"]

var world: WorldData
var player: IronvalePlayer
var sky: SkyAndLight

var _amb: Dictionary = {}          # name -> AudioStreamPlayer
var _amb_target: Dictionary = {}   # name -> linear volume wanted
var _music: AudioStreamPlayer
var _music_wait: float = 20.0
var _music_i: int = 0
var _steps: Array[AudioStreamPlayer] = []
var _step_i: int = 0
var _ui: AudioStreamPlayer
var _gallop: AudioStreamPlayer
var _walked: float = 0.0
var _last_pos := Vector3.INF
var _scan_t: float = 0.0
var _shore: float = 0.0
var _rng := RandomNumberGenerator.new()
var _streams: Dictionary = {}


func setup(p_world: WorldData, p_player: IronvalePlayer, p_sky: SkyAndLight) -> void:
	world = p_world
	player = p_player
	sky = p_sky
	_rng.randomize()
	for bus in ["Music", "Ambience", "SFX"]:
		if AudioServer.get_bus_index(bus) < 0:
			AudioServer.add_bus()
			var idx := AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, bus)
			AudioServer.set_bus_send(idx, "Master")
	for amb_name in ["amb_country", "amb_birds", "amb_wind", "amb_town", "amb_market", "amb_shore"]:
		var p := _player_for(amb_name, "Ambience", true)
		if p:
			p.volume_db = -60.0
			p.play(_rng.randf() * 5.0)
			_amb[amb_name] = p
			_amb_target[amb_name] = 0.0
	_music = AudioStreamPlayer.new()
	_music.bus = "Music"
	_music.volume_db = -9.0
	add_child(_music)
	MUSIC_ORDER = MUSIC.duplicate()
	MUSIC_ORDER.shuffle()
	for i in range(6):
		var sp := AudioStreamPlayer.new()
		sp.bus = "SFX"
		add_child(sp)
		_steps.append(sp)
	_ui = AudioStreamPlayer.new()
	_ui.bus = "SFX"
	_ui.volume_db = -6.0
	add_child(_ui)
	_gallop = _player_for("hoof_gallop", "SFX", true)
	if _gallop:
		_gallop.volume_db = -60.0
		_gallop.play()

var MUSIC_ORDER: Array = []


func _stream(stream_name: String, looped: bool = false) -> AudioStream:
	var key := stream_name + ("#loop" if looped else "")
	if _streams.has(key):
		return _streams[key]
	var s: AudioStream = null
	for ext in [".wav", ".mp3", ".ogg"]:
		if ResourceLoader.exists(DIR + stream_name + ext):
			s = load(DIR + stream_name + ext)
			break
	if s and looped:
		s = s.duplicate()
		if s is AudioStreamWAV:
			var w := s as AudioStreamWAV
			w.loop_mode = AudioStreamWAV.LOOP_FORWARD
			w.loop_begin = 0
			w.loop_end = int(w.get_length() * w.mix_rate)
		elif s is AudioStreamMP3:
			(s as AudioStreamMP3).loop = true
	_streams[key] = s
	return s


func _player_for(stream_name: String, bus: String, looped: bool) -> AudioStreamPlayer:
	var s := _stream(stream_name, looped)
	if s == null:
		return null
	var p := AudioStreamPlayer.new()
	p.stream = s
	p.bus = bus
	add_child(p)
	return p


## UI chimes, connected to GameState.sfx.
func play_ui(sound: String) -> void:
	var s := _stream("ui_" + sound)
	if s:
		_ui.stream = s
		_ui.pitch_scale = _rng.randf_range(0.97, 1.04)
		_ui.play()


func _one_shot(stream_name: String, volume_db: float, pitch: float) -> void:
	var s := _stream(stream_name)
	if s == null:
		return
	var p := _steps[_step_i]
	_step_i = (_step_i + 1) % _steps.size()
	p.stream = s
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.play()


func _process(delta: float) -> void:
	if player == null or world == null:
		return
	var pp := player.global_position
	_scan_t -= delta
	if _scan_t <= 0.0:
		_scan_t = 0.5
		_update_ambience(pp)
	for amb_name in _amb:
		var p: AudioStreamPlayer = _amb[amb_name]
		var cur := db_to_linear(p.volume_db)
		var want: float = _amb_target[amb_name]
		p.volume_db = linear_to_db(maxf(lerpf(cur, want, 1.0 - exp(-1.5 * delta)), 0.001))
	_update_movement(pp, delta)
	_update_music(delta)


func _update_ambience(pp: Vector3) -> void:
	var here := world.settlement_near(pp, 60.0)
	var town := 0.0
	var market := 0.0
	if not here.is_empty():
		var d := Vector2(pp.x - here.x, pp.z - here.z).length()
		var r := float(here.r)
		var inside := clampf(1.0 - (d - r * 0.6) / (r * 0.6 + 60.0), 0.0, 1.0)
		var size: float = {"city": 1.0, "town": 0.8, "village": 0.45}.get(here.kind, 0.3)
		town = inside * size
		market = clampf(1.0 - d / (float(here.get("plaza", 20.0)) + 45.0), 0.0, 1.0) * (1.0 if here.kind != "village" else 0.0)
	# shore: any low ground within 60 m
	var low := 0.0
	for i in range(8):
		var a := TAU * i / 8.0
		var h := world.height_at(pp.x + cos(a) * 55.0, pp.z + sin(a) * 55.0)
		if h < world.water + 0.3:
			low += 1.0
	_shore = clampf(low / 3.0, 0.0, 1.0)
	var day := 1.0
	if sky:
		day = clampf(minf(sky.time_of_day - 5.0, 20.5 - sky.time_of_day) / 1.5, 0.0, 1.0)
	var open := 1.0 - town * 0.7
	_amb_target["amb_country"] = 0.34 * open * (0.5 + 0.5 * day)
	_amb_target["amb_birds"] = 0.30 * open * day
	_amb_target["amb_wind"] = 0.16 + 0.14 * clampf((pp.y - 60.0) / 100.0, 0.0, 1.0) + 0.1 * (1.0 - day)
	_amb_target["amb_town"] = 0.36 * town * (0.35 + 0.65 * day)
	_amb_target["amb_market"] = 0.30 * market * day
	_amb_target["amb_shore"] = 0.42 * _shore


func _update_movement(pp: Vector3, delta: float) -> void:
	if _last_pos == Vector3.INF:
		_last_pos = pp
	var moved := Vector2(pp.x - _last_pos.x, pp.z - _last_pos.z).length()
	_last_pos = pp
	if moved > 5.0:        # teleport, load, fast travel
		moved = 0.0
	var riding := player.horse != null
	var speed := moved / maxf(delta, 0.0001)
	var gallop_want := 0.0
	if riding:
		var hs := player.horse.get_speed()
		if hs >= 4.0:
			gallop_want = clampf(0.25 + hs / 30.0, 0.0, 0.7)
			if _gallop:
				_gallop.pitch_scale = clampf(0.72 + hs / 32.0, 0.8, 1.2)
		elif hs > 0.3:
			_walked += moved
			if _walked >= 0.85:
				_walked = 0.0
				_one_shot(HOOVES[_rng.randi() % HOOVES.size()], -10.0, _rng.randf_range(0.9, 1.1))
	elif player.is_on_floor() and speed > 0.4 and player.process_mode != Node.PROCESS_MODE_DISABLED:
		_walked += moved
		var stride := clampf(0.62 + speed * 0.13, 0.7, 1.45)
		if _walked >= stride:
			_walked = 0.0
			var here := world.settlement_near(pp, -8.0)
			var surface := "stone" if (not here.is_empty() and here.kind != "village") else "dirt"
			var pool: Array = STEPS[surface]
			_one_shot(pool[_rng.randi() % pool.size()], lerpf(-17.0, -9.0, clampf(speed / 6.0, 0.0, 1.0)), _rng.randf_range(0.9, 1.12))
	if _gallop:
		var cur := db_to_linear(_gallop.volume_db)
		_gallop.volume_db = linear_to_db(maxf(lerpf(cur, gallop_want, 1.0 - exp(-5.0 * delta)), 0.001))


func _update_music(delta: float) -> void:
	if _music.playing:
		return
	_music_wait -= delta
	if _music_wait > 0.0:
		return
	var s := _stream(MUSIC_ORDER[_music_i % MUSIC_ORDER.size()])
	_music_i += 1
	_music_wait = _rng.randf_range(45.0, 100.0)
	if s:
		_music.stream = s
		_music.play()
