extends TextureButton

# offsets are fractions of the button size
@export var hover_offset := Vector2.ZERO
@export var pressed_offset := Vector2.ZERO

@onready var _content: Control = $Content


func _ready() -> void:
	_create_click_mask()
	draw.connect(_sync_content)
	resized.connect(_sync_content)
	_sync_content()


func _create_click_mask() -> void:
	if texture_click_mask != null or texture_normal == null:
		return
	var image := texture_normal.get_image()
	for texture in [texture_hover, texture_pressed]:
		if texture:
			var frame: Image = texture.get_image()
			image.blend_rect(frame, Rect2i(Vector2i.ZERO, frame.get_size()), Vector2i.ZERO)
	texture_click_mask = BitMap.new()
	texture_click_mask.create_from_image_alpha(image)


func _sync_content() -> void:
	var offset := Vector2.ZERO
	match get_draw_mode():
		DRAW_HOVER:
			offset = hover_offset
		DRAW_PRESSED, DRAW_HOVER_PRESSED:
			offset = pressed_offset
	_content.position = offset * size
