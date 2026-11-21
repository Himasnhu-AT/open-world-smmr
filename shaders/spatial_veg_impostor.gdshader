// spatial_veg_impostor.gdshader
// Ironvale — far-tree impostors. Author: Ironvale team (generated with Claude Code).
// Purpose: one camera-facing (Y-locked) quad per tree instance, textured with an unshaded capture of the real
// tree. Instances whose 32 m near-cell is within near_radius of near_center are collapsed, because the CPU draws
// those as full meshes (same test on both sides, so trees never double or vanish).
// Pipeline: Forward+. Budget: 2 tris per tree, 1 texture read per pixel, alpha-to-coverage.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_lambert_wrap, specular_disabled;

group_uniforms impostor;
uniform sampler2D impostor_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
/** Quad width / height in metres at instance scale 1. */
uniform vec2 quad_size = vec2(8.0, 20.0);
/** Near-tier cell size in metres (must match VegetationStreamer.NEAR_CELL). */
uniform float near_cell = 32.0;
uniform vec2 near_center = vec2(1e9);
uniform float near_radius = 64.0;
uniform float alpha_cut = 0.45;
group_uniforms;

varying float v_tint;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	float s = length(MODEL_MATRIX[0].xyz);
	vec2 cell_c = (floor(origin.xz / near_cell) + 0.5) * near_cell;
	float hide = step(distance(cell_c, near_center), near_radius);
	vec3 to_cam = CAMERA_POSITION_WORLD - origin;
	vec3 right = normalize(vec3(to_cam.z, 0.0, -to_cam.x));
	vec2 q = VERTEX.xy * quad_size * s * (1.0 - hide);
	// gentle crown sway, matching the near-tier foliage wind (top of the quad moves, base stays put)
	float phase = dot(origin.xz, vec2(0.071, 0.053));
	float sway = sin(TIME * 0.9 + phase) * 0.5 * VERTEX.y * VERTEX.y * s;
	vec3 world = origin + right * (q.x + sway) + vec3(0.0, q.y, 0.0);
	VERTEX = (inverse(MODEL_MATRIX) * vec4(world, 1.0)).xyz;
	vec3 n = normalize(vec3(to_cam.x, 0.0, to_cam.z) + vec3(0.0, 0.9, 0.0));
	NORMAL = (MODELVIEW_MATRIX * vec4((inverse(MODEL_MATRIX) * vec4(n, 0.0)).xyz, 0.0)).xyz;
	v_tint = fract(sin(dot(origin.xz, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	vec4 c = texture(impostor_tex, UV);
	ALBEDO = c.rgb * mix(0.85, 1.1, v_tint);
	ALPHA = c.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	ALPHA_ANTIALIASING_EDGE = 0.3;
	ROUGHNESS = 0.9;
	BACKLIGHT = vec3(0.15);
}
