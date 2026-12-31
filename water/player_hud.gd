extends CanvasLayer

const _AUTHORED_VIEWPORT_SIZE := Vector2(1152, 648)

@export var use_ui_scale := false
@export var water_power: Sprite2D
@export var water_attack: Sprite2D
@export var water_wall: Sprite2D
@export var water_counter: Sprite2D
@export var water_pelt: Sprite2D
@export var dodge: Sprite2D

var _icons: Array[Sprite2D] = []
var _icon_offsets: Array[Vector2] = []
var _icon_scales: Array[Vector2] = []
var _bar_layouts: Dictionary = {}


func _ready() -> void:
	for icon in [water_power, water_attack, water_wall, water_counter, water_pelt, dodge]:
		if icon == null:
			continue
		_icons.append(icon)
		_icon_offsets.append(icon.position - _AUTHORED_VIEWPORT_SIZE)
		_icon_scales.append(icon.scale)
		# each move needs its own shader values
		if icon.material is ShaderMaterial:
			icon.material = icon.material.duplicate()
		icon.hide()
	if not use_ui_scale:
		return
	# Only the opted-in HUD scales; fullscreen effects and other UI stay unchanged.
	for bar_name in ["stamina_bar", "momentum_bar"]:
		var bar := get_node_or_null(bar_name) as Control
		if not bar:
			continue
		var left := bar.offset_left + bar.anchor_left * _AUTHORED_VIEWPORT_SIZE.x
		var right := bar.offset_right + bar.anchor_right * _AUTHORED_VIEWPORT_SIZE.x
		bar.set_anchor(SIDE_LEFT, 0.0)
		bar.set_anchor(SIDE_RIGHT, 0.0)
		bar.offset_left = left
		bar.offset_right = right
		bar.grow_horizontal = Control.GROW_DIRECTION_END
		_bar_layouts[bar] = {"offset": Vector2(left, bar.offset_top), "size": bar.size, "scale": bar.scale}
	Settings.ui_scale_changed.connect(_layout_hud)
	get_viewport().size_changed.connect(_layout_hud)
	_layout_hud()


func _layout_hud() -> void:
	var factor: float = Settings.ui_scale
	var viewport_size := get_viewport().get_visible_rect().size
	for index in _icons.size():
		_icons[index].scale = _icon_scales[index] * factor
		_icons[index].position = viewport_size + _icon_offsets[index] * factor
	for bar: Control in _bar_layouts:
		var original: Dictionary = _bar_layouts[bar]
		bar.size = original.size
		bar.scale = original.scale * factor
		bar.position = Vector2(0, viewport_size.y) + original.offset * factor


func update_cooldowns(player) -> void:
	if not player._is_local() or player.practice != null:
		return
	var show_moves: bool = not player._unconscious and not Net.is_spectating()
	for icon in _icons:
		icon.visible = show_moves
	if not show_moves:
		return
	_set_cooldown(water_power, player._water_power_cooldown_timer, player.water_power_cooldown)
	_set_cooldown(water_attack, player._water_attack_cooldown_timer, player.water_attack_cooldown)
	_set_cooldown(water_pelt, player._water_pelt_cooldown_timer, player.water_pelt_cooldown)
	_set_cooldown(dodge, player._dodge_cooldown_timer, player.dodge_cooldown)
	# wall is held and counter lasts until its wall expires
	_set_cooldown(water_wall, 1.0 if player._water_wall_up else 0.0, 1.0)
	_set_cooldown(water_counter, player._water_counter_timer, player.Combat.WATER_COUNTER_DURATION)


func _set_cooldown(icon: Sprite2D, remaining: float, duration: float) -> void:
	if icon == null or not icon.material is ShaderMaterial:
		return
	icon.material.set_shader_parameter("fully_black", clampf(remaining / maxf(duration, 0.001), 0.0, 1.0))
