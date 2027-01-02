extends HBoxContainer

signal appearance_changed
signal turn_requested(angle: float)

const Hairstyles := preload("res://water/player/hairstyles.gd")

@onready var _styles: OptionButton = $Panel/Options/Style/Choice
@onready var _brown: Button = $Panel/Options/Color/Buttons/Brown
@onready var _blond: Button = $Panel/Options/Color/Buttons/Blond
var _dragging := false


func _ready() -> void:
	for style in Hairstyles.STYLE_NAMES:
		_styles.add_item(style)
	_styles.item_selected.connect(_choose_style)
	_brown.pressed.connect(_choose_color.bind(0))
	_blond.pressed.connect(_choose_color.bind(1))
	$Panel/Options/Turn/Left.pressed.connect(_turn.bind(-PI / 4.0))
	$Panel/Options/Turn/Right.pressed.connect(_turn.bind(PI / 4.0))
	$Preview.gui_input.connect(_preview_input)
	visibility_changed.connect(_refresh)
	_refresh()


func _refresh() -> void:
	_dragging = false
	_styles.select(Settings.hair_style)
	_brown.set_pressed_no_signal(Settings.hair_color == 0)
	_blond.set_pressed_no_signal(Settings.hair_color == 1)
	appearance_changed.emit()


func _choose_style(index: int) -> void:
	Settings.hair_style = index
	Settings.save_settings()
	_refresh()


func _choose_color(index: int) -> void:
	Settings.hair_color = index
	Settings.save_settings()
	_refresh()


func _turn(angle: float) -> void:
	turn_requested.emit(angle)


func _preview_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
	elif event is InputEventMouseMotion and _dragging:
		_dragging = event.button_mask & MOUSE_BUTTON_MASK_LEFT != 0
		if _dragging:
			_turn(event.relative.x * 0.01)
