@tool
extends MeshInstance3D

var _elapsed := 0.0


func _process(delta: float) -> void:
	_elapsed += delta
	if material_override is ShaderMaterial:
		material_override.set_shader_parameter("wave_time", _elapsed)
