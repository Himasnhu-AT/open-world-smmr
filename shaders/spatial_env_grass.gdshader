// spatial_env_grass.gdshader
// Ironvale — instanced grass that wraps around the player. Author: Ironvale team (generated with Claude Code).
// Purpose: one MultiMesh of blade clumps tiled toroidally around the player; height, density (from the splat
// map: no grass on roads, cobble, fields, rock, snow), wind and distance shrink are all computed per vertex.
// Pipeline: Forward+. Budget: ~15 tris/clump, 7 texture reads per vertex, 0 in fragment.
shader_type spatial;
render_mode cull_disabled, world_vertex_coords, diffuse_lambert_wrap;

#include "res://shaders/spatial_env_terrain_common.gdshaderinc"

group_uniforms placement;
/** World position the grass tile is centred on (the player). */
uniform vec3 player_pos = vec3(0.0);
/** Half size of the wrapped grass tile in metres. */
uniform float radius = 42.0;
group_uniforms;

group_uniforms look;
uniform vec3 base_color : source_color = vec3(0.10, 0.15, 0.05);
uniform vec3 tip_color : source_color = vec3(0.42, 0.52, 0.20);
uniform vec3 dry_color : source_color = vec3(0.62, 0.58, 0.34);
/** Second green used for patchy colour variation between clumps. */
uniform vec3 lush_color : source_color = vec3(0.30, 0.44, 0.14);
uniform float wind_strength = 0.18;
group_uniforms;

varying float v_t;
varying float v_dry;
varying float v_wheat;
varying float v_green;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 local = VERTEX - origin;
	// toroidal wrap keeps each clump fixed in the world while the tile follows the player
	vec2 wxz = player_pos.xz + mod(origin.xz - player_pos.xz + radius, 2.0 * radius) - radius;
	float h = sample_h(wxz);
	vec4 s = texture(splatmap, hm_uv(wxz));
	vec3 n = terrain_normal(wxz, hm_cell);
	float dens = (1.0 - smoothstep(0.15, 0.45, s.r)) * (1.0 - smoothstep(0.1, 0.4, s.g));
	// crop fields grow their own stalks: tall golden wheat, shorter green crops; nothing on plowed soil
	float wheat = smoothstep(0.8, 0.95, s.b);
	float green = smoothstep(0.5, 0.56, s.b) * (1.0 - smoothstep(0.68, 0.74, s.b));
	float plow = smoothstep(0.2, 0.27, s.b) * (1.0 - smoothstep(0.42, 0.48, s.b));
	dens *= (1.0 - plow) * (1.0 - wheat) * (1.0 - green);
	dens *= 1.0 - s.a * 0.7;
	dens *= 1.0 - smoothstep(0.16, 0.28, 1.0 - n.y);
	dens *= step(0.6, h) * (1.0 - smoothstep(330.0, 390.0, h));
	float dist = length(wxz - player_pos.xz);
	float fade = 1.0 - smoothstep(radius * 0.55, radius * 0.95, dist);
	float crop_d = (wheat + green * 0.9) * step(0.6, h);
	float keep = max(step(hash21(origin.xz * 0.731), dens * (0.45 + 0.4 * vnoise(wxz * 0.07))), step(hash21(origin.xz * 0.913), crop_d * 0.95));
	float sc = keep * fade * mix(0.65 + 0.7 * vnoise(wxz * 0.15), 1.0, max(wheat, green));
	float t = UV.y;
	vec2 gust = vec2(sin(TIME * 1.7 + wxz.x * 0.25 + wxz.y * 0.1), cos(TIME * 1.3 + wxz.y * 0.21)) * wind_strength;
	gust *= 0.6 + 0.4 * vnoise(wxz * 0.05 + TIME * 0.3);
	local *= sc;
	local.y *= 1.0 + wheat * 1.9 + green * 0.5;
	local.xz *= 1.0 - wheat * 0.35;
	local.xz += gust * t * t * sc * (1.0 + wheat * 1.5);
	VERTEX = vec3(wxz.x, h - 0.03, wxz.y) + local;
	NORMAL = normalize(mix(n, vec3(0.0, 1.0, 0.0), 0.4));
	v_t = t;
	v_dry = vnoise(wxz * 0.04);
	v_wheat = wheat;
	v_green = green;
}

void fragment() {
	vec3 tip = mix(mix(tip_color, lush_color, smoothstep(0.2, 0.5, v_dry)), dry_color, smoothstep(0.6, 0.92, v_dry));
	tip = mix(tip, vec3(0.80, 0.66, 0.30), v_wheat);
	tip = mix(tip, vec3(0.30, 0.46, 0.13), v_green);
	vec3 base = mix(base_color, vec3(0.42, 0.34, 0.14), v_wheat);
	ALBEDO = mix(base, tip, v_t) * mix(0.55, 1.0, v_t);
	SPECULAR = 0.2;
	BACKLIGHT = vec3(0.25, 0.3, 0.1) * v_t;
	ROUGHNESS = 0.85;
}
