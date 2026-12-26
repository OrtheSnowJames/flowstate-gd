# menu screen state machine root play settings play solo play connect to localhost back
extends Node3D

const NAME_PROMPT := preload("res://menu/dialogs/name_prompt.tscn")
const SERVER_PROMPT := preload("res://menu/dialogs/server_prompt.tscn")

@onready var _menu_screen: Control = $UI/MenuScroll/MenuScreen
var _couch_guest := false


func _ready() -> void:
	_bind_button("menu_root_play", _show_play)
	_bind_button("menu_root_settings", _show_settings)
	_bind_button("menu_root_rooms", CouchParty.open_panel)
	_bind_button("menu_root_enter_vr", _toggle_vr)
	_bind_button("menu_root_real_vr", VR.enter_immersive)
	_bind_button("menu_root_exit_vr", VR.exit_immersive)
	_bind_button("menu_root_quit", _quit)
	_bind_button("menu_play_quick_play", Matchmaking.quick_play)
	_bind_button("menu_play_join_code", _open_code_prompt)
	_bind_button("menu_play_solo_play", _on_solo_play)
	_bind_button("menu_play_localhost", _on_connect_localhost)
	_bind_button("menu_play_custom_server", _show_custom_server)
	_bind_button("menu_play_back", _show_root)
	_bind_button("menu_custom_server_join", _open_server_prompt.bind(false))
	_bind_button("menu_custom_server_host", _open_server_prompt.bind(true))
	_bind_button("menu_custom_server_back", _show_play)
	_bind_button("menu_settings_name_voice", _on_edit_name)
	_bind_button("menu_settings_audio", _show_audio_settings)
	_bind_button("menu_settings_prompts", _toggle_movement_prompts)
	_bind_button("menu_settings_exponential", _toggle_exponential_sensitivity)
	_bind_button("menu_settings_back", _show_root)
	_bind_button("menu_audio_music", _toggle_music)
	_bind_button("menu_audio_back", _show_settings)
	_bind_stepper("menu_settings_frame_limit", _change_frame_limit.bind(-1), _change_frame_limit.bind(1))
	_bind_stepper("menu_settings_camera_height", _dec_camera_height, _inc_camera_height)
	_bind_stepper("menu_settings_camera_angle", _dec_camera_angle, _inc_camera_angle)
	_bind_stepper("menu_settings_turn_speed", _dec_turn_speed, _inc_turn_speed)
	_bind_stepper("menu_audio_music_volume", _change_audio_volume.bind("music_volume", -10), _change_audio_volume.bind("music_volume", 10))
	_bind_stepper("menu_audio_voice_volume", _change_audio_volume.bind("voice_volume", -10), _change_audio_volume.bind("voice_volume", 10))
	_bind_button("menu_guest_rooms", CouchParty.open_panel)
	VR.mode_changed.connect(func():
		if _menu_screen.current_page == "Root":
			_show_root())
	_show_root()
	CouchParty.changed.connect(_refresh_couch_guest)
	_refresh_couch_guest()


func _menu_control(group: StringName) -> Control:
	for control in get_tree().get_nodes_in_group(group):
		if control is Control and is_ancestor_of(control):
			return control
	return null


func _set_control(group: StringName, property: StringName, value: Variant) -> void:
	var control := _menu_control(group)
	if control:
		control.set(property, value)


func _bind_button(group: StringName, callback: Callable) -> void:
	var button := _menu_control(group) as BaseButton
	if button:
		button.pressed.connect(callback)


func _bind_stepper(group: StringName, decrease: Callable, increase: Callable) -> void:
	var stepper := _menu_control(group)
	if stepper:
		stepper.left_pressed.connect(func(): stepper.amount_text = decrease.call())
		stepper.right_pressed.connect(func(): stepper.amount_text = increase.call())


func _refresh_couch_guest() -> void:
	var guest := CouchParty.active() and not CouchParty.leader()
	if guest == _couch_guest:
		return
	_couch_guest = guest
	$UI/MenuScroll.visible = not guest
	$UI/GuestMenu.visible = guest
	if not guest:
		_show_root()


