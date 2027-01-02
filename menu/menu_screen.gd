extends VBoxContainer

signal page_changed(page_name: String)

var current_page := ""
var _transition: Tween


func _ready() -> void:
	add_to_group("controller_menu")


func show_page(page_name: String) -> void:
	if _transition and _transition.is_valid():
		_transition.kill()
	current_page = page_name
	for page in get_children():
		if page is Control:
			page.visible = page.name == page_name
	var page: Control = get_node(page_name)
	page.modulate.a = 0.0
	_transition = create_tween()
	_transition.tween_property(page, "modulate:a", 1.0, 0.25)
	if get_parent() is ScrollContainer:
		get_parent().set_deferred("scroll_vertical", 0)
	page_changed.emit(page_name)
