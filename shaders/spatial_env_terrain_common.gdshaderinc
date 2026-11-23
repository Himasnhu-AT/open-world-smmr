// spatial_env_terrain_common.gdshaderinc
// Ironvale — shared heightmap/splat sampling + cheap value noise used by the terrain and grass shaders.
// Target: Forward+ (desktop, Apple Silicon). Height is a float (RF) texture, 2 m per texel.

group_uniforms world_data;
/** Baked float heightmap (metres), one texel per hm_cell metres. */
uniform sampler2D heightmap : filter_linear, repeat_disable;
/** Baked splat: R dirt/road, G cobble, B signed distance to the road centre line (0.5 = on it, +-8 m), A forest floor. */
uniform sampler2D splatmap : filter_linear_mipmap, repeat_disable;
/** Baked field map, sampled unfiltered: R crop id * 20 / 255, B row direction (0..1 = 0..PI), A per-field tint. */
uniform sampler2D fieldmap_ids : filter_nearest, repeat_disable;
/** The same field map, filtered: G = how much of the pixel is field (soft edge along the balks). */
uniform sampler2D fieldmap_cover : filter_linear_mipmap, repeat_disable;
/** Half the world width in metres (world spans -half..+half). */
uniform float world_half = 2048.0;
/** Metres between heightmap samples. */
uniform float hm_cell = 2.0;
/** Heightmap resolution in texels per side. */
uniform float hm_n = 2049.0;
group_uniforms;

// World XZ -> heightmap UV (texel centres sit on world sample points).
// Beyond the world edge the heightmap is mirrored, so the rim mountains continue naturally into the distance.
vec2 mirror_world(vec2 p) {
	vec2 a = abs(p);
	vec2 m = mix(p, sign(p) * (2.0 * world_half - a), step(world_half, a));
	return clamp(m, vec2(-world_half), vec2(world_half));
}
vec2 hm_uv(vec2 p) {
	return ((mirror_world(p) + world_half) / hm_cell + 0.5) / hm_n;
}
// UV clamped to the world (no mirroring): used for the splat map so fields, roads and towns never repeat.
vec2 hm_uv_clamped(vec2 p) {
	return ((clamp(p, vec2(-world_half), vec2(world_half)) + world_half) / hm_cell + 0.5) / hm_n;
}
// Metres outside the world square (0 inside).
float outside_dist(vec2 p) {
	vec2 d = abs(p) - world_half;
	return max(max(d.x, d.y), 0.0);
}
// Splat for any point: real data inside the world, plain forested mountainside beyond it.
vec4 sample_splat(vec2 p) {
	float inside = 1.0 - smoothstep(0.0, 40.0, outside_dist(p));
	return mix(vec4(0.0), texture(splatmap, hm_uv_clamped(p)), inside);
}
// Crop ids written by the baker (tools/worldgen/bake.mjs FIELD_ID).
const int CROP_PLOWED = 1;
const int CROP_CLOVER = 8;
const int CROP_TURNIP = 9;
const int CROP_STUBBLE = 10;
const int CROP_HAY = 11;
const int CROP_PASTURE = 12;
const int CROP_COUNT = 13;
// Colour of each crop's canopy seen from above (linear), indexed by crop id.
const vec3 CROP_TOP[13] = vec3[13](
	vec3(0.20, 0.30, 0.10),  // 0 none
	vec3(0.17, 0.12, 0.08),  // 1 ploughed soil
	vec3(0.42, 0.29, 0.09),  // 2 wheat, ripe
	vec3(0.38, 0.33, 0.12),  // 3 barley
	vec3(0.30, 0.31, 0.14),  // 4 rye
	vec3(0.23, 0.31, 0.10),  // 5 oats, still green
	vec3(0.15, 0.24, 0.27),  // 6 flax in flower
	vec3(0.52, 0.43, 0.03),  // 7 rape in flower
	vec3(0.10, 0.23, 0.06),  // 8 clover
	vec3(0.08, 0.20, 0.08),  // 9 turnips
	vec3(0.38, 0.30, 0.14),  // 10 stubble
	vec3(0.23, 0.30, 0.09),  // 11 mown hay meadow
	vec3(0.15, 0.26, 0.06)   // 12 pasture
);
// Height of the standing crop in metres (0 = drawn by the ground/grass only).
const float CROP_HEIGHT[13] = float[13](0.0, 0.0, 1.05, 0.85, 1.45, 0.95, 0.70, 1.15, 0.0, 0.38, 0.14, 0.0, 0.0);
// How much of the soil the crop hides when you stand in it (0 bare .. 1 closed canopy).
const float CROP_COVER[13] = float[13](0.0, 0.0, 1.0, 1.0, 1.0, 1.0, 0.95, 1.0, 0.9, 0.55, 0.6, 0.85, 0.8);
// Spacing in metres of visible rows/furrows (0 = sown broadcast, no rows).
const float CROP_ROWS[13] = float[13](0.0, 0.9, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.9, 0.55, 2.4, 0.0);

// Field at a world position: x crop id (0 none), y coverage 0..1, z row direction (radians), w per-field tint 0..1.
vec4 sample_field(vec2 p) {
	vec2 uv = hm_uv_clamped(p);
	vec4 ids = texture(fieldmap_ids, uv);
	float cover = texture(fieldmap_cover, uv).g * (1.0 - step(0.001, outside_dist(p)));
	float id = floor(ids.r * 12.75 + 0.5);
	return vec4(id, cover * step(0.5, id), ids.b * 3.14159265, ids.a);
}
// Height: the baked heightmap inside the world; the island sits in open sea, so beyond the edge the seabed
// keeps sloping down (no repeated land).
float sample_h(vec2 p) {
	float h = texture(heightmap, hm_uv_clamped(p)).r;
	float o = outside_dist(p);
	return mix(h, -45.0 - o * 0.02, smoothstep(0.0, 300.0, o));
}
// Central-difference normal; e = sample offset in metres.
vec3 terrain_normal(vec2 p, float e) {
	float hl = sample_h(p - vec2(e, 0.0));
	float hr = sample_h(p + vec2(e, 0.0));
	float hd = sample_h(p - vec2(0.0, e));
	float hu = sample_h(p + vec2(0.0, e));
	return normalize(vec3(hl - hr, 2.0 * e, hd - hu));
}
float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x), mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x), u.y);
}
// 3-octave value-noise FBM, range ~0..1.
float fbm3(vec2 p) {
	return vnoise(p) * 0.5 + vnoise(p * 2.03) * 0.3 + vnoise(p * 4.11) * 0.2;
}
