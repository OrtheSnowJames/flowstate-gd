# host based multiplayer a listen server whoever hosts runs the world and plays in
extends Node

const PORT := 7654
const MAX_PLAYERS := 20
const PLAYER_SCENE := preload("res://water/player.tscn")
# the scenes script preloaded purely to reach its team enum by name below rather
const PLAYER_SCRIPT := preload("res://water/player.gd")
# the 3 2 1 go label instantiated into the arenas hud at round start
const COUNTDOWN_TEXT := preload("res://menu/appear_disappear_text.tscn")
const DISCONNECT_PROMPT := preload("res://menu/dialogs/disconnect_prompt.tscn")
const SPECTATOR_CAMERA := preload("res://water/spectator_camera.gd")
const SPECTATOR_DRONE := preload("res://water/spectator_drone.gd")
# where connecting lands you a path rather than a preload menu lobby tscn instances
const LOBBY_SCENE := "res://menu/lobby.tscn"
const MENU_SCENE := "res://menu/menu.tscn"
const ARENA_SCENE := "res://water/ocean2.tscn"
const DISCONNECT_PENALTY_SECONDS := 5 * 60
const DISCONNECT_WARNING := "Are you sure you want to disconnect? You will receive a penalty!"
const GAME_IN_PROGRESS_MESSAGE := "Game in progress..."
const _CONNECT_IN_PROGRESS_GRACE := 0.35
const CUBE_GOAL := 100
const ROOM_PROMPT := preload("res://menu/dialogs/server_prompt.tscn")

enum GameMode { NORMAL, KING_OF_CUBE, ARCADE, POOL_PARTY }
enum CubeControl { NEUTRAL, RED, BLUE, CONTESTED }
var game_mode: GameMode = GameMode.NORMAL
var arcade = preload("res://water/arcade_combat.gd").new()
var cube_control: CubeControl = CubeControl.NEUTRAL
var _round_started := false
var _room_prompt_open := false
signal cube_control_changed
signal game_mode_changed

# where join_game connects when called with no argument point this at a real address
var join_ip := "127.0.0.1"
var room_code := ""
var couch_practice := false

var _escape_menu_open := false
var _input_blocked_by_menu := false
var _leaving_game := false
var _penalty_notice_open := false
var _connect_flow_active := false
var _connection_game_in_progress := false
var _game_in_progress_notice_open := false
var _spectator_mode := false
var _spectator_from_faint := false
var _spectator_camera: Camera3D = null
var _local_spectator_target := 0
var _spectator_targets: Dictionary = {}
var _spectator_drones: Dictionary = {}
var _session_generation := 0
var _load_timeout_closing := false
var _water_balloons: Dictionary = {}
var _water_balloon_states: Dictionary = {}
var _water_balloon_sequence := 0
var _water_balloon_version := 0
var _water_balloon_received := -1
var _water_balloon_timer := 0.0

# off by default on purpose pressing test_lifeguard_key see project godots input map l as
@export var enable_lifeguard_test_key: bool = true

# spawn point of the player that used to be baked into ocean1 tscn players
const _SPAWN_ORIGIN := Vector3(0.0, 15.134187, 0.0)
const _SPAWN_SPREAD := 2.5

# how far off the pools centre line each team starts in metres along z
const _TEAM_SPAWN_Z := 11.0
# gap between teammates along x the deep shallow axis
const _TEAM_SPAWN_SPACING := 3.0

func _ready() -> void:
	arcade.name = "ArcadeCombat"
	add_child(arcade)
	# connected once here rather than inside host_game hosting twice would otherwise stack duplicate connections
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

	# deferred because the scene tree isnt built yet during an autoload _ready
	call_deferred("_spawn_for_direct_scene_launch")
	# runs after the above so hosting sees any already spawned body and no ops
	call_deferred("_apply_command_line")


# opening water ocean1 tscn directly in the editor pressing play on the arena itself
func _spawn_for_direct_scene_launch() -> void:
	if _players_root() == null:
		return
	round_state = RoundState.PLAYING
	_assign_team(multiplayer.get_unique_id())
	net_report_name(Settings.player_name)
	_reset_round_scoreboard()
	_add_player(multiplayer.get_unique_id())
	_round_started = true


# lets two instances be launched straight into a session from a terminal godot host
func _apply_command_line() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg == "--host":
			start_host_lobby()
		elif arg == "--join":
			start_connect(join_ip)
		elif arg.begins_with("--join="):
			start_connect(arg.trim_prefix("--join="))


# true once were hosting or connected guards the debug keys against re hosting on
func is_online() -> bool:
	var peer := multiplayer.multiplayer_peer
	return peer != null \
			and not (peer is OfflineMultiplayerPeer) \
			and peer.get_connection_status() != MultiplayerPeer.CONNECTION_DISCONNECTED


func input_blocked_by_menu() -> bool:
	return _input_blocked_by_menu


func is_spectating() -> bool:
	return _spectator_mode


func enter_spectator_after_faint() -> void:
	if _spectator_mode:
		return
	_spectator_mode = true
	_spectator_from_faint = true
	_clear_blackout_view()
	_ensure_spectator_camera()


func exit_spectator_mode() -> void:
	set_spectator_target(0)
	_spectator_mode = false
	_spectator_from_faint = false
	if is_instance_valid(_spectator_camera):
		_spectator_camera.queue_free()
	_spectator_camera = null


func _ensure_spectator_camera() -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	if is_instance_valid(_spectator_camera) and _spectator_camera.is_inside_tree():
		_spectator_camera.current = true
		return
	var existing := scene.get_node_or_null("SpectatorCamera")
	if existing is Camera3D:
		_spectator_camera = existing
	else:
		_spectator_camera = SPECTATOR_CAMERA.new()
		_spectator_camera.name = "SpectatorCamera"
		scene.add_child(_spectator_camera)
	_spectator_camera.current = true


func set_spectator_target(target_peer: int) -> void:
	if not _spectator_mode or round_state != RoundState.PLAYING or _round_over:
		target_peer = 0
	if target_peer == _local_spectator_target:
		return
	_local_spectator_target = target_peer
	if is_online():
		rpc_id(1, "net_watch_lifeguard", target_peer)
	else:
		net_watch_lifeguard(target_peer)


func living_lifeguard(watcher: int = 0) -> Node3D:
	var players := _players_root()
	if players == null or multiplayer.multiplayer_peer == null:
		return null
	var team := team_of(watcher if watcher > 0 else multiplayer.get_unique_id())
	var best: Node3D = null
	for player in players.get_children():
		var id := str(player.name).to_int()
		if id <= 0 or player.is_queued_for_deletion() \
				or not player.is_lifeguard or player._unconscious:
			continue
		if team >= 0 and player.team != team:
			continue
		if best == null or id < str(best.name).to_int():
			best = player
	return best


@rpc("any_peer", "call_local", "reliable")
func net_watch_lifeguard(target_peer: int) -> void:
	if is_online() and not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	var watcher := sender if sender != 0 else multiplayer.get_unique_id()
	if target_peer != 0 and not _can_watch_lifeguard(watcher, target_peer):
		return
	if _spectator_targets.get(watcher, 0) == target_peer:
		return
	if target_peer == 0:
		_spectator_targets.erase(watcher)
	else:
		_spectator_targets[watcher] = target_peer
	_broadcast_spectator_targets()


func _can_watch_lifeguard(watcher: int, target_peer: int) -> bool:
	if round_state != RoundState.PLAYING or _round_over:
		return false
	if is_online() and not peer_has_arena(watcher):
		return false
	var players := _players_root()
	if players == null:
		return false
	var body := players.get_node_or_null(str(watcher))
	if _teams.has(watcher) and (body == null or not body._unconscious):
		return false
	var target := players.get_node_or_null(str(target_peer))
	return target != null and not target.is_queued_for_deletion() \
		and (team_of(watcher) < 0 or target.team == team_of(watcher)) \
		and target.is_lifeguard and not target._unconscious


func _broadcast_spectator_targets() -> void:
	if is_online():
		rpc("net_sync_spectator_targets", _spectator_targets)
	else:
		net_sync_spectator_targets(_spectator_targets)


@rpc("authority", "call_local", "reliable")
func net_sync_spectator_targets(targets: Dictionary) -> void:
	_spectator_targets = targets.duplicate()
	_sync_spectator_drones()


func _process(_delta: float) -> void:
	_update_water_balloons(_delta)
	if not is_online() or multiplayer.is_server():
		var changed := false
		for watcher in _spectator_targets.keys():
			if not _can_watch_lifeguard(watcher, _spectator_targets[watcher]):
				_spectator_targets.erase(watcher)
				changed = true
		if changed:
			_broadcast_spectator_targets()
	if not _spectator_targets.is_empty() or not _spectator_drones.is_empty():
		_sync_spectator_drones()


