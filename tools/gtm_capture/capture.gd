extends SceneTree
## Footage capture driver for the Ironvale go-to-market videos. Run through tools/gtm_capture/record.sh,
## which renders offscreen with Movie Maker (1920x1080, 60 fps) and removes its temporary override.cfg.
## It loads the game (or the template scene), waits for the loading screen to finish, then plays a plan:
## a JSON file of shots, each a list of small operations (place the player, ride a road with the real
## input actions, fly the free camera along a path, press keys, toggle fx). Every shot writes start and
## end frame numbers to <dest>/cues.json so the raw movie can be cut into clips.
## Arguments after "--": plan=<abs path to plan.json> dest=<abs output dir> [max_s=<watchdog seconds>]
## plus the game's own dev arguments (--nosave is always passed by record.sh).
## The output folder argument is not called "out": under --summer-offscreen Summer reads a user argument
## of that name as a probe's results folder.

const KEYS := {"T": KEY_T, "M": KEY_M, "F": KEY_F, "N": KEY_N, "Alt": KEY_ALT, "Escape": KEY_ESCAPE, "Shift": KEY_SHIFT}

var opts := {"plan": "", "dest": "", "max_s": "560"}
var plan: Dictionary = {}
var W
var cues: Array = []
var marks: Array = []
var _frame0 := 0
var _t0 := 0
var _keep: KeepDrawing
var _cine: Camera3D
var _cine_gen := 0
var _aborted := false
var _iron := true
var _shot := ""
var _talked: Array = []


## Movie Maker writes a frame per main-loop iteration even when macOS skipped drawing a covered window;
## this draws those frames so the footage never freezes.
class KeepDrawing extends Node:
	var forced := 0
	var _drawn := -1

	func _init() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		process_priority = 1 << 30

	func _process(delta: float) -> void:
		var drawn := Engine.get_frames_drawn()
		if drawn == _drawn:
			RenderingServer.force_draw(false, delta)
			forced += 1
		_drawn = drawn


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--"):
			continue
		var kv := arg.split("=", true, 1)
		if kv.size() == 2:
			opts[kv[0]] = kv[1]
	_t0 = Time.get_ticks_msec()
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(opts["plan"]))
	if typeof(parsed) != TYPE_DICTIONARY:
		printerr("GTM bad plan: %s" % opts["plan"])
		quit(2)
		return
	plan = parsed
	DirAccess.make_dir_recursive_absolute(opts["dest"])
	_frame0 = Engine.get_process_frames()
	_keep = KeepDrawing.new()
	root.add_child(_keep)
	process_frame.connect(_guard)
	var scene_path: String = plan.get("scene", "res://scenes/ironvale.tscn")
	_iron = scene_path.ends_with("ironvale.tscn")
	W = (load(scene_path) as PackedScene).instantiate()
	root.add_child(W)
	current_scene = W
	_run.call_deferred()


## Keeps the mouse free (the hidden window must never capture the real cursor) and enforces the time limit.
func _guard() -> void:
	if Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if not _aborted and Time.get_ticks_msec() - _t0 > int(opts["max_s"]) * 1000:
		_aborted = true
		print("GTM WATCHDOG abort at frame %d" % _f())
		_finish()


func _run() -> void:
	if _iron:
		var ok: bool = await _wait_loaded()
		if not ok:
			print("GTM load timeout")
			_aborted = true
			_finish()
			return
		W.npcs.said.connect(func(sp: String, line: String) -> void: _mark("said: %s: %s" % [sp, line]))
		W.game.notify.connect(func(t: String, s: String) -> void: _mark("banner: %s | %s" % [t, s]))
	else:
		await _frames(int(plan.get("boot_frames", 180)))
	_cue("loaded")
	for shot: Dictionary in plan.get("shots", []):
		_shot = shot.get("name", "shot")
		print("GTM SHOT %s at frame %d" % [_shot, _f()])
		for op: Dictionary in shot.get("ops", []):
			if _aborted:
				return
			if op.get("bg", false):
				_do(op)
			else:
				await _do(op)
	_finish()


func _wait_loaded() -> bool:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < 300000:
		var pm: Variant = W.get("pause_menu")
		if pm != null and pm.enabled and not is_instance_valid(W.get("loading")):
			await _frames(20)
			return true
		await process_frame
	return false