# screens
func _show_root() -> void:
	_set_control("menu_root_rooms", "visible", VR.active and not VR.immersive)
	_set_control("menu_root_enter_vr", "visible", not VR.active and not VR.immersive)
	_set_control("menu_root_real_vr", "visible", VR.active and not VR.immersive)
	_set_control("menu_root_exit_vr", "visible", VR.immersive)
	_set_control("menu_root_quit", "visible", not VR.immersive)
	_menu_screen.show_page("Root")


func _show_play() -> void:
	var connect_label := "Connect to Localhost"
	if Net.online_penalty_remaining() > 0:
		connect_label = "Online Penalty: %s" % Net.online_penalty_text()
	_set_control("menu_play_localhost", "button_text", connect_label)
	_menu_screen.show_page("Play")


func _show_custom_server() -> void:
	_set_control("menu_custom_server_host", "visible", not VR.quest_standalone)
	_menu_screen.show_page("CustomServer")


func _toggle_vr() -> void:
	if not VR.start():
		await Transition.show_status("OpenXR unavailable. Launch with --xr-mode on and your VR runtime running.")
		await get_tree().create_timer(2.0).timeout
		await Transition.hide_status()
	_show_root()


func _quit() -> void:
	get_tree().quit()


func _open_server_prompt(hosting: bool) -> void:
	if $UI.has_node("ServerPrompt"):
		return
	var prompt := SERVER_PROMPT.instantiate()
	$UI.add_child(prompt)
	prompt.open(hosting)
	prompt.submitted.connect(func(ip: String, port: int) -> void:
		if hosting:
			if Matchmaking.configured():
				Matchmaking.host_match(port)
			else:
				Net.start_host_lobby(port)
		else:
			Net.start_connect(ip, port))


func _open_code_prompt() -> void:
	if $UI.has_node("ServerPrompt"):
		return
	var prompt := SERVER_PROMPT.instantiate()
	$UI.add_child(prompt)
	prompt.open_code()
	prompt.code_submitted.connect(Matchmaking.join_code)


func _show_settings() -> void:
	_set_control("menu_settings_prompts", "button_text", "Gameplay Prompts: %s" % ("On" if Settings.show_movement_prompts else "Off"))
	_set_control("menu_settings_frame_limit", "amount_text", _frame_limit_text())
	_set_control("menu_settings_camera_height", "amount_text", "%.1fm" % Settings.camera_hover_height)
	_set_control("menu_settings_camera_angle", "amount_text", "%d°" % int(Settings.camera_pitch_deg))
	_set_control("menu_settings_turn_speed", "amount_text", "%.1f" % Settings.turn_speed)
	_set_control("menu_settings_exponential", "button_text", "Exponential Sensitivity: %s" % ("On" if Settings.exponential_turn_sensitivity else "Off"))
	_menu_screen.show_page("Settings")


func _toggle_movement_prompts() -> void:
	Settings.show_movement_prompts = not Settings.show_movement_prompts
	Settings.save_settings()
	_show_settings()


func _frame_limit_text() -> String:
	var limit := Settings.effective_frame_limit()
	return "%d FPS" % limit if limit > 0 else "Unlimited"


func _change_frame_limit(direction: int) -> String:
	var limits: Array = [30, 40, 60] if VR.quest_standalone else Settings.FRAME_LIMITS
	var index := limits.find(Settings.effective_frame_limit())
	Settings.frame_limit = limits[posmod(index + direction, limits.size())]
	Settings.save_settings()
	return _frame_limit_text()


# opens the same modal the lobbys first join prompt uses pre filled with the
func _on_edit_name() -> void:
	var prompt := NAME_PROMPT.instantiate()
	$UI.add_child(prompt)
	prompt.open(Settings.player_name, "Enter your name", _on_name_confirmed, _on_name_canceled)


func _on_name_confirmed(new_name: String) -> void:
	Settings.player_name = new_name
	Settings.save_settings()
	Net.update_my_name()
	_show_settings()


