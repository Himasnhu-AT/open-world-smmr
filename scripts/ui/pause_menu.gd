extends CanvasLayer
class_name PauseMenu
## Esc opens it and pauses the world. Resume, Journal (task, errands, places, log), Save, Settings
## (mouse, volume, render scale, shadows, fullscreen), New Game, Quit.

const INK := Color(0.93, 0.88, 0.76)
const GOLD := Color(0.80, 0.64, 0.34)

var game: GameState
var enabled: bool = false
var _root: Control
var _pages: Dictionary = {}
var _journal_text: RichTextLabel
var _status: Label
var _title_font: Font
var _body_font: Font


func setup(p_game: GameState) -> void:
	game = p_game
	layer = 60
	process_mode = Node.PROCESS_MODE_ALWAYS
	_title_font = _font(["Cinzel", "Trajan Pro", "Palatino", "Georgia", "Times New Roman"], "res://assets/iv/fonts/Cinzel.ttf")
	_body_font = _font(["EB Garamond", "Palatino", "Georgia", "Times New Roman"], "res://assets/iv/fonts/EBGaramond.ttf")
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.visible = false
	add_child(_root)
	var dim := ColorRect.new()
	dim.color = Color(0.03, 0.025, 0.02, 0.78)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.09, 0.075, 0.06, 0.96)
	sb.border_color = Color(0.55, 0.45, 0.28)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.set_content_margin_all(34)
	panel.add_theme_stylebox_override("panel", sb)
	panel.custom_minimum_size = Vector2(620, 0)
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 14)
	panel.add_child(column)
	column.add_child(_label("IRONVALE", _title_font, 54, Color(0.93, 0.86, 0.68)))
	column.add_child(_label("Anno 1743", _body_font, 22, Color(0.75, 0.69, 0.56)))
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 8)
	column.add_child(gap)
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(552, 400)
	column.add_child(holder)
	_status = _label("", _body_font, 19, GOLD)
	column.add_child(_status)
	_pages["main"] = _build_main()
	_pages["journal"] = _build_journal()
	_pages["settings"] = _build_settings()
	for key in _pages:
		var page: Control = _pages[key]
		page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		holder.add_child(page)
	_show("main")


func _font(names: Array, path: String) -> Font:
	if ResourceLoader.exists(path):
		return load(path)
	var f := SystemFont.new()
	f.font_names = PackedStringArray(names)
	return f


func _label(text: String, font: Font, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _button(text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 46)
	b.add_theme_font_override("font", _title_font)
	b.add_theme_font_size_override("font_size", 21)
	b.add_theme_color_override("font_color", INK)
	b.add_theme_color_override("font_hover_color", Color(1.0, 0.92, 0.7))
	for state in ["normal", "hover", "pressed", "focus"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.16, 0.13, 0.10) if state == "normal" else Color(0.26, 0.21, 0.14)
		sb.border_color = Color(0.5, 0.41, 0.26) if state == "normal" else GOLD
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(3)
		b.add_theme_stylebox_override(state, sb)
	b.pressed.connect(action)
	return b


func _build_main() -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	v.add_child(_button("Resume", close))
	v.add_child(_button("Journal", func(): _show("journal")))
	v.add_child(_button("Save Game", func(): _status.text = "Game saved." if game.save_game() else "Could not save."))
	v.add_child(_button("Settings", func(): _show("settings")))
	v.add_child(_button("New Game", _new_game))
	v.add_child(_button("Quit", _quit))
	return v


func _build_journal() -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	_journal_text = RichTextLabel.new()
	_journal_text.bbcode_enabled = true
	_journal_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_journal_text.add_theme_font_override("normal_font", _body_font)
	_journal_text.add_theme_font_override("bold_font", _title_font)
	_journal_text.add_theme_font_size_override("normal_font_size", 20)
	_journal_text.add_theme_font_size_override("bold_font_size", 19)
	_journal_text.add_theme_color_override("default_color", INK)
	v.add_child(_journal_text)
	v.add_child(_button("Back", func(): _show("main")))
	return v


func _slider(v: VBoxContainer, text: String, key: String, lo: float, hi: float, step: float) -> void:
	var row := HBoxContainer.new()
	var l := _label(text, _body_font, 20, INK)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	l.custom_minimum_size = Vector2(230, 0)
	row.add_child(l)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = float(game.settings[key])
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size = Vector2(0, 30)
	s.value_changed.connect(func(val: float):
		game.settings[key] = val
		game.apply_settings())
	row.add_child(s)
	v.add_child(row)


func _toggle(v: VBoxContainer, text: String, key: String) -> void:
	var c := CheckButton.new()
	c.text = text
	c.button_pressed = bool(game.settings[key])
	c.add_theme_font_override("font", _body_font)
	c.add_theme_font_size_override("font_size", 20)
	c.add_theme_color_override("font_color", INK)
	c.toggled.connect(func(on: bool):
		game.settings[key] = on
		game.apply_settings())
	v.add_child(c)


func _build_settings() -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	_slider(v, "Mouse sensitivity", "mouse", 0.08, 0.8, 0.01)
	_slider(v, "Master volume", "master", 0.0, 1.0, 0.01)
	_slider(v, "Music volume", "music", 0.0, 1.0, 0.01)
	_slider(v, "Render scale", "render_scale", 0.5, 1.0, 0.05)
	_toggle(v, "Shadows", "shadows")
	_toggle(v, "Fullscreen", "fullscreen")
	var fill := Control.new()
	fill.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(fill)
	v.add_child(_button("Back", func():
		game.save_settings()
		_show("main")))
	return v


func _show(page_name: String) -> void:
	for key in _pages:
		(_pages[key] as Control).visible = key == page_name
	_status.text = ""
	if page_name == "journal":
		_refresh_journal()


func _refresh_journal() -> void:
	var t := "[b]PURSE[/b]\n%d thalers\n\n[b]TASK[/b]\n%s\n\n" % [game.thalers, game.objective_text()]
	t += "[b]PLACES KNOWN[/b]  (%d of %d)\n" % [game.discovered.size(), game.world.data.settlements.size()]
	var names := []
	for s in game.world.data.settlements:
		if game.discovered.has(s.id):
			names.append(str(s.name))
	t += (", ".join(names) if not names.is_empty() else "None yet") + "\n\n[b]LOG[/b]\n"
	var lines: Array = game.journal.duplicate()
	lines.reverse()
	t += "\n".join(lines.slice(0, 14)) if not lines.is_empty() else "Nothing yet."
	_journal_text.text = t


func _input(event: InputEvent) -> void:
	if not enabled:
		return
	if event.is_action_pressed(&"ui_cancel"):
		if _root.visible:
			close()
		else:
			open()
		get_viewport().set_input_as_handled()


func open() -> void:
	_show("main")
	_root.visible = true
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func close() -> void:
	game.save_settings()
	_root.visible = false
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func is_open() -> bool:
	return _root.visible


func _new_game() -> void:
	game.delete_save()
	get_tree().paused = false
	get_tree().reload_current_scene()


func _quit() -> void:
	game.save_game()
	get_tree().paused = false
	get_tree().quit()
