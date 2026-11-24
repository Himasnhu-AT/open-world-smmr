extends CanvasLayer
class_name WorldHUD
## Compass with settlement markers, location banner, dialogue subtitles, clock, controls hint and an M map.

var world: WorldData
var camera: ThirdPersonAdventureCamera
var player: Node3D
var sky: SkyAndLight

var _title_font: Font
var _body_font: Font
var _compass: Control
var _banner: Label
var _banner_sub: Label
var _banner_t: float = 0.0
var _line_panel: PanelContainer
var _line_label: RichTextLabel
var _line_t: float = 0.0
var _clock: Label
var _hint: Label
var _map: Control
var _map_marker: Control
var _current_place: String = ""
var _mode: Label
var _purse: Label
var _map_targets: Control
## Set by the world root: the game layer that knows the purse and where the current tasks point.
var game: GameState
const INK := Color(0.93, 0.88, 0.76)
const SHADOW := Color(0, 0, 0, 0.75)


func setup(p_world: WorldData, p_camera: ThirdPersonAdventureCamera, p_player: Node3D, p_sky: SkyAndLight) -> void:
	world = p_world
	camera = p_camera
	player = p_player
	sky = p_sky
	layer = 5
	_title_font = _font("res://assets/iv/fonts/Cinzel.ttf", ["Cinzel", "Trajan Pro", "Palatino", "Georgia", "Times New Roman"])
	_body_font = _font("res://assets/iv/fonts/EBGaramond.ttf", ["EB Garamond", "Palatino", "Georgia", "Times New Roman"])
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_compass = Control.new()
	_compass.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_compass.custom_minimum_size = Vector2(560, 46)
	_compass.position = Vector2(-280, 18)
	_compass.size = Vector2(560, 46)
	_compass.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_compass.draw.connect(_draw_compass)
	root.add_child(_compass)

	_banner = _label(root, _title_font, 54, HORIZONTAL_ALIGNMENT_CENTER)
	_place(_banner, 0.5, 0.0, -500, 120, 1000, 70)
	_banner_sub = _label(root, _body_font, 24, HORIZONTAL_ALIGNMENT_CENTER)
	_place(_banner_sub, 0.5, 0.0, -500, 186, 1000, 36)
	_banner.modulate.a = 0.0
	_banner_sub.modulate.a = 0.0

	_line_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.05, 0.04, 0.72)
	sb.border_color = Color(0.62, 0.5, 0.3, 0.8)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(3)
	sb.content_margin_left = 22; sb.content_margin_right = 22; sb.content_margin_top = 12; sb.content_margin_bottom = 12
	_line_panel.add_theme_stylebox_override("panel", sb)
	_line_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_line_panel.position = Vector2(-380, -210)
	_line_panel.custom_minimum_size = Vector2(760, 0)
	_line_panel.visible = false
	_line_label = RichTextLabel.new()
	_line_label.bbcode_enabled = true
	_line_label.fit_content = true
	_line_label.scroll_active = false
	_line_label.add_theme_font_override("normal_font", _body_font)
	_line_label.add_theme_font_override("bold_font", _title_font)
	_line_label.add_theme_font_size_override("normal_font_size", 24)
	_line_label.add_theme_font_size_override("bold_font_size", 20)
	_line_label.add_theme_color_override("default_color", INK)
	_line_panel.add_child(_line_label)
	root.add_child(_line_panel)

	_clock = _label(root, _title_font, 20, HORIZONTAL_ALIGNMENT_RIGHT)
	_place(_clock, 1.0, 0.0, -260, 24, 230, 30)

	_purse = _label(root, _title_font, 19, HORIZONTAL_ALIGNMENT_RIGHT)
	_place(_purse, 1.0, 0.0, -320, 54, 290, 28)
	_purse.add_theme_color_override("font_color", Color(0.95, 0.82, 0.5))

	_hint = _label(root, _body_font, 19, HORIZONTAL_ALIGNMENT_LEFT)
	_place(_hint, 0.0, 1.0, 26, -64, 1100, 40)
	_hint.text = "WASD move  ·  Shift sprint  ·  Alt walk  ·  E interact / ride  ·  M map  ·  T pass time"
	_hint.modulate.a = 0.8

	_mode = _label(root, _title_font, 17, HORIZONTAL_ALIGNMENT_CENTER)
	_place(_mode, 0.5, 1.0, -700, -70, 1400, 30)
	_mode.add_theme_color_override("font_color", Color(1.0, 0.85, 0.55))
	_hint.text += "  ·  F free camera  ·  Esc menu"
	_build_map(root)


## Anchor a control at (ax, ay) of the screen with an explicit pixel rectangle relative to that anchor.
func _place(c: Control, ax: float, ay: float, x: float, y: float, w: float, h: float) -> void:
	c.anchor_left = ax
	c.anchor_right = ax
	c.anchor_top = ay
	c.anchor_bottom = ay
	c.offset_left = x
	c.offset_right = x + w
	c.offset_top = y
	c.offset_bottom = y + h


