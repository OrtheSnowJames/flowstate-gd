# menu screen state machine root play settings play solo play connect to localhost back
extends Node3D

const NAME_PROMPT := preload("res://menu/dialogs/name_prompt.tscn")
const SERVER_PROMPT := preload("res://menu/dialogs/server_prompt.tscn")

@onready var _menu_screen: Control = $UI/MenuScroll/MenuScreen
@onready var _camera: Camera3D = $Camera3D
@onready var _barber: Node3D = $Main/BarberShop
var _overview_transform: Transform3D
var _overview_fov: float
var _camera_transition: Tween
var _in_barber := false
var _couch_guest := false


func _ready() -> void:
	_overview_transform = _camera.global_transform
	_overview_fov = _camera.fov
	_menu_screen.page_changed.connect(_on_menu_page_changed)
	_menu_screen.get_node("Character").appearance_changed.connect(_barber.refresh_appearance)
	_menu_screen.get_node("Character").turn_requested.connect(_barber.turn_customer)
	_bind_button("menu_root_play", _show_play)
	_bind_button("menu_root_settings", _show_settings)
	_bind_button("menu_root_enter_vr", _open_vr)
	_bind_button("menu_vr_rooms", CouchParty.open_panel)
	_bind_button("menu_vr_real_vr", VR.enter_immersive)
	_bind_button("menu_vr_exit_vr", VR.exit_immersive)
	_bind_button("menu_vr_back", _show_root)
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
	_bind_button("menu_settings_video", _show_video_settings)
	_bind_button("menu_settings_character", _show_character_settings)
	_bind_button("menu_character_back", _show_settings)
	_bind_button("menu_settings_prompts", _toggle_movement_prompts)
	_bind_button("menu_settings_exponential", _toggle_exponential_sensitivity)
	_bind_button("menu_settings_back", _show_root)
	_bind_button("menu_video_back", _show_settings)
	_bind_button("menu_audio_music", _toggle_music)
	_bind_button("menu_audio_back", _show_settings)
	_bind_button("menu_settings_night_mode", _set_night_mode)
	_bind_slider("menu_settings_frame_limit", 0, _frame_limit_options().size() - 1, 1, _set_frame_limit)
	_bind_slider("menu_settings_ui_scale", Settings.UI_SCALE_MIN, Settings.UI_SCALE_MAX, Settings.UI_SCALE_STEP, _set_ui_scale)
	_bind_slider("menu_settings_camera_height", _CAMERA_HEIGHT_MIN, _CAMERA_HEIGHT_MAX, _CAMERA_HEIGHT_STEP, _set_camera_height)
	_bind_slider("menu_settings_camera_angle", _CAMERA_ANGLE_MIN, _CAMERA_ANGLE_MAX, _CAMERA_ANGLE_STEP, _set_camera_angle)
	_bind_slider("menu_settings_turn_speed", _TURN_SPEED_MIN, _TURN_SPEED_MAX, _TURN_SPEED_STEP, _set_turn_speed)
	_bind_slider("menu_audio_music_volume", 0, 100, 1, _set_audio_volume.bind("music_volume"))
	_bind_slider("menu_audio_voice_volume", 0, 100, 1, _set_audio_volume.bind("voice_volume"))
	_bind_button("menu_guest_rooms", CouchParty.open_panel)
	VR.mode_changed.connect(func():
		if _menu_screen.current_page == "Root":
			_show_root()
		elif _menu_screen.current_page == "VR":
			_show_vr())
	_show_root()
	CouchParty.changed.connect(_refresh_couch_guest)
	_refresh_couch_guest()

	$Main.hide_night = not Settings.night_mode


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


func _bind_slider(group: StringName, minimum: float, maximum: float, increment: float, changed: Callable) -> void:
	var slider := _menu_control(group)
	if slider:
		slider.set_min_max_step(minimum, maximum, increment)
		slider.bind_to_change(func(value: float) -> void: slider.amount_text = changed.call(value))


