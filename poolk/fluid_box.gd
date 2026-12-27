# fluidbox drop in interactive 3d water volume for godot 4 4 2 forward the
class_name FluidBox
extends Area3D

signal body_splashed(body: Node3D, power: float)

@export_group("Volume")
# water volume in metres x z surface extent y depth below the surface
@export var size := Vector3(10.0, 2.0, 10.0)

@export_group("Simulation")
# sim cells along the longest surface axis 192 320 is a good range
@export_range(64, 512) var sim_resolution := 256
# caps the water sim work so render fps can climb above the sim rate
@export_range(15, 120) var sim_steps_per_second := 30.0
# wave propagation speed factor 0 0 5 higher faster waves 0 5 unstable
@export_range(0.05, 0.5) var wave_transfer := 0.30
# energy retained per sim step 1 0 waves never die
@export_range(0.9, 1.0) var wave_damping := 0.996
# softens reflections off pool walls 0 perfect mirror walls
@export_range(0.0, 1.0) var edge_damping := 0.35

@export_group("Surface Look")
# height in metres of a full strength sim value bigger taller waves
@export_range(0.0, 2.0) var amplitude := 0.35
@export_range(60, 300) var mesh_resolution := 160
@export var simple_surface := false
@export var ocean_surface := false
@export_range(0.0, 0.3) var refraction_strength := 0.07
@export_range(0.0, 1.0) var detail_strength := 0.18
@export var surface_material_override: ShaderMaterial

@export_group("Body Interaction")
# bodies slower than this on entry dont get a particle splash
@export var min_splash_speed := 1.2
# global multiplier for how deep a falling body dents the water
@export var splash_strength := 1.0
# multiplier for the bow wave wake of bodies moving horizontally
@export var wake_strength := 1.0
# horizontal speed below which no wake is produced
@export var wake_min_speed := 0.35
# mass assumed for bodies without a mass property characterbody3d etc
@export var default_mass := 70.0

@export_group("Splash Visuals")
# Optional scene with play_impact(duration_seconds); standalone Poolk keeps its particle fallback.
@export var splash_scene: PackedScene
@export_range(1, 10) var max_baked_splashes := 4

@export_group("Height Queries")
# enables get_height_at via async ish gpu readback costs 0 3 1 ms every readback_interval
@export var enable_height_queries := false
@export_range(1, 30) var readback_interval := 4

const _SIM_SHADER := preload("water_sim.gdshader")
const _SURF_SHADER := preload("water_surface.gdshader")
const _NOISE_SHADER := preload("water_noise.gdshader")
const _OCEAN_SURFACE := preload("ocean_surface.gd")
const MAX_IMPULSES := 16
const MAX_SIM_STEPS := 8
const SPLASH_POOL_SIZE := 10
const _DEFAULT_BAKED_SPLASH_PATH := "res://water/baked_splash/baked_splash.tscn"
const _BAKED_SPLASH_RADIUS := 3.5

var _vp_a: SubViewport
var _vp_b: SubViewport
var _mat_a: ShaderMaterial
var _mat_b: ShaderMaterial
var _sim_scratch: Array[SubViewport] = []
var _surf_mat: ShaderMaterial
var _noise_viewport: SubViewport
var _ocean_surface: RefCounted
var _mesh: MeshInstance3D
var _flip := false
var _reset_sim := true
var _sim_size := Vector2i(256, 256)

var _pending: Array[Dictionary] = [] # impulses queued this frame
var _tracked: Dictionary = {} # instance_id body state
var _splash_pool: Array[GPUParticles3D] = []
var _splash_idx := 0
var _baked_splash_scene: PackedScene
var _baked_splash_pool: Array[Node3D] = []
var _baked_splash_idx := 0
var _readback_img: Image
var _readback_countdown := 0
var _sim_accum := 0.0


func _ready() -> void:
	monitoring = true
	_build_collision()
	_build_sim()
	_build_surface()
	_build_splash_pool()


