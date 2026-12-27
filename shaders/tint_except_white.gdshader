shader_type canvas_item;

// Exposes a color picker in the Inspector
uniform vec4 tint_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float white_tolerance : hint_range(0.0, 0.2) = 0.01;

void fragment() {
	float dist_from_white = distance(COLOR.rgb, vec3(1.0));
	if (dist_from_white > white_tolerance) {
		vec4 pixel = texture(TEXTURE, UV);

	    if (pixel.a > 0.0) {
			float brightness = max(pixel.r, max(pixel.g, pixel.b));

			bool is_black = brightness < 0.2;

			bool is_grey = (
			    abs(pixel.r - pixel.g) < 0.03 &&
			    abs(pixel.g - pixel.b) < 0.03
			);

			if (!is_grey && !is_black) {
				COLOR = tint_color;
			}
	    } 
	}
}