func _sync_slider(group: StringName, value: float, text: String) -> void:
	var slider := _menu_control(group)
	if slider:
		slider.set_value_no_signal(value)
		slider.amount_text = text


func _refresh_couch_guest() -> void:
	var guest := CouchParty.active() and not CouchParty.leader()
	if guest == _couch_guest:
		return
	_couch_guest = guest
	$UI/MenuScroll.visible = not guest
	$UI/GuestMenu.visible = guest
	_show_root()


func _on_menu_page_changed(page_name: String) -> void:
	var entering := page_name == "Character"
	if entering == _in_barber:
		return
	_in_barber = entering
	if _camera_transition:
		_camera_transition.kill()
	_camera_transition = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	if entering:
		_barber.show_customer()
		_camera_transition.tween_property(_camera, "global_transform", _barber.get_node("ApproachView").global_transform, 0.8)
		_camera_transition.tween_property(_camera, "global_transform", _barber.get_node("PortraitView").global_transform, 0.65)
		_camera_transition.parallel().tween_property(_camera, "fov", _barber.PORTRAIT_FOV, 0.65)
	else:
		_camera_transition.tween_property(_camera, "global_transform", _barber.get_node("ApproachView").global_transform, 0.45)
		_camera_transition.tween_property(_camera, "global_transform", _overview_transform, 0.8)
		_camera_transition.parallel().tween_property(_camera, "fov", _overview_fov, 0.8)
		_camera_transition.tween_callback(_barber.hide_customer)


# screens
func _show_root() -> void:
	_set_control("menu_root_quit", "visible", not VR.immersive)
	_menu_screen.show_page("Root")


func _show_vr() -> void:
	if not VR.active:
		_show_root()
		return
	_set_control("menu_vr_rooms", "visible", not VR.immersive)
	_set_control("menu_vr_real_vr", "visible", not VR.immersive)
	_set_control("menu_vr_exit_vr", "visible", VR.immersive)
	_menu_screen.show_page("VR")


func _show_play() -> void:
	var connect_label := "Connect to Localhost"
	if Net.online_penalty_remaining() > 0:
		connect_label = "Online Penalty: %s" % Net.online_penalty_text()
	_set_control("menu_play_localhost", "button_text", connect_label)
	_menu_screen.show_page("Play")


func _show_custom_server() -> void:
	_set_control("menu_custom_server_host", "visible", not VR.quest_standalone)
	_menu_screen.show_page("CustomServer")


func _open_vr() -> void:
	if Transition.has_node("OpenXRPrompt"):
		return

	if not VR.start():
		var prompt = preload("res://menu/dialogs/disconnect_prompt.tscn").instantiate()
		prompt.name = "OpenXRPrompt"
		Transition.add_child(prompt)
		Transition.blur_in()
		await prompt.open(
			"OpenXR unavailable.\nStart your VR runtime and launch with --xr-mode on",
			"OK",
			""
		)
		Transition.blur_out()
		return

	_show_vr()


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
	_set_control("menu_settings_night_mode_label", "text", "Night Mode: %s" % ("On" if Settings.night_mode else "Off"))
	_menu_screen.show_page("Settings")


func _show_character_settings() -> void:
	_menu_screen.show_page("Character")


func _show_video_settings() -> void:
	var limits := _frame_limit_options()
	var frame_slider := _menu_control("menu_settings_frame_limit")
	if frame_slider:
		frame_slider.set_min_max_step(0, limits.size() - 1, 1)
	_sync_slider("menu_settings_frame_limit", maxi(limits.find(Settings.effective_frame_limit()), 0), _frame_limit_text())
	_sync_slider("menu_settings_ui_scale", Settings.ui_scale, "%d%%" % roundi(Settings.ui_scale * 100.0))
	_sync_slider("menu_settings_camera_height", Settings.camera_hover_height, "%.1fm" % Settings.camera_hover_height)
	_sync_slider("menu_settings_camera_angle", Settings.camera_pitch_deg, "%d°" % int(Settings.camera_pitch_deg))
	_sync_slider("menu_settings_turn_speed", Settings.turn_speed, "%.1f" % Settings.turn_speed)
	_set_control("menu_settings_exponential", "button_text", "Exponential Sensitivity: %s" % ("On" if Settings.exponential_turn_sensitivity else "Off"))
	_menu_screen.show_page("Video")


