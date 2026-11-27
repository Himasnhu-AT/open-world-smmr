# Dev probe: measures the bounds of every model under assets/iv that world/asset_bounds.json does not know yet,
# and saves two views of each (red block = +Z side, blue block = +X side) so a person can see where the front is.
# Run: Summer --path . res://tools/dev/stage.tscn --summer-verify tools/dev/asset_probe.gd --summer-verify-out <dir> --summer-verify-max 600
extends "res://tests/autopilot/probe_base.gd"

const DIRS := ["buildings", "castle", "props", "nature", "animals", "characters"]


func _ready() -> void:
	await super._ready()
	await settle(2)
	var stage := get_tree().current_scene
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.55, 0.62, 0.7)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.78, 0.85)
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	stage.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, 35, 0)
	sun.light_energy = 1.3
	stage.add_child(sun)
	var cam := Camera3D.new()
	cam.fov = 40.0
	stage.add_child(cam)
	cam.make_current()
	var red := _marker(Color(1, 0.1, 0.1))
	var blue := _marker(Color(0.1, 0.2, 1))
	stage.add_child(red)
	stage.add_child(blue)

	var bounds_path := ProjectSettings.globalize_path("res://world/asset_bounds.json")
	var bounds: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(bounds_path))
	var keys := []
	for d in DIRS:
		for f in DirAccess.get_files_at("res://assets/iv/" + d):
			if f.ends_with(".glb"):
				var key: String = d + "/" + f.get_basename()
				if not bounds.has(key):
					keys.append(key)
	# "-- --only=castle/wall_gate,props/dock" measures and photographs those again, known or not
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			keys = Array(a.get_slice("=", 1).split(",", false))
	report("new_keys", keys)
	for key in keys:
		var ps := load("res://assets/iv/%s.glb" % key) as PackedScene
		if ps == null:
			report("load_failed_" + key, true)
			continue
		var inst := ps.instantiate() as Node3D
		stage.add_child(inst)
		await settle(1)
		var ab := _bounds(inst)
		var anims := []
		var ap := inst.get_node_or_null("AnimationPlayer") as AnimationPlayer
		if ap:
			anims = Array(ap.get_animation_list())
		var count := inst.find_children("*", "MeshInstance3D", true, false).size()
		bounds[key] = {"anims": anims, "meshes": count, "pos": [ab.position.x, ab.position.y, ab.position.z], "size": [ab.size.x, ab.size.y, ab.size.z]}
		var c := ab.get_center()
		var r := maxf(ab.size.length() * 0.5, 0.05)
		var ms := r * 0.12
		red.scale = Vector3.ONE * ms
		blue.scale = Vector3.ONE * ms
		red.position = Vector3(c.x, ab.position.y + ms * 0.5, ab.end.z + ms * 1.5)
		blue.position = Vector3(ab.end.x + ms * 1.5, ab.position.y + ms * 0.5, c.z)
		var dist := r / tan(deg_to_rad(cam.fov * 0.5)) * 1.25
		var fname: String = str(key).replace("/", "__")
		cam.position = c + Vector3(0.75, 0.55, 1.2).normalized() * dist
		cam.look_at(c)
		await settle(2)
		save_frame(fname + "__a")
		if not str(key).begins_with("characters/"):
			cam.position = c + Vector3(-0.75, 0.55, -1.2).normalized() * dist
			cam.look_at(c)
			await settle(2)
			save_frame(fname + "__b")
		inst.queue_free()
		await settle(1)
	var f := FileAccess.open(bounds_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(bounds, "  "))
	f.close()
	finish()


func _marker(col: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = BoxMesh.new()
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mi.material_override = m
	return mi


func _bounds(root_node: Node3D) -> AABB:
	var out := AABB()
	var has := false
	for n in root_node.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var t := root_node.global_transform.affine_inverse() * mi.global_transform
		var a := t * mi.get_aabb()
		out = a if not has else out.merge(a)
		has = true
	return out