func _sync_spectator_drones() -> void:
	var players := _players_root()
	if players == null:
		return
	var watched := _spectator_targets.values()
	for id in _spectator_drones.keys():
		if not is_instance_valid(_spectator_drones[id]):
			_spectator_drones.erase(id)
		else:
			_spectator_drones[id].set_watched(watched.has(id))
	for id in watched:
		if _spectator_drones.has(id):
			continue
		var target := players.get_node_or_null(str(id))
		if target == null or not target.is_lifeguard or target._unconscious:
			continue
		var drone := SPECTATOR_DRONE.new()
		drone.name = "SpectatorDrone_%d" % id
		drone.target_peer = id
		get_tree().current_scene.add_child(drone)
		_spectator_drones[id] = drone


func _clear_spectator_drones() -> void:
	_local_spectator_target = 0
	_spectator_targets.clear()
	for drone in _spectator_drones.values():
		if is_instance_valid(drone):
			drone.queue_free()
	_spectator_drones.clear()


func _clear_blackout_view() -> void:
	var players := _players_root()
	var player := players.get_node_or_null(str(multiplayer.get_unique_id())) if players else null
	if player and player._eyelid_tween and player._eyelid_tween.is_valid():
		player._eyelid_tween.kill()
	var muffled := get_node_or_null("/root/Main/muffled_player")
	if muffled and muffled.has_method("stop"):
		muffled.stop()
	var eyelid := get_node_or_null("/root/Main/gui/eyelid")
	if eyelid and eyelid.material:
		eyelid.material.set_shader_parameter("progress", 0.0)
		eyelid.hide()


func online_penalty_remaining() -> int:
	return Settings.online_penalty_remaining()


func online_penalty_text() -> String:
	return _format_penalty_time(online_penalty_remaining())


func _block_online_if_penalized(show_status := true) -> bool:
	var remaining := online_penalty_remaining()
	if remaining <= 0:
		return false
	if show_status:
		_show_online_penalty_status(remaining)
	return true


func _show_online_penalty_status(remaining: int) -> void:
	if _penalty_notice_open:
		return
	_penalty_notice_open = true
	await Transition.blur_in()
	await Transition.show_status("Online penalty: %s left" % _format_penalty_time(remaining))
	await get_tree().create_timer(1.5).timeout
	await Transition.hide_status()
	await Transition.blur_out()
	_penalty_notice_open = false


func _format_penalty_time(seconds: int) -> String:
	var clamped := maxi(seconds, 0)
	return "%d:%02d" % [int(clamped / 60), clamped % 60]


func host_game(port := PORT, use_webrtc := false, mode: int = GameMode.NORMAL) -> Error:
	if VR.quest_standalone:
		return ERR_UNAVAILABLE
	if _block_online_if_penalized(false):
		push_warning("net: online penalty still has %s left" % online_penalty_text())
		return FAILED
	if is_online():
		push_warning("net: already online, ignoring host_game()")
		return ERR_ALREADY_IN_USE
	var peer: MultiplayerPeer
	var err: Error
	if use_webrtc:
		var rtc := WebRTCMultiplayerPeer.new()
		err = rtc.create_server(Matchmaking.rtc.CHANNELS)
		peer = rtc
	else:
		var enet := ENetMultiplayerPeer.new()
		err = enet.create_server(port, MAX_PLAYERS - 1)
		peer = enet
	if err != OK:
		push_error("net: couldn't host on port %d (error %d)" % [port, err])
		return err
	multiplayer.multiplayer_peer = peer
	net_sync_game_mode(mode)
	_round_started = false
	_round_over = false
	# the host plays too so it takes a lobby slot and a side right
	round_state = RoundState.LOBBY
	_assign_team(multiplayer.get_unique_id())
	# direct call not update_my_name we only just became the host inside this very function
	net_report_name(Settings.player_name)
	lobby_changed.emit()
	print("net: hosting with WebRTC" if use_webrtc else "net: hosting on port %d" % port)
	return OK


func join_game(ip := "", port := PORT) -> Error:
	if _block_online_if_penalized(false):
		push_warning("net: online penalty still has %s left" % online_penalty_text())
		return FAILED
	if is_online():
		push_warning("net: already online, ignoring join_game()")
		return ERR_ALREADY_IN_USE
	var address := ip if ip != "" else join_ip
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port)
	if err != OK:
		push_error("net: couldn't reach %s:%d (error %d)" % [address, port, err])
		return err
	# drop the solo body _ready spawned as a client our peer id wont be
	_clear_players()
	multiplayer.multiplayer_peer = peer
	print("net: connecting to %s:%d ..." % [address, port])
	return OK


func leave_game() -> void:
	CouchParty.practice_game.stop()
	couch_practice = false
	_input_blocked_by_menu = false
	_party_groups.clear()
	_peer_parties.clear()
	VoiceChat.reset_session()
	_session_generation += 1
	_awaiting_connection = false
	_connect_flow_active = false
	exit_spectator_mode()
	Matchmaking.clear_room()
	room_code = ""
	_clear_spectator_drones()
	if multiplayer.multiplayer_peer:
		multiplayer.multiplayer_peer.close()
	# menu previews and solo play still need a local peer
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	_clear_players()
	_round_started = false
	net_sync_game_mode(GameMode.NORMAL)
	print("net: left the game")


# player bodies spawns a body for whichever peer this is right now in whatever
func spawn_local_player() -> void:
	_add_player(multiplayer.get_unique_id())


# where spawned players live the multiplayerspawner in ocean1 tscn watches this node so the
func _players_root() -> Node:
	var scene := get_tree().current_scene
	return scene.get_node_or_null("Players") if scene else null


# removes every player body used when switching what session were in joining someone elses
func _clear_players() -> void:
	_clear_water_balloons()
	var players := _players_root()
	if players == null:
		return
	for child in players.get_children():
		players.remove_child(child)
		child.queue_free()


func _clear_water_balloons() -> void:
	_pool_party_state.clear()
	for balloon in _water_balloons.values():
		if is_instance_valid(balloon):
			balloon.hide()
			balloon.queue_free()
	_water_balloons.clear()
	_water_balloon_states.clear()
	_water_balloon_received = -1


func _add_player(id: int) -> void:
	var players := _players_root()
	if players == null:
		# a warning not an error this fires on every scene load that doesnt want
		push_warning("net: no Players node in the current scene -- can't spawn peer %d" % id)
		return
	if players.has_node(str(id)):
		return
	var player := PLAYER_SCENE.instantiate()
	# the name is the peer id it replicates with the node and player gd
	player.name = str(id)
	# sides are settled back in the lobby well before anyone gets a body see
	if multiplayer.is_server() or not is_online():
		_assign_team(id)
	player.team = _teams.get(id, PLAYER_SCRIPT.Team.RED)
	# one per side rolled at round start see _pick_lifeguards set before add_child so the
	player.is_lifeguard = is_lifeguard_peer(id)
	player.position = spawn_position(id)
	player.rotation.y = spawn_rotation_y(id)
	# held still until the countdown finishes see _run_countdown set before add_child so a body
	player.movement_locked = round_state != RoundState.PLAYING
	players.add_child(player, true)
	# after add_child not before broadcasting the table is what actually gets the assignment to
	_broadcast_roster()
	print("net: spawned player for peer %d" % id)


# lobby and round lifecycle peers connect into a lobby and sit there with no
enum RoundState {
	LOBBY, # connected waiting for the host to start
	LOADING, # everyones switching to the arena host is waiting on them
	PLAYING, # bodies spawned countdown done or running
}
var round_state: RoundState = RoundState.LOBBY

# the lobby roster changed someone joined left or the team table arrived the lobby
signal lobby_changed
# the host has started everyone is loading the arena lets the lobby screen stop
signal round_loading

# peers with a loaded arena shared by the host
var _arena_ready: Dictionary = {}
signal arena_peers_changed


func peer_has_arena(id: int) -> bool:
	return _arena_ready.has(id)


@rpc("authority", "call_local", "reliable")
func net_sync_arena_peers(peers: Dictionary) -> void:
	_arena_ready = peers.duplicate()
	arena_peers_changed.emit()


# open a lobby and wait in it the hosts half of start_connect_localhost reached directly
func start_host_lobby(port := PORT) -> void:
	if VR.quest_standalone:
		await Transition.show_status("Standalone Quest can join games but cannot host.")
		await get_tree().create_timer(1.5).timeout
		await Transition.hide_status()
		return
	if _block_online_if_penalized():
		return
	if is_online():
		push_warning("net: already online, ignoring start_host_lobby()")
		return
	var mode := await choose_room_mode()
	if mode < 0:
		return
	var err := host_game(port, false, mode)
	if err != OK:
		await Transition.blur_in()
		await Transition.show_status("Couldn't host on port %d" % port)
		await get_tree().create_timer(1.5).timeout
		await Transition.hide_status()
		await Transition.blur_out()
		return
	await open_host_lobby()


