extends Node3D

@onready var _camera: Camera3D = $Camera3D
@onready var _splash = $Splash
@onready var _player: AnimationPlayer = $Splash/AnimationPlayer
@onready var _status: Label = $Overlay/Status

var _yaw: float = 0.62
var _pitch: float = 0.45
var _distance: float = 10.5
var _paused: bool = false


func _ready() -> void:
	_update_camera()
	_splash.loop = true
	_splash.hide_on_finish = false
	_splash.play()


func _process(_delta: float) -> void:
	_status.text = "Frame %02d / 64  ·  %s" % [_splash.frame + 1, "Paused" if _paused else "Playing"]


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
		_yaw -= event.relative.x * 0.008
		_pitch = clampf(_pitch + event.relative.y * 0.006, 0.12, 1.35)
		_update_camera()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_distance = maxf(4.5, _distance * 0.9)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_distance = minf(20.0, _distance * 1.1)
		_update_camera()
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_SPACE:
			_paused = not _paused
			if _paused:
				_player.pause()
			else:
				_player.play()
		elif event.physical_keycode == KEY_R:
			_paused = false
			_splash.play()


func _update_camera() -> void:
	var target := Vector3(0.0, 0.45, 0.0)
	_camera.position = target + Vector3(sin(_yaw) * cos(_pitch), sin(_pitch), cos(_yaw) * cos(_pitch)) * _distance
	_camera.look_at(target, Vector3.UP)
