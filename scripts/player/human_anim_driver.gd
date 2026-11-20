extends Node
class_name HumanAnimDriver
## Plays the shared human clip set on the player model with speed-matched playback.

var ap: AnimationPlayer
var _cur: String = ""


func setup(model: Node, model_path: String) -> void:
	ap = HumanAnims.attach(model, model_path)
	play("idle")


func play(anim_name: String, speed_scale: float = 1.0, blend: float = 0.2) -> void:
	if ap == null:
		return
	ap.speed_scale = speed_scale
	if _cur == anim_name:
		return
	var full := "%s/%s" % [HumanAnims.LIB, anim_name]
	if ap.has_animation(full):
		ap.play(full, blend)
		_cur = anim_name


func set_locomotion(horizontal_speed: float, on_floor: bool) -> void:
	if not on_floor and horizontal_speed < 1.0:
		play("idle")
	elif horizontal_speed < 0.3:
		play("idle")
	elif horizontal_speed < 2.6:
		play("walk", horizontal_speed / 1.3)
	else:
		play("run", clampf(horizontal_speed / 5.2, 0.7, 1.5))
