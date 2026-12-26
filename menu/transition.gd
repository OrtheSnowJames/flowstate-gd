# full screen overlay for menu transitions and connection status a blur menu blur_overlay gdshader
extends CanvasLayer

const _BLUR_DURATION := 0.35
const _FADE_DURATION := 0.4
const _STATUS_DURATION := 0.25
const BLACK_SCREEN_TIMEOUT_MSEC := 20000

@onready var _blur_rect: ColorRect = $Blur
@onready var _blur_mat: ShaderMaterial = $Blur.material
@onready var _fade_rect: ColorRect = $Fade
@onready var _status_label: Label = $Status

var _blur_tween: Tween
var _fade_tween: Tween
var _status_tween: Tween
var _black_since_msec := -1


func _ready() -> void:
	_status_label.resized.connect(_fit_status)
	get_viewport().size_changed.connect(_fit_status)
	_fit_status()


func _fit_status() -> void:
	var available := get_viewport().get_visible_rect().size * 0.84
	_status_label.pivot_offset = _status_label.size * 0.5
	var fit := minf(1.0, minf(available.x / maxf(_status_label.size.x, 1.0), available.y / maxf(_status_label.size.y, 1.0)))
	_status_label.scale = Vector2.ONE * fit


func _process(_delta: float) -> void:
	_check_black_screen(Time.get_ticks_msec())


func _check_black_screen(now: int) -> void:
	if _fade_rect.color.a < 0.99:
		_black_since_msec = -1
		return
	if _black_since_msec < 0:
		_black_since_msec = now
	elif now - _black_since_msec >= BLACK_SCREEN_TIMEOUT_MSEC:
		_black_since_msec = -1
		Net.black_screen_timeout()


func reset_overlays() -> void:
	for tween in [_fade_tween, _blur_tween, _status_tween]:
		if tween and tween.is_valid():
			tween.kill()
	_set_fade(0.0)
	_set_blur(0.0)
	_status_label.modulate.a = 0.0
	_black_since_msec = -1


# brings the blur darken in awaitable resolves once the tween finishes so callers can
func blur_in() -> void:
	await _tween_blur(1.0)


# same in reverse
func blur_out() -> void:
	await _tween_blur(0.0)


# every _tween_ below awaits a wall clock timer rather than the tweens own finished
func _tween_blur(target: float) -> void:
	if _blur_tween and _blur_tween.is_valid():
		_blur_tween.kill()
	var from: float = _blur_mat.get_shader_parameter("amount")
	_blur_tween = create_tween()
	_blur_tween.tween_method(
		_set_blur,
		from, target, _BLUR_DURATION)
	await get_tree().create_timer(_BLUR_DURATION).timeout


func _set_blur(amount: float) -> void:
	_blur_mat.set_shader_parameter("amount", amount)
	_blur_rect.visible = amount > 0.0 and not VR.immersive


# fades the whole screen to solid black awaitable the intended use is await transition
func fade_to_black() -> void:
	await _tween_fade(1.0)


func fade_from_black() -> void:
	await _tween_fade(0.0)


func _tween_fade(target: float) -> void:
	if _fade_tween and _fade_tween.is_valid():
		_fade_tween.kill()
	var from := _fade_rect.color.a
	_fade_tween = create_tween()
	_fade_tween.tween_method(
		_set_fade,
		from, target, _FADE_DURATION)
	await get_tree().create_timer(_FADE_DURATION).timeout


func _set_fade(amount: float) -> void:
	_fade_rect.color.a = amount
	_fade_rect.visible = amount > 0.0 and not VR.immersive


# status text e g connecting faded independently of the blur fade above so a
func show_status(text: String) -> void:
	_status_label.text = text
	await _tween_status(1.0)


func hide_status() -> void:
	await _tween_status(0.0)


func _tween_status(target: float) -> void:
	if _status_tween and _status_tween.is_valid():
		_status_tween.kill()
	var from := _status_label.modulate.a
	_status_tween = create_tween()
	_status_tween.tween_method(
		func(v: float) -> void: _status_label.modulate.a = v,
		from, target, _STATUS_DURATION)
	await get_tree().create_timer(_STATUS_DURATION).timeout
