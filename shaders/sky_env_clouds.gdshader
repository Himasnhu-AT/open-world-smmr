// sky_env_clouds.gdshader
// Ironvale — sky with procedural drifting clouds. Author: Ironvale team (generated with Claude Code).
// Purpose: physically-tinted gradient sky, sun disc, and value-noise cumulus layer; clouds are skipped in the
// radiance cubemap pass to keep reflections cheap.
// Pipeline: Forward+. Budget: 2 fbm evaluations per sky pixel.
shader_type sky;

group_uniforms sky_colors;
uniform vec3 zenith_color : source_color = vec3(0.23, 0.42, 0.72);
uniform vec3 horizon_color : source_color = vec3(0.70, 0.78, 0.86);
/** Below the horizon the island is surrounded by sea, so this matches hazy distant water. */
uniform vec3 ground_color : source_color = vec3(0.42, 0.50, 0.56);
uniform vec3 sunset_color : source_color = vec3(1.0, 0.55, 0.28);
group_uniforms;

group_uniforms clouds;
/** 0 = clear, 1 = overcast. */
uniform float cloud_cover = 0.48;
uniform float cloud_speed = 0.004;
uniform float cloud_scale = 0.9;
group_uniforms;

float hash(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float vn(vec2 p) { vec2 i = floor(p); vec2 f = fract(p); vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y); }
float fbm(vec2 p) { float s = 0.0; float a = 0.5; for (int i = 0; i < 5; i++) { s += a * vn(p); p = p * 2.02 + 3.1; a *= 0.5; } return s; }

void sky() {
	vec3 d = EYEDIR;
	float sun_h = LIGHT0_DIRECTION.y;
	float up = clamp(d.y, 0.0, 1.0);
	vec3 col = mix(horizon_color, zenith_color, pow(up, 0.55));
	// warm horizon near the sun at low sun angles
	float sun_dot = max(dot(d, LIGHT0_DIRECTION), 0.0);
	float low_sun = 1.0 - smoothstep(0.0, 0.45, sun_h);
	col = mix(col, sunset_color, pow(sun_dot, 6.0) * low_sun * (1.0 - up) * 0.9);
	// darken at night
	col *= mix(0.06, 1.0, smoothstep(-0.15, 0.15, sun_h));
	col = mix(col, mix(horizon_color, ground_color, 0.6) * mix(0.1, 1.0, smoothstep(-0.1, 0.2, sun_h)), smoothstep(0.0, -0.25, d.y));
	// sun disc + halo
	col += LIGHT0_COLOR * LIGHT0_ENERGY * (smoothstep(0.9994, 0.9998, sun_dot) * 6.0 + pow(sun_dot, 280.0) * 0.6) * step(0.0, d.y);
	if (!AT_CUBEMAP_PASS && d.y > 0.0) {
		vec2 uv = d.xz / (d.y + 0.12) * cloud_scale + TIME * cloud_speed * vec2(1.0, 0.4);
		float c = fbm(uv);
		float cov = smoothstep(1.0 - cloud_cover, 1.0 - cloud_cover + 0.35, c);
		float shade = fbm(uv + LIGHT0_DIRECTION.xz * 0.05);
		vec3 ccol = mix(vec3(1.0), vec3(0.62, 0.66, 0.72), smoothstep(0.3, 0.8, shade));
		ccol *= mix(0.08, 1.0, smoothstep(-0.1, 0.2, sun_h));
		ccol = mix(ccol, sunset_color * 0.9, low_sun * 0.45 * smoothstep(0.0, 0.3, sun_h + 0.2));
		col = mix(col, ccol, cov * smoothstep(0.0, 0.12, d.y) * 0.92);
	}
	COLOR = col;
}