func _font(path: String, names: Array) -> Font:
	if ResourceLoader.exists(path):
		return load(path)
	var f := SystemFont.new()
	f.font_names = PackedStringArray(names)
	return f


func _label(parent: Control, font: Font, size: int, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", INK)
	l.add_theme_color_override("font_shadow_color", SHADOW)
	l.add_theme_constant_override("shadow_offset_x", 2)
	l.add_theme_constant_override("shadow_offset_y", 2)
	l.add_theme_constant_override("shadow_outline_size", 6)
	l.horizontal_alignment = align
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l


func _build_map(root: Control) -> void:
	_map = Control.new()
	_map.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map.visible = false
	_map.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_map)
	var dim := ColorRect.new()
	dim.color = Color(0.03, 0.025, 0.02, 0.82)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map.add_child(dim)
	var holder := Control.new()
	holder.name = "Holder"
	holder.set_anchors_preset(Control.PRESET_CENTER)
	holder.size = Vector2(860, 860)
	holder.position = Vector2(-430, -430)
	_map.add_child(holder)
	var tex := TextureRect.new()
	tex.texture = world.map_tex
	tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex.size = Vector2(860, 860)
	tex.modulate = Color(1.0, 0.98, 0.94)
	holder.add_child(tex)
	for s in world.data.settlements:
		var uv := _map_uv(Vector2(s.x, s.z))
		var l := _label(holder, _title_font if s.kind != "village" else _body_font, 22 if s.kind == "city" else 17, HORIZONTAL_ALIGNMENT_CENTER)
		l.text = s.name
		# brown ink on the parchment, with a pale halo so names stay readable over woods and fields
		l.add_theme_color_override("font_color", Color(0.24, 0.13, 0.07))
		l.add_theme_color_override("font_shadow_color", Color(0.95, 0.9, 0.76, 0.9))
		l.add_theme_constant_override("shadow_offset_x", 0)
		l.add_theme_constant_override("shadow_offset_y", 0)
		l.size = Vector2(240, 30)
		l.position = uv * 860.0 - Vector2(120, 34)
	_map_marker = Control.new()
	_map_marker.size = Vector2(1, 1)
	_map_marker.draw.connect(func():
		_map_marker.draw_colored_polygon(PackedVector2Array([Vector2(0, -13), Vector2(8, 9), Vector2(0, 4), Vector2(-8, 9)]), Color(0.9, 0.15, 0.1))
		_map_marker.draw_polyline(PackedVector2Array([Vector2(0, -13), Vector2(8, 9), Vector2(0, 4), Vector2(-8, 9), Vector2(0, -13)]), Color(1, 0.95, 0.8), 1.5))
	holder.add_child(_map_marker)
	var title := _label(_map, _title_font, 34, HORIZONTAL_ALIGNMENT_CENTER)
	_place(title, 0.5, 0.0, -600, 26, 1200, 50)
	title.text = "A Survey of the Margraviate of Ironvale  ·  Anno 1743"


func _map_uv(p: Vector2) -> Vector2:
	return (p + Vector2(world.half, world.half)) / (world.half * 2.0)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M:
		_map.visible = not _map.visible


func refresh_purse() -> void:
	if game and _purse:
		_purse.text = "%d thalers" % game.thalers


func set_mode_hint(text: String) -> void:
	_mode.text = text
	_hint.visible = text == ""


func say(speaker: String, line: String) -> void:
	_line_label.text = "[b]%s[/b]\n%s" % [speaker.to_upper(), line]
	_line_panel.visible = true
	_line_panel.modulate.a = 1.0
	_line_t = 6.0


func show_place(title: String, subtitle: String) -> void:
	_banner.text = title
	_banner_sub.text = subtitle
	_banner_t = 5.0


func _process(delta: float) -> void:
	if player == null:
		return
	_compass.queue_redraw()
	if _banner_t > 0.0:
		_banner_t -= delta
		var a := clampf(minf(5.0 - _banner_t, _banner_t) / 0.8, 0.0, 1.0)
		_banner.modulate.a = a
		_banner_sub.modulate.a = a * 0.9
	if _line_t > 0.0:
		_line_t -= delta
		_line_panel.modulate.a = clampf(_line_t / 0.6, 0.0, 1.0)
		if _line_t <= 0.0:
			_line_panel.visible = false
	if sky:
		var hours := int(sky.time_of_day)
		var mins := int((sky.time_of_day - hours) * 60.0)
		_clock.text = "%02d:%02d" % [hours, mins]
	var s := world.settlement_near(player.global_position, 10.0)
	var place: String = s.get("id", "")
	if place != _current_place:
		_current_place = place
		if not s.is_empty():
			var kinds := {"city": "Free Imperial City", "town": "Market Town", "village": "Village", "castle": "Seat of the Margrave"}
			show_place(s.name, kinds.get(s.kind, ""))
	if _map.visible:
		if _map_targets == null:
			_map_targets = Control.new()
			_map_targets.mouse_filter = Control.MOUSE_FILTER_IGNORE
			(_map.get_node("Holder") as Control).add_child(_map_targets)
			_map_targets.draw.connect(_draw_map_targets)
		_map_targets.queue_redraw()
		var holder := _map.get_node("Holder") as Control
		_map_marker.position = _map_uv(Vector2(player.global_position.x, player.global_position.z)) * holder.size
		_map_marker.rotation = PI - (camera.rotation.y if camera else 0.0)
		_map_marker.queue_redraw()


