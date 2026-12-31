extends Node3D

const Clip = preload("res://water/attack_effects/attack_clip.gd")
const WATER_MATERIAL = preload("res://water/attack_effects/water_material.tres")
const DROPLET_MESH = preload("res://water/attack_effects/droplet_mesh.tres")

var clip: Clip
var playback_speed := 1.0
var age := 0.0
var loop := false
var blockers: Array[CollisionShape3D] = []
var _frame := -1
var _water := MeshInstance3D.new()
var _spray := MultiMeshInstance3D.new()


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_water.material_override = WATER_MATERIAL
	_water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_water)
	var droplets := MultiMesh.new()
	droplets.transform_format = MultiMesh.TRANSFORM_3D
	droplets.mesh = DROPLET_MESH
	droplets.instance_count = clip.max_spray_count
	droplets.visible_instance_count = 0
	droplets.custom_aabb = clip.bounds
	_spray.multimesh = droplets
	_spray.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_spray)
	_show_frame()


func _process(delta: float) -> void:
	age += delta * playback_speed
	if loop:
		var end := clip.meshes.size() if clip.loop_end_frame < 0 else clip.loop_end_frame + 1
		if age * clip.fps >= end:
			age = clip.loop_start_frame / clip.fps + fmod(age - end / clip.fps,
				(end - clip.loop_start_frame) / clip.fps)
	elif age >= clip.duration:
		queue_free()
		return
	if not loop:
		_set_transparency(1.0 - clampf((clip.duration - age) / (0.15 * playback_speed), 0.0, 1.0))
	_show_frame()


func _show_frame() -> void:
	var next := clampi(int(age * clip.fps), 0, clip.meshes.size() - 1)
	if next != _frame:
		_frame = next
		_water.mesh = clip.meshes[_frame]
		if clip.max_spray_count > 0:
			_spray.multimesh.buffer = clip.spray_buffers[_frame]
			_spray.multimesh.visible_instance_count = clip.spray_counts[_frame]
		for hand in blockers.size():
			var bounds: AABB = clip.collision_bounds[_frame * 2 + hand]
			var blocker := blockers[hand]
			blocker.disabled = not bounds.has_volume()
			if blocker.disabled:
				continue
			blocker.position = bounds.get_center() * scale
			blocker.shape.size = bounds.size * scale


func _set_transparency(value: float) -> void:
	_water.transparency = value
	_spray.transparency = value


func release() -> void:
	var fade := create_tween()
	fade.tween_method(_set_transparency, 0.0, 1.0, 0.3)
	fade.tween_callback(queue_free)
