# persisted player tunable settings camera height angle and a d turning feel applied to
extends Node

signal ui_scale_changed

const _SAVE_PATH := "user://settings.cfg"
const _SECTION := "camera"
const _ONLINE_SECTION := "online"
const _PROFILE_SECTION := "profile"
const Hairstyles := preload("res://water/player/hairstyles.gd")
const FRAME_LIMITS := [30, 40, 50, 60, 90, 120, 144, 165, 240, 0]
const UI_SCALE_MIN := 0.5
const UI_SCALE_MAX := 1.0
const UI_SCALE_STEP := 0.05

var ui_scale: float = 1.0:
	set(value):
		ui_scale = clampf(value, UI_SCALE_MIN, UI_SCALE_MAX) if is_finite(value) else 1.0
		ui_scale_changed.emit()

var music_enabled := true
var music_volume := 100
var voice_volume := 100

var show_movement_prompts := true
var frame_limit := 0:
	set(value):
		frame_limit = value if value in FRAME_LIMITS else 0
		apply_frame_limit()

# display name shown to other players the lobbys player list everyone and a floating
var player_name: String = ""
var hair_style := 0
var hair_color := 0
var voice_configured := false
var voice_enabled := false
var voice_device := "Default"

# campivots height above the player camera arc in the settings screen see water player
var camera_hover_height: float = 3.2
# fixed look down angle in degrees angle see water player gds default_camera_pitch_deg
var camera_pitch_deg: float = -36.0
# a d turn rate in rad s a d sensitivity see water player gds
var turn_speed: float = 2.5
# whether a d turning ramps up the longer the key is held on or
var exponential_turn_sensitivity: bool = false
# unix time until online connect is allowed again
var online_penalty_until_unix: int = 0
var night_mode: bool = false


func _ready() -> void:
	load_settings()
	apply_audio_settings()
	apply_frame_limit()


func effective_frame_limit() -> int:
	var vr := get_node_or_null("/root/VR")
	if vr and vr.quest_standalone:
		return mini(frame_limit, 60) if frame_limit > 0 else 60
	return frame_limit


func apply_frame_limit() -> void:
	Engine.max_fps = effective_frame_limit()
	if OS.has_feature("pc") and DisplayServer.get_name() != "headless":
		# vsync can round a frame cap down to a lower refresh interval
		var vsync := DisplayServer.VSYNC_DISABLED if frame_limit > 0 else int(
			ProjectSettings.get_setting("display/window/vsync/vsync_mode", DisplayServer.VSYNC_ENABLED))
		DisplayServer.window_set_vsync_mode(vsync)


func load_settings() -> void:
	var cfg := ConfigFile.new()
	# a missing corrupt file just means nothing saved yet the defaults above already match
	if cfg.load(_SAVE_PATH) != OK:
		return
	music_enabled = bool(cfg.get_value("audio", "music_enabled", true))
	music_volume = clampi(int(cfg.get_value("audio", "music_volume", 100)), 0, 100)
	voice_volume = clampi(int(cfg.get_value("audio", "voice_volume", 100)), 0, 100)
	frame_limit = int(cfg.get_value("graphics", "frame_limit", frame_limit))
	ui_scale = float(cfg.get_value("graphics", "ui_scale", ui_scale))
	show_movement_prompts = bool(cfg.get_value("gameplay", "show_movement_prompts", true))
	camera_hover_height = cfg.get_value(_SECTION, "camera_hover_height", camera_hover_height)
	camera_pitch_deg = cfg.get_value(_SECTION, "camera_pitch_deg", camera_pitch_deg)
	turn_speed = cfg.get_value(_SECTION, "turn_speed", turn_speed)
	exponential_turn_sensitivity = cfg.get_value(
		_SECTION, "exponential_turn_sensitivity", exponential_turn_sensitivity)
	online_penalty_until_unix = cfg.get_value(
		_ONLINE_SECTION, "online_penalty_until_unix", online_penalty_until_unix)
	player_name = cfg.get_value(_PROFILE_SECTION, "player_name", player_name)
	hair_style = clampi(int(cfg.get_value(_PROFILE_SECTION, "hair_style", hair_style)), 0, Hairstyles.STYLE_NAMES.size() - 1)
	hair_color = clampi(int(cfg.get_value(_PROFILE_SECTION, "hair_color", hair_color)), 0, Hairstyles.COLOR_NAMES.size() - 1)
	voice_configured = cfg.get_value("voice", "configured", false)
	voice_enabled = cfg.get_value("voice", "enabled", false)
	voice_device = cfg.get_value("voice", "device", "Default")
	night_mode = cfg.get_value(_SECTION, "night_mode", night_mode)


