# Dev scene: lines up character models and plays the shared clip set on them, next to the rig each clip was
# authored on, so retargeting problems can be seen side by side.
# Options, one per line in res://.summer/local/dev_args.txt:
#   --models=adventurer,officer_navy,...   (file names under assets/iv/characters)
#   --clips=idle,walk,run                  (cycled, --hold seconds each; default 4)
#   --view=front|side|back
#   --rate=0.25                           (playback speed, to look at a gait phase by phase)
extends Node3D

const ARGS_FILE := "res://.summer/local/dev_args.txt"
const SPACING := 1.5

var _models := ["adventurer", "officer_navy", "elder", "captain", "noblewoman", "village_peasant", "peasant"]
var _clips := ["idle", "walk", "run", "talk", "ride"]
var _hold := 4.0
var _view := "front"
var _rate := 1.0
var _players: Array[AnimationPlayer] = []
var _source: Node3D
var _label: Label
var _i := -1
var _t := 0.0


func _ready() -> void:
	if FileAccess.file_exists(ARGS_FILE):
		for line in FileAccess.get_file_as_string(ARGS_FILE).split("\n", false):
			var a := line.strip_edges()
			var val := a.get_slice("=", 1)
			if a.begins_with("--models="):
				_models = Array(val.split(",", false))
			elif a.begins_with("--clips="):
				_clips = Array(val.split(",", false))
			elif a.begins_with("--hold="):
				_hold = float(val)
			elif a.begins_with("--view="):
				_view = val
			elif a.begins_with("--rate="):
				_rate = float(val)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.5, 0.56, 0.62)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.8, 0.82, 0.86)
	env.ambient_light_energy = 0.8
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, 30, 0)
	sun.shadow_enabled = true
	add_child(sun)
	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(60, 60)
	floor_mesh.mesh = plane
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.42, 0.44, 0.4)
	floor_mesh.material_override = fm
	add_child(floor_mesh)
	var count := _models.size() + 1
	for k in range(_models.size()):
		var path := "res://assets/iv/characters/%s.glb" % _models[k]
		var ps := load(path) as PackedScene
		if ps == null:
			continue
		var inst := ps.instantiate() as Node3D
		inst.position.x = (k + 1 - (count - 1) * 0.5) * SPACING
		add_child(inst)
		_players.append(HumanAnims.attach(inst, path, _clips))
		var tag := Label3D.new()
		tag.text = _models[k]
		tag.font_size = 40
		tag.pixel_size = 0.004
		tag.position = inst.position + Vector3(0, 2.05, 0)
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		add_child(tag)
	var cam := Camera3D.new()
	cam.fov = 30.0
	var dist := (count * SPACING * 0.5 + 0.6) / tan(deg_to_rad(26.0))
	var dir := Vector3(0, 0, 1)
	if _view == "side":
		dir = Vector3(1, 0, 0.35).normalized()
	elif _view == "back":
		dir = Vector3(0, 0, -1)
	add_child(cam)
	cam.position = Vector3(0, 1.0, 0) + dir * dist + Vector3(0, 0.5, 0)
	cam.look_at(Vector3(0, 0.95, 0))
	cam.make_current()
	var layer := CanvasLayer.new()
	add_child(layer)
	_label = Label.new()
	_label.position = Vector2(30, 20)
	_label.add_theme_font_size_override("font_size", 44)
	layer.add_child(_label)
	print("[AnimCheck] ", HumanAnims.stats())
	_next()


func _process(delta: float) -> void:
	_t += delta
	if _t >= _hold:
		_next()
	_label.text = "%s   %.1fs   (left: the rig the clip was made on)" % [_clips[_i], _t]


func _next() -> void:
	_t = 0.0
	_i = (_i + 1) % _clips.size()
	var clip: String = _clips[_i]
	for ap in _players:
		if ap == null:
			continue
		ap.speed_scale = _rate
		if clip == "native":
			# the clip each model file ships with
			for an in ap.get_animation_list():
				if not str(an).begins_with(HumanAnims.LIB + "/"):
					ap.get_animation(an).loop_mode = Animation.LOOP_LINEAR
					ap.play(an, 0.0)
					break
		elif ap.has_animation("%s/%s" % [HumanAnims.LIB, clip]):
			ap.play("%s/%s" % [HumanAnims.LIB, clip], 0.0)
	if _source:
		_source.queue_free()
		_source = null
	if HumanAnims.CLIPS.has(clip):
		_source = (load(HumanAnims.CLIPS[clip]) as PackedScene).instantiate() as Node3D
		_source.position.x = -(_models.size()) * 0.5 * SPACING
		add_child(_source)
		var sap := _source.get_node_or_null("AnimationPlayer") as AnimationPlayer
		if sap and not sap.get_animation_list().is_empty():
			var an := sap.get_animation_list()[0]
			sap.get_animation(an).loop_mode = Animation.LOOP_LINEAR
			sap.speed_scale = _rate
			sap.play(an)
