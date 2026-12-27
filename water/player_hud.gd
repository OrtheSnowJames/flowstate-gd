extends CanvasLayer

@export var water_power: Sprite2D
@export var water_attack: Sprite2D
@export var water_wall: Sprite2D
@export var water_counter: Sprite2D
@export var water_pelt: Sprite2D
@export var dodge: Sprite2D

var _icons: Array[Sprite2D] = []


func _ready() -> void:
	for icon in [water_power, water_attack, water_wall, water_counter, water_pelt, dodge]:
		if icon == null:
			continue
		_icons.append(icon)
		# each move needs its own shader values
		if icon.material is ShaderMaterial:
			icon.material = icon.material.duplicate()
		icon.hide()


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
