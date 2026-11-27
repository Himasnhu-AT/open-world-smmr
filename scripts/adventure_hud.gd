extends CanvasLayer
class_name AdventureHUD
## On-screen prompts: the interaction bubble ("E  Ride the horse") and a short status line above it.

@export var interaction_prompt_path: NodePath = ^"Root/InteractionPrompt"
@export var interaction_prompt_label_path: NodePath = ^"Root/InteractionPrompt/PromptLabel"
@export var status_prompt_path: NodePath = ^"Root/StatusPrompt"
@export var status_prompt_label_path: NodePath = ^"Root/StatusPrompt/StatusLabel"
@export var prompt_bottom_offset: float = 84.0

@onready var root: Control = get_node_or_null(^"Root") as Control
@onready var interaction_prompt: PanelContainer = get_node_or_null(interaction_prompt_path) as PanelContainer
@onready var interaction_prompt_label: Label = get_node_or_null(interaction_prompt_label_path) as Label
@onready var status_prompt: PanelContainer = get_node_or_null(status_prompt_path) as PanelContainer
@onready var status_prompt_label: Label = get_node_or_null(status_prompt_label_path) as Label

var _status_prompt_token: int = 0
var _last_viewport_size: Vector2i = Vector2i.ZERO


func _ready() -> void:
	root = _ensure_root()
	interaction_prompt = _ensure_interaction_prompt()
	interaction_prompt_label = interaction_prompt.get_node("PromptLabel") as Label
	status_prompt = _ensure_status_prompt()
	status_prompt_label = status_prompt.get_node("StatusLabel") as Label
	_hide_legacy_prompt_label()

	clear_prompt()
	clear_interaction_prompt()
	_on_viewport_resized()


func _process(_delta: float) -> void:
	var viewport_size := get_viewport().get_visible_rect().size
	var viewport_size_i := Vector2i(int(viewport_size.x), int(viewport_size.y))
	if viewport_size_i != _last_viewport_size:
		_last_viewport_size = viewport_size_i
		_on_viewport_resized()


func show_prompt(text: String, duration: float = 0.0) -> void:
	if status_prompt == null or status_prompt_label == null:
		return
	_status_prompt_token += 1
	status_prompt_label.text = text
	status_prompt.visible = true
	if duration > 0.0:
		var token := _status_prompt_token
		var timer := get_tree().create_timer(duration)
		timer.timeout.connect(_clear_prompt_if_current.bind(token), CONNECT_ONE_SHOT)


func clear_prompt() -> void:
	_status_prompt_token += 1
	if status_prompt_label != null:
		status_prompt_label.text = ""
	if status_prompt != null:
		status_prompt.visible = false



func show_interaction_prompt(text: String) -> void:
	if interaction_prompt == null or interaction_prompt_label == null:
		return
	interaction_prompt_label.text = text
	interaction_prompt.visible = true


func clear_interaction_prompt() -> void:
	if interaction_prompt_label != null:
		interaction_prompt_label.text = ""
	if interaction_prompt != null:
		interaction_prompt.visible = false


func _clear_prompt_if_current(token: int) -> void:
	if token == _status_prompt_token:
		clear_prompt()


func _ensure_root() -> Control:
	var existing := get_node_or_null(^"Root") as Control
	if existing != null:
		existing.set_anchors_preset(Control.PRESET_FULL_RECT)
		existing.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return existing

	var created := Control.new()
	created.name = "Root"
	created.set_anchors_preset(Control.PRESET_FULL_RECT)
	created.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(created)
	return created


func _ensure_interaction_prompt() -> PanelContainer:
	var existing := get_node_or_null(interaction_prompt_path) as PanelContainer
	if existing != null:
		_style_prompt_bubble(existing)
		return existing

	var bubble := PanelContainer.new()
	bubble.name = "InteractionPrompt"
	bubble.custom_minimum_size = Vector2(180.0, 46.0)
	bubble.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(bubble)
	_style_prompt_bubble(bubble)

	var label := Label.new()
	label.name = "PromptLabel"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_color_override("font_color", Color(1, 1, 1, 1))
	label.add_theme_font_size_override("font_size", 20)
	bubble.add_child(label)
	return bubble


func _ensure_status_prompt() -> PanelContainer:
	var existing := get_node_or_null(status_prompt_path) as PanelContainer
	if existing != null:
		_style_prompt_bubble(existing)
		return existing

	var bubble := PanelContainer.new()
	bubble.name = "StatusPrompt"
	bubble.custom_minimum_size = Vector2(360.0, 46.0)
	bubble.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(bubble)
	_style_prompt_bubble(bubble)

	var label := Label.new()
	label.name = "StatusLabel"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override("font_color", Color(1, 1, 1, 1))
	label.add_theme_font_size_override("font_size", 18)
	bubble.add_child(label)
	return bubble


func _style_prompt_bubble(bubble: PanelContainer) -> void:
	bubble.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bubble.add_theme_stylebox_override("panel", _make_style(Color(0.04, 0.045, 0.05, 0.78), 8.0, Color(1, 1, 1, 0.16), 1))


func _make_style(bg_color: Color, corner_radius: float, border_color: Color, border_width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg_color
	style.border_color = border_color
	style.border_width_left = border_width
	style.border_width_right = border_width
	style.border_width_top = border_width
	style.border_width_bottom = border_width
	style.corner_radius_top_left = int(corner_radius)
	style.corner_radius_top_right = int(corner_radius)
	style.corner_radius_bottom_left = int(corner_radius)
	style.corner_radius_bottom_right = int(corner_radius)
	style.content_margin_left = 14.0
	style.content_margin_right = 14.0
	style.content_margin_top = 9.0
	style.content_margin_bottom = 9.0
	return style


func _on_viewport_resized() -> void:
	_position_prompt_bubble(interaction_prompt, prompt_bottom_offset, 230.0)
	_position_prompt_bubble(status_prompt, prompt_bottom_offset + 58.0, 460.0)


func _position_prompt_bubble(bubble: Control, bottom_offset: float, width: float) -> void:
	if bubble == null:
		return
	var height: float = max(46.0, bubble.custom_minimum_size.y)
	bubble.anchor_left = 0.5
	bubble.anchor_right = 0.5
	bubble.anchor_top = 1.0
	bubble.anchor_bottom = 1.0
	bubble.offset_left = -width * 0.5
	bubble.offset_right = width * 0.5
	bubble.offset_top = -bottom_offset - height
	bubble.offset_bottom = -bottom_offset



func _hide_legacy_prompt_label() -> void:
	for path in [^"Root/PromptLabel", ^"Root/ObjectiveLabel"]:
		var legacy := get_node_or_null(path) as Label
		if legacy != null:
			legacy.visible = false
