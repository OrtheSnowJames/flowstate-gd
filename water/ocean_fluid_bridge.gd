# bridges poolks fluidbox to the api this games player gd expects the same api
extends "res://poolk/fluid_box.gd"

const _AttackEffect := preload("res://water/attack_effects/attack_effect.gd")
const _ProjectileCollision := preload("res://water/projectile_collision.gd")
const _BubbleBeam := preload("res://water/bubble_beam.gd")
const _WATER_POWER_RANGE: float = preload("res://water/player/types.gd").WATER_POWER_RANGE
static var _attack_clips: Dictionary = {}
var _active_waves: Dictionary = {}
var _active_pelts: Dictionary = {}
var _consumed_moves: Dictionary = {}


func _attack_clip(kind: String):
	if not _attack_clips.has(kind):
		_attack_clips[kind] = load("res://water/attack_effects/%s_clip.res" % kind)
	return _attack_clips[kind]


func _can_spawn_move(key: String) -> bool:
	var now := Time.get_ticks_msec()
	for old_key in _consumed_moves.keys():
		if now - int(_consumed_moves[old_key]) > 5000:
			_consumed_moves.erase(old_key)
	return not (key.is_empty() or _consumed_moves.has(key)
		or _active_waves.has(key) or _active_pelts.has(key))


func send_water_pelt(origin: Vector3, direction: Vector3, caster: Node3D, key: String,
		travelled := 0.0) -> void:
	if not _can_spawn_move(key) or travelled >= _BubbleBeam.RANGE:
		return
	var beam := _BubbleBeam.new()
	beam.name = "Pelt_" + key.validate_node_name()
	beam.key = key
	beam.origin = origin
	beam.direction = direction.normalized() if not direction.is_zero_approx() else Vector3.FORWARD
	beam.travelled = maxf(travelled, 0.0)
	beam.caster_path = caster.get_path() if is_instance_valid(caster) else NodePath()
	beam.simulate_hits = not Net.is_online() or multiplayer.is_server()
	_active_pelts[key] = beam
	add_child(beam)


func finish_pelt(key: String, body: Node3D = null) -> void:
	if (Net.is_online() and not multiplayer.is_server()) or not _active_pelts.has(key):
		return
	var damage := 10.0
	var caster := get_node_or_null(_active_pelts[key].caster_path) as Node3D
	var attacker := int(caster.get("_owner_peer")) if caster and caster.is_in_group("player") else 0
	var scene := get_tree().current_scene
	var cube := scene.get_node_or_null("PushCube/KingOfCube") if scene else null
	if is_instance_valid(body) and cube and cube.supports_player(body):
		damage *= 2.0
	_finish_water_move(key)
	if is_instance_valid(body) and body.has_method("take_stamina_damage"):
		_send_to_owner(body, "take_stamina_damage", [damage, attacker], func() -> void: body.take_stamina_damage(damage, attacker))


func _finish_water_move(key: String) -> void:
	if Net.is_online():
		rpc("net_remove_water_move", key)
	else:
		net_remove_water_move(key)


@rpc("authority", "call_local", "reliable")
func net_remove_water_move(key: String) -> void:
	# A hit can arrive before the cast from another peer.
	_consumed_moves[key] = Time.get_ticks_msec()
	var effect: Node3D = _active_pelts.get(key)
	if _active_waves.has(key):
		effect = _active_waves[key].effect
	_active_pelts.erase(key)
	_active_waves.erase(key)
	if is_instance_valid(effect):
		effect.hide()
		effect.process_mode = Node.PROCESS_MODE_DISABLED
		effect.queue_free()


func net_remove_pelt(key: String) -> void:
	net_remove_water_move(key)


func get_active_pelts() -> Array:
	var pelts := []
	for beam in _active_pelts.values():
		pelts.append([beam.key, beam.origin, beam.direction, beam.travelled, beam.caster_path])
	return pelts


func restore_active_pelts(pelts: Array) -> void:
	for pelt in pelts:
		var caster := get_node_or_null(pelt[4]) as Node3D
		send_water_pelt(pelt[1], pelt[2], caster, pelt[0], pelt[3])


func get_active_waves() -> Array:
	var waves := []
	for wave in _active_waves.values():
		var data: Dictionary = wave.data.duplicate()
		data.age = wave.effect.age / wave.effect.playback_speed
		data.travelled = wave.travelled
		waves.append(data)
	return waves


func restore_active_waves(waves: Array) -> void:
	for data in waves:
		_spawn_wave_crest(data)


func get_height_at(world_pos: Vector3) -> float:
	return global_position.y + super.get_height_at(world_pos)


func get_rest_height() -> float:
	return global_position.y


func send_wave(origin: Vector3, direction: Vector3, strength: float = 1.0,
		caster: Node3D = null, damage_min: float = _stamina_damage_power_min,
		damage_max: float = _stamina_damage_power_max, key := "") -> void:
	_launch_wave(origin, direction, strength, caster, damage_min, damage_max, key, false)


