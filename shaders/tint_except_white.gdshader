shader_type canvas_item;

// Exposes a color picker in the Inspector
uniform vec4 tint_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float white_tolerance : hint_range(0.0, 0.2) = 0.01;

void fragment() {
	float dist_from_white = distance(COLOR.rgb, vec3(1.0));
	if (dist_from_white > white_tolerance) {
    	COLOR *= tint_color;
	}
}