func apply_quality(config: Dictionary) -> void:
	var changed := false
	for key in config:
		changed = changed or get(key) != config[key]
		set(key, config[key])
	if not changed or not is_node_ready():
		return
	# rebuild visual water without disturbing swimmers or collision
	_mesh.hide()
	_mesh.queue_free()
	for viewport in [_vp_a, _vp_b] + _sim_scratch:
		if is_instance_valid(viewport):
			viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
			viewport.queue_free()
	_vp_a = null
	_vp_b = null
	_mat_a = null
	_mat_b = null
	_sim_scratch.clear()
	_ocean_surface = null
	_pending.clear()
	if ocean_surface and is_instance_valid(_noise_viewport):
		_noise_viewport.queue_free()
		_noise_viewport = null
	_flip = false
	_reset_sim = true
	_sim_accum = 0.0
	_readback_img = null
	_readback_countdown = 0
	_build_sim()
	_build_surface()


# construction
func _build_collision() -> void:
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	cs.position = Vector3(0.0, -size.y * 0.5, 0.0) # volume hangs below surface
	add_child(cs)


func _build_sim() -> void:
	# cells are square in world space scale the shorter axis of the texture
	var aspect := size.z / size.x
	if aspect <= 1.0:
		_sim_size = Vector2i(sim_resolution, maxi(int(sim_resolution * aspect), 16))
	else:
		_sim_size = Vector2i(maxi(int(sim_resolution / aspect), 16), sim_resolution)

	if ocean_surface:
		return
	_vp_a = _make_sim_viewport()
	_vp_b = _make_sim_viewport()
	_mat_a = (_vp_a.get_child(0) as ColorRect).material
	_mat_b = (_vp_b.get_child(0) as ColorRect).material
	# static ping pong wiring a reads b b reads a
	_mat_a.set_shader_parameter("prev_tex", _vp_b.get_texture())
	_mat_b.set_shader_parameter("prev_tex", _vp_a.get_texture())


func _make_sim_viewport() -> SubViewport:
	var vp := SubViewport.new()
	vp.size = _sim_size
	vp.disable_3d = true
	vp.use_hdr_2d = true # rgba16f precision signed range
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var rect := ColorRect.new()
	rect.position = Vector2.ZERO
	rect.size = Vector2(_sim_size)
	var m := ShaderMaterial.new()
	m.shader = _SIM_SHADER
	m.set_shader_parameter("texel", Vector2(1.0 / _sim_size.x, 1.0 / _sim_size.y))
	m.set_shader_parameter("world_size", Vector2(size.x, size.z))
	m.set_shader_parameter("transfer", clampf(wave_transfer, 0.02, 0.5))
	m.set_shader_parameter("damping", wave_damping)
	m.set_shader_parameter("edge_damping", edge_damping)
	m.set_shader_parameter("reset", true)
	rect.material = m
	vp.add_child(rect)
	add_child(vp)
	return vp


func _build_surface() -> void:
	_mesh = MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(size.x, size.z)
	var aspect := size.z / size.x
	plane.subdivide_width = mesh_resolution
	plane.subdivide_depth = maxi(int(mesh_resolution * aspect), 8)
	_mesh.mesh = plane

	if ocean_surface:
		_ocean_surface = _OCEAN_SURFACE.new()
		_surf_mat = _ocean_surface.material
	elif surface_material_override:
		_surf_mat = surface_material_override
	else:
		_surf_mat = ShaderMaterial.new()
		_surf_mat.shader = _SURF_SHADER
	if not ocean_surface:
		_surf_mat.set_shader_parameter("texel", Vector2(1.0 / _sim_size.x, 1.0 / _sim_size.y))
		_surf_mat.set_shader_parameter("world_size", Vector2(size.x, size.z))
		_surf_mat.set_shader_parameter("amplitude", amplitude)
		_surf_mat.set_shader_parameter("simple_surface", simple_surface)
		_surf_mat.set_shader_parameter("refraction_strength", refraction_strength)
		_surf_mat.set_shader_parameter("detail_strength", detail_strength)
		_surf_mat.set_shader_parameter("height_tex", _vp_a.get_texture())
	if not simple_surface and not ocean_surface:
		_build_detail_noise()
		_surf_mat.set_shader_parameter("detail_noise", _noise_viewport.get_texture())
	_mesh.material_override = _surf_mat
	# displaced verts can leave the flat aabb pad it so waves never get culled
	_mesh.custom_aabb = AABB(
		Vector3(-size.x * 0.5, -amplitude * 1.5, -size.z * 0.5),
		Vector3(size.x, amplitude * 3.0, size.z))
	add_child(_mesh)


