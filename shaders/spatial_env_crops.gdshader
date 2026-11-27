// spatial_env_crops.gdshader
// Ironvale — standing crops in the strip fields. Author: Ironvale team (generated with Claude Code).
// Purpose: one MultiMesh of stalk clumps tiled toroidally around the player (like the grass). Each clump reads
// the baked field map at its own position: crop id decides height, colour and ear colour; clumps outside a
// crop strip collapse to nothing. Wind runs across the field as travelling waves.
// Pipeline: Forward+ desktop. Budget: ~30 tris/clump, 4 texture reads per vertex, 0 in fragment. No variants.
shader_type spatial;
render_mode cull_disabled, world_vertex_coords, diffuse_lambert_wrap;

#include "res://shaders/spatial_env_terrain_common.gdshaderinc"

group_uniforms placement;
/** World position the crop tile is centred on (the player). */
uniform vec3 player_pos = vec3(0.0);
/** Half size of the wrapped crop tile in metres. */
uniform float radius = 52.0;
/** Clumps closer than this collapse (a denser tile draws them); 0 for the near tile. */
uniform float inner_radius = 0.0;
/** Widens each clump: the far tile uses fewer, broader tufts. */
uniform float clump_scale = 1.0;
group_uniforms;

group_uniforms look;
/** Stem colour at the root for a green crop / a ripe straw crop. */
uniform vec3 stem_green : source_color = vec3(0.10, 0.20, 0.05);
uniform vec3 stem_straw : source_color = vec3(0.36, 0.29, 0.12);
/** How far (fraction of crop height) the tips bend in a gust. */
uniform float wind_bend = 0.22;
/** Direction the wind waves travel (world XZ, normalised). */
uniform vec2 wind_dir = vec2(0.8, 0.6);
group_uniforms;

// Ear / flower colour per crop id (linear). Cereals carry ears, flax and rape flowers.
const vec3 EAR_COLOR[13] = vec3[13](
	vec3(0.0), vec3(0.0),
	vec3(0.56, 0.40, 0.13),  // wheat
	vec3(0.52, 0.46, 0.20),  // barley (long pale awns)
	vec3(0.43, 0.41, 0.22),  // rye
	vec3(0.34, 0.40, 0.15),  // oats
	vec3(0.20, 0.27, 0.50),  // flax flowers
	vec3(0.72, 0.58, 0.03),  // rape flowers
	vec3(0.0),
	vec3(0.09, 0.22, 0.09),  // turnip leaves
	vec3(0.42, 0.33, 0.16),  // stubble
	vec3(0.0), vec3(0.0)
);
// 1 = ripe/straw-coloured stems, 0 = green stems.
const float RIPE[13] = float[13](0.0, 0.0, 1.0, 0.9, 0.7, 0.25, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0);
const float TURNIP_ROW_HALF = 0.2;   // fraction of the row spacing a turnip row occupies
const float FADE_START = 0.7;        // of radius: clumps start shrinking here

varying float v_t;
varying float v_ear;
varying vec3 v_stem;
varying vec3 v_top;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 local = VERTEX - origin;
	// toroidal wrap keeps each clump fixed in the world while the tile follows the player
	vec2 wxz = player_pos.xz + mod(origin.xz - player_pos.xz + radius, 2.0 * radius) - radius;
	vec4 fl = sample_field(wxz);
	int fid = int(fl.x);
	float crop_h = CROP_HEIGHT[fid];
	float keep = step(0.55, fl.y) * step(0.01, crop_h);
	// turnips stand in drilled rows; everything else is sown broadcast
	vec2 row_dir = vec2(sin(fl.z), cos(fl.z));
	float across = dot(wxz, vec2(row_dir.y, -row_dir.x));
	float row_gap = max(CROP_ROWS[fid], 0.1);
	float on_row = step(abs(fract(across / row_gap) - 0.5), TURNIP_ROW_HALF);
	keep *= mix(1.0, on_row, float(fid == CROP_TURNIP));
	float dist = length(wxz - player_pos.xz);
	float fade = (1.0 - smoothstep(radius * FADE_START, radius * 0.97, dist)) * smoothstep(inner_radius * 0.82, inner_radius + 0.01, dist + 0.01);
	float h = sample_h(wxz);
	float vary = mix(0.86, 1.12, hash21(origin.xz * 0.37)) * mix(0.92, 1.08, fl.w);
	float t = UV.y;
	local.y *= crop_h * vary;
	// low leafy crops and stubble are squat and wide; cereals stay slender
	float squat = float(fid == CROP_TURNIP) * 1.4 + float(fid == CROP_STUBBLE) * 0.2;
	local.xz *= (1.0 + squat) * clump_scale;
	local *= keep * fade;
	// wind: a slow wave train crossing the field plus small local flutter
	float wave = sin(dot(wxz, wind_dir) * 0.32 - TIME * 1.5) * 0.6 + sin(dot(wxz, wind_dir.yx) * 0.11 + TIME * 0.7) * 0.4;
	float flutter = sin(TIME * 3.1 + origin.x * 1.7 + origin.z * 2.3) * 0.15;
	float bend = (wave + flutter) * wind_bend * crop_h * t * t * keep * step(0.3, crop_h);
	local.xz += wind_dir * bend;
	local.y -= abs(bend) * 0.25;
	VERTEX = vec3(wxz.x, h - 0.02, wxz.y) + local;
	NORMAL = normalize(mix(terrain_normal(wxz, hm_cell), vec3(0.0, 1.0, 0.0), 0.6));
	v_t = t;
	v_ear = UV2.x;
	v_stem = mix(stem_green, stem_straw, RIPE[fid]);
	v_top = mix(CROP_TOP[fid] * 1.1, EAR_COLOR[fid], UV2.x) * mix(0.88, 1.12, fl.w);
}

void fragment() {
	// stems are dark at the root where they shade each other and take the crop's colour toward the top
	vec3 c = mix(v_stem * 0.6, mix(v_stem, v_top, smoothstep(0.35, 0.95, v_t)), smoothstep(0.0, 0.5, v_t));
	ALBEDO = mix(c, v_top, v_ear);
	SPECULAR = 0.15;
	ROUGHNESS = 0.8;
	BACKLIGHT = v_top * 0.35 * v_t;
}