func _finish() -> void:
	var f := FileAccess.open("%s/cues.json" % opts["dest"], FileAccess.WRITE)
	f.store_string(JSON.stringify({"cues": cues, "marks": marks, "frames": _f(), "forced": _keep.forced, "aborted": _aborted}, "  "))
	f.close()
	print("GTM DONE frames=%d forced=%d aborted=%s" % [_f(), _keep.forced, _aborted])
	quit()


func _f() -> int:
	return Engine.get_process_frames() - _frame0


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _cue(cue_name: String) -> void:
	cues.append({"name": cue_name, "frame": _f()})
	print("GTM CUE %d %s" % [_f(), cue_name])


func _mark(label: String) -> void:
	marks.append({"shot": _shot, "label": label, "frame": _f()})
	print("GTM MARK %d %s %s" % [_f(), _shot, label])


func _do(op: Dictionary) -> void:
	match String(op.get("op", "")):
		"wait":
			await _frames(int(float(op.get("s", 1.0)) * 60.0))
		"rec":
			_cue(_shot + ":start")
		"end":
			_cue(_shot + ":end")
		"mark":
			_mark(String(op.get("label", "")))
		"tod":
			W.sky.time_of_day = float(op.h)
			W.sky.paused = bool(op.get("paused", true))
		"hud":
			W.hud.visible = bool(op.get("adv", false))
			W.whud.visible = bool(op.get("world", false))
		"fx":
			W.set("fx", String(op.v))
		"set":
			_set_path(String(op.path), op.value)
		"nset":
			W.get_node(String(op.node)).set(String(op.prop), op.value)
		"freecam":
			W.free_cam.set_active(bool(op.get("on", true)))
		"place":
			_place(op)
		"mount":
			_mount()
		"settle":
			await _settle(int(op.get("max", 900)), int(op.get("extra", 30)))
		"cam":
			await _cam_path(op)
		"move":
			await _move(op)
		"goto_npc":
			await _goto_npc(op)
		"goto_horse":
			await _goto_horse(op)
		"interact":
			await _action_tap("interact")
		"press":
			Input.action_press(StringName(String(op.action)))
		"release":
			Input.action_release(StringName(String(op.action)))
		"key":
			_key(String(op.code), bool(op.get("down", true)))
		"tap":
			await _tap(String(op.code))
		"click":
			await _click(op)
		"still":
			await _still(String(op.file))
		"cine":
			await _cine_run(op)
		"cine_off":
			_cine_off()
		"rig":
			await _rig(op)
		"tod_sweep":
			await _tod_sweep(op)
		"scale3d":
			root.scaling_3d_scale = float(op.v)
		"tmpl_move":
			await _tmpl_move(op)
		"animal_shot":
			await _animal_shot(op)
		"info":
			_info()
		_:
			print("GTM unknown op %s" % op)


func _set_path(path: String, value: Variant) -> void:
	var parts := path.split(".")
	var obj: Variant = W
	for i in parts.size() - 1:
		obj = obj.get(parts[i])
	obj.set(parts[parts.size() - 1], value)


## [x, h, z] with h metres above the ground (or the sea), or absolute when abs is set.
func _pt(a: Array, absolute: bool = false) -> Vector3:
	var x := float(a[0])
	var z := float(a[2])
	if absolute:
		return Vector3(x, float(a[1]), z)
	return Vector3(x, maxf(W.world.height_at(x, z), W.world.water) + float(a[1]), z)


func _spline(pts: Array, u: float) -> Vector3:
	var n := pts.size()
	if n == 1:
		return pts[0]
	var f := clampf(u, 0.0, 1.0) * (n - 1)
	var i := mini(int(f), n - 2)
	var t := f - i
	var p0: Vector3 = pts[maxi(i - 1, 0)]
	var p1: Vector3 = pts[i]
	var p2: Vector3 = pts[i + 1]
	var p3: Vector3 = pts[mini(i + 2, n - 1)]
	return p1.cubic_interpolate(p2, p0, p3, t)


func _ease(op: Dictionary, u: float) -> float:
	match String(op.get("ease", "linear")):
		"inout":
			return u * u * u * (u * (u * 6.0 - 15.0) + 10.0)
		"out":
			return 1.0 - pow(1.0 - u, 2.0)
		"in":
			return u * u
	return u