func _build_detail_noise() -> void:
	if is_instance_valid(_noise_viewport):
		return
	_noise_viewport = SubViewport.new()
	_noise_viewport.size = Vector2i(1024, 1024)
	_noise_viewport.disable_3d = true
	_noise_viewport.transparent_bg = true
	_noise_viewport.use_hdr_2d = true
	_noise_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	var rect := ColorRect.new()
	rect.size = Vector2(_noise_viewport.size)
	var material := ShaderMaterial.new()
	material.shader = _NOISE_SHADER
	rect.material = material
	_noise_viewport.add_child(rect)
	add_child(_noise_viewport)


func _build_splash_pool() -> void:
	_baked_splash_scene = splash_scene
	# Do not preload a Flowstate dependency: copying only Poolk remains supported.
	if _baked_splash_scene == null and ResourceLoader.exists(_DEFAULT_BAKED_SPLASH_PATH, "PackedScene"):
		_baked_splash_scene = load(_DEFAULT_BAKED_SPLASH_PATH) as PackedScene
	if _baked_splash_scene == null:
		_build_particle_splash_pool()


func _build_particle_splash_pool() -> void:
	if not _splash_pool.is_empty():
		return
	for i in SPLASH_POOL_SIZE:
		var p := GPUParticles3D.new()
		p.one_shot = true
		p.emitting = false
		p.explosiveness = 1.0
		p.amount = 110
		p.lifetime = 0.85
		p.local_coords = false
		var pm := ParticleProcessMaterial.new()
		pm.direction = Vector3.UP
		pm.spread = 26.0
		pm.gravity = Vector3(0.0, -24.0, 0.0)
		pm.initial_velocity_min = 3.0
		pm.initial_velocity_max = 6.0
		pm.damping_min = 0.4
		pm.damping_max = 1.6
		pm.scale_min = 0.35
		pm.scale_max = 1.0
		pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		pm.emission_sphere_radius = 0.25
		p.process_material = pm
		var sphere := SphereMesh.new()
		sphere.radius = 0.05
		sphere.height = 0.10
		sphere.radial_segments = 8
		sphere.rings = 4
		var sm := StandardMaterial3D.new()
		sm.albedo_color = Color(0.82, 0.90, 0.97, 0.85)
		sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		sm.roughness = 0.06
		sm.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
		sphere.material = sm
		p.draw_pass_1 = sphere
		add_child(p)
		_splash_pool.append(p)


