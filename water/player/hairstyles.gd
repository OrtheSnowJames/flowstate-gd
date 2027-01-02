extends RefCounted

const STYLE_NAMES := ["Swept Quiff", "Side Part", "Short Crop", "Spiky", "Long"]
const MESH_NAMES := ["Hair", "HairSidePart", "HairCrop", "HairSpikes", "HairLong"]
const COLOR_NAMES := ["Brown", "Blond"]
const COLORS := [Color("71472e"), Color("e3b765")]
static var _materials: Array[StandardMaterial3D] = []


static func apply(character: Node, style: int, color: int) -> void:
	if _materials.is_empty():
		for index in COLORS.size():
			var material := StandardMaterial3D.new()
			material.resource_name = "Hair " + COLOR_NAMES[index]
			material.albedo_color = COLORS[index]
			material.roughness = 0.78
			_materials.append(material)
	for index in MESH_NAMES.size():
		var hair: MeshInstance3D = character.find_child(MESH_NAMES[index], true, false)
		hair.visible = index == style
		hair.material_override = _materials[color]
