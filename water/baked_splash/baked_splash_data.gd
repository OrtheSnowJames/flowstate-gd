extends Resource

@export var fps: float = 24.0
@export var meshes: Array[ArrayMesh] = []
@export var spray_buffers: Array[PackedFloat32Array] = []
@export var spray_counts: PackedInt32Array = PackedInt32Array()
@export var max_spray_count: int = 0
@export var bounds: AABB = AABB()
