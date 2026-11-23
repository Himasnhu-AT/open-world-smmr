// spatial_fauna_walk.gdshader
// Ironvale — procedural gait for unrigged animal models (cattle, sheep, deer, poultry).
// Author: Ironvale team (generated with Claude Code).
// Purpose: the library animals are static meshes, so the walk is done in the vertex shader in world space:
// everything below leg_height swings fore and aft (diagonal legs together), and the neck and head, the part
// in front of the shoulder and above the legs, dip when the animal grazes or pecks.
// Pipeline: Forward+ desktop. Budget: 1 texture read per pixel. No variants.
shader_type spatial;
render_mode world_vertex_coords, cull_back, diffuse_burley;

group_uniforms material;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform float roughness_value : hint_range(0.0, 1.0) = 0.85;
group_uniforms;

group_uniforms species;
/** Height in metres below which a vertex belongs to a leg. */
uniform float leg_height = 0.7;
/** Fore-and-aft reach of a hoof at full stride (metres). */
uniform float stride_reach = 0.22;
/** How high a hoof lifts in mid-swing (metres). */
uniform float hoof_lift = 0.06;
/** Distance in front of the body centre where the neck begins (metres). */
uniform float neck_start = 0.3;
/** Length over which the neck reaches full motion (metres). */
uniform float neck_length = 0.6;
/** How far the muzzle drops when grazing (metres). */
uniform float graze_drop = 0.7;
group_uniforms;

/** xyz: where the animal stands; w: gait phase (radians, advances as it walks). */
instance uniform vec4 pose_place = vec4(0.0);
/** xy: unit forward direction (world XZ); z: stride 0..1 (0 standing); w: graze 0..1. */
instance uniform vec4 pose_gait = vec4(0.0, 1.0, 0.0, 0.0);

void vertex() {
	vec3 rel = VERTEX - pose_place.xyz;
	vec2 fwd = pose_gait.xy;
	float along = dot(rel.xz, fwd);
	float side = dot(rel.xz, vec2(fwd.y, -fwd.x));
	// 1 at the hoof, 0 at the belly
	float leg = 1.0 - smoothstep(0.0, leg_height, rel.y);
	// front-left with hind-right, front-right with hind-left
	float phase = pose_place.w + (step(0.0, along) + step(0.0, side)) * PI;
	float stride = pose_gait.z;
	VERTEX.xz += fwd * sin(phase) * stride_reach * stride * leg;
	VERTEX.y += max(0.0, cos(phase)) * hoof_lift * stride * leg * step(0.03, rel.y);
	// body bob while walking, slow breathing while standing
	float body = 1.0 - leg;
	VERTEX.y += (sin(pose_place.w * 2.0) * 0.012 * stride + sin(TIME * 1.4 + pose_place.x) * 0.003) * body;
	// neck and head
	float neck = smoothstep(neck_start, neck_start + neck_length, along) * smoothstep(leg_height * 0.75, leg_height * 1.25, rel.y);
	float graze = pose_gait.w;
	VERTEX.y -= neck * graze * graze_drop;
	VERTEX.xz += fwd * neck * graze * graze_drop * 0.25;
}

void fragment() {
	ALBEDO = texture(albedo_tex, UV).rgb * albedo_color.rgb;
	ROUGHNESS = roughness_value;
	SPECULAR = 0.3;
}