## Free camera along a path of keys [{p: [x, h, z], l: [x, h, z]}]; dur 0 just puts it at the first key.
func _cam_path(op: Dictionary) -> void:
	var fc = W.free_cam
	if not fc.active:
		fc.set_active(true)
	var absolute := bool(op.get("abs", false))
	var pos_pts: Array = []
	var look_pts: Array = []
	for k: Dictionary in op.keys:
		pos_pts.append(_pt(k.p, absolute))
		look_pts.append(_pt(k.l, absolute))
	var fov: Array = op.get("fov", [72.0, 72.0])
	fc.fov = float(fov[0])
	var n := int(float(op.get("dur", 0.0)) * 60.0)
	if n <= 0:
		fc.look_from(pos_pts[0], look_pts[0])
		await process_frame
		return
	for i in n:
		var u := _ease(op, float(i) / maxf(n - 1, 1))
		fc.look_from(_spline(pos_pts, u), _spline(look_pts, u))
		fc.fov = lerpf(float(fov[0]), float(fov[1]), u)
		if op.has("tod"):
			W.sky.time_of_day = fposmod(lerpf(float(op.tod[0]), float(op.tod[1]), float(i) / maxf(n - 1, 1)), 24.0)
		await process_frame


func _place(op: Dictionary) -> void:
	var pl = W.player
	if W.free_cam.active:
		W.free_cam.set_active(false)
	if pl.horse != null:
		pl.dismount()
	var x := float(op.x)
	var z := float(op.z)
	pl.global_position = Vector3(x, W.world.height_at(x, z) + 0.6, z)
	pl.velocity = Vector3.ZERO
	if op.has("face"):
		var d := Vector2(float(op.face[0]) - x, float(op.face[1]) - z)
		W.cam_rig.set("_yaw", atan2(-d.x, -d.y))
		pl.set("_last_facing", Vector3(d.x, 0.0, d.y).normalized())
	if op.has("pitch"):
		W.cam_rig.set("_pitch", deg_to_rad(float(op.pitch)))
	W.cam_rig.global_position = pl.global_position + Vector3.UP * 1.6


## What the game's own --mount argument does: the nearest horse is brought to the player, who starts in the saddle.
func _mount() -> void:
	var pl = W.player
	var nearest: Node3D = null
	for h: Node3D in W.get_node("Horses").get_children():
		if nearest == null or h.global_position.distance_to(pl.global_position) < nearest.global_position.distance_to(pl.global_position):
			nearest = h
	nearest.global_position = pl.global_position + Vector3(0, 0.3, 0)
	nearest.set("_yaw", float(W.cam_rig.get("_yaw")) + PI)
	nearest.rotation.y = float(nearest.get("_yaw"))
	pl.set("_mount_cooldown", 0.0)
	pl.mount(nearest)


func _pending() -> int:
	return int(W.get_node("Settlements").pending()) + int(W.get_node("Vegetation").pending()) + int(W.npcs.pending()) + int(W.animals.pending())


func _settle(max_frames: int, extra: int) -> void:
	var calm := 0
	var i := 0
	while i < max_frames:
		calm = calm + 1 if _pending() == 0 else 0
		if calm >= 30:
			break
		i += 1
		await process_frame
	print("GTM settle %d frames pending=%d" % [i, _pending()])
	await _frames(extra)


func _who() -> Node3D:
	var pl = W.player
	return pl.horse if pl.horse != null else pl