func _on_name_canceled() -> void:
	# nothing to do the settings screen was never replaced while the prompt was open
	pass


# settings rows the three numeric ones are the_stepper tscn rows left arrow right arrow
const _CAMERA_HEIGHT_MIN := 1.0
const _CAMERA_HEIGHT_MAX := 6.0
const _CAMERA_HEIGHT_STEP := 0.5

const _CAMERA_ANGLE_MIN := -70.0
const _CAMERA_ANGLE_MAX := -10.0
const _CAMERA_ANGLE_STEP := 5.0

const _TURN_SPEED_MIN := 0.5
const _TURN_SPEED_MAX := 6.0
const _TURN_SPEED_STEP := 0.5


func _dec_camera_height() -> String:
	Settings.camera_hover_height = _step_clamped(
		Settings.camera_hover_height, -_CAMERA_HEIGHT_STEP, _CAMERA_HEIGHT_MIN, _CAMERA_HEIGHT_MAX)
	Settings.save_settings()
	return "%.1fm" % Settings.camera_hover_height


func _inc_camera_height() -> String:
	Settings.camera_hover_height = _step_clamped(
		Settings.camera_hover_height, _CAMERA_HEIGHT_STEP, _CAMERA_HEIGHT_MIN, _CAMERA_HEIGHT_MAX)
	Settings.save_settings()
	return "%.1fm" % Settings.camera_hover_height


func _dec_camera_angle() -> String:
	Settings.camera_pitch_deg = _step_clamped(
		Settings.camera_pitch_deg, -_CAMERA_ANGLE_STEP, _CAMERA_ANGLE_MIN, _CAMERA_ANGLE_MAX)
	Settings.save_settings()
	return "%d°" % int(Settings.camera_pitch_deg)


func _inc_camera_angle() -> String:
	Settings.camera_pitch_deg = _step_clamped(
		Settings.camera_pitch_deg, _CAMERA_ANGLE_STEP, _CAMERA_ANGLE_MIN, _CAMERA_ANGLE_MAX)
	Settings.save_settings()
	return "%d°" % int(Settings.camera_pitch_deg)


func _dec_turn_speed() -> String:
	Settings.turn_speed = _step_clamped(
		Settings.turn_speed, -_TURN_SPEED_STEP, _TURN_SPEED_MIN, _TURN_SPEED_MAX)
	Settings.save_settings()
	return "%.1f" % Settings.turn_speed


func _inc_turn_speed() -> String:
	Settings.turn_speed = _step_clamped(
		Settings.turn_speed, _TURN_SPEED_STEP, _TURN_SPEED_MIN, _TURN_SPEED_MAX)
	Settings.save_settings()
	return "%.1f" % Settings.turn_speed


func _toggle_exponential_sensitivity() -> void:
	Settings.exponential_turn_sensitivity = not Settings.exponential_turn_sensitivity
	Settings.save_settings()
	_show_settings()


# steps value by step positive for the right arrow negative for the left arrow
func _step_clamped(value: float, step: float, lo: float, hi: float) -> float:
	return clampf(value + step, lo, hi)


# play
func _on_solo_play() -> void:
	Net.start_solo_play()


func _on_connect_localhost() -> void:
	Net.start_connect_localhost()


func _show_audio_settings() -> void:
	_set_control("menu_audio_music", "button_text", "Music: %s" % ("On" if Settings.music_enabled else "Off"))
	_set_control("menu_audio_music_volume", "amount_text", "%d%%" % Settings.music_volume)
	_set_control("menu_audio_voice_volume", "amount_text", "%d%%" % Settings.voice_volume)
	_menu_screen.show_page("Audio")


func _toggle_music() -> void:
	Settings.music_enabled = not Settings.music_enabled
	Settings.save_settings()
	_show_audio_settings()


func _change_audio_volume(setting: String, amount: int) -> String:
	var value := clampi(int(Settings.get(setting)) + amount, 0, 100)
	Settings.set(setting, value)
	Settings.save_settings()
	return "%d%%" % value
