// Poolk ocean appearance adapted for baked, curved splash meshes.
// The mesh supplies its own shape/normals; no swell displacement or wake history.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_lambert, specular_schlick_ggx;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec4 color_shallow : source_color = vec4(0.12, 0.34, 0.52, 0.5411765);
uniform vec4 color_deep : source_color = vec4(0.025, 0.10, 0.22, 0.3882353);
uniform vec4 color_foam : source_color = vec4(0.5700089, 0.5597274, 0.5442967, 0.69803923);
uniform float wave_scale = 8.0;
uniform float wave_speed = 3.0;
uniform float water_world_scale = 0.1;
uniform float noise_seed = 100.0;
uniform float chop_scale = 0.5;
uniform float chop_drift = 0.015;
uniform float chop_contrast = 0.7;
uniform float chop_max = 0.2;
uniform float normal_strength = 8.0;
uniform float baked_normal_detail : hint_range(0.0, 1.0) = 0.08;
uniform float caustic_scale = 2.5;
uniform float caustic_speed = 0.25;
uniform float caustic_strength = 0.8;
uniform float foam_distance = 0.45;
uniform float foam_strength = 0.4;
uniform vec3 sun_dir = vec3(0.5, 0.8, 0.3);
uniform vec4 shimmer_color : source_color = vec4(1.0, 0.97, 0.82, 1.0);
uniform float shimmer_str = 0.5;
uniform float shininess = 80.0;
uniform float opacity : hint_range(0.0, 1.0) = 0.6;
varying vec3 world_pos;

float hash(vec2 p) {
	p = fract(p * vec2(127.1 + noise_seed, 311.7 + noise_seed));
	p += dot(p, p + 17.5);
	return fract(p.x * p.y);
}
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x),
		mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
float choppiness(vec2 p, float t) {
	vec2 s = p * chop_scale + vec2(t * chop_drift, t * chop_drift * 0.75);
	float value = (noise(s) + noise(s * 1.7 + 3.4)) * 0.5;
	// Poolk deliberately uses reversed thresholds in its current material.
	float span = chop_max - chop_contrast;
	float f = clamp((value - chop_contrast) / (abs(span) < 0.0001 ? 0.0001 : span), 0.0, 1.0);
	return f * f * (3.0 - 2.0 * f);
}
vec2 surface_normal(vec2 p, float t) {
	float e = 0.1;
	float chop = mix(0.15, 1.0, choppiness(p, t));
	float n0 = noise(p + vec2(t * 0.4, t * 0.3));
	float nx = noise(p + vec2(e, 0) + vec2(t * 0.4, t * 0.3));
	float ny = noise(p + vec2(0, e) + vec2(t * 0.4, t * 0.3));
	float n1 = noise(p * 2.3 + vec2(-t * 0.5, t * 0.2));
	float nx1 = noise(p * 2.3 + vec2(e, 0) + vec2(-t * 0.5, t * 0.2));
	float ny1 = noise(p * 2.3 + vec2(0, e) + vec2(-t * 0.5, t * 0.2));
	return vec2((nx - n0) + (nx1 - n1), (ny - n0) + (ny1 - n1)) / e * chop;
}
float caustics(vec2 p, float t) {
	float a = noise(p + vec2(sin(t * 0.7), cos(t * 0.5)) * 0.3);
	float b = noise(p * 1.7 + vec2(cos(t * 0.9), sin(t * 0.8)) * 0.3);
	return pow(min(a, b), 2.5);
}
void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	vec2 sxz = world_pos.xz / max(water_world_scale, 0.001);
	vec2 pattern = sxz / max(wave_scale, 0.001);
	float chop = choppiness(pattern, TIME * wave_speed);
	vec3 col = mix(color_deep.rgb, color_shallow.rgb, chop);

	float raw_depth = texture(depth_tex, SCREEN_UV).r;
	#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 background = INV_PROJECTION_MATRIX * vec4(vec3(SCREEN_UV, raw_depth) * 2.0 - 1.0, 1.0);
	#else
	vec4 background = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw_depth, 1.0);
	#endif
	background.xyz /= background.w;
	float separation = max(0.0, -background.z + VERTEX.z);
	float edge_foam = 1.0 - smoothstep(0.0, max(foam_distance, 0.001), separation);
	col = mix(col, color_foam.rgb, edge_foam * foam_strength);

	vec3 base_normal = normalize(NORMAL);
	if (!FRONT_FACING) { base_normal = -base_normal; }
	vec3 world_normal = normalize(mat3(INV_VIEW_MATRIX) * base_normal);
	vec2 wn = surface_normal(pattern, TIME * wave_speed);
	vec3 detail = vec3(wn.x, 0.0, wn.y) * normal_strength * baked_normal_detail;
	detail -= world_normal * dot(detail, world_normal);
	world_normal = normalize(world_normal + detail);
	NORMAL = normalize(mat3(VIEW_MATRIX) * world_normal);

	float caus = caustics(sxz / max(caustic_scale, 0.001), TIME * caustic_speed);
	col = clamp(col + vec3(caus * caustic_strength * 0.15), 0.0, 1.0);
	vec3 world_view = normalize(mat3(INV_VIEW_MATRIX) * VIEW);
	vec3 half_v = normalize(normalize(sun_dir) + world_view);
	float sun_spec = pow(max(0.0, dot(world_normal, half_v)), shininess);
	EMISSION = shimmer_color.rgb * sun_spec * shimmer_str;
	ALBEDO = col;
	ROUGHNESS = 0.0;
	SPECULAR = 0.9;
	METALLIC = 0.0;
	ALPHA = mix(0.75, 0.92, chop) * opacity;
}
