// spatial_env_water.gdshader
// Ironvale — lake water. Author: Ironvale team (generated with Claude Code).
// Purpose: depth-tinted, fresnel-reflective lake surface with two scrolling procedural normal layers.
// Pipeline: Forward+ desktop. Budget: 1 depth read + 4 noise evaluations per pixel, no textures.
shader_type spatial;
render_mode cull_disabled, depth_draw_always, specular_schlick_ggx;

#include "res://shaders/spatial_env_terrain_common.gdshaderinc"

group_uniforms look;
uniform vec3 shallow_color : source_color = vec3(0.14, 0.26, 0.24);
uniform vec3 deep_color : source_color = vec3(0.03, 0.08, 0.11);
/** Metres of water until the deep colour is reached. */
uniform float depth_falloff = 9.0;
/** Ripple strength of the procedural normals. */
uniform float wave_strength = 0.35;
uniform float wave_speed = 0.04;
group_uniforms;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// Height of a small procedural wave field, used to derive a normal by finite differences.
float wave(vec2 p) {
	float t = TIME * wave_speed;
	return vnoise(p * 0.35 + vec2(t * 7.0, t * 3.0)) * 0.6 + vnoise(p * 1.1 - vec2(t * 11.0, -t * 9.0)) * 0.4;
}

void fragment() {
	vec2 p = wpos.xz;
	float e = 0.15;
	// ripples fade with distance so far water does not alias into grain
	float ws = wave_strength * mix(1.0, 0.08, smoothstep(40.0, 500.0, length(wpos - CAMERA_POSITION_WORLD)));
	vec3 wn = normalize(vec3(wave(p - vec2(e, 0.0)) - wave(p + vec2(e, 0.0)), 2.0 * e / ws, wave(p - vec2(0.0, e)) - wave(p + vec2(0.0, e))));
	// Water depth from the scene depth buffer.
	float raw = texture(depth_tex, SCREEN_UV).r;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
	vec4 view = INV_PROJECTION_MATRIX * ndc;
	view.xyz /= view.w;
	float depth = clamp((-view.z) - (-VERTEX.z), 0.0, 100.0);
	float k = 1.0 - exp(-depth / depth_falloff);
	ALBEDO = mix(shallow_color, deep_color, k);
	ALPHA = clamp(0.55 + k * 0.45, 0.0, 1.0);
	ROUGHNESS = 0.02;
	METALLIC = 0.0;
	SPECULAR = 0.6;
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
}
