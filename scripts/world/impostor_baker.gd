extends Node
class_name ImpostorBaker
## Captures an unshaded front view of a model into a texture (used for far-tree billboards).

## Returns {"texture": Texture2D, "size": Vector2 (width, height in metres at scale 1)}.
static func bake(host: Node, parts: Array, base_scale: float, y_off: float, px: int = 256) -> Dictionary:
	var aabb := AABB()
	var first := true
	for p in parts:
		var a: AABB = (p.xf as Transform3D) * (p.mesh as Mesh).get_aabb()
		aabb = a if first else aabb.merge(a)
		first = false
	aabb = Transform3D(Basis().scaled(Vector3.ONE * base_scale), Vector3(0, y_off, 0)) * aabb
	var w := maxf(aabb.size.x, aabb.size.z)
	var h := aabb.size.y + maxf(0.0, aabb.position.y)
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.size = Vector2i(px, int(px * h / w))
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	vp.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
	vp.msaa_3d = Viewport.MSAA_4X
	host.add_child(vp)
	var root := Node3D.new()
	vp.add_child(root)
	for p in parts:
		var mi := MeshInstance3D.new()
		mi.mesh = p.mesh
		mi.transform = Transform3D(Basis().scaled(Vector3.ONE * base_scale), Vector3(0, y_off, 0)) * (p.xf as Transform3D)
		root.add_child(mi)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = h
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.position = Vector3(aabb.get_center().x, h * 0.5, aabb.get_center().z + 200.0)
	cam.far = 500.0
	vp.add_child(cam)
	cam.current = true
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	vp.queue_free()
	img.generate_mipmaps()
	return {"texture": ImageTexture.create_from_image(img), "size": Vector2(w, h)}