# catch up with separate gpu passes so slow frames dont stretch the waves
func _process(delta: float) -> void:
	if _ocean_surface:
		_ocean_surface.update(delta)
		return
	if _reset_sim:
		_vp_a.render_target_update_mode = SubViewport.UPDATE_ONCE
		_vp_b.render_target_update_mode = SubViewport.UPDATE_ONCE
		_reset_sim = false
		return
	var step_interval := 1.0 / maxf(sim_steps_per_second, 1.0)
	_sim_accum = minf(_sim_accum + delta, step_interval * MAX_SIM_STEPS)
	var steps := mini(int((_sim_accum + 0.000001) / step_interval), MAX_SIM_STEPS)
	if steps == 0:
		return
	_sim_accum = maxf(_sim_accum - steps * step_interval, 0.0)
	while _sim_scratch.size() < steps - 1:
		_sim_scratch.append(_make_sim_viewport())
	var root_viewport := get_viewport().get_viewport_rid()
	for viewport in [_vp_a, _vp_b] + _sim_scratch:
		RenderingServer.viewport_set_parent_viewport(viewport.get_viewport_rid(), root_viewport)

	var source := _vp_a if _flip else _vp_b
	_flip = not _flip
	var dst_vp := _vp_a if _flip else _vp_b
	var simulated_fraction := steps * step_interval / (steps * step_interval + _sim_accum)
	for step in steps:
		var target := dst_vp if step == steps - 1 else _sim_scratch[step]
		var material: ShaderMaterial = target.get_child(0).material
		material.set_shader_parameter("prev_tex", source.get_texture())
		material.set_shader_parameter("reset", false)
		# child viewports render first so each pass reads the completed previous step
		if step > 0:
			RenderingServer.viewport_set_parent_viewport(source.get_viewport_rid(), target.get_viewport_rid())
		_step_wakes(step_interval, simulated_fraction * float(step + 1) / steps)
		_flush_impulses(material)
		target.render_target_update_mode = SubViewport.UPDATE_ONCE
		source = target
	_surf_mat.set_shader_parameter("height_tex", dst_vp.get_texture())
	for state in _tracked.values():
		if is_instance_valid(state.body):
			state.wake_pos = state.wake_pos.lerp(state.body.global_position, simulated_fraction)

	if enable_height_queries:
		_readback_countdown -= 1
		if _readback_countdown <= 0:
			_readback_countdown = readback_interval
			_readback_img = dst_vp.get_texture().get_image()


func _step_wakes(delta: float, weight: float) -> void:
	for state in _tracked.values():
		var body = state.body
		if not is_instance_valid(body):
			continue
		var pos: Vector3 = state.wake_pos.lerp(body.global_position, weight)
		_continuous_interaction(pos, _body_velocity(body), _body_mass(body), state.r, delta)


func _flush_impulses(mat: ShaderMaterial) -> void:
	if _pending.size() > MAX_IMPULSES:
		_pending.sort_custom(func(a, b): return absf(a.s) > absf(b.s))
		_pending.resize(MAX_IMPULSES)
	var data: Array[Vector4] = []
	var dirs: Array[Vector4] = []
	for imp in _pending:
		data.append(Vector4(imp.p.x, imp.p.y, imp.r, imp.s))
		dirs.append(Vector4(imp.d.x, imp.d.y, imp.e, imp.dip))
	var n := data.size()
	while data.size() < MAX_IMPULSES:
		data.append(Vector4.ZERO)
		dirs.append(Vector4(1, 0, 0, 0))
	mat.set_shader_parameter("impulse_count", n)
	mat.set_shader_parameter("impulses", data)
	mat.set_shader_parameter("impulse_dirs", dirs)
	_pending.clear()


func _physics_process(_delta: float) -> void:
	var seen := {}
	for body in get_overlapping_bodies():
		if not (body is RigidBody3D or body is CharacterBody3D):
			continue
		var id := body.get_instance_id()
		seen[id] = true
		var vel := _body_velocity(body)
		var radius := _body_radius(body)
		var mass := _body_mass(body)
		var pos := body.global_position

		if not _tracked.has(id):
			_tracked[id] = {"body": body, "pos": pos, "r": radius, "wake_pos": pos}
			_on_body_enter(body, vel, mass, radius)
		else:
			_tracked[id].pos = pos

	# exit splashes body left or was freed
	for id in _tracked.keys():
		if not seen.has(id):
			var st: Dictionary = _tracked[id]
			var b = st.body
			if is_instance_valid(b):
				var vel := _body_velocity(b)
				if vel.y > min_splash_speed: # jumped out of the water
					var p: float = _body_mass(b) * vel.length()
					add_impulse(st.pos, 0.35 * splash_strength * clampf(p * 0.002, 0.02, 0.25), st.r * 1.3)
					_spawn_splash(_surface_point(st.pos), p * 0.5, st.r)
			_tracked.erase(id)
	if _ocean_surface:
		_ocean_surface.track_bodies(_tracked, global_position.y)


