// spatial_env_terrain.gdshader
// Ironvale — GPU geometry-clipmap terrain. Author: Ironvale team (generated with Claude Code).
// Purpose: displaces clipmap ring meshes from the baked heightmap (with LOD morphing at ring edges) and
// shades them by splat + slope + altitude using two Texture2DArrays (albedo, normal).
// Pipeline: Forward+ desktop. Budget: ~22 texture samples/pixel, no dynamic branching (weights via mix()).
shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

#include "res://shaders/spatial_env_terrain_common.gdshaderinc"

// Layer indices in the arrays.
const int L_GRASS = 0;
const int L_MEADOW = 1;
const int L_FOREST = 2;
const int L_DIRT = 3;
const int L_ROAD = 4;
const int L_COBBLE = 5;
const int L_FIELD = 6;
const int L_ROCK = 7;
const int L_SNOW = 8;
// Texture tiling in repeats per metre.
const float TILE_GRASS = 0.30;
const float TILE_FOREST = 0.25;
const float TILE_DIRT = 0.30;
const float TILE_ROAD = 0.35;
const float TILE_COBBLE = 0.42;
const float TILE_FIELD = 0.22;
const float TILE_ROCK = 0.12;
const float TILE_SNOW = 0.20;
// Slope = 1 - normal.y. 0.20 ~ 37 deg, 0.34 ~ 49 deg.
const float ROCK_SLOPE_START = 0.20;
const float ROCK_SLOPE_FULL = 0.34;

group_uniforms clipmap_level;
/** Grid spacing of this ring (metres). */
uniform float cell_size = 1.0;
/** Half extent of this ring (metres); vertices morph to the coarser grid near it. */
uniform float level_extent = 64.0;
/** Camera-snapped centre of this ring (world XZ). */
uniform vec2 level_origin = vec2(0.0);
group_uniforms;

group_uniforms materials;
uniform sampler2DArray albedo_layers : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray normal_layers : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
/** Altitude (m) where snow starts on flat ground. */
uniform float snow_line = 400.0;
/** Overall tint for the grass layers to match the grass blades. */
uniform vec3 grass_tint : source_color = vec3(1.0);
/** Colour of distant forest canopy (where tree meshes are culled). */
uniform vec3 canopy_color : source_color = vec3(0.055, 0.075, 0.045);
/** Distance (m) where far forest becomes a painted canopy. */
uniform vec2 canopy_fade = vec2(600.0, 820.0);
group_uniforms;

varying vec3 wpos;

