@tool
extends Control


func _ready() -> void:
	resized.connect(_fit_text)
	_fit_text()


func _fit_text() -> void:
	var label: Label = $Text
	var font := label.get_theme_font("font")
	var font_size := 64
	while font_size > 12 and font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > size.x - 32.0:
		font_size -= 1
	for child in get_children():
		child.add_theme_font_size_override("font_size", font_size)
