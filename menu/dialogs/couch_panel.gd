extends Control

@onready var list: VBoxContainer = $Scroll/Center/List
@onready var code: LineEdit = $Scroll/Center/List/Join/Code
var _blocked := false


func _ready() -> void:
	add_to_group("controller_modal")
	_blocked = Net._input_blocked_by_menu
	Net._input_blocked_by_menu = true
	list.get_node("Create").pressed.connect(CouchParty.create_room)
	list.get_node("Join/JoinRoom").pressed.connect(func(): CouchParty.join_room(code.text))
	list.get_node("Invite").pressed.connect(CouchParty.invite_meta_friends)
	list.get_node("Leave").pressed.connect(CouchParty.leave)
	list.get_node("Back").pressed.connect(_close)
	list.get_node("Microphone").toggled.connect(VoiceChat.set_enabled)
	resized.connect(_resize_list)
	_resize_list()
	CouchParty.changed.connect(refresh)
	refresh()


func _exit_tree() -> void:
	Net._input_blocked_by_menu = _blocked


func _resize_list() -> void:
	list.custom_minimum_size.x = minf(440.0, maxf(0.0, size.x - 80.0))


func refresh() -> void:
	var active := CouchParty.active()
	list.get_node("Title").text = "Couch Room " + CouchParty.code if active else "Couch Rooms"
	var members := CouchParty.members.values()
	for index in 4:
		var row: Label = list.get_node("Members").get_child(index)
		row.visible = active and index < members.size()
		if row.visible:
			var member: Dictionary = members[index]
			row.text = "%s  %s" % [member.name, "(bean bag)" if member.seat == 3 else ""]
	list.get_node("Members").visible = active
	list.get_node("Microphone").visible = active
	list.get_node("Microphone").set_pressed_no_signal(VoiceChat.enabled())
	list.get_node("Invite").visible = active and CouchParty._meta_ready
	list.get_node("Invite").disabled = not CouchParty.can_invite_meta_friends()
	list.get_node("Leave").visible = active
	list.get_node("Create").visible = not active
	list.get_node("Create").disabled = CouchParty.busy
	list.get_node("Join").visible = not active
	list.get_node("Join/JoinRoom").disabled = CouchParty.busy
	list.get_node("Message").text = CouchParty.message
	list.get_node("Back").button_text = "Cancel" if CouchParty.busy else "Back"
	var focused := get_viewport().gui_get_focus_owner()
	if focused and is_ancestor_of(focused) and focused.is_visible_in_tree():
		if not focused is BaseButton or not focused.disabled:
			return
	for child in list.find_children("*", "BaseButton", true, false):
		if child.is_visible_in_tree() and not child.disabled:
			child.grab_focus()
			break


func _close() -> void:
	if CouchParty.busy:
		CouchParty.leave()
	queue_free()


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_close()
