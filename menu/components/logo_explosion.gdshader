shader_type canvas_item;
render_mode unshaded, blend_add;

uniform float progress : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec2 point = (UV - 0.5) * 2.0;
	float radius = length(point);
	float angle = atan(point.y, point.x);
	float growth = 1.0 - pow(1.0 - progress, 3.0);
	float edge = mix(0.08, 0.78, growth);
	float lobes = sin(angle * 9.0 + progress * 7.0) * 0.055;
	lobes += sin(angle * 17.0 - progress * 11.0) * 0.025;
	float cloud = 1.0 - smoothstep(edge * 0.45, edge + lobes, radius);
	float core = 1.0 - smoothstep(0.0, edge * 0.65, radius);
	float ring = 1.0 - smoothstep(0.015, 0.045, abs(radius - edge));
	float sparks = pow(max(0.0, cos(angle * 13.0 + 0.7)), 28.0);
	sparks *= 1.0 - smoothstep(0.02, 0.13, abs(radius - growth * 0.94));
	float fade = pow(1.0 - progress, 1.6);
	vec3 fire = mix(vec3(1.0, 0.16, 0.025), vec3(1.0, 0.95, 0.7), core);
	COLOR = vec4(fire, max(cloud, max(ring * 0.8, sparks)) * fade) * COLOR;
}