func _toggle_movement_prompts() -> void:
	Settings.show_movement_prompts = not Settings.show_movement_prompts
	Settings.save_settings()
	_show_settings()


func _frame_limit_text() -> String:
	var limit := Settings.effective_frame_limit()
	return "%d FPS" % limit if limit > 0 else "Unlimited"


func _frame_limit_options() -> Array:
	if VR.quest_standalone:
		return Settings.FRAME_LIMITS.filter(func(limit: int) -> bool: return limit > 0 and limit <= 60)
	return Settings.FRAME_LIMITS


func _set_frame_limit(value: float) -> String:
	var limits := _frame_limit_options()
	Settings.frame_limit = limits[clampi(roundi(value), 0, limits.size() - 1)]
	Settings.save_settings()
	return _frame_limit_text()


func _set_ui_scale(value: float) -> String:
	Settings.ui_scale = value
	Settings.save_settings()
	return "%d%%" % roundi(Settings.ui_scale * 100.0)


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


# Slider bounds match the settings limits, with fine adjustment for dragging.
const _CAMERA_HEIGHT_MIN := 1.0
const _CAMERA_HEIGHT_MAX := 6.0
const _CAMERA_HEIGHT_STEP := 0.1

const _CAMERA_ANGLE_MIN := -70.0
const _CAMERA_ANGLE_MAX := -10.0
const _CAMERA_ANGLE_STEP := 1.0

const _TURN_SPEED_MIN := 0.5
const _TURN_SPEED_MAX := 6.0
const _TURN_SPEED_STEP := 0.1

func _set_night_mode() -> void:
	Settings.night_mode = not Settings.night_mode # toggle
	Settings.save_settings()
	$Main.hide_night = not Settings.night_mode
	print($Main.hide_night)
	_set_control("menu_settings_night_mode_label", "text", "Night Mode: %s" % ("On" if Settings.night_mode else "Off"))

func _set_camera_height(value: float) -> String:
	Settings.camera_hover_height = clampf(value, _CAMERA_HEIGHT_MIN, _CAMERA_HEIGHT_MAX)
	Settings.save_settings()
	return "%.1fm" % Settings.camera_hover_height


func _set_camera_angle(value: float) -> String:
	Settings.camera_pitch_deg = clampf(value, _CAMERA_ANGLE_MIN, _CAMERA_ANGLE_MAX)
	Settings.save_settings()
	return "%d°" % int(Settings.camera_pitch_deg)


func _set_turn_speed(value: float) -> String:
	Settings.turn_speed = clampf(value, _TURN_SPEED_MIN, _TURN_SPEED_MAX)
	Settings.save_settings()
	return "%.1f" % Settings.turn_speed


func _toggle_exponential_sensitivity() -> void:
	Settings.exponential_turn_sensitivity = not Settings.exponential_turn_sensitivity
	Settings.save_settings()
	_show_video_settings()


# play
func _on_solo_play() -> void:
	Net.start_solo_play()


func _on_connect_localhost() -> void:
	Net.start_connect_localhost()


func _show_audio_settings() -> void:
	_set_control("menu_audio_music", "button_text", "Music: %s" % ("On" if Settings.music_enabled else "Off"))
	_sync_slider("menu_audio_music_volume", Settings.music_volume, "%d%%" % Settings.music_volume)
	_sync_slider("menu_audio_voice_volume", Settings.voice_volume, "%d%%" % Settings.voice_volume)
	_menu_screen.show_page("Audio")


func _toggle_music() -> void:
	Settings.music_enabled = not Settings.music_enabled
	Settings.save_settings()
	_show_audio_settings()


func _set_audio_volume(value: float, setting: String) -> String:
	var volume := clampi(roundi(value), 0, 100)
	Settings.set(setting, volume)
	Settings.save_settings()
	return "%d%%" % volume
