@tool
extends Node3D

signal finished

const SplashData = preload("res://water/baked_splash/baked_splash_data.gd")
const CLIP: SplashData = preload("res://water/baked_splash/splash_clip.res")
const IMPACT_START_FRAME: int = 9

@export var autoplay: bool = false
@export var loop: bool = false
@export_range(0.01, 8.0, 0.01, "or_greater") var playback_speed: float = 1.0:
	set(value):
		playback_speed = maxf(value, 0.001)
		if is_instance_valid(_animation_player):
			_animation_player.speed_scale = playback_speed
@export var hide_on_finish: bool = true
@export var material_override: Material:
	set(value):
		material_override = value
		_apply_material()
@export_range(0, 63, 1) var frame: int = 0:
	set(value):
		frame = clampi(value, 0, maxi(CLIP.meshes.size() - 1, 0))
		_apply_frame()

# Matches the duration property used by the project's existing splash callers.
var duration: float:
	get:
		return _source_duration() / playback_speed
	set(value):
		if value > 0.0:
			playback_speed = _source_duration() / value

var _follow: Node3D = null
var _water: MeshInstance3D
var _spray: MultiMeshInstance3D
var _animation_player: AnimationPlayer
var _default_water_material: Material
var _default_spray_material: Material
var _configured: bool = false
var _playing: bool = false
var _pending_play: bool = false
var _pending_start_frame: int = 0
var _pending_loop: bool = false


func _ready() -> void:
	_water = get_node("Water") as MeshInstance3D
	_spray = get_node("Spray") as MultiMeshInstance3D
	_animation_player = get_node("AnimationPlayer") as AnimationPlayer
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_default_water_material = _water.material_override
	_default_spray_material = _spray.material_override
	if CLIP.meshes.is_empty() or _spray.multimesh == null:
		push_error("Baked splash is missing its frame meshes or droplet MultiMesh.")
		return
	if CLIP.spray_buffers.size() != CLIP.meshes.size() or CLIP.spray_counts.size() != CLIP.meshes.size():
		push_error("Baked splash mesh and spray frame counts do not match.")
		return
	# Transform buffers are mutable per effect. The droplet mesh remains shared.
	var instances := _spray.multimesh.duplicate(false) as MultiMesh
	instances.instance_count = 0
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.use_colors = false
	instances.use_custom_data = false
	instances.instance_count = maxi(CLIP.max_spray_count, 0)
	instances.visible_instance_count = 0
	instances.custom_aabb = CLIP.bounds
	_spray.multimesh = instances
	_configured = true
	_animation_player.speed_scale = playback_speed
	if not _animation_player.animation_finished.is_connected(_on_animation_finished):
		_animation_player.animation_finished.connect(_on_animation_finished)
	_apply_material()
	_apply_frame()
	if Engine.is_editor_hint():
		return
	visible = false
	if _pending_play:
		_play_from_frame(_pending_start_frame, _pending_loop)
	elif autoplay:
		play()


func play() -> void:
	_play_from_frame(0, loop)


# Gameplay hits have already happened: skip the falling setup drop.
func play_impact(duration_seconds: float = 0.8) -> void:
	var start := mini(IMPACT_START_FRAME, maxi(CLIP.meshes.size() - 1, 0))
	var seconds := maxf(duration_seconds, 0.05) if is_finite(duration_seconds) else 0.8
	playback_speed = (float(CLIP.meshes.size() - start) / maxf(CLIP.fps, 0.001)) / seconds
	_play_from_frame(start, false)


func _play_from_frame(start_frame: int, use_loop: bool) -> void:
	if not is_node_ready():
		_pending_play = true
		_pending_start_frame = start_frame
		_pending_loop = use_loop
		return
	if not _configured:
		return
	_pending_play = false
	_animation_player.stop(true)
	frame = start_frame
	visible = true
	_playing = true
	_animation_player.speed_scale = playback_speed
	_animation_player.play(&"splash_loop" if use_loop else &"splash")
	_animation_player.seek(float(frame) / maxf(CLIP.fps, 0.001), true)


func stop() -> void:
	_pending_play = false
	_playing = false
	if is_instance_valid(_animation_player):
		_animation_player.stop(true)
	frame = 0
	if not Engine.is_editor_hint():
		visible = false


func seek_frame(index: int) -> void:
	_pending_play = false
	_playing = false
	if is_instance_valid(_animation_player):
		_animation_player.stop(true)
	frame = index
	visible = true


func _process(delta: float) -> void:
	if Engine.is_editor_hint() or not _playing or not is_instance_valid(_follow):
		return
	if not _follow.is_inside_tree():
		return
	var weight := clampf(delta * 5.0, 0.0, 1.0)
	global_position.x = lerpf(global_position.x, _follow.global_position.x, weight)
	global_position.z = lerpf(global_position.z, _follow.global_position.z, weight)


func _apply_frame() -> void:
	if not _configured or not is_instance_valid(_water) or not is_instance_valid(_spray):
		return
	_water.mesh = CLIP.meshes[frame]
	var instances := _spray.multimesh
	if instances.instance_count == 0:
		return
	instances.buffer = CLIP.spray_buffers[frame]
	instances.visible_instance_count = clampi(CLIP.spray_counts[frame], 0, instances.instance_count)


func _apply_material() -> void:
	if not _configured:
		return
	_water.material_override = material_override if material_override != null else _default_water_material
	_spray.material_override = material_override if material_override != null else _default_spray_material


func _source_duration() -> float:
	return float(CLIP.meshes.size()) / maxf(CLIP.fps, 0.001)


func _on_animation_finished(animation_name: StringName) -> void:
	if animation_name != &"splash" or not _playing:
		return
	_playing = false
	if hide_on_finish:
		visible = false
	finished.emit()
