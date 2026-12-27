@tool
extends Control

@export var setting_name: String = "Setting":
	set(value):
		setting_name = value
		_update_labels()

@export var amount_text: String = "0":
	set(value):
		amount_text = value
		_update_labels()

@onready var h_slider: HSlider = $HSlider


func _ready() -> void:
	_update_labels()


func _update_labels() -> void:
	var label := get_node_or_null("Row/RowLabel") as Label
	var amount := get_node_or_null("Row/AmountLabel") as Label
	if label:
		label.text = setting_name
	if amount:
		amount.text = amount_text


func bind_to_change(callback: Callable) -> void:
	if not h_slider.value_changed.is_connected(callback):
		h_slider.value_changed.connect(callback)


func set_min_max_step(minimum: float, maximum: float, increment: float) -> void:
	# Range changes can clamp the value; configuration must not save a setting.
	var was_blocked := h_slider.is_blocking_signals()
	h_slider.set_block_signals(true)
	h_slider.min_value = minimum
	h_slider.max_value = maximum
	h_slider.step = increment
	h_slider.set_block_signals(was_blocked)


func set_value_no_signal(value: float) -> void:
	h_slider.set_value_no_signal(value)