## Steers the player or the ridden horse along a path [[x, z], ...] with the real input actions: forward held,
## the camera yaw turned toward a point ahead on the path (movement is camera-relative).
func _move(op: Dictionary) -> void:
	var pts: Array = op.path
	var gait := String(op.get("gait", "jog"))
	var look := float(op.get("lookahead", 8.0))
	var turn := float(op.get("turn", 3.0))
	var n := int(float(op.dur) * 60.0)
	var idx := 0
	var here := Vector2(_who().global_position.x, _who().global_position.z)
	var nearest_d := INF
	for k in pts.size():
		var dk := here.distance_to(Vector2(float(pts[k][0]), float(pts[k][1])))
		if dk < nearest_d:
			nearest_d = dk
			idx = k
	Input.action_press(&"move_forward")
	if gait == "sprint" or gait == "gallop":
		Input.action_press(&"sprint")
	else:
		Input.action_release(&"sprint")
	_key("Alt", gait == "walk")
	for i in n:
		var who := _who()
		var p := Vector2(who.global_position.x, who.global_position.z)
		while idx < pts.size() - 1 and p.distance_to(Vector2(float(pts[idx][0]), float(pts[idx][1]))) < look:
			idx += 1
		var d := Vector2(float(pts[idx][0]), float(pts[idx][1])) - p
		if idx == pts.size() - 1 and d.length() < 2.5:
			print("GTM move reached end at frame %d (%d of %d)" % [_f(), i, n])
			break
		var cur := float(W.cam_rig.get("_yaw"))
		W.cam_rig.set("_yaw", lerp_angle(cur, atan2(-d.x, -d.y), 1.0 - exp(-turn / 60.0)))
		if op.has("pitch"):
			W.cam_rig.set("_pitch", deg_to_rad(lerpf(float(op.pitch[0]), float(op.pitch[1]), float(i) / maxf(n - 1, 1))))
		await process_frame
	if not op.get("keep", false):
		Input.action_release(&"move_forward")
		Input.action_release(&"sprint")
		_key("Alt", false)


func _walk_to(target: Node3D, stop: float, gait: String, max_s: float) -> void:
	var pl = W.player
	Input.action_press(&"move_forward")
	_key("Alt", gait == "walk")
	for i in int(max_s * 60.0):
		var d3: Vector3 = target.global_position - pl.global_position
		var d := Vector2(d3.x, d3.z)
		if d.length() < stop:
			break
		W.cam_rig.set("_yaw", lerp_angle(float(W.cam_rig.get("_yaw")), atan2(-d.x, -d.y), 1.0 - exp(-4.0 / 60.0)))
		await process_frame
	Input.action_release(&"move_forward")
	_key("Alt", false)


func _goto_npc(op: Dictionary) -> void:
	var pl = W.player
	var best: Node3D = null
	var bd := INF
	for v: Node in W.npcs.get_children():
		if not v.has_method("on_interacted_by") or not (v as Node3D).visible or _talked.has(v):
			continue
		if op.has("role") and String(v.get("role")) != String(op.role):
			continue
		var d: float = (v as Node3D).global_position.distance_to(pl.global_position)
		if d < bd:
			bd = d
			best = v
	if best == null:
		print("GTM no npc found")
		return
	_talked.append(best)
	_mark("npc: %s (%s) %.1f m away" % [best.get("display_name"), best.get("role"), bd])
	await _walk_to(best, float(op.get("stop", 2.0)), String(op.get("gait", "jog")), float(op.get("max_s", 25.0)))
	await _frames(int(float(op.get("pause", 0.6)) * 60.0))


func _goto_horse(op: Dictionary) -> void:
	var pl = W.player
	var nearest: Node3D = null
	for h: Node3D in W.get_node("Horses").get_children():
		if nearest == null or h.global_position.distance_to(pl.global_position) < nearest.global_position.distance_to(pl.global_position):
			nearest = h
	_mark("horse %.1f m away" % nearest.global_position.distance_to(pl.global_position))
	await _walk_to(nearest, float(op.get("stop", 2.4)), String(op.get("gait", "jog")), float(op.get("max_s", 25.0)))
	await _frames(int(float(op.get("pause", 0.6)) * 60.0))


func _action_tap(action: String) -> void:
	Input.action_press(StringName(action))
	await physics_frame
	await physics_frame
	Input.action_release(StringName(action))
	await process_frame


