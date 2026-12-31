extends SceneTree

const Clip = preload("res://water/attack_effects/attack_clip.gd")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var effect := args[0]
	var input_path := args[1]
	var config: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[2]))
	var input := FileAccess.open(input_path, FileAccess.READ)
	assert(input.get_buffer(4).get_string_from_ascii() == "WSP1")
	var count := input.get_32()
	var clip = Clip.new()
	clip.fps = float(input.get_32())
	clip.reference_range = float(config.get("reference_range", 0.0))
	clip.surface_cut = float(config.get("surface_cut", 0.0))
	clip.loop_start_frame = int(config.get("loop_start_frame", 0))
	clip.loop_end_frame = int(config.get("loop_end_frame", -1))
	var manifest_path := input_path.get_base_dir().path_join("manifest.json")
	if FileAccess.file_exists(manifest_path):
		var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
		for coordinates in manifest.get("collision_bounds", []):
			var minimum := Vector3(coordinates[0], coordinates[1], coordinates[2])
			var maximum := Vector3(coordinates[3], coordinates[4], coordinates[5])
			clip.collision_bounds.append(AABB(minimum, maximum - minimum))
	assert(clip.collision_bounds.is_empty() or clip.collision_bounds.size() == count * 2)
	var total_triangles := 0
	var nonempty_frames := 0
	var bounds := AABB()
	var raw_spray: Array[PackedFloat32Array] = []
	for frame in count:
		var vertex_count := input.get_32()
		var triangle_count := input.get_32()
		var spray_count := input.get_32()
		var positions := input.get_buffer(vertex_count * 12).to_float32_array()
		var source_normals := input.get_buffer(vertex_count * 12).to_float32_array()
		var indices := input.get_buffer(triangle_count * 12).to_int32_array()
		var drops := input.get_buffer(spray_count * 16).to_float32_array()
		raw_spray.append(drops)
		clip.spray_counts.append(spray_count)
		clip.max_spray_count = maxi(clip.max_spray_count, spray_count)
		var vertices := PackedVector3Array()
		var normals := PackedVector3Array()
		vertices.resize(vertex_count)
		normals.resize(vertex_count)
		for i in vertex_count:
			vertices[i] = Vector3(positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2])
			normals[i] = Vector3(source_normals[i * 3], source_normals[i * 3 + 1], source_normals[i * 3 + 2])
		var mesh := ArrayMesh.new()
		mesh.resource_name = "%s frame %02d" % [effect, frame]
		if triangle_count > 0:
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = vertices
			arrays[Mesh.ARRAY_NORMAL] = normals
			arrays[Mesh.ARRAY_INDEX] = indices
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			bounds = mesh.get_aabb() if nonempty_frames == 0 else bounds.merge(mesh.get_aabb())
			nonempty_frames += 1
		clip.meshes.append(mesh)
		total_triangles += triangle_count
		for i in spray_count:
			var point := Vector3(drops[i * 4], drops[i * 4 + 1], drops[i * 4 + 2])
			var radius := Vector3.ONE * drops[i * 4 + 3]
			bounds = bounds.expand(point - radius).expand(point + radius)
	assert(input.get_position() == input.get_length())
	assert(nonempty_frames > 0, "The bake contains no visible water")
	clip.bounds = bounds.grow(0.05)
	for drops in raw_spray:
		var buffer := PackedFloat32Array()
		buffer.resize(clip.max_spray_count * 12)
		for i in drops.size() / 4:
			var offset := i * 12
			var radius := drops[i * 4 + 3]
			buffer[offset] = radius
			buffer[offset + 3] = drops[i * 4]
			buffer[offset + 5] = radius
			buffer[offset + 7] = drops[i * 4 + 1]
			buffer[offset + 10] = radius
			buffer[offset + 11] = drops[i * 4 + 2]
		clip.spray_buffers.append(buffer)
	var output := "res://water/attack_effects/%s_clip.res" % effect
	assert(ResourceSaver.save(clip, output, ResourceSaver.FLAG_COMPRESS) == OK)
	print("IMPORTED_ATTACK_CLIP ", JSON.stringify({
		"effect": effect, "frames": count, "fps": clip.fps,
		"nonempty_frames": nonempty_frames, "triangles_total": total_triangles,
		"max_spray": clip.max_spray_count,
		"bounds": str(bounds), "bytes": FileAccess.get_file_as_bytes(output).size()
	}))
	quit()
