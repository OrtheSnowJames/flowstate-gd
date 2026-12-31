extends Resource

@export var fps: float = 24.0
@export var meshes: Array[ArrayMesh] = []
@export var spray_buffers: Array[PackedFloat32Array] = []
@export var spray_counts: PackedInt32Array = PackedInt32Array()
@export var max_spray_count: int = 0
@export var bounds: AABB = AABB()
@export var reference_range: float = 7.0
@export var surface_cut: float = 0.0
@export var loop_start_frame: int = 0
@export var loop_end_frame: int = -1
# Two hand-wave bounds per frame; other effects leave this empty.
@export var collision_bounds: Array[AABB] = []

var duration: float:
	get:
		return meshes.size() / fps
