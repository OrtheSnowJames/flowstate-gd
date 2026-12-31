extends "res://water/ocean_fluid_bridge.gd"


func _build_collision() -> void:
	# The three authored basins define the water volume instead of a bounding box.
	pass


func _build_surface() -> void:
	super._build_surface()
	var surface: MeshInstance3D = $Surface
	_mesh.mesh = surface.mesh
	_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh.custom_aabb = surface.mesh.get_aabb().grow(amplitude * 1.5)
	# Keep the authored mesh visible in the editor; Poolk owns its runtime material.
	surface.hide()
