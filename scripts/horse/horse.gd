extends CharacterBody3D
class_name Horse
## Rideable horse. Idle horses graze; when ridden, the horse steers toward the camera-relative input direction
## with speed-dependent turn rate. Shift gallops, Alt walks.

const WALK := 2.0
const TROT := 6.5
const GALLOP := 15.0
const SADDLE_OFFSET := Vector3(0, 1.40, 0.2)
## Natural ground speed of the clips at playback speed 1 (m/s), used to keep hooves from sliding.
const WALK_CLIP_SPEED := 1.7
const GALLOP_CLIP_SPEED := 9.5
const GALLOP_FROM := 3.4

@export var model_path: String = "res://assets/iv/characters/horse.glb"

var world: WorldData
var rider: Node3D = null
var input_reader: AdventureInputReader
var camera: ThirdPersonAdventureCamera
var ap: AnimationPlayer
var saddle: Node3D
var _speed: float = 0.0
var _yaw: float = 0.0
var _cur: String = ""
var _graze_timer: float = 0.0
var _rng := RandomNumberGenerator.new()


func setup(p_world: WorldData, p_input: AdventureInputReader, p_camera: ThirdPersonAdventureCamera, yaw: float) -> void:
	world = p_world
	input_reader = p_input
	camera = p_camera
	_yaw = yaw
	rotation.y = yaw
	collision_layer = AdventureLayers.NPC
	collision_mask = AdventureLayers.WORLD
	floor_snap_length = 0.8
	floor_max_angle = deg_to_rad(42.0)
	var c := world.cat("characters/horse")
	var model := (load(model_path) as PackedScene).instantiate() as Node3D
	var s: float = c.get("scale", 2.4)
	model.scale = Vector3.ONE * s
	model.position.y = float(c.get("yOff", 0.0))
	add_child(model)
	ap = model.get_node_or_null("AnimationPlayer") as AnimationPlayer
	# The imported clips are play-once; locomotion and idles must loop or the legs freeze after one stride.
	if ap:
		for anim_name in ap.get_animation_list():
			if anim_name in ["Walk", "Gallop", "Idle", "Idle_2", "Idle_Headlow", "Eating"]:
				ap.get_animation(anim_name).loop_mode = Animation.LOOP_LINEAR
	_tint(model)
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	# box bottom sits exactly at the hooves (origin), so the model stands on the ground instead of sinking
	box.size = Vector3(0.8, 1.5, 2.0)
	cs.shape = box
	cs.position = Vector3(0, 0.75, 0.1)
	add_child(cs)
	# The saddle rides on the torso bone so the rider follows the back's pitch and bob at a gallop.
	saddle = Node3D.new()
	saddle.name = "Saddle"
	var sk := model.find_child("Skeleton3D", true, false) as Skeleton3D
	var bone := sk.find_bone("Torso") if sk else -1
	if bone >= 0:
		var att := BoneAttachment3D.new()
		att.bone_name = "Torso"
		sk.add_child(att)
		var bone_global := sk.global_transform * sk.get_bone_global_rest(bone)
		var want := global_transform * Transform3D(Basis(), SADDLE_OFFSET)
		att.add_child(saddle)
		saddle.transform = bone_global.affine_inverse() * want
	else:
		saddle.position = SADDLE_OFFSET
		add_child(saddle)
	var area := AdventureInteractable.new()
	area.display_name = "Horse"
	area.prompt_text = "E  Ride horse"
	var acs := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = 2.2
	acs.shape = sph
	acs.position = Vector3(0, 1.0, 0)
	area.add_child(acs)
	add_child(area)
	_graze_timer = _rng.randf_range(1.0, 8.0)
	_play("Idle")


## Give the low-poly horse a warmer, less flat coat so it sits better next to realistic assets.
func _tint(n: Node) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		for i in range(mi.mesh.get_surface_count()):
			var m := mi.get_active_material(i)
			if m is StandardMaterial3D:
				var d := (m as StandardMaterial3D).duplicate() as StandardMaterial3D
				d.roughness = 0.75
				d.albedo_color = d.albedo_color * Color(0.72, 0.6, 0.5)
				mi.set_surface_override_material(i, d)
	for ch in n.get_children():
		_tint(ch)


func on_interacted_by(by: Node) -> void:
	if rider == null and by.has_method("mount"):
		by.call("mount", self)


func _play(anim_name: String, speed_scale: float = 1.0) -> void:
	if ap == null:
		return
	ap.speed_scale = speed_scale
	if _cur != anim_name and ap.has_animation(anim_name):
		ap.play(anim_name, 0.45)
		_cur = anim_name


func _physics_process(delta: float) -> void:
	if world:
		var gh := world.height_at(global_position.x, global_position.z)
		if global_position.y < gh - 0.35:
			global_position.y = gh + 0.3
			velocity.y = 0.0
	if not is_on_floor():
		velocity.y -= 22.0 * delta
	else:
		velocity.y = -1.0
	if rider == null:
		_speed = move_toward(_speed, 0.0, 10.0 * delta)
		_graze_timer -= delta
		if _graze_timer <= 0.0:
			_graze_timer = _rng.randf_range(4.0, 12.0)
			_play(["Idle", "Eating", "Idle_Headlow", "Idle_2"][_rng.randi() % 4])
	else:
		_ride(delta)
	var fwd := Vector3(sin(_yaw), 0, cos(_yaw))
	velocity.x = fwd.x * _speed
	velocity.z = fwd.z * _speed
	move_and_slide()
	rotation.y = _yaw
	if rider == null:
		return
	if _speed < 0.25:
		_play("Idle")
	elif _speed < GALLOP_FROM:
		_play("Walk", clampf(_speed / WALK_CLIP_SPEED, 0.55, 1.7))
	else:
		_play("Gallop", clampf(_speed / GALLOP_CLIP_SPEED, 0.75, 1.45))


func _ride(delta: float) -> void:
	var input_v := input_reader.get_movement_vector() if input_reader else Vector2.ZERO
	var wish := Vector3.ZERO
	if camera:
		wish = camera.get_flat_right() * input_v.x + camera.get_flat_forward() * -input_v.y
	var target := 0.0
	if wish.length_squared() > 0.01:
		var walk := Input.is_key_pressed(KEY_ALT)
		target = WALK if walk else (GALLOP if input_reader.is_sprint_pressed() else TROT)
		target *= clampf(wish.length(), 0.0, 1.0)
		var want := atan2(wish.x, wish.z)
		var turn_rate := lerpf(2.6, 1.3, clampf(_speed / GALLOP, 0.0, 1.0))
		var diff := wrapf(want - _yaw, -PI, PI)
		_yaw += clampf(diff, -turn_rate * delta, turn_rate * delta)
		# slow down for sharp turns
		target *= lerpf(1.0, 0.45, clampf(absf(diff) / PI, 0.0, 1.0))
	var accel := 7.0 if target > _speed else 11.0
	_speed = move_toward(_speed, target, accel * delta)
	# stop at deep water
	var ahead := global_position + Vector3(sin(_yaw), 0, cos(_yaw)) * 3.0
	if world and world.height_at(ahead.x, ahead.z) < world.water - 0.6:
		_speed = minf(_speed, 0.5)


func get_speed() -> float:
	return _speed