func _key(key_name: String, down: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = KEYS[key_name]
	ev.physical_keycode = KEYS[key_name]
	ev.pressed = down
	Input.parse_input_event(ev)


func _tap(key_name: String) -> void:
	_key(key_name, true)
	await _frames(2)
	_key(key_name, false)
	await _frames(1)


## A real mouse click on a pause-menu button, found by its text (the hover shows for a moment first).
func _click(op: Dictionary) -> void:
	var btn: Button = null
	for b: Node in W.pause_menu.find_children("*", "Button", true, false):
		if (b as Button).text == String(op.text) and (b as Button).is_visible_in_tree():
			btn = b
			break
	if btn == null:
		print("GTM no button %s" % op.text)
		return
	var c := btn.get_global_rect().get_center()
	var mm := InputEventMouseMotion.new()
	mm.position = c
	mm.global_position = c
	Input.parse_input_event(mm)
	await _frames(int(float(op.get("hover", 0.5)) * 60.0))
	for down: bool in [true, false]:
		var mb := InputEventMouseButton.new()
		mb.button_index = MOUSE_BUTTON_LEFT
		mb.pressed = down
		mb.position = c
		mb.global_position = c
		Input.parse_input_event(mb)
		await _frames(3)
	_mark("clicked %s" % op.text)


func _still(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	if path.ends_with(".png"):
		img.save_png(path)
	else:
		img.save_jpg(path, 0.9)
	print("GTM still %s %dx%d frame %d" % [path, img.get_width(), img.get_height(), _f()])


## A camera of the capture's own for shots the game's cameras cannot frame: "track" rides beside the
## player or horse (offsets are [right, up, back] metres in the mover's frame), "fixed" stands at a world
## point and turns to follow.
func _cine_run(op: Dictionary) -> void:
	_cine_gen += 1
	var gen := _cine_gen
	if _cine == null:
		_cine = Camera3D.new()
		_cine.near = 0.15
		_cine.far = 12000.0
		root.add_child(_cine)
	var fov: Array = op.get("fov", [55.0, 55.0])
	_cine.fov = float(fov[0])
	_cine.current = true
	var n := int(float(op.dur) * 60.0)
	var mode := String(op.get("mode", "track"))
	var a: Array = op.get("from", [2.5, 1.2, 4.0])
	var b: Array = op.get("to", a)
	var la: Array = op.get("look", [0.0, 1.3, 0.0])
	var fixed := Vector3.ZERO
	if mode == "fixed":
		fixed = _pt(op.pos)
	var fwd_s := Vector3.ZERO
	var pl = W.player
	for i in n:
		if gen != _cine_gen:
			return
		var who := _who()
		var tp := who.global_position
		var fwd: Vector3
		if pl.horse != null:
			var y := float(who.get("_yaw"))
			fwd = Vector3(sin(y), 0.0, cos(y))
		else:
			fwd = (pl.get("_last_facing") as Vector3).normalized()
		if fwd_s == Vector3.ZERO:
			fwd_s = fwd
		fwd_s = fwd_s.lerp(fwd, 0.04).normalized()
		var right := fwd_s.cross(Vector3.UP).normalized()
		var target := tp + right * float(la[0]) + Vector3.UP * float(la[1]) + fwd_s * float(la[2])
		var u := float(i) / maxf(n - 1, 1)
		var pos := fixed
		if mode != "fixed":
			var o := Vector3(float(a[0]), float(a[1]), float(a[2])).lerp(Vector3(float(b[0]), float(b[1]), float(b[2])), u * u * (3.0 - 2.0 * u))
			pos = tp + right * o.x + Vector3.UP * o.y - fwd_s * o.z
			pos.y = maxf(pos.y, W.world.height_at(pos.x, pos.z) + 0.35)
		_cine.global_position = pos
		_cine.look_at(target, Vector3.UP)
		_cine.fov = lerpf(float(fov[0]), float(fov[1]), u)
		await process_frame
	if gen == _cine_gen and not op.get("hold", false):
		_cine_off()


func _cine_off() -> void:
	_cine_gen += 1
	if _cine:
		_cine.current = false
	if W.free_cam.active:
		W.free_cam.current = true
	else:
		W.cam_rig.get_camera().current = true


## The animal of a kind ("cow", "sheep", "deer", "stag", "hen", "goose") nearest to a point, with its neighbours.
func _animal_group(kind: String, around: Vector2) -> Array:
	var act: Dictionary = W.animals.get("_active")
	var best: Dictionary = {}
	var bd := INF
	for idx in act:
		var a: Dictionary = act[idx]
		if not String(a.def.m).contains(kind):
			continue
		var d: float = (a.pos as Vector2).distance_to(around)
		if d < bd:
			bd = d
			best = a
	var out: Array = []
	if best.is_empty():
		return out
	for idx in act:
		var a: Dictionary = act[idx]
		if String(a.def.m).contains(kind) and (a.pos as Vector2).distance_to(best.pos as Vector2) < 30.0:
			out.append(a)
	return out


## Free camera on a group of animals: it stands az degrees round from them (0 = south, 90 = east) at
## [distance, height], optionally closing in over dur seconds, and turns to follow the group's centre.
func _animal_shot(op: Dictionary) -> void:
	var fc = W.free_cam
	if not fc.active:
		fc.set_active(true)
	var group := _animal_group(String(op.kind), Vector2(float(op.around[0]), float(op.around[1])))
	if group.is_empty():
		print("GTM no animals of kind %s" % op.kind)
		return
	_mark("animals: %d %s near %s" % [group.size(), op.kind, str((group[0].pos as Vector2).snapped(Vector2.ONE))])
	var az := deg_to_rad(float(op.get("az", 0.0)))
	var a: Array = op.get("from", [30.0, 3.0])
	var b: Array = op.get("to", a)
	var fov: Array = op.get("fov", [45.0, 45.0])
	var n := maxi(int(float(op.get("dur", 0.0)) * 60.0), 1)
	var anchor := Vector3.ZERO
	var look := Vector3.ZERO
	for i in n:
		var c2 := Vector2.ZERO
		for g: Dictionary in group:
			c2 += g.pos as Vector2
		c2 /= float(group.size())
		var c := Vector3(c2.x, W.world.height_at(c2.x, c2.y) + float(op.get("look_h", 0.9)), c2.y)
		if i == 0:
			anchor = c
			look = c
		look = look.lerp(c, 0.06)
		var u := float(i) / maxf(n - 1, 1)
		var dist := lerpf(float(a[0]), float(b[0]), u)
		var px := anchor.x + sin(az) * dist
		var pz := anchor.z + cos(az) * dist
		fc.look_from(Vector3(px, W.world.height_at(px, pz) + lerpf(float(a[1]), float(b[1]), u), pz), look)
		fc.fov = lerpf(float(fov[0]), float(fov[1]), u)
		await process_frame


## Turns the third-person camera: dyaw degrees over dur seconds, and optionally the pitch from/to (degrees).
func _rig(op: Dictionary) -> void:
	var n := int(float(op.dur) * 60.0)
	var y0 := float(W.cam_rig.get("_yaw"))
	for i in n:
		var u := float(i) / maxf(n - 1, 1)
		u = u * u * (3.0 - 2.0 * u)
		if op.has("dyaw"):
			W.cam_rig.set("_yaw", y0 + deg_to_rad(float(op.dyaw)) * u)
		if op.has("pitch"):
			W.cam_rig.set("_pitch", deg_to_rad(lerpf(float(op.pitch[0]), float(op.pitch[1]), u)))
		await process_frame


func _tod_sweep(op: Dictionary) -> void:
	var n := int(float(op.dur) * 60.0)
	W.sky.paused = true
	for i in n:
		W.sky.time_of_day = fposmod(lerpf(float(op.from), float(op.to), float(i) / maxf(n - 1, 1)), 24.0)
		await process_frame


## The template scene (scenes/main.tscn): forward held, the camera rig turned at a steady rate.
func _tmpl_move(op: Dictionary) -> void:
	var rig: Node = W.get_node("CameraRig")
	if op.get("forward", true):
		Input.action_press(&"move_forward")
	if op.get("sprint", false):
		Input.action_press(&"sprint")
	var n := int(float(op.dur) * 60.0)
	for i in n:
		rig.set("_yaw", float(rig.get("_yaw")) + deg_to_rad(float(op.get("yaw_rate", 0.0))) / 60.0)
		if op.has("pitch"):
			rig.set("_pitch", deg_to_rad(lerpf(float(op.pitch[0]), float(op.pitch[1]), float(i) / maxf(n - 1, 1))))
		await process_frame
	Input.action_release(&"move_forward")
	Input.action_release(&"sprint")


func _info() -> void:
	var vp := root
	print("GTM INFO size=%s scale=%.2f fps=%d draws=%d prims=%dk vram=%dMB tod=%.2f player=%s stage=%s thalers=%s" % [
		vp.size, vp.scaling_3d_scale, Engine.get_frames_per_second(),
		Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000.0),
		int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0),
		W.sky.time_of_day if _iron else -1.0,
		str(W.player.global_position.snapped(Vector3.ONE)) if _iron else "-",
		str(W.game.stage) if _iron else "-", str(W.game.thalers) if _iron else "-"])