func choose_room_mode() -> int:
	if _room_prompt_open:
		return -1
	_room_prompt_open = true
	_input_blocked_by_menu = true
	var generation := _session_generation
	await Transition.hide_status()
	await Transition.blur_in()
	var prompt := ROOM_PROMPT.instantiate()
	Transition.add_child(prompt)
	var mode: int = await prompt.open_mode()
	await Transition.blur_out()
	_room_prompt_open = false
	_input_blocked_by_menu = false
	return mode if generation == _session_generation else -1


func game_mode_name() -> String:
	match game_mode:
		GameMode.KING_OF_CUBE:
			return "King of the Cube"
		GameMode.ARCADE:
			return "Arcade"
		GameMode.POOL_PARTY:
			return '"Friendly" Pool Party'
	return "Normal"


func cycle_solo_game_mode() -> bool:
	if (is_online() and (not couch_practice or not multiplayer.is_server())) \
			or round_state != RoundState.PLAYING or not _round_started or _round_over \
			or input_blocked_by_menu() or is_spectating() or _players_root() == null:
		return false
	var modes := GameMode.values()
	var next_mode: int = modes[(modes.find(game_mode) + 1) % modes.size()]
	if couch_practice:
		rpc("net_cycle_practice_mode", next_mode)
	else:
		net_cycle_practice_mode(next_mode)
	_reset_round_scoreboard()
	return true


@rpc("authority", "call_local", "reliable")
func net_cycle_practice_mode(mode: int) -> void:
	if is_online() and not couch_practice:
		return
	var previous := game_mode
	net_sync_game_mode(mode)
	for player in get_tree().get_nodes_in_group("player"):
		var old_max: float = player.max_stamina_per_mode(previous)
		var new_max: float = player.max_stamina_per_mode(game_mode)
		player.stamina = clampf(player.stamina / old_max, 0.0, 1.0) * new_max
		if game_mode == GameMode.POOL_PARTY:
			player.respawn(party_spawn_position(player._owner_peer, player.team), -PI * 0.5)
		if player.gui:
			var bar := player.gui.get_node_or_null("stamina_bar") as Range
			if bar:
				bar.max_value = new_max
				bar.value = player.stamina
	print("net: solo mode -> ", game_mode_name())


@rpc("authority", "call_local", "reliable")
func net_sync_game_mode(mode: int) -> void:
	game_mode = mode as GameMode if mode in GameMode.values() else GameMode.NORMAL
	if game_mode != GameMode.POOL_PARTY:
		_clear_water_balloons()
	if game_mode == GameMode.ARCADE:
		_lifeguards.clear()
		for player in get_tree().get_nodes_in_group("player"):
			player.is_lifeguard = false
	if game_mode == GameMode.POOL_PARTY:
		for player in get_tree().get_nodes_in_group("player"):
			if not player._unconscious:
				player.stamina = player.max_stamina_per_mode(game_mode)
	cube_control = CubeControl.NEUTRAL
	cube_control_changed.emit()
	game_mode_changed.emit()
	lobby_changed.emit()


@rpc("authority", "call_local", "reliable")
func net_sync_cube_control(control: int) -> void:
	cube_control = control as CubeControl
	cube_control_changed.emit()


func set_cube_control(control: CubeControl) -> void:
	if (is_online() and not multiplayer.is_server()) or cube_control == control:
		return
	if is_online():
		rpc("net_sync_cube_control", control)
	else:
		net_sync_cube_control(control)


func cube_round_active() -> bool:
	return game_mode == GameMode.KING_OF_CUBE and round_state == RoundState.PLAYING \
		and _round_started and not _round_over


func award_cube_point(team: int) -> void:
	if not cube_round_active() or (is_online() and not multiplayer.is_server()):
		return
	if team == PLAYER_SCRIPT.Team.RED:
		_round_red_score = mini(_round_red_score + 1, CUBE_GOAL)
	elif team == PLAYER_SCRIPT.Team.BLUE:
		_round_blue_score = mini(_round_blue_score + 1, CUBE_GOAL)
	else:
		return
	_sync_round_scoreboard()
	if _round_score_for(team) < CUBE_GOAL:
		return
	if is_online():
		rpc("net_round_over", [team])
	else:
		net_round_over([team])


@rpc("authority", "call_local", "reliable")
func net_cube_respawn(id: int) -> void:
	if game_mode != GameMode.KING_OF_CUBE or round_state != RoundState.PLAYING or _round_over:
		return
	var players := _players_root()
	var player := players.get_node_or_null(str(id)) if players else null
	if player:
		player.respawn(spawn_position(id), spawn_rotation_y(id))


func open_host_lobby() -> void:
	var generation := _session_generation
	await Transition.fade_to_black()
	if generation != _session_generation:
		return
	get_tree().change_scene_to_file(LOBBY_SCENE)
	await get_tree().process_frame
	await get_tree().process_frame
	if generation != _session_generation:
		return
	await Transition.fade_from_black()


# drop out of the session and go back to the main menu separate from
func leave_lobby() -> void:
	leave_game()
	_teams.clear()
	_lifeguards.clear()
	_arena_ready.clear()
	round_state = RoundState.LOBBY
	await Transition.fade_to_black()
	get_tree().change_scene_to_file(MENU_SCENE)
	await get_tree().process_frame
	await get_tree().process_frame
	await Transition.fade_from_black()


func _leave_current_game_to_menu(immediate := false) -> void:
	if _leaving_game and not immediate:
		return
	_leaving_game = true
	leave_game()
	var generation := _session_generation
	_teams.clear()
	_lifeguards.clear()
	_arena_ready.clear()
	_round_over = false
	round_state = RoundState.LOBBY
	if not immediate:
		await Transition.fade_to_black()
	if generation != _session_generation:
		return
	get_tree().change_scene_to_file(MENU_SCENE)
	await get_tree().process_frame
	await get_tree().process_frame
	if generation != _session_generation:
		return
	if immediate:
		Transition.reset_overlays()
	else:
		await Transition.fade_from_black()
	_leaving_game = false


func black_screen_timeout(reason := "black screen exceeded 20 seconds") -> void:
	if _load_timeout_closing:
		return
	if is_online():
		if multiplayer.is_server():
			rpc("net_loading_aborted")
		elif multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
			rpc_id(1, "net_report_loading_timeout")
	_recover_loading_timeout(reason)


@rpc("any_peer", "reliable")
func net_report_loading_timeout() -> void:
	if not is_online() or not multiplayer.is_server():
		return
	if multiplayer.get_remote_sender_id() not in multiplayer.get_peers():
		return
	black_screen_timeout()


@rpc("authority", "reliable")
func net_loading_aborted() -> void:
	_recover_loading_timeout()


func _recover_loading_timeout(reason := "black screen exceeded 20 seconds") -> void:
	if _load_timeout_closing:
		return
	_load_timeout_closing = true
	push_warning("net: %s; ending session" % reason)
	Transition.reset_overlays()
	get_tree().paused = false
	# give the abort message a chance to leave before closing the peer
	await get_tree().process_frame
	await get_tree().process_frame
	Matchmaking.busy = false
	Matchmaking._searching = false
	_input_blocked_by_menu = false
	await _leave_current_game_to_menu(true)
	_load_timeout_closing = false


# how many peers are in the session host included the team table doubles as
func lobby_count() -> int:
	return _teams.size()


# host only put everyone in the pool safe to call twice the state check
func start_round() -> void:
	if CouchParty.leader() and not couch_practice and not CouchParty.ready_for_match():
		return
	if not multiplayer.is_server() and is_online():
		push_warning("net: only the host can start the round")
		return
	if round_state != RoundState.LOBBY:
		return
	if is_online():
		rpc("net_load_arena")
	else:
		net_load_arena()


# everyone switch to the arena then report back the host doesnt spawn anybody until
@rpc("authority", "call_local", "reliable")
func net_load_arena() -> void:
	_round_started = false
	_clear_spectator_drones()
	_arena_ready.clear()
	round_state = RoundState.LOADING
	Matchmaking.mark_dirty()
	round_loading.emit()
	_load_arena()


# deliberately leaves the screen black at the end rather than fading back in here
func _load_arena() -> void:
	var generation := _session_generation
	await Transition.fade_to_black()
	if generation != _session_generation:
		return
	var error := get_tree().change_scene_to_file(ARENA_SCENE)
	if error != OK:
		black_screen_timeout("could not open arena: " + error_string(error))
		return
	# wait for the players node to genuinely exist rather than counting frames and hoping
	var waited := 0.0
	while _players_root() == null and waited < 10.0:
		await get_tree().process_frame
		if generation != _session_generation:
			return
		waited += get_process_delta_time()
	if _players_root() == null:
		black_screen_timeout("arena did not provide a Players node")
		return
	if not get_tree().current_scene.get_node_or_null("MultiplayerSpawner") is MultiplayerSpawner:
		black_screen_timeout("arena did not provide a MultiplayerSpawner")
		return
	_apply_round_scoreboard_to_scene()
	# the arena and with it players multiplayerspawner exists now so its safe for the
	if _spectator_mode:
		_ensure_spectator_camera()
		if is_online():
			rpc_id(1, "net_spectator_ready")
	elif is_online():
		rpc_id(1, "net_arena_ready")
	else:
		net_arena_ready()


