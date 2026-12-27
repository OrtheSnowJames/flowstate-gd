shader_type canvas_item;

uniform float fully_black : hint_range(0.0, 1.0) = 0.0;
uniform vec3 black_color: source_color = vec3(0.0, 0.0, 0.0);

void fragment() {
	vec4 base_color = texture(TEXTURE, UV);
	vec3 blended_rgb = mix(base_color.rgb, black_color.rgb, fully_black);
	COLOR = vec4(blended_rgb, 1);
}