func _on_body_enter(body: Node3D, vel: Vector3, mass: float, radius: float) -> void:
	var speed := vel.length()
	if speed < 0.05:
		return
	# momentum drives everything p m v sqrt keeps heavy fast bodies from instantly saturating
	var momentum := mass * speed
	var strength := -splash_strength * clampf(sqrt(momentum) * 0.032, 0.03, 0.45)
	var r := radius * 1.25 + clampf(speed * 0.03, 0.0, 0.4)
	add_impulse(body.global_position, strength, r)

	if speed >= min_splash_speed:
		_spawn_splash(_surface_point(body.global_position), momentum, radius)
		body_splashed.emit(body, momentum)


func _continuous_interaction(pos: Vector3, vel: Vector3, mass: float, radius: float, delta: float) -> void:
	var local := to_local(pos)
	# only bodies near the surface disturb it deep swimmers dont
	var depth_factor := clampf(1.0 + local.y / maxf(radius * 2.0, 0.3), 0.0, 1.0)
	if depth_factor <= 0.0:
		return
	var mass_f := clampf(sqrt(mass / default_mass), 0.35, 2.5)

	# bow wave wake from horizontal motion
	var hvel := Vector3(vel.x, 0.0, vel.z)
	var hspeed := hvel.length()
	if hspeed > wake_min_speed:
		var dir := hvel / hspeed
		var ahead := pos + dir * radius * 0.7
		# dipole travelling in dir crest pushed forward trough dragged behind a real bow wave
		var speed_amt := clampf(hspeed / 5.0, 0.0, 1.0)
		var push := wake_strength * mass_f * speed_amt * delta * 7.0
		# elongation stretches the crest into a forward front the faster it goes
		add_impulse(ahead, push, radius * 1.2, dir, 1.0, clampf(hspeed * 0.32, 0.0, 3.5))
		# plus the hole the hull carves depression at the body
		add_impulse(pos, -push * 0.55 * depth_factor, radius)

	# vertical bobbing near the surface
	if absf(vel.y) > 0.25 and depth_factor > 0.05:
		var s := clampf(-vel.y * delta * 0.9, -0.06, 0.06) * mass_f * depth_factor
		add_impulse(pos, s * splash_strength, radius * 1.1)


# public gameplay api inject a disturbance strength_m signed metres negative press water down positive
func add_impulse(world_pos: Vector3, strength_m: float, radius_m: float,
		dir: Vector3 = Vector3.ZERO, dipole := 0.0, elongation := 0.0) -> void:
	var local := to_local(world_pos)
	var m := Vector2(local.x + size.x * 0.5, local.z + size.z * 0.5)
	var margin := radius_m * 3.0
	if m.x < -margin or m.y < -margin or m.x > size.x + margin or m.y > size.z + margin:
		return
	if _ocean_surface:
		_ocean_surface.add_ripple(world_pos)
		return
	var d2 := Vector2(dir.x, dir.z)
	d2 = d2.normalized() if d2.length_squared() > 0.0001 else Vector2.RIGHT
	_pending.append({
		"p": m, "r": maxf(radius_m, 0.02), "s": strength_m,
		"d": d2, "e": maxf(elongation, 0.0), "dip": clampf(dipole, 0.0, 1.0),
	})


# cosmetic splash ripple at a point e g a bullet hit or a spell
func splash_at(world_pos: Vector3, power: float, radius_m := 0.3) -> void:
	if not world_pos.is_finite():
		return
	var safe_power := maxf(power, 0.0) if is_finite(power) else 0.0
	var safe_radius := maxf(radius_m, 0.02) if is_finite(radius_m) else 0.3
	add_impulse(world_pos, -clampf(sqrt(safe_power) * 0.03, 0.02, 0.4), safe_radius)
	_spawn_splash(_surface_point(world_pos), safe_power, safe_radius)


# wave height above the rest surface in metres requires enable_height_queries true otherwise returns 0
func get_height_at(world_pos: Vector3) -> float:
	if _readback_img == null:
		return 0.0
	var local := to_local(world_pos)
	var u := clampf(local.x / size.x + 0.5, 0.0, 1.0)
	var v := clampf(local.z / size.z + 0.5, 0.0, 1.0)
	var px := mini(int(u * (_sim_size.x - 1)), _sim_size.x - 1)
	var py := mini(int(v * (_sim_size.y - 1)), _sim_size.y - 1)
	return (_readback_img.get_pixel(px, py).r - 0.5) * amplitude