# host only in practice a peer reporting its arena is up once everyone has
@rpc("any_peer", "call_local", "reliable")
func net_arena_ready() -> void:
	if is_online() and not multiplayer.is_server():
		return
	var who := multiplayer.get_remote_sender_id() if is_online() else 1
	if who == 0:
		who = multiplayer.get_unique_id() if is_online() else 1
	if round_state != RoundState.LOADING or not _teams.has(who):
		return
	_arena_ready[who] = true
	if _everyone_ready():
		_begin_round()


func _everyone_ready() -> bool:
	if not is_online():
		return _arena_ready.has(1)
	for id in _teams.keys():
		if not _arena_ready.has(id):
			return false
	return true


# host only spawn the whole roster then set everyone counting down
func _begin_round() -> void:
	round_state = RoundState.PLAYING
	if is_online():
		rpc("net_sync_arena_peers", _arena_ready)
		if game_mode == GameMode.POOL_PARTY:
			rpc("net_sync_pool_party", _pool_party_state)
	_reset_round_scoreboard()
	# before any body is built so _add_player can set is_lifeguard from the roster as
	_pick_lifeguards()
	for id in _teams.keys():
		_add_player(id)
	if is_online():
		rpc("net_countdown")
	else:
		# solo play
		net_countdown()
		pass


# everyone hold the bodies still count in then hand control over driven by one
@rpc("authority", "call_local", "reliable")
func net_countdown() -> void:
	round_state = RoundState.PLAYING
	_run_countdown()


# the 3 2 1 go itself each number is one full play of menu
func _run_countdown() -> void:
	var generation := _session_generation
	# lock first fade second the bodies exist by now and this is the last
	_set_movement_locked(true)
	await Transition.fade_from_black()
	if generation != _session_generation:
		return
	var prompt := _ensure_message_text()
	for word in ["3", "2", "1", "GO!"]:
		if prompt and is_instance_valid(prompt):
			await prompt.play(word)
		else:
			await get_tree().create_timer(1.0).timeout
		if generation != _session_generation:
			return
	_set_movement_locked(false)
	_round_started = true


# winning and losing set the moment a round is decided cleared once everyone is
var _round_over := false


# called from player gds net_death every time anybody goes under decides whether that finished
func on_player_down() -> void:
	if is_online() and not multiplayer.is_server():
		return
	if round_state != RoundState.PLAYING or _round_over:
		return
	if game_mode in [GameMode.KING_OF_CUBE, GameMode.POOL_PARTY]:
		return
	var players := _players_root()
	if players == null:
		return

	# tally per side counting only sides somebody is actually playing an empty team must
	var total := {}
	var downed := {}
	for p in players.get_children():
		if not ("team" in p and "_unconscious" in p):
			continue
		total[p.team] = total.get(p.team, 0) + 1
		if p._unconscious:
			downed[p.team] = downed.get(p.team, 0) + 1
	if total.is_empty():
		return

	_remember_fainted_players(players)
	_sync_round_scoreboard()

	var any_wiped := false
	var winners := []
	for team in total:
		if downed.get(team, 0) >= total[team]:
			any_wiped = true
		else:
			winners.append(team)
	if not any_wiped:
		return

	# winners can legitimately come back empty both sides going under together or solo play
	_round_over = true
	if is_online():
		rpc("net_round_over", winners)
	else:
		net_round_over(winners)


# everyone freeze the pool open everyones eyes show this windows own verdict then head
@rpc("authority", "call_local", "reliable")
func net_round_over(winners: Array) -> void:
	var generation := _session_generation
	_round_over = true
	# down tools immediately before anything else the round is decided the moment the last
	_set_movement_locked(true)
	# stop replicating here rather than just before the scene change nothing moves from this
	_silence_synchronizers()

	# revive before the banner not after the whole point of it is that the
	if not is_online() or multiplayer.is_server():
		_revive_everyone()

	var won := winners.has(team_of(multiplayer.get_unique_id()))
	var verdict := "YOU WIN" if won else "GET BETTER"
	if _spectator_mode and not _spectator_from_faint:
		verdict = "ROUND OVER"
	var prompt := _ensure_message_text()
	if prompt and is_instance_valid(prompt):
		await prompt.play(verdict)
	else:
		await get_tree().create_timer(1.0).timeout
	if generation != _session_generation:
		return

	# despawns arrive before clients unload the arena
	if not is_online() or multiplayer.is_server():
		_clear_players()
		if is_online():
			rpc("net_return_to_lobby")
		else:
			net_return_to_lobby()


@rpc("authority", "call_local", "reliable")
func net_return_to_lobby() -> void:
	await _return_to_lobby()


# back to the waiting room after a round with the roster intact so the
func _return_to_lobby() -> void:
	if couch_practice:
		await _leave_current_game_to_menu()
		return
	var generation := _session_generation
	_clear_spectator_drones()
	round_state = RoundState.LOBBY
	Matchmaking.mark_dirty()
	_round_over = false
	_round_started = false
	_arena_ready.clear()
	_lifeguards.clear()
	if _spectator_from_faint:
		exit_spectator_mode()
	await Transition.fade_to_black()
	if generation != _session_generation:
		return
	get_tree().change_scene_to_file(LOBBY_SCENE)
	await get_tree().process_frame
	await get_tree().process_frame
	if generation != _session_generation:
		return
	await Transition.fade_from_black()


# stops the player bodies broadcasting as soon as the round is decided everyone is
func _silence_synchronizers() -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	# the whole scene not just the player bodies the players were the obvious suspects
	for sync in _synchronizers_in(scene):
		# stop new updates but keep receiving packets already in flight
		sync.replication_interval = 3600.0
		sync.delta_interval = 3600.0


func _synchronizers_in(node: Node) -> Array[MultiplayerSynchronizer]:
	var found: Array[MultiplayerSynchronizer] = []
	if node is MultiplayerSynchronizer:
		found.append(node)
	for child in node.get_children():
		found.append_array(_synchronizers_in(child))
	return found


# opens everyones eyes again this is cosmetic not a second chance being knocked out
func _revive_everyone() -> void:
	var players := _players_root()
	if players == null:
		return
	for p in players.get_children():
		if p.has_method("revive"):
			p.revive()


# locks or releases every body in the arena applied to all of them not
func _set_movement_locked(locked: bool) -> void:
	var players := _players_root()
	if players == null:
		return
	for p in players.get_children():
		if "movement_locked" in p:
			p.movement_locked = locked


# round scoreboard
var _round_faints: Dictionary = {
	PLAYER_SCRIPT.Team.RED: {},
	PLAYER_SCRIPT.Team.BLUE: {},
}
var _round_red_score := 0
var _round_blue_score := 0
var _round_red_goal := 0
var _round_blue_goal := 0


func _reset_round_scoreboard() -> void:
	_round_red_score = 0
	_round_blue_score = 0
	set_cube_control(CubeControl.NEUTRAL)
	_round_faints[PLAYER_SCRIPT.Team.RED] = {}
	_round_faints[PLAYER_SCRIPT.Team.BLUE] = {}
	_sync_round_scoreboard()


func _remember_fainted_players(players: Node) -> void:
	for p in players.get_children():
		if not ("team" in p and "_unconscious" in p):
			continue
		if not p._unconscious:
			continue
		var scoring_team := _opponent_team(p.team)
		if scoring_team < 0:
			continue
		var id := String(p.name).to_int()
		if id <= 0:
			id = p.get_instance_id()
		_round_faints[scoring_team][id] = true


func _forget_round_faint(id: int) -> void:
	for team in _round_faints.keys():
		_round_faints[team].erase(id)


func _opponent_team(team: int) -> int:
	if team == PLAYER_SCRIPT.Team.RED:
		return PLAYER_SCRIPT.Team.BLUE
	if team == PLAYER_SCRIPT.Team.BLUE:
		return PLAYER_SCRIPT.Team.RED
	return -1


func _round_score_for(team: int) -> int:
	if game_mode in [GameMode.KING_OF_CUBE, GameMode.POOL_PARTY]:
		return _round_red_score if team == PLAYER_SCRIPT.Team.RED else _round_blue_score
	return int(_round_faints.get(team, {}).size())


func _round_goal_for(team: int) -> int:
	if game_mode == GameMode.POOL_PARTY:
		return 30
	if game_mode == GameMode.KING_OF_CUBE:
		return CUBE_GOAL
	var opponent := _opponent_team(team)
	return _peers_on_team(opponent).size() if opponent >= 0 else 0


@rpc("authority", "call_local", "reliable")
func net_sync_round_scoreboard(red_score: int, blue_score: int, red_goal: int, blue_goal: int) -> void:
	_round_red_score = red_score
	_round_blue_score = blue_score
	_round_red_goal = red_goal
	_round_blue_goal = blue_goal
	_apply_round_scoreboard_to_scene()


