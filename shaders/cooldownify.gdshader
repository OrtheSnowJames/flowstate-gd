shader_type canvas_item;

uniform float fully_black : hint_range(0.0, 1.0) = 0.0;
uniform vec3 black_color: source_color = vec3(0.0, 0.0, 0.0);

void fragment() {
	COLOR.rgb = mix(COLOR.rgb, black_color, fully_black);
}