func _draw_map_targets() -> void:
	if game == null:
		return
	var holder := _map.get_node("Holder") as Control
	for t in game.targets():
		var p := _map_uv(t.pos) * holder.size
		var col := Color(1.0, 0.82, 0.3) if t.main else Color(0.55, 0.75, 1.0)
		_map_targets.draw_arc(p, 16.0, 0.0, TAU, 32, col, 3.0)
		_map_targets.draw_arc(p, 22.0, 0.0, TAU, 32, Color(0, 0, 0, 0.6), 1.5)


func _draw_compass() -> void:
	var w := _compass.size.x
	_compass.draw_rect(Rect2(0, 10, w, 26), Color(0.05, 0.04, 0.03, 0.45))
	_compass.draw_line(Vector2(0, 36), Vector2(w, 36), Color(0.75, 0.62, 0.4, 0.8), 1.0)
	if camera == null:
		return
	var fwd := camera.get_flat_forward()
	var heading := atan2(fwd.x, -fwd.z)   # 0 = north (-Z)
	var fov := deg_to_rad(110.0)
	var marks := {"N": 0.0, "NE": PI * 0.25, "E": PI * 0.5, "SE": PI * 0.75, "S": PI, "SW": -PI * 0.75, "W": -PI * 0.5, "NW": -PI * 0.25}
	for k in marks:
		var d := wrapf(marks[k] - heading, -PI, PI)
		if absf(d) < fov * 0.5:
			var x := w * 0.5 + d / (fov * 0.5) * w * 0.5
			var big: bool = k.length() == 1
			var fs := 20 if big else 14
			_compass.draw_string(_title_font, Vector2(x - 20, 31), k, HORIZONTAL_ALIGNMENT_CENTER, 40, fs, INK if big else Color(INK, 0.7))
	var pp := player.global_position
	var marks_list := []
	for s in world.data.settlements:
		var to := Vector2(s.x - pp.x, s.z - pp.z)
		var dist := to.length()
		if dist < 40.0 or dist > 2600.0:
			continue
		var d := wrapf(atan2(to.x, -to.y) - heading, -PI, PI)
		if absf(d) < fov * 0.5:
			marks_list.append([dist, w * 0.5 + d / (fov * 0.5) * w * 0.5, s.name])
	marks_list.sort_custom(func(a, b): return a[0] < b[0])
	var used := []
	for i in range(marks_list.size()):
		var x: float = marks_list[i][1]
		_compass.draw_colored_polygon(PackedVector2Array([Vector2(x, 40), Vector2(x - 5, 47), Vector2(x + 5, 47)]), Color(0.85, 0.65, 0.3))
		var free := true
		for u in used:
			if absf(u - x) < 130.0:
				free = false
		if free and used.size() < 3:
			used.append(x)
			_compass.draw_string(_body_font, Vector2(x - 80, 64), "%s  %dm" % [marks_list[i][2], int(marks_list[i][0])], HORIZONTAL_ALIGNMENT_CENTER, 160, 14, Color(INK, 0.85))
	# task and errand markers: a filled diamond above the bar, with the distance
	if game:
		for t in game.targets():
			var to_t: Vector2 = (t.pos as Vector2) - Vector2(pp.x, pp.z)
			var d_t := wrapf(atan2(to_t.x, -to_t.y) - heading, -PI, PI)
			var x_t := w * 0.5 + clampf(d_t / (fov * 0.5), -1.0, 1.0) * w * 0.5
			var col := Color(1.0, 0.82, 0.3) if t.main else Color(0.7, 0.85, 1.0)
			_compass.draw_colored_polygon(PackedVector2Array([Vector2(x_t, 0), Vector2(x_t + 7, 8), Vector2(x_t, 16), Vector2(x_t - 7, 8)]), col)
			_compass.draw_string(_body_font, Vector2(x_t - 60, -4), "%dm" % int(to_t.length()), HORIZONTAL_ALIGNMENT_CENTER, 120, 13, col)
	_compass.draw_line(Vector2(w * 0.5, 8), Vector2(w * 0.5, 38), Color(0.9, 0.3, 0.2), 2.0)