func save_settings() -> void:
	apply_audio_settings()
	var cfg := ConfigFile.new()
	cfg.set_value("audio", "music_enabled", music_enabled)
	cfg.set_value("audio", "music_volume", music_volume)
	cfg.set_value("audio", "voice_volume", voice_volume)
	cfg.set_value("graphics", "frame_limit", frame_limit)
	cfg.set_value("graphics", "ui_scale", ui_scale)
	cfg.set_value("gameplay", "show_movement_prompts", show_movement_prompts)
	cfg.set_value(_SECTION, "night_mode", night_mode)
	cfg.set_value(_SECTION, "camera_hover_height", camera_hover_height)
	cfg.set_value(_SECTION, "camera_pitch_deg", camera_pitch_deg)
	cfg.set_value(_SECTION, "turn_speed", turn_speed)
	cfg.set_value(_SECTION, "exponential_turn_sensitivity", exponential_turn_sensitivity)
	cfg.set_value(_ONLINE_SECTION, "online_penalty_until_unix", online_penalty_until_unix)
	cfg.set_value(_PROFILE_SECTION, "player_name", player_name)
	cfg.set_value(_PROFILE_SECTION, "hair_style", hair_style)
	cfg.set_value(_PROFILE_SECTION, "hair_color", hair_color)
	cfg.set_value("voice", "configured", voice_configured)
	cfg.set_value("voice", "enabled", voice_enabled)
	cfg.set_value("voice", "device", voice_device)
	var err := cfg.save(_SAVE_PATH)
	if err != OK:
		push_error("Settings: couldn't save %s (error %d)" % [_SAVE_PATH, err])


# pushes these values onto a player bodys matching exports only makes sense for the
func apply_to(player: Node) -> void:
	player.hair_style = hair_style
	player.hair_color = hair_color
	player.camera_hover_height = camera_hover_height
	player.default_camera_pitch_deg = camera_pitch_deg
	player.turn_speed = turn_speed
	player.exponential_turn_sensitivity = exponential_turn_sensitivity


func start_online_penalty(seconds: int) -> void:
	online_penalty_until_unix = int(Time.get_unix_time_from_system()) + seconds
	save_settings()


func online_penalty_remaining() -> int:
	return maxi(0, online_penalty_until_unix - int(Time.get_unix_time_from_system()))


func apply_audio_settings() -> void:
	for bus_name in ["Music", "VoicePlayback"]:
		if AudioServer.get_bus_index(bus_name) < 0:
			AudioServer.add_bus()
			AudioServer.set_bus_name(AudioServer.bus_count - 1, bus_name)
	var music_bus := AudioServer.get_bus_index("Music")
	AudioServer.set_bus_mute(music_bus, not music_enabled or music_volume == 0)
	AudioServer.set_bus_volume_db(music_bus, linear_to_db(maxf(music_volume / 100.0, 0.0001)))
	var voice_bus := AudioServer.get_bus_index("VoicePlayback")
	AudioServer.set_bus_mute(voice_bus, voice_volume == 0)
	AudioServer.set_bus_volume_db(voice_bus, linear_to_db(maxf(voice_volume / 100.0, 0.0001)))
