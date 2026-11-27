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

group_uniforms day_night;
/** 0 = night, 1 = day. Driven by SkyAndLight (the scene light doubles as the moon at night, so its direction cannot tell). */
uniform float day_amount = 1.0;
/** True direction to the sun, also when it is below the horizon. */
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
/** Direction to the moon. */
uniform vec3 moon_direction = vec3(0.3, 0.6, -0.5);
uniform vec3 night_zenith : source_color = vec3(0.03, 0.05, 0.11);
uniform vec3 night_horizon : source_color = vec3(0.09, 0.13, 0.21);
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

// One star per cell of a direction-space grid; most cells are empty.
float star(vec3 d) {
	vec3 p = d * 140.0;
	vec3 cell = floor(p);
	vec3 f = fract(p) - 0.5;
	float h = fract(sin(dot(cell, vec3(127.1, 311.7, 74.7))) * 43758.5453);
	float lit = step(0.985, h);
	float size = mix(0.10, 0.22, fract(h * 37.0));
	float twinkle = 0.75 + 0.25 * sin(TIME * (1.5 + fract(h * 91.0) * 3.0) + h * 40.0);
	return lit * smoothstep(size, 0.0, length(f)) * twinkle;
}

void sky() {
	vec3 d = EYEDIR;
	float sun_h = sun_direction.y;
	float up = clamp(d.y, 0.0, 1.0);
	float night = 1.0 - day_amount;
	vec3 day_col = mix(horizon_color, zenith_color, pow(up, 0.55));
	vec3 night_col = mix(night_horizon, night_zenith, pow(up, 0.5));
	// warm horizon near the sun at low sun angles (dawn and dusk)
	float sun_dot = max(dot(d, normalize(sun_direction)), 0.0);
	float low_sun = (1.0 - smoothstep(0.0, 0.45, sun_h)) * smoothstep(-0.25, 0.0, sun_h);
	day_col = mix(day_col, sunset_color, pow(sun_dot, 6.0) * low_sun * (1.0 - up) * 0.9);
	vec3 col = mix(night_col, day_col, day_amount);
	col += sunset_color * pow(sun_dot, 10.0) * low_sun * (1.0 - up) * 0.35 * night;
	// below the horizon: hazy distant sea
	col = mix(col, mix(horizon_color, ground_color, 0.6) * mix(0.05, 1.0, day_amount), smoothstep(0.0, -0.25, d.y));
	// sun disc + halo by day
	col += LIGHT0_COLOR * LIGHT0_ENERGY * (smoothstep(0.9994, 0.9998, sun_dot) * 6.0 + pow(sun_dot, 280.0) * 0.6) * step(0.0, d.y) * day_amount;
	// stars and moon by night
	float moon_dot = max(dot(d, normalize(moon_direction)), 0.0);
	float sky_only = step(0.0, d.y) * night * night;
	col += vec3(0.85, 0.9, 1.0) * star(d) * 1.4 * sky_only * smoothstep(0.02, 0.25, d.y);
	col += vec3(0.92, 0.94, 1.0) * (smoothstep(0.99955, 0.9998, moon_dot) * 2.2 + pow(moon_dot, 90.0) * 0.10) * sky_only;
	if (!AT_CUBEMAP_PASS && d.y > 0.0) {
		vec2 uv = d.xz / (d.y + 0.12) * cloud_scale + TIME * cloud_speed * vec2(1.0, 0.4);
		float c = fbm(uv);
		float cov = smoothstep(1.0 - cloud_cover, 1.0 - cloud_cover + 0.35, c);
		float shade = fbm(uv + sun_direction.xz * 0.05);
		vec3 ccol = mix(vec3(1.0), vec3(0.62, 0.66, 0.72), smoothstep(0.3, 0.8, shade));
		ccol *= mix(0.035, 1.0, day_amount);
		ccol = mix(ccol, sunset_color * 0.9, low_sun * 0.45 * day_amount);
		ccol += vec3(0.05, 0.06, 0.09) * pow(moon_dot, 6.0) * night;      // moonlit cloud edges
		col = mix(col, ccol, cov * smoothstep(0.0, 0.12, d.y) * 0.92);
	}
	COLOR = col;
}
