extends CanvasLayer
class_name LoadingScreen
## Full-screen loading curtain: title, faded map, progress bar, stage text and rotating period tips. Fades out on finish().

const TIPS := [
	"Hold Shift on horseback to gallop; Alt slows any gait to a walk.",
	"Press M for the map of the Margraviate.",
	"Townsfolk have opinions. Press E to hear them.",
	"Press F for the free camera; number keys fly you to each town.",
	"Hold T to let the hours pass.",
	"Roads follow the valleys. Riding them is faster than crossing the hills.",
	"The gates of Hernsberg close at the evening bell. Probably.",
]

var _bar: ProgressBar
var _stage: Label
var _tip: Label
var _root: Control
var _tip_i: int = 0
var _tip_t: float = 0.0
var _shown: float = 0.0
var _target: float = 0.0


func _init() -> void:
	layer = 100
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)
	var bg := ColorRect.new()
	bg.color = Color(0.055, 0.045, 0.035)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(bg)
	if ResourceLoader.exists("res://world/preview.png"):
		var map := TextureRect.new()
		map.texture = load("res://world/preview.png")
		map.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		map.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		map.set_anchors_preset(Control.PRESET_FULL_RECT)
		map.modulate = Color(0.55, 0.47, 0.36, 0.28)
		_root.add_child(map)
	var vignette := ColorRect.new()
	vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	vignette.color = Color(0, 0, 0, 0.35)
	_root.add_child(vignette)
	var title_font := _font(["Cinzel", "Trajan Pro", "Palatino", "Georgia", "Times New Roman"], "res://assets/iv/fonts/Cinzel.ttf")
	var body_font := _font(["EB Garamond", "Palatino", "Georgia", "Times New Roman"], "res://assets/iv/fonts/EBGaramond.ttf")
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.custom_minimum_size = Vector2(760, 0)
	box.position = Vector2(-380, -150)
	box.add_theme_constant_override("separation", 14)
	_root.add_child(box)
	box.add_child(_label(title_font, 84, "IRONVALE", Color(0.93, 0.86, 0.68)))
	box.add_child(_label(body_font, 26, "The Margraviate  ·  Anno Domini 1503", Color(0.8, 0.74, 0.6)))
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 40)
	box.add_child(spacer)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(760, 10)
	_bar.show_percentage = false
	_bar.max_value = 1.0
	var bg_sb := StyleBoxFlat.new()
	bg_sb.bg_color = Color(0.15, 0.12, 0.09, 0.9)
	bg_sb.border_color = Color(0.55, 0.45, 0.28, 0.8)
	bg_sb.set_border_width_all(1)
	var fill_sb := StyleBoxFlat.new()
	fill_sb.bg_color = Color(0.78, 0.62, 0.32)
	_bar.add_theme_stylebox_override("background", bg_sb)
	_bar.add_theme_stylebox_override("fill", fill_sb)
	box.add_child(_bar)
	_stage = _label(body_font, 22, "", Color(0.86, 0.8, 0.66))
	box.add_child(_stage)
	_tip = _label(body_font, 20, "", Color(0.72, 0.66, 0.54))
	_tip.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_tip.position = Vector2(-600, -90)
	_tip.size = Vector2(1200, 40)
	_root.add_child(_tip)
	_tip.text = TIPS[0]


func _font(names: Array, path: String) -> Font:
	if ResourceLoader.exists(path):
		return load(path)
	var f := SystemFont.new()
	f.font_names = PackedStringArray(names)
	return f


func _label(font: Font, size: int, text: String, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func set_progress(p: float, stage_text: String = "") -> void:
	_target = clampf(maxf(_target, p), 0.0, 1.0)
	if stage_text != "":
		_stage.text = stage_text


func _process(delta: float) -> void:
	_shown = move_toward(_shown, _target, delta * 1.5)
	_bar.value = _shown
	_tip_t += delta
	if _tip_t > 5.0:
		_tip_t = 0.0
		_tip_i = (_tip_i + 1) % TIPS.size()
		_tip.text = TIPS[_tip_i]


func finish() -> void:
	set_progress(1.0, "Welcome to Ironvale")
	await get_tree().create_timer(0.35).timeout
	var tw := create_tween()
	tw.tween_property(_root, "modulate:a", 0.0, 0.9)
	await tw.finished
	queue_free()
