extends RefCounted

const WALL_LAYER := 1 << 20


static func trace(space: PhysicsDirectSpaceState3D, from_position: Vector3, to_position: Vector3,
		shape: Shape3D, exclude: Array[RID], basis: Basis = Basis.IDENTITY) -> Dictionary:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.exclude = exclude
	query.margin = 0.001
	var nearest: Dictionary = {}
	# Ordinary gameplay areas must not stop projectiles; only shield areas do.
	for areas in [false, true]:
		query.collision_mask = WALL_LAYER if areas else 1 | WALL_LAYER
		query.collide_with_areas = areas
		query.collide_with_bodies = not areas
		query.transform = Transform3D(basis, from_position)
		query.motion = Vector3.ZERO
		# Shape casts skip objects already overlapping at the starting position.
		var hit := space.get_rest_info(query)
		var fraction := 0.0
		if hit.is_empty():
			query.motion = to_position - from_position
			var sweep := space.cast_motion(query)
			if sweep[0] >= 1.0:
				continue
			fraction = sweep[1]
			# Step inside contact to account for the sweep's grazing-hit tolerance.
			var contact_fraction := minf(1.0, fraction + query.margin / query.motion.length())
			query.transform.origin = from_position + query.motion * contact_fraction
			query.motion = Vector3.ZERO
			hit = space.get_rest_info(query)
		# A shield wins an equal-time overlap with a body.
		if not hit.is_empty() and (nearest.is_empty() or fraction <= nearest.fraction):
			nearest = {"collider": instance_from_id(hit.collider_id), "position": hit.point,
				"fraction": fraction}
	return nearest
