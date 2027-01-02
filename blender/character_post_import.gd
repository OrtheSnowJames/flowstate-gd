@tool
extends EditorScenePostImport


func _post_import(scene: Node) -> Object:
	preload("res://water/player/hairstyles.gd").apply(scene, 0, 0)
	return scene