func _sync_round_scoreboard() -> void:
	var red := _round_score_for(PLAYER_SCRIPT.Team.RED)
	var blue := _round_score_for(PLAYER_SCRIPT.Team.BLUE)
	var red_goal := _round_goal_for(PLAYER_SCRIPT.Team.RED)
	var blue_goal := _round_goal_for(PLAYER_SCRIPT.Team.BLUE)
	if is_online() and multiplayer.is_server():
		rpc("net_sync_round_scoreboard", red, blue, red_goal, blue_goal)
	else:
		net_sync_round_scoreboard(red, blue, red_goal, blue_goal)


func _apply_round_scoreboard_to_scene() -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	var scoreboard := scene.get_node_or_null("Scoreboard")
	if scoreboard and scoreboard.has_method("set_round_progress"):
		scoreboard.set_round_progress(
			_round_red_score,
			_round_blue_score,
			_round_red_goal,
			_round_blue_goal)


# the big centred message label built on demand into the arenas hud layer shared
func _ensure_message_text() -> Node:
	var scene := get_tree().current_scene
	if scene == null:
		return null
	var gui := scene.get_node_or_null("gui")
	if gui == null:
		return null
	var existing := gui.get_node_or_null("Message")
	if existing:
		return existing
	var prompt := COUNTDOWN_TEXT.instantiate()
	prompt.name = "Message"
	# no layout fixup needed here appear_disappear_text tscn anchors itself full rect root and its
	gui.add_child(prompt)
	return prompt


# teams whos on which side peer id player team the host owns this outright
var _teams: Dictionary = {}
var _party_groups: Dictionary = {}
var _peer_parties: Dictionary = {}


@rpc("any_peer", "reliable")
func net_join_party(key: String, size: int) -> void:
	if is_online() and multiplayer.is_server():
		assign_party(multiplayer.get_remote_sender_id(), key, size)


func assign_party(id: int, key: String, size: int) -> void:
	if not multiplayer.is_server() or round_state != RoundState.LOBBY or not _teams.has(id):
		return
	if key.length() != 64 or not key.is_valid_hex_number() or size < 1 or size > 4 or _peer_parties.has(id):
		return
	var counts := [0, 0]
	for peer in _teams:
		if peer != id:
			counts[_teams[peer]] += 1
	var team: int = _party_groups.get(key, {}).get("team", -1)
	if team < 0:
		team = 1 if counts[1] < counts[0] else 0
		_party_groups[key] = {"team": team, "peers": []}
	if _party_groups[key].peers.size() >= 4:
		return
	if counts[team] >= MAX_PLAYERS / 2:
		team = 1 - team
	_teams[id] = team
	_peer_parties[id] = key
	_party_groups[key].peers.append(id)
	_broadcast_roster()


# this peers idea of what side id is on or 1 if it hasnt
func team_of(id: int) -> int:
	return _teams.get(id, -1)


# assigns once and returns the side a peer plays for host only reached only
func _assign_team(id: int) -> int:
	if _teams.has(id):
		return _teams[id]
	var red := 0
	var blue := 0
	for t in _teams.values():
		if t == PLAYER_SCRIPT.Team.BLUE:
			blue += 1
		else:
			red += 1
	_teams[id] = PLAYER_SCRIPT.Team.BLUE if blue < red else PLAYER_SCRIPT.Team.RED
	return _teams[id]


# peer display name same host owned broadcast pattern as _teams and _lifeguards but the
var _names: Dictionary = {}

const _DEFAULT_NAME := "Player"
# keeps lobby rows and nameplates a sane width regardless of what got typed
const _MAX_NAME_LEN := 20


# ids chosen display name or a generic fallback if it hasnt reported one yet
func name_of(id: int) -> String:
	return _names.get(id, _DEFAULT_NAME)


# trims length caps and falls back to _default_name for anything thats blank after trimming
func _sanitize_name(raw: String) -> String:
	var trimmed := raw.strip_edges()
	if trimmed.is_empty():
		return _DEFAULT_NAME
	return trimmed.substr(0, _MAX_NAME_LEN)


# every peer calls this once its actually connected see _on_connected_to_server host_game _spawn_for_direct_scene_launch and again
@rpc("any_peer", "reliable")
func net_report_name(display_name: String) -> void:
	if is_online() and not multiplayer.is_server():
		return
	# get_remote_sender_id is 0 when this wasnt reached via an actual incoming rpc i e
	var sender := multiplayer.get_remote_sender_id()
	var id := sender if sender != 0 else multiplayer.get_unique_id()
	if is_online() and multiplayer.is_server() and round_state != RoundState.LOBBY and not _teams.has(id):
		return
	_names[id] = _sanitize_name(display_name)
	_broadcast_roster()
	lobby_changed.emit()


# sends this peers current settings player_name to whoever owns the roster the host itself
func update_my_name() -> void:
	if is_online() and not multiplayer.is_server():
		rpc_id(1, "net_report_name", Settings.player_name)
	else:
		net_report_name(Settings.player_name)


# each sides lifeguard player team peer id exactly one per team drawn at random
var _lifeguards: Dictionary = {}


# whether id is their teams lifeguard the only player who can revive see player
func is_lifeguard_peer(id: int) -> bool:
	var team := team_of(id)
	return game_mode != GameMode.ARCADE and team >= 0 and _lifeguards.get(team, 0) == id


# host only roll one lifeguard per team out of that teams current roster called
func _pick_lifeguards() -> void:
	_lifeguards.clear()
	if game_mode == GameMode.ARCADE:
		return
	for team in [PLAYER_SCRIPT.Team.RED, PLAYER_SCRIPT.Team.BLUE]:
		var roster := _peers_on_team(team)
		if roster.is_empty():
			continue
		_lifeguards[team] = roster[randi() % roster.size()]
	print("net: lifeguards %s" % _lifeguards)


# host everyone the whole roster whos on which side who each sides lifeguard is
@rpc("authority", "call_local", "reliable")
func net_sync_roster(teams: Dictionary, lifeguards: Dictionary, names: Dictionary) -> void:
	_teams = teams.duplicate()
	_lifeguards = {} if game_mode == GameMode.ARCADE else lifeguards.duplicate()
	_names = names.duplicate()
	_apply_teams_to_bodies()
	# this table is also the lobby roster see lobby_count receiving it is how a
	lobby_changed.emit()


# pushes the current roster onto whatever bodies exist right now called both when the
func _apply_teams_to_bodies() -> void:
	var players := _players_root()
	if players == null:
		return
	for p in players.get_children():
		var pid := String(p.name).to_int()
		if pid <= 0:
			continue
		if _teams.has(pid) and "team" in p:
			p.team = _teams[pid]
		# assigned from the roster not left to the scene default the whole point is
		if "is_lifeguard" in p:
			p.is_lifeguard = is_lifeguard_peer(pid)


# host only hand the current roster to everybody no op offline where theres nobody
func _broadcast_roster() -> void:
	if not is_online() or not multiplayer.is_server():
		return
	rpc("net_sync_roster", _teams, _lifeguards, _names)


# where the body belonging to id starts and which way it faces the pools
func spawn_position(id: int) -> Vector3:
	if game_mode == GameMode.POOL_PARTY:
		return party_spawn_position(id, team_of(id))
	var team := team_of(id)
	var authored_spawn := _team_spawn_root(team)
	if authored_spawn:
		return _team_marker_position(id, team, authored_spawn)
	if team < 0:
		# no team known solo play or a body spawned before the table arrived fall
		var slot := absi(id) % MAX_PLAYERS
		var angle := float(slot) * TAU / float(MAX_PLAYERS)
		return _SPAWN_ORIGIN + Vector3(cos(angle), 0.0, sin(angle)) * _SPAWN_SPREAD

	# spread teammates along x the deep shallow axis and centre the row on x
	var mates := _peers_on_team(team)
	var slot := maxi(mates.find(id), 0)
	var offset := (float(slot) - float(maxi(mates.size(), 1) - 1) * 0.5) * _TEAM_SPAWN_SPACING
	var z := -_TEAM_SPAWN_Z if team == PLAYER_SCRIPT.Team.RED else _TEAM_SPAWN_Z
	return Vector3(offset, _SPAWN_ORIGIN.y, z)


# which way the body belonging to id faces on spawn across the pool at
func spawn_rotation_y(id: int) -> float:
	var team := team_of(id)
	var authored_spawn := _team_spawn_root(team)
	if authored_spawn:
		return authored_spawn.global_rotation.y
	if game_mode == GameMode.POOL_PARTY:
		return -PI * 0.5
	if team < 0:
		return 0.0
	# red is on z and needs to face z toward blue pi blue is
	return PI if team == PLAYER_SCRIPT.Team.RED else 0.0


