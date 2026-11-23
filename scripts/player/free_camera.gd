extends Camera3D
class_name FreeCamera
## Free-flying camera for looking around the world. F toggles it; on exit the player is dropped on the ground below.
## WASD move, Q/E down/up, Shift fast, Alt slow, mouse wheel changes speed, 1-9/0 fly to each settlement.
## The (hidden) player is dragged along under the camera so terrain collision, grass, towns and NPCs stream here.

signal toggled(active: bool)

var active: bool = false
var speed: float = 40.0
var world: WorldData
var player: IronvalePlayer
var rig: ThirdPersonAdventureCamera
var _yaw: float = 0.0
var _pitch: float = -0.3


func setup(p_world: WorldData, p_player: IronvalePlayer, p_rig: ThirdPersonAdventureCamera) -> void:
	world = p_world
	player = p_player
	rig = p_rig
	fov = 72.0
	near = 0.3
	far = 12000.0


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var k := (event as InputEventKey).keycode
		if k == KEY_F:
			set_active(not active)
			get_viewport().set_input_as_handled()
			return
		if active and k >= KEY_0 and k <= KEY_9:
			var idx := 9 if k == KEY_0 else k - KEY_1
			if idx < world.data.settlements.size():
				_fly_to(world.data.settlements[idx])
			return
	if not active:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var rel := (event as InputEventMouseMotion).relative
		_yaw -= rel.x * 0.0025
		_pitch = clampf(_pitch - rel.y * 0.0025, -1.5, 1.4)
	elif event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			speed = minf(speed * 1.25, 800.0)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			speed = maxf(speed / 1.25, 3.0)


func set_active(on: bool) -> void:
	if on == active:
		return
	active = on
	if on:
		if player.horse != null:
			player.dismount()
		var src := rig.get_camera()
		global_transform = src.global_transform
		var f := -global_transform.basis.z
		_yaw = atan2(-f.x, -f.z)
		_pitch = asin(clampf(f.y, -1.0, 1.0))
		current = true
		player.process_mode = Node.PROCESS_MODE_DISABLED
		player.collision_layer = 0
		if player.skin_pivot:
			player.skin_pivot.visible = false
		rig.process_mode = Node.PROCESS_MODE_DISABLED
	else:
		var p := global_position
		player.global_position = Vector3(p.x, world.height_at(p.x, p.z) + 0.3, p.z)
		player.velocity = Vector3.ZERO
		player.collision_layer = AdventureLayers.PLAYER
		player.process_mode = Node.PROCESS_MODE_INHERIT
		if player.skin_pivot:
			player.skin_pivot.visible = true
		rig.process_mode = Node.PROCESS_MODE_INHERIT
		rig.global_position = player.global_position + Vector3.UP * rig.height_offset
		rig.set("_yaw", _yaw)
		rig.get_camera().current = true
		if rig.input_reader:
			rig.input_reader.consume_camera_orbit_delta()
	toggled.emit(on)


func _fly_to(s: Dictionary) -> void:
	var c := Vector3(s.x, world.height_at(s.x, s.z), s.z)
	var back := Vector3(0.6, 0, 0.8).normalized() * (float(s.r) * 1.3 + 60.0)
	global_position = c + back + Vector3.UP * (float(s.r) * 0.45 + 40.0)
	var f := (c - global_position).normalized()
	_yaw = atan2(-f.x, -f.z)
	_pitch = asin(f.y)


func _process(delta: float) -> void:
	if not active:
		return
	rotation = Vector3(_pitch, _yaw, 0.0)
	var dir := Vector3.ZERO
	var b := global_transform.basis
	if Input.is_key_pressed(KEY_W): dir -= b.z
	if Input.is_key_pressed(KEY_S): dir += b.z
	if Input.is_key_pressed(KEY_A): dir -= b.x
	if Input.is_key_pressed(KEY_D): dir += b.x
	if Input.is_key_pressed(KEY_E): dir += Vector3.UP
	if Input.is_key_pressed(KEY_Q): dir -= Vector3.UP
	var sp := speed * (5.0 if Input.is_key_pressed(KEY_SHIFT) else 1.0) * (0.2 if Input.is_key_pressed(KEY_ALT) else 1.0)
	if dir.length_squared() > 0.0:
		global_position += dir.normalized() * sp * delta
	var g := world.height_at(global_position.x, global_position.z)
	global_position.y = clampf(global_position.y, g + 1.2, 2500.0)
	global_position.x = clampf(global_position.x, -world.half + 5.0, world.half - 5.0)
	global_position.z = clampf(global_position.z, -world.half + 5.0, world.half - 5.0)
	# drag the hidden player along so everything streams around the camera
	player.global_position = Vector3(global_position.x, g + 0.2, global_position.z)


## Puts the camera at pos looking at target (used by the --cam / --tour debug arguments).
func look_from(pos: Vector3, target: Vector3) -> void:
	global_position = pos
	var f := (target - pos).normalized()
	_yaw = atan2(-f.x, -f.z)
	_pitch = asin(clampf(f.y, -1.0, 1.0))
	rotation = Vector3(_pitch, _yaw, 0.0)


func status_text() -> String:
	return "FREE CAMERA   speed %d m/s   ·   WASD fly  ·  Q/E down/up  ·  Shift fast  ·  wheel speed  ·  1-9 towns  ·  F drop here" % int(speed)
