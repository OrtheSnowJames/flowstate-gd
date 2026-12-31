extends MeshInstance3D


# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	pass # Replace with function body.

func draw_line_to(vec_2: Vector2):
	# TODO: make sure this works
	var our_vec2 = Vector2(global_position.x, global_position.z)
	var angle = our_vec2.angle_to(vec_2)
	var distance = our_vec2.distance_to(vec_2)
	mesh.size.x = distance
	mesh.rotation.y = angle

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	pass