func _team_spawn_root(team: int) -> Node3D:
	if team not in [PLAYER_SCRIPT.Team.RED, PLAYER_SCRIPT.Team.BLUE]:
		return null
	var scene := get_tree().current_scene
	var path := "TeamSpawns/RedTeam" if team == PLAYER_SCRIPT.Team.RED else "TeamSpawns/BlueTeam"
	return scene.get_node_or_null(path) as Node3D if scene else null


func _team_marker_position(id: int, team: int, anchor: Node3D) -> Vector3:
	var markers: Array[Marker3D] = []
	for child in anchor.get_children():
		if child is Marker3D and str(child.name).begins_with("Spawn"):
			markers.append(child)
	markers.sort_custom(func(a: Marker3D, b: Marker3D): return str(a.name) < str(b.name))
	var mates := _peers_on_team(team)
	var slot := maxi(mates.find(id), 0)
	if markers.is_empty():
		var offset := float(slot) - float(maxi(mates.size(), 1) - 1) * 0.5
		return anchor.global_position + anchor.global_basis.x.normalized() * offset * _TEAM_SPAWN_SPACING
	var row := floori(float(slot) / float(markers.size()))
	return markers[slot % markers.size()].global_position \
			+ anchor.global_basis.z.normalized() * float(row) * _TEAM_SPAWN_SPACING


# every peer on team sorted so which slot am i is the same answer
func _peers_on_team(team: int) -> Array:
	var out := []
	for id in _teams:
		if _teams[id] == team:
			out.append(id)
	out.sort()
	return out


func _on_peer_connected(id: int) -> void:
	print("net: peer %d connected" % id)
	# a client hears about the server connecting and nothing else enet is client server
	if not multiplayer.is_server():
		return
	rpc_id(id, "net_room_code", room_code)
	rpc_id(id, "net_sync_game_mode", game_mode)
	rpc_id(id, "net_sync_cube_control", cube_control)
	Matchmaking.mark_dirty()
	if round_state != RoundState.LOBBY:
		_offer_late_join_spectate(id)
		return
	_assign_team(id)
	_broadcast_roster()
	lobby_changed.emit()


func _offer_late_join_spectate(id: int) -> void:
	rpc_id(id, "net_game_in_progress",
		_teams, _lifeguards, _names,
		_round_red_score, _round_blue_score, _round_red_goal, _round_blue_goal)


func _on_peer_disconnected(id: int) -> void:
	var key: String = _peer_parties.get(id, "")
	if _party_groups.has(key):
		_party_groups[key].peers.erase(id)
		if _party_groups[key].peers.is_empty():
			_party_groups.erase(key)
	_peer_parties.erase(id)
	print("net: peer %d disconnected" % id)
	_arena_ready.erase(id)
	if not multiplayer.is_server():
		return
	Matchmaking.mark_dirty()
	if _spectator_targets.erase(id):
		_broadcast_spectator_targets()
	var players := _players_root()
	if players and players.has_node(str(id)):
		players.get_node(str(id)).queue_free()
	# drop them from the roster too or the lobby keeps counting someone who left
	var was_team := team_of(id)
	var was_lifeguard := is_lifeguard_peer(id)
	_teams.erase(id)
	_arena_ready.erase(id)
	_forget_round_faint(id)
	# a lifeguard who quits isnt the same as one whos been knocked out the
	if was_lifeguard:
		_lifeguards.erase(was_team)
		var remaining := _peers_on_team(was_team)
		if not remaining.is_empty():
			_lifeguards[was_team] = remaining[randi() % remaining.size()]
			print("net: lifeguard %d left, %d takes over for team %d" % [
				id, _lifeguards[was_team], was_team])
	_broadcast_roster()
	if round_state == RoundState.PLAYING:
		_sync_round_scoreboard()
	lobby_changed.emit()
	# they may have been the last peer the host was waiting on before it
	if round_state == RoundState.LOADING and _everyone_ready():
		_begin_round()


func _on_connected_to_server() -> void:
	print("net: connected as peer %d" % multiplayer.get_unique_id())
	# the host has no way to know our chosen name until we tell it
	update_my_name()
	CouchParty.register_team()


func _on_connection_failed() -> void:
	push_error("net: connection failed")
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()


func _on_server_disconnected() -> void:
	push_warning("net: host closed the game")
	_leave_current_game_to_menu()
	Transition.blur_in()
	var disconnect_prompt = preload("res://menu/dialogs/disconnect_prompt.tscn").instantiate()
	disconnect_prompt.name = "HostLeftPrompt"
	Transition.add_child(disconnect_prompt)
	await disconnect_prompt.open(
		"Host left the game",
		"Back to Menu",
		""
	)
	Transition.blur_out()


@rpc("authority", "call_local", "reliable")
func net_room_code(code: String) -> void:
	room_code = code
	lobby_changed.emit()


@rpc("authority", "reliable")
func net_game_in_progress(teams: Dictionary, lifeguards: Dictionary, names: Dictionary,
		red_score: int, blue_score: int, red_goal: int, blue_goal: int) -> void:
	_teams = teams.duplicate()
	_lifeguards = {} if game_mode == GameMode.ARCADE else lifeguards.duplicate()
	_names = names.duplicate()
	_round_red_score = red_score
	_round_blue_score = blue_score
	_round_red_goal = red_goal
	_round_blue_goal = blue_goal
	_connection_game_in_progress = true
	_awaiting_connection = false
	if _connect_flow_active:
		return
	_show_game_in_progress_prompt()


func _show_game_in_progress_prompt() -> void:
	if _game_in_progress_notice_open:
		return
	_game_in_progress_notice_open = true
	await Transition.hide_status()
	await Transition.blur_in()
	var prompt := DISCONNECT_PROMPT.instantiate()
	Transition.add_child(prompt)
	var spectate: bool = await prompt.open(GAME_IN_PROGRESS_MESSAGE, "Spectate", "OK")
	if spectate:
		await _start_spectating_current_round()
	else:
		await _leave_game_in_progress_to_menu()
	_connection_game_in_progress = false
	_game_in_progress_notice_open = false


func _start_spectating_current_round() -> void:
	_spectator_mode = true
	_spectator_from_faint = false
	round_state = RoundState.PLAYING
	var error := get_tree().change_scene_to_file(ARENA_SCENE)
	if error != OK:
		black_screen_timeout("could not open spectator arena: " + error_string(error))
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var waited := 0.0
	while _players_root() == null and waited < 10.0:
		await get_tree().process_frame
		waited += get_process_delta_time()
	if _players_root() == null:
		black_screen_timeout("spectator arena did not provide a Players node")
		return
	_apply_round_scoreboard_to_scene()
	_ensure_spectator_camera()
	if is_online():
		rpc_id(1, "net_spectator_ready")
	await Transition.blur_out()
	VoiceChat.prompt_setup(Transition)


func _leave_game_in_progress_to_menu() -> void:
	leave_game()
	_teams.clear()
	_lifeguards.clear()
	_arena_ready.clear()
	round_state = RoundState.LOBBY
	get_tree().change_scene_to_file(MENU_SCENE)
	await get_tree().process_frame
	await get_tree().process_frame
	await Transition.blur_out()


@rpc("any_peer", "reliable")
func net_spectator_ready() -> void:
	if not is_online() or not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if id <= 0 or _teams.has(id) or _round_over:
		return
	if round_state == RoundState.LOBBY:
		rpc_id(id, "net_spectator_lobby")
		return
	rpc_id(id, "net_sync_roster", _teams, _lifeguards, _names)
	rpc_id(id, "net_sync_cube_control", cube_control)
	rpc_id(id, "net_sync_round_scoreboard",
		_round_red_score, _round_blue_score, _round_red_goal, _round_blue_goal)
	_arena_ready[id] = true
	rpc("net_sync_arena_peers", _arena_ready)
	arcade.ultimate.sync_peer(id)
	rpc_id(id, "net_sync_pool_party", _pool_party_state)
	rpc_id(id, "net_water_balloon_event", _water_balloon_version, _water_balloon_snapshot())
	# launch the drone when the spectator joins the loaded match
	var target := living_lifeguard(id)
	if target and _can_watch_lifeguard(id, str(target.name).to_int()):
		_spectator_targets[id] = str(target.name).to_int()
		_broadcast_spectator_targets()
	else:
		rpc_id(id, "net_sync_spectator_targets", _spectator_targets)
	var scene := get_tree().current_scene
	var ocean := scene.get_node_or_null("water base") if scene else null
	if ocean and ocean.has_method("get_active_waves"):
		rpc_id(id, "net_sync_water_effects", ocean.get_active_waves(), ocean.get_active_pelts())


var _pool_party_state: Dictionary = {}


func pool_party() -> Node3D:
	var scene := get_tree().current_scene
	return scene.get_node_or_null("PoolParty") if scene else null


