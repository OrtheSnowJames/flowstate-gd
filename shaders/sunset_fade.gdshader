shader_type spatial;
render_mode unshaded, fog_disabled;

uniform sampler2D sky_texture : source_color, filter_nearest, repeat_enable;
uniform vec2 uv_scale = vec2(3.0, 2.0);
uniform float black_height = -0.08;
uniform float color_height = 0.18;

varying float height;

void vertex() {
	height = VERTEX.y;
}

void fragment() {
	float fade = smoothstep(black_height, max(color_height, black_height + 0.001), height);
	ALBEDO = texture(sky_texture, UV * uv_scale).rgb * fade;
	SPECULAR = 0.0;
	ROUGHNESS = 1.0;
}
