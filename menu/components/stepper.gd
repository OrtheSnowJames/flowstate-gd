@tool
extends PanelContainer

# settings row values and arrow signals

signal left_pressed
signal right_pressed

@export var row_label: String = "":
	set(value):
		row_label = value
		if is_inside_tree():
			_update_labels()

@export var amount_text: String = "":
	set(value):
		amount_text = value
		if is_inside_tree():
			_update_labels()


func _ready() -> void:
	_update_labels()
	$Row/LeftArrow.pressed.connect(func() -> void: left_pressed.emit())
	$Row/RightArrow.pressed.connect(func() -> void: right_pressed.emit())


func _update_labels() -> void:
	if has_node("Row/RowLabel"):
		$Row/RowLabel.text = row_label
	if has_node("Row/AmountLabel"):
		$Row/AmountLabel.text = amount_text