func party_spawn_position(id: int, team: int) -> Vector3:
	var authored_spawn := _team_spawn_root(team)
	if authored_spawn:
		return _team_marker_position(id, team, authored_spawn)
	var mates := _peers_on_team(team)
	var slot := maxi(mates.find(id), 0)
	var scene := get_tree().current_scene
	var spawn_name := "RedStart" if team == PLAYER_SCRIPT.Team.RED else "BlueStart"
	var spawn_point := scene.get_node_or_null(spawn_name) as Node3D if scene else null
	var origin := spawn_point.global_position if spawn_point else _SPAWN_ORIGIN
	return origin + Vector3(
		(slot % 3) * 3.0,
		0.0,
		(-1.0 if team == PLAYER_SCRIPT.Team.RED else 1.0) * (slot / 3) * 3.0,
	)


func try_pickup_balloon(player: Node3D) -> bool:
	var party := pool_party()
	if game_mode != GameMode.POOL_PARTY or party == null or party.pickup_target(player) == 0:
		return false
	if is_online() and not multiplayer.is_server():
		rpc_id(1, "net_pickup_balloon")
	else:
		party.pickup(player)
	return true


@rpc("any_peer", "reliable")
func net_pickup_balloon() -> void:
	if not is_online() or not multiplayer.is_server() or game_mode != GameMode.POOL_PARTY:
		return
	var player := _water_balloon_player(multiplayer.get_remote_sender_id())
	var party := pool_party()
	if player and party:
		party.pickup(player)


@rpc("authority", "reliable")
func net_sync_pool_party(state: Dictionary) -> void:
	if game_mode != GameMode.POOL_PARTY:
		return
	_pool_party_state = state.duplicate(true)
	var party := pool_party()
	if party and party.is_node_ready():
		party.apply_state(state)


@rpc("any_peer", "reliable")
func net_request_pool_party() -> void:
	if is_online() and multiplayer.is_server() and game_mode == GameMode.POOL_PARTY:
		rpc_id(multiplayer.get_remote_sender_id(), "net_sync_pool_party", _pool_party_state)


@rpc("authority", "call_local", "reliable")
func net_party_respawn(id: int) -> void:
	if game_mode != GameMode.POOL_PARTY or round_state != RoundState.PLAYING or _round_over:
		return
	var player := _water_balloon_player(id)
	if player:
		player.respawn(party_spawn_position(id, player.team), -PI * 0.5)


func award_party_point(team: int) -> void:
	if game_mode != GameMode.POOL_PARTY or _round_over or (is_online() and not multiplayer.is_server()):
		return
	if team == PLAYER_SCRIPT.Team.RED:
		_round_red_score = mini(_round_red_score + 1, 30)
	elif team == PLAYER_SCRIPT.Team.BLUE:
		_round_blue_score = mini(_round_blue_score + 1, 30)
	else:
		return
	_sync_round_scoreboard()
	if _round_score_for(team) >= 30:
		if is_online():
			rpc("net_round_over", [team])
		else:
			net_round_over([team])


func _water_balloon_player(id: int) -> Node3D:
	if id < 0 and not is_online():
		return instance_from_id(-id) as Node3D if is_instance_id_valid(-id) else null
	var players := _players_root()
	return players.get_node_or_null(str(id)) if players else null


func throw_water_balloon(player: Node3D, target: Vector3) -> void:
	if game_mode != GameMode.POOL_PARTY or not player._is_local():
		return
	if is_online() and not multiplayer.is_server():
		rpc_id(1, "net_throw_water_balloon", target)
	else:
		_spawn_water_balloon(player, target)


@rpc("any_peer", "reliable")
func net_throw_water_balloon(target: Vector3) -> void:
	if not is_online() or not multiplayer.is_server():
		return
	var player := _water_balloon_player(multiplayer.get_remote_sender_id())
	if player:
		_spawn_water_balloon(player, target)


func _spawn_water_balloon(player: Node3D, target: Vector3) -> void:
	if game_mode != GameMode.POOL_PARTY or round_state != RoundState.PLAYING or _round_over or player._unconscious \
			or player.movement_locked or player._water_wall_up or arcade.controls(player) \
			or not target.is_finite():
		return
	var thrower: int = player._owner_peer if player._owner_peer > 0 else -player.get_instance_id()
	var offset := Vector3(target.x - player.global_position.x, 0.0, target.z - player.global_position.z)
	var max_range: float = player.Types.WATER_POWER_RANGE * clampf(player._water_power_strength(), 0.3, 4.0)
	offset = offset.limit_length(max_range)
	target.x = player.global_position.x + offset.x
	target.z = player.global_position.z + offset.z
	var origin: Vector3 = player.global_position + Vector3.UP * 1.3 + offset.limit_length(1.0)
	if is_instance_valid(player._ocean):
		origin.y = maxf(origin.y, player._water_height() + 0.7)
	_water_balloon_sequence += 1
	var party := pool_party()
	if party == null or not party.take_for_throw(player, _water_balloon_sequence):
		return
	var balloon := _make_water_balloon(_water_balloon_sequence, thrower, Transform3D(Basis.IDENTITY, origin))
	var body = balloon.get_node("RigidBody3D")
	body.max_range = max_range
	body.range_origin = player.global_position
	body.throw_at(target)
	_publish_water_balloons(true)


func _make_water_balloon(id: int, thrower: int, pose: Transform3D) -> Node3D:
	var player := _water_balloon_player(thrower)
	if player == null:
		return null
	var balloon: Node3D = player.WATER_BALLOON.instantiate()
	balloon.name = "WaterBalloon_%d" % id
	balloon.top_level = true
	balloon.transform = Transform3D.IDENTITY
	balloon.set_multiplayer_authority(1)
	var body = balloon.get_node("RigidBody3D")
	body.balloon_id = id
	body.thrower_id = thrower
	body.water = player._ocean
	player.add_child(balloon)
	body.sync_transform(pose, true)
	body.add_collision_exception_with(player)
	_water_balloons[id] = balloon
	return balloon


func _water_balloon_snapshot() -> Dictionary:
	var snapshot := {}
	for id in _water_balloons.keys():
		var balloon = _water_balloons[id]
		if not is_instance_valid(balloon) or balloon.is_queued_for_deletion():
			_water_balloons.erase(id)
			continue
		var body = balloon.get_node("RigidBody3D")
		snapshot[id] = [body.thrower_id, body.global_transform]
	return snapshot


func _publish_water_balloons(reliable: bool) -> void:
	_water_balloon_version += 1
	var snapshot := _water_balloon_snapshot()
	if is_online():
		rpc("net_water_balloon_event" if reliable else "net_sync_water_balloons",
			_water_balloon_version, snapshot)


func _update_water_balloons(delta: float) -> void:
	if is_online() and not multiplayer.is_server():
		# a spectator may receive the throw before its player has spawned
		for id in _water_balloon_states:
			if not is_instance_valid(_water_balloons.get(id)):
				var state: Array = _water_balloon_states[id]
				_make_water_balloon(id, state[0], state[1])
	elif not _water_balloons.is_empty():
		_water_balloon_timer += delta
		if _water_balloon_timer >= 0.05:
			_water_balloon_timer = 0.0
			_publish_water_balloons(false)


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func net_sync_water_balloons(version: int, snapshot: Dictionary) -> void:
	if game_mode != GameMode.POOL_PARTY or version <= _water_balloon_received:
		return
	_water_balloon_received = version
	_water_balloon_states = snapshot
	for id in _water_balloons.keys():
		if not snapshot.has(id):
			var balloon = _water_balloons[id]
			if is_instance_valid(balloon):
				balloon.queue_free()
			_water_balloons.erase(id)
	for id in snapshot:
		var state: Array = snapshot[id]
		var balloon = _water_balloons.get(id)
		if is_instance_valid(balloon):
			balloon.get_node("RigidBody3D").sync_transform(state[1])
		else:
			_make_water_balloon(id, state[0], state[1])


@rpc("authority", "reliable")
func net_water_balloon_event(version: int, snapshot: Dictionary) -> void:
	net_sync_water_balloons(version, snapshot)


func pop_water_balloon(body: RigidBody3D, victim: Node3D = null) -> void:
	if (is_online() and not multiplayer.is_server()) or not _water_balloons.has(body.balloon_id):
		return
	var victim_id := 0
	if victim:
		victim_id = victim._owner_peer if victim._owner_peer > 0 else -victim.get_instance_id()
	var party := pool_party()
	var scoring_team: int = party.land(body, victim) if party else -1
	_water_balloon_version += 1
	if is_online():
		rpc("net_pop_water_balloon", _water_balloon_version, body.balloon_id, body.thrower_id, victim_id)
	else:
		net_pop_water_balloon(_water_balloon_version, body.balloon_id, body.thrower_id, victim_id)
	if scoring_team >= 0:
		award_party_point(scoring_team)


