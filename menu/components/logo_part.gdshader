shader_type canvas_item;
render_mode unshaded;

uniform bool number_layer = false;

void fragment() {
	// the number is blue while the wordmark is gold and gray
	float number = step(0.002, COLOR.b - COLOR.r);
	COLOR.a *= number_layer ? number : 1.0 - number;
}
