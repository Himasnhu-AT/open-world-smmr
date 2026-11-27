// spatial_env_grass.gdshader
// Ironvale — instanced grass that wraps around the player. Author: Ironvale team (generated with Claude Code).
// Purpose: one MultiMesh of blade clumps tiled toroidally around the player; height, density (from the splat
// map: no grass on roads, cobble, fields, rock, snow), wind and distance shrink are all computed per vertex.
// Pipeline: Forward+. Budget: 12 tris/clump, 9 texture reads per vertex, 0 in fragment.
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
uniform vec3 base_color : source_color = vec3(0.07, 0.12, 0.03);
uniform vec3 tip_color : source_color = vec3(0.30, 0.42, 0.14);
uniform vec3 dry_color : source_color = vec3(0.50, 0.47, 0.22);
/** Second green used for patchy colour variation between clumps. */
uniform vec3 lush_color : source_color = vec3(0.20, 0.35, 0.09);
uniform float wind_strength = 0.18;
group_uniforms;

/** Blade height multiplier on grazed pasture, clover and mown hay. */
const float SHORT_TURF_HEIGHT = 0.5;
/** Blade tip colour under closed forest (ferns and wood-rush rather than meadow grass). */
const vec3 FOREST_FROND = vec3(0.10, 0.22, 0.07);

varying float v_t;
varying float v_dry;
varying vec4 v_field;
varying float v_shade;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 local = VERTEX - origin;
	// toroidal wrap keeps each clump fixed in the world while the tile follows the player
	vec2 wxz = player_pos.xz + mod(origin.xz - player_pos.xz + radius, 2.0 * radius) - radius;
	float h = sample_h(wxz);
	vec4 s = sample_splat(wxz);
	vec3 n = terrain_normal(wxz, hm_cell);
	float dens = (1.0 - smoothstep(0.15, 0.45, s.r)) * (1.0 - smoothstep(0.1, 0.4, s.g));
	// Crop strips grow their own stalks (spatial_env_crops); only the turf-like fields keep a sward, grazed or mown short.
	vec4 fl = sample_field(wxz);
	int fid = int(fl.x);
	float turf = float(fid == CROP_CLOVER || fid == CROP_HAY || fid == CROP_PASTURE);
	dens *= 1.0 - smoothstep(0.15, 0.5, fl.y) * (1.0 - turf);
	float short_turf = fl.y * turf;
	dens *= 1.0 - s.a * 0.7;
	dens *= 1.0 - smoothstep(0.16, 0.28, 1.0 - n.y);
	dens *= step(0.6, h) * (1.0 - smoothstep(330.0, 390.0, h));
	float dist = length(wxz - player_pos.xz);
	float fade = 1.0 - smoothstep(radius * 0.55, radius * 0.95, dist);
	float keep = step(hash21(origin.xz * 0.731), dens * (0.55 + 0.4 * vnoise(wxz * 0.07)));
	float sc = keep * fade * (0.65 + 0.7 * vnoise(wxz * 0.15));
	float t = UV.y;
	vec2 gust = vec2(sin(TIME * 1.7 + wxz.x * 0.25 + wxz.y * 0.1), cos(TIME * 1.3 + wxz.y * 0.21)) * wind_strength;
	gust *= 0.6 + 0.4 * vnoise(wxz * 0.05 + TIME * 0.3);
	local *= sc;
	// taller, coarser growth in rough meadow; cropped short where stock graze or the scythe has been; broad dark
	// fronds under the trees
	float rough_meadow = smoothstep(0.55, 0.8, vnoise(wxz * 0.045 + 11.0)) * (1.0 - short_turf);
	local.y *= mix(1.0 + rough_meadow * 0.9, SHORT_TURF_HEIGHT, short_turf);
	local.xz *= 1.0 + s.a * 0.8;
	local.xz += gust * t * t * sc * (1.0 + rough_meadow);
	VERTEX = vec3(wxz.x, h - 0.03, wxz.y) + local;
	NORMAL = normalize(mix(n, vec3(0.0, 1.0, 0.0), 0.4));
	v_t = t;
	v_dry = vnoise(wxz * 0.04);
	v_field = vec4(CROP_TOP[fid], short_turf);
	v_shade = s.a;
}

void fragment() {
	vec3 tip = mix(mix(tip_color, lush_color, smoothstep(0.2, 0.5, v_dry)), dry_color, smoothstep(0.6, 0.92, v_dry));
	tip = mix(tip, v_field.rgb * 1.5, v_field.a * 0.7);
	tip = mix(tip, FOREST_FROND, v_shade * 0.8);
	vec3 base = base_color;
	ALBEDO = mix(base, tip, v_t) * mix(0.7, 1.0, v_t);
	SPECULAR = 0.2;
	BACKLIGHT = vec3(0.25, 0.3, 0.1) * v_t;
	ROUGHNESS = 0.85;
}