@rpc("authority", "call_local", "reliable")
func net_pop_water_balloon(version: int, id: int, thrower: int, victim_id: int) -> void:
	_water_balloon_received = maxi(_water_balloon_received, version)
	_water_balloon_states.erase(id)
	var balloon = _water_balloons.get(id)
	_water_balloons.erase(id)
	if is_instance_valid(balloon):
		balloon.hide()
		balloon.queue_free()
	var victim := _water_balloon_player(victim_id)
	var player := _water_balloon_player(thrower)
	if game_mode == GameMode.POOL_PARTY and victim and player:
		victim.Vitality.get_hit_by_water_balloon(victim, player)


@rpc("authority", "reliable")
func net_sync_water_effects(waves: Array, pelts: Array = []) -> void:
	var scene := get_tree().current_scene
	var ocean := scene.get_node_or_null("water base") if scene else null
	if ocean and ocean.has_method("restore_active_waves"):
		ocean.restore_active_waves(waves)
		ocean.restore_active_pelts(pelts)


@rpc("authority", "reliable")
func net_spectator_lobby() -> void:
	await _return_to_lobby()


# menu flow orchestration these two exist here not in menu gd for a real

# solo play a one player round runs the exact same load everyone ready spawn
func start_solo_play() -> void:
	if CouchParty.active():
		CouchParty.practice_game.start()
		return
	net_sync_game_mode(GameMode.NORMAL)
	# a roster of exactly us cleared first so a previous sessions leftovers cant put
	_teams.clear()
	_lifeguards.clear()
	_arena_ready.clear()
	_assign_team(multiplayer.get_unique_id())
	net_report_name(Settings.player_name)
	round_state = RoundState.LOBBY
	start_round()


func begin_couch_practice(peer: WebRTCMultiplayerPeer) -> void:
	couch_practice = true
	multiplayer.multiplayer_peer = peer
	_teams.clear()
	_lifeguards.clear()
	_names.clear()
	_arena_ready.clear()
	_round_started = false
	_round_over = false
	round_state = RoundState.LOBBY
	_input_blocked_by_menu = true
	net_sync_game_mode(GameMode.NORMAL)
	if multiplayer.is_server():
		_assign_team(1)
		net_report_name(Settings.player_name)
		CouchParty._report_profile()


# connect to localhost lands in the lobby either way joining an existing one if
func start_connect_localhost() -> void:
	if _block_online_if_penalized():
		return
	_begin_connect_flow()
	await Transition.blur_in()
	Transition.show_status("Connecting...")
	get_tree().change_scene_to_file(LOBBY_SCENE)
	await get_tree().process_frame
	await get_tree().process_frame

	var err := join_game("127.0.0.1")
	var ok := false
	if err == OK:
		ok = await _await_connection_result()
	if _connection_game_in_progress:
		CouchParty.follow_match({"code": room_code, "ip": "127.0.0.1", "port": PORT})
		_end_connect_flow()
		await _show_game_in_progress_prompt()
		return
	_end_connect_flow()
	if ok:
		await Transition.hide_status()
		await Transition.blur_out()
		return

	# nobodys home undo whatever join_game left behind before hosting on a hard refusal _on_connection_failed
	if is_online():
		leave_game()
	await Transition.hide_status()
	await Transition.blur_out()
	await _leave_current_game_to_menu(true)
	await start_host_lobby()


# the whole join somebodys game flow address and all split out of start_connect_localhost so
func start_connect(ip: String, port := PORT, rtc_session: Dictionary = {}) -> void:
	if _block_online_if_penalized():
		return
	_begin_connect_flow()
	var generation := _session_generation
	await Transition.blur_in()
	if generation != _session_generation:
		return
	Transition.show_status("Connecting...")
	get_tree().change_scene_to_file(LOBBY_SCENE)
	await get_tree().process_frame
	await get_tree().process_frame
	if generation != _session_generation:
		return

	var err: Error
	if rtc_session.is_empty():
		err = join_game(ip, port)
	else:
		_clear_players()
		err = Matchmaking.rtc.start_client(rtc_session)
	# not err ok and await an explicit if instead of leaning on ands short
	var ok := false
	if err == OK:
		ok = await _await_connection_result(35.0 if not rtc_session.is_empty() else 8.0)
	if generation != _session_generation:
		return
	if _connection_game_in_progress:
		CouchParty.follow_match({"code": rtc_session.get("code", ""), "ip": ip, "port": port})
		_end_connect_flow()
		await _show_game_in_progress_prompt()
		return
	_end_connect_flow()
	if ok:
		await Transition.hide_status()
		await Transition.blur_out()
		CouchParty.follow_match({"code": rtc_session.get("code", ""), "ip": ip, "port": port})
		return

	leave_game()
	await Transition.show_status("Couldn't connect")
	await get_tree().create_timer(1.5).timeout
	get_tree().change_scene_to_file(MENU_SCENE)
	await get_tree().process_frame
	await get_tree().process_frame
	await Transition.hide_status()
	await Transition.blur_out()


# set while _await_connection_result is waiting see there
var _awaiting_connection := false
var _connection_succeeded := false


func _begin_connect_flow() -> void:
	_connect_flow_active = true
	_connection_game_in_progress = false


func _end_connect_flow() -> void:
	_connect_flow_active = false


# races multiplayers own connected_to_server connection_failed signals join_game already wires the general purpose _on_connected_to_server _on_connection_failed
func _await_connection_result(timeout := 8.0) -> bool:
	_awaiting_connection = true
	_connection_succeeded = false
	multiplayer.connected_to_server.connect(_on_connect_attempt_ok, CONNECT_ONE_SHOT)
	multiplayer.connection_failed.connect(_on_connect_attempt_failed, CONNECT_ONE_SHOT)
	var elapsed := 0.0
	while _awaiting_connection and elapsed < timeout:
		await get_tree().process_frame
		elapsed += get_process_delta_time()
	if _connection_succeeded:
		var grace := 0.0
		while not _connection_game_in_progress and grace < _CONNECT_IN_PROGRESS_GRACE:
			await get_tree().process_frame
			grace += get_process_delta_time()
	if multiplayer.connected_to_server.is_connected(_on_connect_attempt_ok):
		multiplayer.connected_to_server.disconnect(_on_connect_attempt_ok)
	if multiplayer.connection_failed.is_connected(_on_connect_attempt_failed):
		multiplayer.connection_failed.disconnect(_on_connect_attempt_failed)
	return _connection_succeeded and not _connection_game_in_progress


func _on_connect_attempt_ok() -> void:
	_connection_succeeded = true
	_awaiting_connection = false


func _on_connect_attempt_failed() -> void:
	_connection_succeeded = false
	_awaiting_connection = false


func _handle_session_escape() -> void:
	if _escape_menu_open or _leaving_game:
		return
	if couch_practice or not is_online() or _is_online_session_alone():
		_leave_current_game_to_menu()
	else:
		_confirm_online_disconnect()


func _is_online_session_alone() -> bool:
	return lobby_count() <= 1


func _escape_scene_active() -> bool:
	var scene := get_tree().current_scene
	if scene == null:
		return false
	return _players_root() != null or scene.scene_file_path == LOBBY_SCENE


func _confirm_online_disconnect() -> void:
	_escape_menu_open = true
	_input_blocked_by_menu = true
	await Transition.blur_in()
	var prompt := DISCONNECT_PROMPT.instantiate()
	Transition.add_child(prompt)
	var confirmed: bool = await prompt.open(DISCONNECT_WARNING, "Disconnect", "Cancel", VR.active)
	if confirmed:
		Settings.start_online_penalty(DISCONNECT_PENALTY_SECONDS)
		await _leave_current_game_to_menu()
		await Transition.blur_out()
	else:
		await Transition.blur_out()
	_input_blocked_by_menu = false
	_escape_menu_open = false


func _is_escape_pressed(event: InputEvent) -> bool:
	if event.is_action_pressed("ui_cancel"):
		return true
	return event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE


# debug keys placeholder until the real menu ui exists raw keycodes rather than input
func _unhandled_input(event: InputEvent) -> void:
	if _room_prompt_open:
		return
	if _is_escape_pressed(event) and _escape_scene_active():
		if _escape_menu_open:
			return
		get_viewport().set_input_as_handled()
		_handle_session_escape()
		return
	if event.is_action_pressed("change_mode_solo_play") and cycle_solo_game_mode():
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_F1:
				# opens a lobby and waits in it same as host the old behaviour opening
				if not is_online():
					start_host_lobby()
			KEY_F2:
				# start_connect not the bare join_game opening the connection without also getting into the lobby
				if not is_online():
					start_connect(join_ip)
	if not VR.active and enable_lifeguard_test_key and event.is_action_pressed("test_lifeguard_key"):
		_toggle_local_lifeguard()


# flips is_lifeguard on whichever player body belongs to this peer for testing the buffs
func _toggle_local_lifeguard() -> void:
	if game_mode == GameMode.ARCADE:
		return
	for p in get_tree().get_nodes_in_group("player"):
		if p.practice == null and p.is_multiplayer_authority():
			p.is_lifeguard = not p.is_lifeguard
			print("net: test_lifeguard_key -> %s is_lifeguard=%s" % [p.name, p.is_lifeguard])
			return
