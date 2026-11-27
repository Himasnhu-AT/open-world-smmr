@tool
extends EditorScript

func _run() -> void:
	var names := ["idle","walk","jog","sprint","talk","talk_animated","sweep","hammer","carry_sack","sit_idle","lean_wall","walk_start","walk_stop","run_start","run_stop","turn_left_90","turn_right_90","turn_180_left","turn_180_right","jump","jump_start","jump_fall","jump_land","sit_down","stand_up","ride_walk","ride_gallop"]
	HumanAnims._clips = {}
	for n: String in names:
		var ps := load("res://assets/iv/anims/kimodo_%s.glb" % n) as PackedScene
		if ps == null:
			print("KCHK %s: LOAD FAILED" % n)
			continue
		var inst := ps.instantiate()
		var ap := inst.get_node_or_null("AnimationPlayer") as AnimationPlayer
		var sk := inst.find_child("Skeleton3D", true, false) as Skeleton3D
		if ap == null or sk == null or ap.get_animation_list().is_empty():
			print("KCHK %s: MISSING player or skeleton" % n)
			inst.free()
			continue
		var a := ap.get_animation(ap.get_animation_list()[0]).duplicate(true) as Animation
		var order: Array[String] = []
		var lorigin := {}
		for i in range(sk.get_bone_count()):
			order.append(sk.get_bone_name(i))
			lorigin[sk.get_bone_name(i)] = sk.get_bone_rest(i).origin
		var hips_track := -1
		var rot_tracks := 0
		var first_path := ""
		for t in range(a.get_track_count()):
			if a.track_get_type(t) == Animation.TYPE_ROTATION_3D:
				rot_tracks += 1
				if first_path == "":
					first_path = str(a.track_get_path(t))
			elif a.track_get_type(t) == Animation.TYPE_POSITION_3D and str(a.track_get_path(t)).ends_with(":Hips"):
				hips_track = t
		var clip := {
			"anim": a, "hips": sk.get_bone_rest(sk.find_bone("Hips")).origin,
			"grest": HumanAnims._global_rests(sk), "gpos": HumanAnims._global_positions(sk), "parent": HumanAnims._parents(sk), "lrest": HumanAnims._local_rests(sk),
			"order": order, "lorigin": lorigin, "tracks": HumanAnims._rotation_tracks(a), "hips_track": hips_track, "size": 1.0,
			"relax": {}, "lean_fix": Quaternion.IDENTITY, "head_fix": Quaternion.IDENTITY, "thigh_mean": 0.0, "speed": 0.0, "lean": 0.0,
		}
		HumanAnims._analyse(clip, "kimodo_" + n)
		HumanAnims._clips[n] = clip
		var line := "%s: ok bones=%d rot_tracks=%d hips_pos=%s len=%.3fs path=%s speed=%.2f lean=%.1f" % [n, sk.get_bone_count(), rot_tracks, hips_track >= 0, a.length, first_path, float(clip.speed) * HumanAnims.HIP_HEIGHT, rad_to_deg(float(clip.lean))]
		print("KCHK " + line)
		inst.free()
	for f in DirAccess.get_files_at("res://assets/iv/characters"):
		if not f.ends_with(".glb"):
			continue
		var cps := load("res://assets/iv/characters/" + f) as PackedScene
		if cps == null:
			continue
		var c := cps.instantiate()
		var csk := c.find_child("Skeleton3D", true, false) as Skeleton3D
		if csk == null:
			c.free()
			continue
		# clips are registered in HumanAnims.CLIPS as k_<name> and built per model through attach()
		HumanAnims._clips = {}
		HumanAnims._libs = {}
		var wanted: Array = []
		for n: String in names:
			wanted.append("k_" + n)
		var cap := HumanAnims.attach(c, "res://assets/iv/characters/" + f, wanted)
		print("KCHK retarget onto %s: %d animations" % [f, cap.get_animation_library(HumanAnims.LIB).get_animation_list().size()])
		c.free()
		break
