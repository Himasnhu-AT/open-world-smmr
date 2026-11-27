extends ThirdPersonAdventureController
class_name IronvalePlayer
## Third-person player: jogs by default, Shift sprints, Alt walks, E mounts/dismounts horses.

signal mounted_changed(horse: Node)

var driver: HumanAnimDriver
var horse: Horse = null
var _mount_cooldown: float = 0.0
var _base_spring: float = 4.6
var _base_height: float = 1.6
var _cam_init: bool = false


func _ready() -> void:
	super._ready()
	# matched to the clips: the run clip covers ~4.2 m/s and the fast sprint ~5.2 m/s at rate 1, so the jog plays
	# at about 0.95x and the sprint at about 1.15x
	walk_speed = 4.0
	sprint_speed = 6.0
	floor_max_angle = deg_to_rad(48.0)


func _physics_process(delta: float) -> void:
	_mount_cooldown = maxf(0.0, _mount_cooldown - delta)
	if horse != null:
		_ride(delta)
		return
	# safety net: never end up under the terrain (teleports, streaming hitches)
	var w := WorldData.instance
	if w:
		var gh := w.height_at(global_position.x, global_position.z)
		if global_position.y < gh - 0.35:
			global_position.y = gh + 0.3
			velocity.y = 0.0
	var walking := Input.is_key_pressed(KEY_ALT)
	var saved := walk_speed
	if walking:
		walk_speed = 1.4
	var before := global_position
	super._physics_process(delta)
	walk_speed = saved
	# the island ends at the water: wade in up to the knees, no further
	if w and w.height_at(global_position.x, global_position.z) < w.water - 0.7 and w.height_at(global_position.x, global_position.z) < w.height_at(before.x, before.z):
		global_position.x = before.x
		global_position.z = before.z
		velocity.x = 0.0
		velocity.z = 0.0
	_camera_feel(Vector3(velocity.x, 0, velocity.z).length(), delta)


func _update_animation(_sprinting: bool, _delta: float) -> void:
	if driver:
		driver.set_locomotion(Vector3(velocity.x, 0.0, velocity.z).length(), is_on_floor())


func mount(h: Horse) -> void:
	if horse != null or _mount_cooldown > 0.0 or h.rider != null:
		return
	horse = h
	h.rider = self
	_mount_cooldown = 0.6
	collision_layer = 0
	collision_mask = 0
	velocity = Vector3.ZERO
	if hud:
		hud.clear_interaction_prompt()
	if driver:
		driver.play("ride", 1.0, 0.3)
	mounted_changed.emit(h)


func dismount() -> void:
	if horse == null:
		return
	var h := horse
	horse = null
	h.rider = null
	_mount_cooldown = 0.6
	collision_layer = AdventureLayers.PLAYER
	collision_mask = AdventureLayers.PLAYER_MASK
	var side := h.global_transform.basis.x.normalized()
	global_position = h.global_position + side * 1.4 + Vector3.UP * 0.4
	if skin_pivot:
		skin_pivot.position = Vector3.ZERO
		skin_pivot.rotation = Vector3(0, h.global_rotation.y + PI, 0)
	mounted_changed.emit(null)


func _ride(delta: float) -> void:
	var seat := horse.saddle.global_transform.orthonormalized()
	global_position = seat.origin - seat.basis.y * 0.95
	if skin_pivot:
		# the model inside the pivot is turned 180 deg, so face the pivot backwards along the horse
		skin_pivot.global_transform = Transform3D(seat.basis * Basis(Vector3.UP, PI), seat.origin - seat.basis.y * 0.95)
	if driver:
		driver.play("ride")
	if hud:
		hud.show_interaction_prompt("E  Dismount     Shift  Gallop     Alt  Walk")
	if input_reader and input_reader.is_interact_just_pressed() and _mount_cooldown <= 0.0:
		dismount()
		return
	_camera_feel(horse.get_speed(), delta)


func _camera_feel(speed: float, delta: float) -> void:
	if camera == null:
		return
	if not _cam_init:
		_cam_init = true
		_base_spring = camera.spring_length
		_base_height = camera.height_offset
	var riding := horse != null
	var t := clampf(speed / 15.0, 0.0, 1.0)
	var want_len := (_base_spring + 2.4 + t * 1.6) if riding else (_base_spring + clampf(speed / sprint_speed, 0.0, 1.0) * 0.6)
	var want_h := (_base_height + 1.3) if riding else _base_height
	camera.spring_arm.spring_length = lerpf(camera.spring_arm.spring_length, want_len, 1.0 - exp(-3.0 * delta))
	camera.height_offset = lerpf(camera.height_offset, want_h, 1.0 - exp(-3.0 * delta))
	var cam := camera.get_camera()
	if cam:
		var want_fov := 70.0 + (t * 10.0 if riding else clampf((speed - walk_speed) / maxf(sprint_speed - walk_speed, 0.1), 0.0, 1.0) * 5.0)
		cam.fov = lerpf(cam.fov, want_fov, 1.0 - exp(-2.5 * delta))
