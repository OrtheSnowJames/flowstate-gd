extends TextureRect

const DROP_DURATION := 1.2
const BURST_START := 1.3
const BURST_DURATION := 1.1
const RETURN_DROP_DURATION := 0.75
const NUMBER_CENTER := Vector2(0.87, 0.465)

static var intro_played := false

@onready var _wordmark: TextureRect = $Wordmark
@onready var _number: TextureRect = $Number
@onready var _explosion: ColorRect = $Explosion
@onready var _explosion_sound: AudioStreamPlayer = $ExplosionSound

var _intro: Tween
var _elapsed := 0.0
var _first_visit := false
var _active := false
var _burst_played := false


func _ready() -> void:
	resized.connect(func(): _animate(_elapsed))
	visibility_changed.connect(_visibility_changed)
	_start.call_deferred()


func _visibility_changed() -> void:
	if not is_node_ready():
		return
	if is_visible_in_tree():
		_start()
	else:
		_finish()


func _start() -> void:
	if not is_visible_in_tree():
		if not intro_played:
			Music.finish_title_intro()
		return
	if _active:
		return
	_first_visit = not intro_played
	intro_played = true
	_active = true
	_burst_played = false
	if _first_visit:
		Music.hold_title_intro()
	self_modulate.a = 0.0
	_wordmark.show()
	_number.show()
	_wordmark.position = Vector2.ZERO
	_number.position = Vector2.ZERO
	_number.scale = Vector2.ONE
	_number.modulate.a = 1.0
	_animate(0.0)
	var duration := BURST_START + BURST_DURATION if _first_visit else RETURN_DROP_DURATION
	_intro = create_tween()
	_intro.tween_method(_animate, 0.0, duration, duration)
	_intro.tween_callback(_finish)


func _animate(time: float) -> void:
	if not _active:
		return
	_elapsed = time
	var above_screen := size.y + get_viewport_rect().size.y
	if not _first_visit:
		var drop := clampf(time / RETURN_DROP_DURATION, 0.0, 1.0)
		_number.position.y = -above_screen * pow(1.0 - drop, 3.0)
		return
	var fall := clampf(time / DROP_DURATION, 0.0, 1.0)
	_wordmark.position.y = -above_screen * pow(1.0 - fall, 3.0)
	if time >= DROP_DURATION and time < BURST_START:
		_wordmark.position.y = sin((time - DROP_DURATION) / (BURST_START - DROP_DURATION) * PI) * 7.0
	var drawn_size := texture.get_size() * minf(size.x / texture.get_width(), size.y / texture.get_height())
	var number_center := (size - drawn_size) * 0.5 + drawn_size * NUMBER_CENTER
	_number.pivot_offset = number_center
	var reveal := clampf((time - BURST_START - 0.08) / 0.55, 0.0, 1.0)
	_number.modulate.a = minf(reveal * 3.0, 1.0)
	_number.scale = Vector2.ONE * Tween.interpolate_value(0.45, 0.55, reveal, 1.0, Tween.TRANS_BACK, Tween.EASE_OUT)
	_explosion.size = Vector2.ONE * drawn_size.x * 0.58
	_explosion.position = number_center - _explosion.size * 0.5
	_explosion.visible = time >= BURST_START and time < BURST_START + BURST_DURATION
	_explosion.material.set_shader_parameter("progress", clampf((time - BURST_START) / BURST_DURATION, 0.0, 1.0))
	if time >= BURST_START and not _burst_played:
		_burst_played = true
		_explosion_sound.play()
		Music.finish_title_intro()


func _finish() -> void:
	if not _active:
		return
	_active = false
	if _intro and _intro.is_valid():
		_intro.kill()
	self_modulate.a = 1.0
	_wordmark.hide()
	_number.hide()
	_explosion.hide()
	if _first_visit:
		Music.finish_title_intro()


func _exit_tree() -> void:
	if _active and _first_visit:
		Music.finish_title_intro()
