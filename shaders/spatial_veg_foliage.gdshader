// spatial_veg_foliage.gdshader
// Ironvale — near-tier tree material. Author: Ironvale team (generated with Claude Code).
// Purpose: replaces imported tree materials so trees sway in the wind (bend grows with height, so trunks stay
// planted), leaves flutter, light shows through foliage, and leaf cards are alpha-cut.
// Pipeline: Forward+. Budget: 2 texture reads per pixel, a few sin() per vertex. No branching.
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

group_uniforms surface;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, hint_default_white;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic;
uniform vec4 albedo_color : source_color = vec4(1.0);
/** 0 when the source material had no normal map. */
uniform float normal_strength = 0.0;
uniform float roughness_value = 0.85;
uniform float alpha_cut = 0.4;
/** Light passing through leaves (scaled by height in the tree). */
uniform float translucency = 0.45;
group_uniforms;

group_uniforms wind;
/** Mesh-local bottom (y) and height of the tree, so the bend factor is 0 at the roots and 1 at the crown. */
uniform float local_min_y = 0.0;
uniform float local_height = 1.0;
/** Crown sway in metres at the top of a 15 m tree. */
uniform float wind_strength = 0.35;
uniform float flutter_strength = 0.05;
group_uniforms;

varying float v_bend;

void vertex() {
	float t = clamp((VERTEX.y - local_min_y) / local_height, 0.0, 1.0);
	float bend = t * t;
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 origin = MODEL_MATRIX[3].xyz;
	float phase = dot(origin.xz, vec2(0.071, 0.053));
	// slow trunk sway + gust envelope, then per-vertex leaf flutter
	float gust = 0.6 + 0.4 * sin(TIME * 0.31 + phase * 0.5);
	vec3 sway = vec3(sin(TIME * 0.9 + phase), 0.0, cos(TIME * 0.7 + phase * 1.3) * 0.6) * wind_strength * gust * bend;
	vec3 flutter = vec3(sin(TIME * 7.0 + dot(wp, vec3(1.3, 0.7, 1.1))), sin(TIME * 6.0 + dot(wp, vec3(0.9, 1.7, 0.4))), cos(TIME * 7.5 + dot(wp, vec3(0.5, 1.1, 1.9)))) * flutter_strength * bend;
	VERTEX += (inverse(MODEL_MATRIX) * vec4(sway + flutter, 0.0)).xyz;
	v_bend = t;
}

void fragment() {
	vec4 c = texture(albedo_tex, UV) * albedo_color;
	ALBEDO = c.rgb;
	ALPHA = c.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
	ROUGHNESS = roughness_value;
	BACKLIGHT = c.rgb * translucency * smoothstep(0.25, 0.7, v_bend);
}