func send_attack_wave(origin: Vector3, direction: Vector3, strength: float = 1.0,
		caster: Node3D = null, damage_min: float = _stamina_damage_attack_min,
		damage_max: float = _stamina_damage_attack_max, key := "") -> void:
	_launch_wave(origin, direction, strength, caster, damage_min, damage_max, key, true)


func _launch_wave(origin: Vector3, direction: Vector3, strength: float, caster: Node3D,
		damage_min: float, damage_max: float, key: String, close_range: bool) -> void:
	strength = clampf(strength, 0.3, 4.0)
	var travel_dir := Vector3(direction.x, 0.0, direction.z).normalized()
	if travel_dir.is_zero_approx():
		travel_dir = Vector3.FORWARD
	if key.is_empty():
		key = "%s_%d" % [get_instance_id(), Time.get_ticks_usec()]
	_spawn_wave_crest({"key": key, "origin": Vector3(origin.x, global_position.y, origin.z),
		"direction": travel_dir, "strength": strength, "close_range": close_range,
		"caster_path": caster.get_path() if is_instance_valid(caster) else NodePath(),
		"damage_min": damage_min, "damage_max": damage_max, "age": 0.0, "travelled": 0.0})


func projectile_exclusions(caster_path: NodePath) -> Array[RID]:
	var excluded: Array[RID] = []
	var caster := get_node_or_null(caster_path) as CollisionObject3D
	if caster:
		excluded.append(caster.get_rid())
		if _walls.has(caster.get_instance_id()):
			excluded.append(_walls[caster.get_instance_id()].get_node("Blocker").get_rid())
	return excluded


func _physics_process(delta: float) -> void:
	super._physics_process(delta)
	if Net.is_online() and not multiplayer.is_server():
		return
	for wave in _active_waves.values():
		var data: Dictionary = wave.data
		var effect: Node3D = wave.effect
		if Net._round_over or Net.round_state != Net.RoundState.PLAYING:
			_finish_water_move(data.key)
			continue
		if effect.is_queued_for_deletion() or effect._water.mesh.get_surface_count() == 0:
			continue
		var bounds: AABB = effect._water.mesh.get_aabb()
		# Follow the baked crest, sweeping skipped frames as well as the current one.
		var front := clampf(-bounds.position.z * effect.scale.z, wave.travelled, wave.distance)
		var height := maxf(bounds.end.y * data.strength, 0.15)
		wave.shape.size.y = height
		var start: Vector3 = data.origin + data.direction * wave.travelled + Vector3.UP * (height * 0.5 + 0.02)
		var end: Vector3 = data.origin + data.direction * front + Vector3.UP * (height * 0.5 + 0.02)
		var hit := _ProjectileCollision.trace(get_world_3d().direct_space_state, start, end,
			wave.shape, projectile_exclusions(data.caster_path), effect.global_basis.orthonormalized())
		wave.travelled = front
		if not hit.is_empty():
			_finish_water_move(data.key)
			var caster := get_node_or_null(data.caster_path) as Node3D
			var along := clampf((hit.position - data.origin).dot(data.direction), 0.0, wave.distance)
			_knockback(hit.collider, data.direction,
				(_knockback_impulse_attack if data.close_range else _knockback_impulse_power) * data.strength)
			_apply_hit_damage(hit.collider, data.strength, along, wave.distance,
				data.damage_min, data.damage_max, data.close_range, caster)


# live water walls keyed by the caster that raised each one its a hold
var _walls: Dictionary = {}


# a stationary wall of water for the water wall key rises on the first
func start_water_wall(origin: Vector3, direction: Vector3, strength: float = 1.0,
		caster: Node3D = null) -> void:
	strength = clampf(strength, 0.3, 4.0)
	var facing := Vector3(direction.x, 0.0, direction.z).normalized()
	if facing == Vector3.ZERO:
		facing = Vector3.FORWARD

	var key := _wall_key(caster)
	if _walls.has(key):
		# already up follow the caster instead of restarting the rise
		_position_water_wall(_walls[key], origin, facing)
		return

	var clip = _attack_clip("water_wall")
	if clip == null:
		return
	var wall := _AttackEffect.new()
	wall.clip = clip
	wall.playback_speed = 4.0
	wall.loop = true
	wall.scale = Vector3(1.0, 5.0, 1.0) * strength
	wall.age = clip.loop_start_frame / clip.fps
	var blocker := Area3D.new()
	blocker.name = "Blocker"
	blocker.top_level = true
	blocker.collision_layer = _ProjectileCollision.WALL_LAYER
	blocker.collision_mask = 0
	blocker.monitoring = false
	for hand in 2:
		var collision := CollisionShape3D.new()
		collision.name = "LeftWave" if hand == 0 else "RightWave"
		collision.shape = BoxShape3D.new()
		blocker.add_child(collision)
		wall.blockers.append(collision)
	wall.add_child(blocker)
	add_child(wall)
	_walls[key] = wall
	_position_water_wall(wall, origin, facing)