# world space position of the rest surface directly above below world_pos
func _surface_point(world_pos: Vector3) -> Vector3:
	var local := to_local(world_pos)
	local.y = 0.0
	return to_global(local)


# splash particles amount size and speed scale with momentum mass speed
func _spawn_splash(pos: Vector3, momentum: float, radius: float) -> void:
	if not pos.is_finite():
		return
	if _baked_splash_scene != null and _spawn_baked_splash(pos, momentum, radius):
		return
	_build_particle_splash_pool()
	var p := _splash_pool[_splash_idx]
	_splash_idx = (_splash_idx + 1) % _splash_pool.size()
	var t := clampf(momentum / 300.0, 0.0, 1.0) # 0 pebble 1 anvil at speed
	var pm: ParticleProcessMaterial = p.process_material
	pm.initial_velocity_min = lerpf(1.8, 6.5, t)
	pm.initial_velocity_max = lerpf(3.5, 12.0, t)
	pm.scale_min = lerpf(0.25, 0.7, t)
	pm.scale_max = lerpf(0.6, 1.9, t)
	pm.emission_sphere_radius = maxf(radius * 0.8, 0.12)
	p.amount_ratio = clampf(0.2 + t * 0.8, 0.2, 1.0)
	p.lifetime = lerpf(0.55, 1.1, t)
	p.global_position = pos
	p.restart()


func _spawn_baked_splash(pos: Vector3, momentum: float, radius: float) -> bool:
	var effect: Node3D
	for candidate in _baked_splash_pool:
		if not candidate.visible:
			effect = candidate
			break
	if effect == null and _baked_splash_pool.size() < clampi(max_baked_splashes, 1, 10):
		var instance := _baked_splash_scene.instantiate()
		if not instance is Node3D or not instance.has_method("play_impact"):
			instance.free()
			_baked_splash_scene = null
			push_warning("Splash scene needs a Node3D root with play_impact(duration_seconds); using particles.")
			return false
		effect = instance as Node3D
		effect.set("autoplay", false)
		effect.set("hide_on_finish", true)
		add_child(effect)
		_baked_splash_pool.append(effect)
		if effect.has_signal("finished"):
			effect.connect("finished", effect.hide)
	if effect == null:
		effect = _baked_splash_pool[_baked_splash_idx]
		_baked_splash_idx = (_baked_splash_idx + 1) % _baked_splash_pool.size()
	var power := maxf(momentum, 0.0) if is_finite(momentum) else 0.0
	var safe_radius := maxf(radius, 0.02) if is_finite(radius) else 0.3
	var strength := clampf(power / 300.0, 0.0, 1.0)
	var width := clampf((safe_radius + 0.35 + 1.25 * strength) / _BAKED_SPLASH_RADIUS, 0.08, 1.2)
	var height := lerpf(0.25, 1.0, strength) * clampf(sqrt(safe_radius / 0.3), 0.6, 1.4)
	effect.global_transform = Transform3D(Basis.from_scale(Vector3(width, height, width)), pos)
	effect.call("play_impact", lerpf(0.6, 0.95, strength))
	return true


# body helpers robust across body types
func _body_velocity(body: Node3D) -> Vector3:
	if body is RigidBody3D:
		return body.linear_velocity
	var v = body.get("velocity")
	return v if v is Vector3 else Vector3.ZERO


func _body_mass(body: Node3D) -> float:
	var m = body.get("mass")
	return m if (m is float and m > 0.0) else default_mass


func _body_radius(body: Node3D) -> float:
	for child in body.get_children():
		if child is CollisionShape3D and child.shape != null:
			var s: Shape3D = child.shape
			if s is SphereShape3D:
				return s.radius
			if s is BoxShape3D:
				return (s.size.x + s.size.z) * 0.28
			if s is CapsuleShape3D or s is CylinderShape3D:
				return s.radius
	return 0.35