void vertex() {
	vec2 local = VERTEX.xz;
	vec2 p = local + level_origin;
	// CDLOD-style morph: near the ring edge, slide odd vertices onto the 2x coarser grid so rings meet without cracks.
	vec2 d = abs(local) / level_extent;
	float m = smoothstep(0.70, 0.94, max(d.x, d.y));
	vec2 odd = fract(p / cell_size * 0.5) * 2.0;
	p -= odd * m * cell_size;
	VERTEX = vec3(p.x, sample_h(p), p.y);
	wpos = VERTEX;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

vec4 alb(int i, vec2 uv) { return texture(albedo_layers, vec3(uv, float(i))); }
vec3 nrm(int i, vec2 uv) { return texture(normal_layers, vec3(uv, float(i))).xyz * 2.0 - 1.0; }
// Height-aware blend weight: rough/bright texels win the transition first.
float hblend(float w, vec3 c, float sharp) {
	return smoothstep(0.0, 1.0, w * sharp - (1.0 - dot(c, vec3(0.333))) * (sharp - 1.0) * 0.5);
}

void fragment() {
	vec2 p = wpos.xz;
	float dist = length(wpos - CAMERA_POSITION_WORLD);
	float far_t = smoothstep(25.0, 120.0, dist);
	vec3 n = terrain_normal(p, hm_cell);
	vec4 s = sample_splat(p);
	float macro = fbm3(p * 0.012);
	float macro2 = fbm3(p * 0.0021 + 7.0);
	float slope = 1.0 - n.y;

	// Base: grass/meadow, with a 0.23x second sample faded in with distance to hide tiling.
	float meadow_w = smoothstep(0.35, 0.75, macro);
	vec4 g0 = mix(alb(L_GRASS, p * TILE_GRASS), alb(L_MEADOW, p * TILE_GRASS * 0.93), meadow_w);
	vec4 g1 = mix(alb(L_GRASS, p * TILE_GRASS * 0.23 + 0.37), alb(L_MEADOW, p * TILE_GRASS * 0.21 + 0.11), meadow_w);
	vec3 col = mix(g0.rgb, (g0.rgb + g1.rgb) * 0.5, far_t) * grass_tint;
	vec3 tn = mix(nrm(L_GRASS, p * TILE_GRASS), nrm(L_MEADOW, p * TILE_GRASS * 0.93), meadow_w);
	float rough = 0.92;

	// Forest floor.
	vec4 fc = alb(L_FOREST, p * TILE_FOREST);
	float fw = hblend(s.a * 0.9, fc.rgb, 1.4);
	col = mix(col, fc.rgb, fw);
	tn = mix(tn, nrm(L_FOREST, p * TILE_FOREST), fw);

	// Fields, by splat B: plowed soil (~0.33), green crop rows (~0.62), ripe wheat (1.0). Field edges pass through
	// the lower bands briefly, which reads as a soil margin around each field.
	float crop = smoothstep(0.8, 0.95, s.b);
	float green = smoothstep(0.5, 0.56, s.b) * (1.0 - smoothstep(0.68, 0.74, s.b));
	float plow = smoothstep(0.2, 0.27, s.b) * (1.0 - smoothstep(0.42, 0.48, s.b));
	float soil = max(plow, green * 0.75);
	col = mix(col, alb(L_FIELD, p * TILE_FIELD).rgb, soil);
	tn = mix(tn, nrm(L_FIELD, p * TILE_FIELD), soil);
	vec3 rows = mix(vec3(0.17, 0.26, 0.07), vec3(0.30, 0.40, 0.12), vnoise(p * 0.35));
	col = mix(col, rows * (0.8 + 0.2 * sin(dot(p, vec2(2.3, 0.7)))), green * 0.65);
	vec3 wheat = mix(vec3(0.62, 0.52, 0.28), vec3(0.72, 0.62, 0.34), vnoise(p * 0.5));
	col = mix(col, wheat * (0.85 + 0.15 * sin(p.x * 3.1 + p.y * 0.4)), crop * 0.85);

	// Dirt shoulders blending into the packed road core.
	float core = smoothstep(0.55, 0.95, s.r);
	vec3 rc = mix(alb(L_DIRT, p * TILE_DIRT).rgb, alb(L_ROAD, p * TILE_ROAD).rgb, core);
	float rw = hblend(s.r, rc, 1.5);
	col = mix(col, rc, rw);
	tn = mix(tn, mix(nrm(L_DIRT, p * TILE_DIRT), nrm(L_ROAD, p * TILE_ROAD), core), rw);
	rough = mix(rough, 0.97, rw);

	// Cobblestone streets and plazas.
	float cw = smoothstep(0.0, 1.0, s.g * 1.6 - 0.3);
	col = mix(col, alb(L_COBBLE, p * TILE_COBBLE).rgb, cw);
	tn = mix(tn, nrm(L_COBBLE, p * TILE_COBBLE), cw);
	rough = mix(rough, 0.8, cw);

	// Rock on steep slopes, biplanar-projected so cliffs do not stretch.
	float rkw = smoothstep(ROCK_SLOPE_START, ROCK_SLOPE_FULL, slope + (macro - 0.5) * 0.10);
	rkw = max(rkw, smoothstep(0.55, 0.9, macro2) * smoothstep(0.10, 0.2, slope) * 0.6);
	vec3 bw3 = pow(abs(n), vec3(4.0));
	bw3 /= (bw3.x + bw3.y + bw3.z);
	vec3 rock = alb(L_ROCK, wpos.zy * TILE_ROCK).rgb * bw3.x + alb(L_ROCK, p * TILE_ROCK).rgb * bw3.y + alb(L_ROCK, wpos.xy * TILE_ROCK).rgb * bw3.z;
	col = mix(col, rock, rkw);
	tn = mix(tn, nrm(L_ROCK, p * TILE_ROCK), rkw);
	rough = mix(rough, 0.85, rkw);

	// Snow above the snow line on gentle slopes.
	float sw = smoothstep(snow_line, snow_line + 40.0, wpos.y + (macro - 0.5) * 60.0) * (1.0 - smoothstep(0.35, 0.55, slope));
	col = mix(col, alb(L_SNOW, p * TILE_SNOW).rgb, sw);
	tn = mix(tn, nrm(L_SNOW, p * TILE_SNOW), sw);
	rough = mix(rough, 0.6, sw);

	// Sandy beaches and pale wet sand along the sea and lake shores; seabed darkens with depth.
	float beach = 1.0 - smoothstep(1.4, 3.4, wpos.y + (macro - 0.5) * 1.6);
	vec3 sand = alb(L_DIRT, p * TILE_DIRT).rgb * vec3(1.22, 1.1, 0.86);
	col = mix(col, sand, beach * (1.0 - cw));
	col *= mix(1.0, 0.55, smoothstep(0.0, -12.0, wpos.y));
	rough = mix(rough, 0.9, beach);

	// Macro colour variation + far forest canopy.
	col *= mix(0.86, 1.10, macro) * mix(0.92, 1.05, macro2);
	float canopy = s.a * smoothstep(canopy_fade.x, canopy_fade.y, dist);
	col = mix(col, canopy_color * (0.8 + 0.4 * vnoise(p * 0.08)), canopy * 0.9);

	// Detail normals fade with distance (approximate world-space perturbation for XZ-projected maps).
	float nstr = mix(0.6, 0.15, far_t);
	vec3 wn = normalize(vec3(n.x + tn.x * nstr, n.y, n.z + tn.y * nstr));
	ALBEDO = col;
	ROUGHNESS = rough;
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
}