# identifies whose wall is whose falls back to 0 for a null caster so
func _wall_key(caster: Node3D) -> int:
	return caster.get_instance_id() if is_instance_valid(caster) else 0


func _position_water_wall(wall: Node3D, origin: Vector3, facing: Vector3) -> void:
	var pos := Vector3(origin.x, global_position.y, origin.z)
	# Stretch upward from the trimmed surface so the wave bases stay in the water.
	pos.y -= wall.clip.surface_cut * (wall.scale.y - wall.scale.x)
	wall.global_position = pos
	wall.global_rotation = Vector3(0.0, atan2(-facing.x, -facing.z) + PI * 0.5, 0.0)
	wall.get_node("Blocker").global_transform = Transform3D(wall.global_basis.orthonormalized(), pos)


# water wall key released that casters wall falls back and fades then frees safe
func stop_water_wall(caster: Node3D = null) -> void:
	var key := _wall_key(caster)
	if not _walls.has(key):
		return
	var wall = _walls[key]
	_walls.erase(key)
	wall.get_node("Blocker").collision_layer = 0
	wall.release()


# half width m of the path a wave can hit along at strength 1
const _hit_half_width := 1.1
# impulse roughly kg m s handed to apply_central_impulse on a hit at strength 1
const _knockback_impulse_power := 40.0
const _knockback_impulse_attack := 90.0

# stamina damage range at strength 1 before _apply_hit_damage picks a point along it based
const _stamina_damage_power_min := 8.0
const _stamina_damage_power_max := 30.0
const _stamina_damage_attack_min := 35.0
const _stamina_damage_attack_max := 65.0


# shoves a hit body back along the waves travel direction rigidbody3d only the only
func _knockback(body: Node3D, travel_dir: Vector3, impulse: float) -> void:
	if not (body is RigidBody3D):
		return
	_send_to_owner(body, "net_apply_impulse", [travel_dir * impulse],
			func() -> void: body.apply_central_impulse(travel_dir * impulse))


# stamina damage on a landed hit scaled by strength and by how far along
func _apply_hit_damage(body: Node3D, strength: float, along: float, max_distance: float,
		min_damage: float, max_damage: float, closer_hurts_more: bool, caster: Node3D = null) -> void:
	if not body.has_method("take_stamina_damage"):
		return
	var t := clampf(along / max_distance, 0.0, 1.0)
	if closer_hurts_more:
		t = 1.0 - t
	var amount := lerpf(min_damage, max_damage, t) * strength
	var attacker := int(caster.get("_owner_peer")) if caster and caster.is_in_group("player") else 0
	# ask the victim to hurt itself rather than editing their stamina from here stamina
	_send_to_owner(body, "take_stamina_damage", [amount, attacker],
			func() -> void: body.take_stamina_damage(amount, attacker))


# runs method on body wherever that body is authoritative directly when thats us over
func _send_to_owner(body: Node3D, method: String, args: Array, local: Callable) -> void:
	var owner_peer := body.get_multiplayer_authority()
	if owner_peer == multiplayer.get_unique_id():
		local.call()
	elif body.has_method(method):
		body.rpc_id.callv([owner_peer, method] + args)


# Baked meshes contain the complete path; their origin stays at the cast point.
func _spawn_wave_crest(data: Dictionary) -> void:
	if not _can_spawn_move(data.key):
		return
	var clip = _attack_clip("water_attack" if data.close_range else "water_power")
	var distance: float = _WATER_POWER_RANGE * data.strength * (0.28 if data.close_range else 1.0)
	var duration := maxf(0.7, distance / 14.0 + 0.36)
	if data.age >= duration:
		return
	var effect := _AttackEffect.new()
	effect.clip = clip
	effect.playback_speed = clip.duration / duration
	effect.age = data.age * effect.playback_speed
	effect.scale = Vector3(data.strength, data.strength, distance / clip.reference_range)
	var shape := BoxShape3D.new()
	shape.size = Vector3(2.0 * _hit_half_width * data.strength * (1.6 if data.close_range else 1.0), 1.0, 0.05)
	_active_waves[data.key] = {"data": data, "effect": effect, "shape": shape,
		"distance": distance, "travelled": data.travelled}
	add_child(effect)
	effect.global_position = data.origin
	effect.look_at(effect.global_position + data.direction, Vector3.UP)
	effect.tree_exited.connect(func() -> void: _active_waves.erase(data.key))


# Use the same bounded, reusable splash pool as Poolk.splash_at and body entries.
func _spawn_splash(pos: Vector3, momentum: float, radius: float) -> void:
	super._spawn_splash(_surface_point(pos), momentum, radius)
