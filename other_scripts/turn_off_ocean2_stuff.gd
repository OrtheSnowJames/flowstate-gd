extends Node3D

@export var turn_off_gui: bool = false
@export var turn_on_ad: bool = false
@export var hide_night: bool = false:
	set(val):
		hide_night = val
		if is_node_ready():
			$night_thing.visible = not hide_night


func _ready():
	if turn_off_gui:
		$gui.visible = false
	if turn_on_ad:
		$Scoreboard/ad.visible = true
	$night_thing.visible = not hide_night
