// spatial_env_terrain_common.gdshaderinc
// Ironvale — shared heightmap/splat sampling + cheap value noise used by the terrain and grass shaders.
// Target: Forward+ (desktop, Apple Silicon). Height is a float (RF) texture, 2 m per texel.

group_uniforms world_data;
/** Baked float heightmap (metres), one texel per hm_cell metres. */
uniform sampler2D heightmap : filter_linear, repeat_disable;
/** Baked splat: R dirt/road, G cobble, B field (0.5 plowed / 1 crop), A forest floor. */
uniform sampler2D splatmap : filter_linear_mipmap, repeat_disable;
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
