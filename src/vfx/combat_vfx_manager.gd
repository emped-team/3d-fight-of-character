class_name CombatVFXManager
extends Node3D

## High-Craft Stylized Anime 3D VFX Spawner & Auto-Cleaner (Lore Bible §3.2 Palette):
## Crisp pitch-black + crimson Conqueror's Haki slashes/lightning/ground cracks,
## Future Sight afterimages, Ionian Spirit Ward pillars, Sonic Mark rings, and
## angular Wall-Bounce rock shatter bursts. Zero blurry low-grade smoke spheres.

const SLASH_SHADER_PATH := "res://shaders/vfx_blade_slash.gdshader"
const HAKI_SHADER_PATH := "res://shaders/vfx_haki_lightning.gdshader"

# §3.2 Canonical Shanks Palette (Pitch-Black Core + Blazing Conqueror Crimson)
const COL_HAKI_CORE := Color(0.031, 0.012, 0.024, 1.0)         # #080306
const COL_HAKI_CRIMSON := Color(0.902, 0.098, 0.180, 1.0)      # #E6192E
const COL_HAKI_EDGE := Color(1.0, 0.302, 0.369, 1.0)           # #FF4D5E
const COL_SHANKS_SLASH := Color(0.851, 0.118, 0.212, 1.0)      # #D91E36
const COL_SHANKS_EYEGLINT := Color(1.0, 0.141, 0.220, 1.0)     # #FF2438
const COL_SHANKS_AFTERIMAGE := Color(0.541, 0.067, 0.125, 0.72) # #8A1120

# §3.2 Canonical Lee Sin Palette (Ionian Amber-Gold + Sonic Cyan + Platinum Chi)
const COL_LEE_CHI_GOLD := Color(0.961, 0.651, 0.137, 1.0)      # #F5A623
const COL_LEE_CHI_PLATINUM := Color(1.0, 0.953, 0.820, 1.0)    # #FFF3D1
const COL_LEE_SONIC_CYAN := Color(0.173, 0.902, 0.847, 1.0)    # #2CE6D8
const COL_LEE_RESONANCE_GOLD := Color(1.0, 0.820, 0.400, 1.0)  # #FFD166
const COL_LEE_DRAGON_CYAN := Color(0.122, 0.839, 0.784, 1.0)   # #1FD6C8
const COL_LEE_DRAGON_AMBER := Color(1.0, 0.722, 0.180, 1.0)    # #FFB82E

var _slash_shader: Shader
var _haki_shader: Shader
var _crescent_mesh: ArrayMesh
var _bolt_mesh: QuadMesh
var _ring_mesh: TorusMesh
var _needle_mesh: ArrayMesh
var _crack_strip_mesh: ArrayMesh
var _shard_mesh: ArrayMesh
var _hex_pillar_mesh: ArrayMesh
var _ward_pillar_mesh: ArrayMesh
var _active_vfx: Array[Dictionary] = []


func _ready() -> void:
	_ensure_resources()


func _process(delta: float) -> void:
	step_vfx(delta)


func get_active_vfx_count() -> int:
	return _active_vfx.size()


func clear_all() -> void:
	for entry in _active_vfx:
		var node: Node3D = entry.get("node")
		if is_instance_valid(node):
			node.queue_free()
	_active_vfx.clear()


func step_vfx(delta: float) -> void:
	var dt := maxf(delta, 0.0)
	var i := _active_vfx.size() - 1
	while i >= 0:
		var entry := _active_vfx[i]
		var node: Node3D = entry.get("node")
		if not is_instance_valid(node):
			_active_vfx.remove_at(i)
			i -= 1
			continue

		entry["age"] = float(entry["age"]) + dt
		var age: float = float(entry["age"])
		var duration: float = maxf(float(entry["duration"]), 0.01)
		var t := clampf(age / duration, 0.0, 1.0)
		var kind: String = str(entry["kind"])
		var force_expire := false

		match kind:
			"spark":
				var ease_out := 1.0 - pow(1.0 - t, 3.0)
				var base_scale: float = float(entry["base_scale"])
				var s := base_scale * lerpf(0.35, 1.45, ease_out) * (1.0 - smoothstep(0.62, 1.0, t) * 0.72)
				node.scale = Vector3.ONE * maxf(s, 0.02)
				node.rotate_z(dt * 3.8)
			"slash":
				var mat: ShaderMaterial = entry.get("material")
				if mat != null:
					mat.set_shader_parameter("progress", t)
				node.rotate_y(float(entry.get("spin_speed", -4.2)) * dt)
			"haki":
				var mats: Array = entry.get("materials", [])
				for m in mats:
					if m is ShaderMaterial:
						(m as ShaderMaterial).set_shader_parameter("progress", t)
				var base_s: float = float(entry["base_scale"])
				node.scale = Vector3.ONE * (base_s * lerpf(0.62, 1.00, 1.0 - pow(1.0 - t, 2.0)))
			"sonic_wave":
				var vel: Vector3 = entry.get("velocity", Vector3.RIGHT * 22.0)
				node.global_position += vel * dt
				node.rotate_z(dt * 11.0)
				var pulse := 1.0 + sin(age * 28.0) * 0.08
				var fade_s := 1.0 - smoothstep(0.78, 1.0, t)
				node.scale = Vector3.ONE * maxf(pulse * fade_s, 0.05)
			"shockwave":
				var max_r: float = float(entry["max_radius"])
				var ease_r := 1.0 - pow(1.0 - t, 3.0)
				var r := lerpf(0.22, max_r, ease_r)
				var ring_fade := 1.0 - smoothstep(0.14, 1.0, t)
				var y_thin := maxf(ring_fade, 0.04) * 0.34
				node.scale = Vector3(r, y_thin, r)
				var ring_mat: StandardMaterial3D = entry.get("material")
				if ring_mat != null:
					var base_col: Color = entry.get("base_color", COL_LEE_RESONANCE_GOLD)
					ring_mat.albedo_color = Color(base_col.r, base_col.g, base_col.b, 0.76 * ring_fade)
					ring_mat.emission_energy_multiplier = float(entry.get("base_energy", 2.0)) * ring_fade
			"haki_ground_crack":
				var pop_in := smoothstep(0.0, 0.035, t)
				var fade_out := 1.0 - smoothstep(0.78, 1.0, t)
				var s_xz := maxf(lerpf(0.76, 1.0, pop_in) * lerpf(0.88, 1.0, fade_out), 0.02)
				node.scale = Vector3(s_xz, maxf(fade_out, 0.02), s_xz)
				var shards: Array = entry.get("shards", [])
				for sh_data in shards:
					var sh_node: Node3D = sh_data["node"]
					if is_instance_valid(sh_node):
						var base_y: float = float(sh_data["base_y"])
						var phase: float = float(sh_data["phase"])
						sh_node.position.y = base_y + sin(age * 4.5 + phase) * 0.08 + pop_in * 0.14 * fade_out
						sh_node.rotate_y(dt * 1.4)
			"spirit_ward":
				var rise := 1.0 - pow(1.0 - minf(t / 0.12, 1.0), 3.0)
				var vanish := 1.0 - smoothstep(0.72, 1.0, t)
				var beam: Node3D = entry.get("beam")
				var core_beam: Node3D = entry.get("core_beam")
				var base_ring: Node3D = entry.get("base_ring")
				var outer_ring: Node3D = entry.get("outer_ring")
				if is_instance_valid(beam):
					beam.scale = Vector3(maxf(vanish, 0.04), maxf(rise * vanish, 0.02), maxf(vanish, 0.04))
					beam.rotate_y(dt * 1.6)
				if is_instance_valid(core_beam):
					var core_w := 0.24 * maxf(vanish, 0.04)
					core_beam.scale = Vector3(core_w, maxf(rise * vanish * 1.12, 0.02), core_w)
					core_beam.rotate_y(-dt * 2.8)
				if is_instance_valid(base_ring):
					base_ring.rotate_y(-dt * 3.4)
					var pulse_r := 0.66 * (1.0 + sin(age * 8.0) * 0.05) * maxf(vanish, 0.02)
					base_ring.scale = Vector3(pulse_r, 0.22, pulse_r)
				if is_instance_valid(outer_ring):
					outer_ring.rotate_y(dt * 2.2)
					var outer_r := 0.94 * (1.0 + cos(age * 6.0) * 0.04) * maxf(vanish, 0.02)
					outer_ring.scale = Vector3(outer_r, 0.18, outer_r)
			"future_sight_afterimage":
				var ghost: Node3D = entry.get("ghost")
				var glint: Node3D = entry.get("glint")
				var drift_dir: Vector3 = entry.get("drift_dir", Vector3.LEFT)
				var fade := 1.0 - smoothstep(0.35, 1.0, t)
				if is_instance_valid(ghost):
					ghost.position = drift_dir * (t * 0.72)
					ghost.scale = Vector3(maxf(fade, 0.03), 1.0 + t * 0.12, maxf(fade, 0.03))
				if is_instance_valid(glint):
					var glint_s := (1.0 - pow(1.0 - minf(t / 0.18, 1.0), 2.0)) * (1.0 - smoothstep(0.35, 0.85, t))
					glint.scale = Vector3(maxf(glint_s * 1.6, 0.01), maxf(glint_s * 1.15, 0.01), maxf(glint_s, 0.01))
				node.scale = Vector3(1.0, maxf(fade, 0.04), 1.0)
			"wall_bounce_burst":
				var ring_node: Node3D = entry.get("ring")
				if is_instance_valid(ring_node):
					var r_s := lerpf(0.28, 2.15, 1.0 - pow(1.0 - t, 3.0))
					var wb_fade := 1.0 - smoothstep(0.15, 1.0, t)
					ring_node.scale = Vector3(r_s, maxf(wb_fade, 0.04) * 0.36, r_s)
					var wb_mat: StandardMaterial3D = entry.get("ring_material")
					if wb_mat != null:
						wb_mat.albedo_color = Color(COL_LEE_DRAGON_AMBER.r, COL_LEE_DRAGON_AMBER.g, COL_LEE_DRAGON_AMBER.b, 0.78 * wb_fade)
						wb_mat.emission_energy_multiplier = 2.4 * wb_fade
				var rocks: Array = entry.get("rocks", [])
				for rk in rocks:
					var rk_node: Node3D = rk["node"]
					if is_instance_valid(rk_node):
						var rk_vel: Vector3 = rk["vel"]
						rk_vel.y -= 16.5 * dt
						rk["vel"] = rk_vel
						rk_node.global_position += rk_vel * dt
						rk_node.rotate_x(dt * 6.5)
						rk_node.rotate_z(dt * 4.8)
						var rk_s := maxf(float(rk["base_scale"]) * (1.0 - smoothstep(0.62, 1.0, t)), 0.01)
						rk_node.scale = Vector3.ONE * rk_s
			"sonic_mark_ring":
				var target = entry.get("follow_target")
				if target != null and is_instance_valid(target) and target is Node3D:
					node.global_position = (target as Node3D).global_position + Vector3(0.0, 1.15, 0.0)
					if age > 0.15:
						var qm = target.get("q_mark_timer")
						if (qm is float or qm is int) and float(qm) <= 0.001:
							force_expire = true
				var ring_a: Node3D = entry.get("ring_a")
				var ring_b: Node3D = entry.get("ring_b")
				var pips: Node3D = entry.get("pips")
				if is_instance_valid(ring_a):
					ring_a.rotate_y(dt * 5.2)
				if is_instance_valid(ring_b):
					ring_b.rotate_y(-dt * 6.8)
				if is_instance_valid(pips):
					pips.rotate_y(dt * 8.4)
				var s_mark := (1.0 + sin(age * 11.0) * 0.08) * (1.0 - smoothstep(0.88, 1.0, t))
				node.scale = Vector3.ONE * maxf(s_mark, 0.03)

		if age >= duration or force_expire:
			node.queue_free()
			_active_vfx.remove_at(i)
		i -= 1


func spawn_hit_spark(
	world_pos: Vector3,
	color: Color = Color(1.0, 0.85, 0.34),
	scale_mul: float = 1.0,
	is_heavy: bool = false,
	guarded: bool = false
) -> Node3D:
	_ensure_resources()
	var root := Node3D.new()
	root.name = "HitSparkVFX"
	add_child(root)
	root.global_position = world_pos

	var core_mat := _make_emissive_mat(COL_LEE_CHI_PLATINUM, 2.2)
	var accent_mat := _make_emissive_mat(color, 2.3 if is_heavy else 1.75)

	# Sharp 4-axis anime diamond star burst + radiating tapered needles
	var needle_count := 7 if is_heavy else 5
	for i in range(needle_count):
		var spike := _create_vfx_mesh(_needle_mesh, core_mat if (i % 2 == 0) else accent_mat)
		var angle := (float(i) / float(needle_count)) * TAU + (0.35 if is_heavy else 0.0)
		var pitch := (float(i % 3) - 1.0) * 0.42
		spike.rotation = Vector3(pitch, angle * 0.35, angle)
		var len_mul := (1.02 if (i % 2 == 0) else 0.68) * (1.10 if is_heavy else 0.78)
		spike.scale = Vector3(0.11, len_mul, 0.11)
		root.add_child(spike)

	# Compact contact ring pulse (restrained so character silhouette stays clear)
	if guarded:
		spawn_shockwave_ring(world_pos, Color(0.42, 0.86, 1.0), 1.45, 0.18, Vector3.FORWARD)
	elif is_heavy:
		spawn_shockwave_ring(world_pos, color, 1.55, 0.18, Vector3.FORWARD)

	_active_vfx.append({
		"node": root,
		"kind": "spark",
		"age": 0.0,
		"duration": 0.19 if is_heavy else 0.14,
		"base_scale": scale_mul * (1.02 if is_heavy else 0.78),
	})
	return root


func spawn_blade_slash(
	world_pos: Vector3,
	forward_dir: Vector3,
	tilt_deg: float = -18.0,
	slash_color: Color = COL_SHANKS_SLASH,
	scale_mul: float = 1.0,
	duration: float = 0.24
) -> Node3D:
	_ensure_resources()
	var root := Node3D.new()
	root.name = "BladeSlashVFX"
	add_child(root)
	root.global_position = world_pos

	var dir := Vector3(forward_dir.x, 0.0, forward_dir.z)
	if dir.length_squared() < 0.0001:
		dir = Vector3.RIGHT
	dir = dir.normalized()
	var yaw := atan2(dir.x, dir.z)
	root.rotation = Vector3(deg_to_rad(tilt_deg), yaw, 0.0)
	root.scale = Vector3.ONE * scale_mul

	var mat: ShaderMaterial = null
	var mesh_inst := _create_vfx_mesh(_crescent_mesh)
	if _slash_shader != null:
		mat = ShaderMaterial.new()
		mat.shader = _slash_shader
		# Sakuga Conqueror's Haki slash: pitch-black/deep-crimson core + blinding HDR crimson-white razor edge
		mat.set_shader_parameter("slash_color", slash_color)
		mat.set_shader_parameter("core_color", Color(1.0, 0.94, 0.92, 1.0))
		mat.set_shader_parameter("edge_color", COL_HAKI_CORE)
		mat.set_shader_parameter("emission_strength", 2.65)
		mat.set_shader_parameter("erosion_scale", 9.5)
		mat.set_shader_parameter("alpha_cutout", 0.28)
		mat.set_shader_parameter("progress", 0.0)
		mesh_inst.material_override = mat
	else:
		mesh_inst.material_override = _make_emissive_mat(slash_color, 2.2)
	root.add_child(mesh_inst)

	_active_vfx.append({
		"node": root,
		"kind": "slash",
		"material": mat,
		"spin_speed": -4.6,
		"age": 0.0,
		"duration": maxf(duration, 0.1),
	})
	return root


func spawn_haki_lightning(
	world_pos: Vector3,
	radius: float = 2.6,
	bolt_count: int = 8,
	duration: float = 0.42
) -> Node3D:
	_ensure_resources()
	var root := Node3D.new()
	root.name = "HakiLightningVFX"
	add_child(root)
	root.global_position = world_pos

	var mats: Array = []
	var count := maxi(bolt_count, 3)
	for i in range(count):
		var angle := (float(i) / float(count)) * TAU + float(i % 2) * 0.25
		var pitch := deg_to_rad(-16.0 + float((i * 29) % 48))

		var pivot := Node3D.new()
		pivot.rotation = Vector3(pitch, angle, deg_to_rad(float((i * 41) % 60) - 30.0))
		root.add_child(pivot)

		var mat: ShaderMaterial = null
		if _haki_shader != null:
			mat = ShaderMaterial.new()
			mat.shader = _haki_shader
			mat.set_shader_parameter("core_color", COL_HAKI_CORE)
			mat.set_shader_parameter("rim_color", COL_HAKI_CRIMSON)
			mat.set_shader_parameter("emission_strength", 3.1)
			mat.set_shader_parameter("progress", 0.0)
			mat.set_shader_parameter("seed", float(i) * 3.7 + 1.0)
			mat.set_shader_parameter("bolt_thickness", 0.175)
			mats.append(mat)

		# Crossed ribbon pair tightened ~22% to heroically frame fighters without flooding viewport
		for cross_idx in range(2):
			var strip := _create_vfx_mesh(
				_bolt_mesh,
				mat if mat != null else _make_emissive_mat(COL_HAKI_CRIMSON, 3.0)
			)
			strip.scale = Vector3(radius * 0.88, 0.66, 1.0)
			strip.position = Vector3(radius * 0.40, 0.0, 0.0)
			strip.rotation = Vector3(PI * 0.5 * float(cross_idx), 0.0, 0.0)
			pivot.add_child(strip)

	# Restrained ground conqueror pressure ring
	spawn_shockwave_ring(
		Vector3(world_pos.x, maxf(world_pos.y - 0.85, 0.055), world_pos.z),
		COL_HAKI_CRIMSON,
		radius * 0.85,
		duration * 0.72,
		Vector3.UP
	)

	_active_vfx.append({
		"node": root,
		"kind": "haki",
		"materials": mats,
		"base_scale": 1.0,
		"age": 0.0,
		"duration": maxf(duration, 0.15),
	})
	return root


func spawn_sonic_wave(
	origin: Vector3,
	direction: Vector3,
	speed: float = 22.0,
	lifetime: float = 0.65,
	color: Color = COL_LEE_SONIC_CYAN
) -> Node3D:
	_ensure_resources()
	var root := Node3D.new()
	root.name = "SonicWaveVFX"
	add_child(root)
	root.global_position = origin

	var dir := direction
	if dir.length_squared() < 0.0001:
		dir = Vector3.RIGHT
	dir = dir.normalized()
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 else Vector3.FORWARD
	root.global_transform = Transform3D(Basis.looking_at(dir, up), origin)

	var wave_mat := _make_emissive_mat(color, 2.5, true, 0.82)
	var gold_mat := _make_emissive_mat(COL_LEE_RESONANCE_GOLD, 2.3, true, 0.76)
	var core_mat := _make_emissive_mat(COL_LEE_CHI_PLATINUM, 2.2, true, 0.88)

	# Layered concentric cyan-gold double resonance rings perpendicular to flight path
	for r_idx in range(3):
		var ring := _create_vfx_mesh(
			_ring_mesh,
			core_mat if r_idx == 0 else (wave_mat if r_idx == 1 else gold_mat)
		)
		ring.rotation = Vector3(PI * 0.5, 0.0, 0.0)
		var ring_scale := 0.34 + float(r_idx) * 0.17
		ring.scale = Vector3(ring_scale, 0.28, ring_scale)
		ring.position = Vector3(0.0, 0.0, float(r_idx) * 0.30)
		root.add_child(ring)

	_active_vfx.append({
		"node": root,
		"kind": "sonic_wave",
		"velocity": dir * speed,
		"age": 0.0,
		"duration": maxf(lifetime, 0.12),
	})
	return root


func spawn_shockwave_ring(
	world_pos: Vector3,
	color: Color = COL_LEE_RESONANCE_GOLD,
	max_radius: float = 3.2,
	duration: float = 0.32,
	tilt_normal: Vector3 = Vector3.UP
) -> Node3D:
	_ensure_resources()
	var root := Node3D.new()
	root.name = "ShockwaveRingVFX"
	add_child(root)
	root.global_position = world_pos

	var n := tilt_normal.normalized() if tilt_normal.length_squared() > 0.0001 else Vector3.UP
	if n.dot(Vector3.UP) < 0.99:
		var axis := Vector3.UP.cross(n)
		if axis.length_squared() > 0.0001:
			root.basis = Basis(axis.normalized(), acos(clampf(Vector3.UP.dot(n), -1.0, 1.0)))

	var ring_mat := _make_emissive_mat(color, 2.15, true, 0.82)
	var ring := _create_vfx_mesh(_ring_mesh, ring_mat)
	root.add_child(ring)

	_active_vfx.append({
		"node": root,
		"kind": "shockwave",
		"material": ring_mat,
		"base_color": color,
		"base_energy": 2.15,
		"max_radius": maxf(max_radius * 0.62, 0.45),
		"age": 0.0,
		"duration": maxf(duration * 0.72, 0.08),
	})
	return root


## Wave 2 Signature VFX #1: Shanks Conqueror's Haki radial ground crack decal (crisp obsidian+crimson fissures at y=0.045)
func spawn_haki_ground_crack(pos: Vector3, radius: float = 5.2, dur: float = 3.5) -> Node3D:
	_ensure_resources()
	var root := Node3D.new()
	root.name = "HakiGroundCrackVFX"
	add_child(root)
	root.global_position = Vector3(pos.x, 0.045, pos.z)

	var core_mat := _make_unshaded_mat(Color(0.020, 0.006, 0.016, 1.0))
	var seam_mat := _make_emissive_mat(COL_HAKI_CRIMSON, 2.9)
	var rim_mat := _make_emissive_mat(COL_HAKI_EDGE, 3.3)
	var outer_ring_mat := _make_emissive_mat(COL_HAKI_CRIMSON, 2.2, true, 0.72)
	var stone_mat := _make_unshaded_mat(Color(0.09, 0.07, 0.10, 1.0))

	# Central pitch-black fractured crater ring + crimson fault rings
	var inner_ring := _create_vfx_mesh(_ring_mesh, core_mat)
	inner_ring.scale = Vector3(radius * 0.22, 0.09, radius * 0.22)
	inner_ring.position.y = 0.011
	root.add_child(inner_ring)

	var seam_ring := _create_vfx_mesh(_ring_mesh, seam_mat)
	seam_ring.scale = Vector3(radius * 0.25, 0.07, radius * 0.25)
	seam_ring.position.y = 0.004
	root.add_child(seam_ring)

	var outer_ring := _create_vfx_mesh(_ring_mesh, outer_ring_mat)
	outer_ring.scale = Vector3(radius * 0.56, 0.06, radius * 0.56)
	outer_ring.position.y = 0.002
	root.add_child(outer_ring)

	# 12 sharp tectonic radiating pitch-black obsidian + glowing crimson fissure lines
	var crack_count := 12
	for i in range(crack_count):
		var angle := (float(i) / float(crack_count)) * TAU + float(i % 3) * 0.11
		var ray_len := radius * (0.82 + float((i * 17) % 5) * 0.055)

		var crack_glow := _create_vfx_mesh(_crack_strip_mesh, rim_mat if (i % 3 == 0) else seam_mat)
		crack_glow.rotation.y = angle
		crack_glow.scale = Vector3(0.40, 1.0, ray_len)
		crack_glow.position.y = 0.004
		root.add_child(crack_glow)

		var crack_ink := _create_vfx_mesh(_crack_strip_mesh, core_mat)
		crack_ink.rotation.y = angle
		crack_ink.scale = Vector3(0.22, 1.0, ray_len * 0.96)
		crack_ink.position.y = 0.014
		root.add_child(crack_ink)

		# 6 secondary diagonal fork fissures branching cleanly mid-radius
		if i % 2 == 0:
			var fork_origin := Vector3(sin(angle) * (radius * 0.38), 0.0, cos(angle) * (radius * 0.38))
			var fork_angle := angle + (0.44 if (i % 4 == 0) else -0.44)
			var fork_len := radius * 0.42

			var fork_glow := _create_vfx_mesh(_crack_strip_mesh, seam_mat)
			fork_glow.position = fork_origin + Vector3(0.0, 0.003, 0.0)
			fork_glow.rotation.y = fork_angle
			fork_glow.scale = Vector3(0.26, 1.0, fork_len)
			root.add_child(fork_glow)

			var fork_ink := _create_vfx_mesh(_crack_strip_mesh, core_mat)
			fork_ink.position = fork_origin + Vector3(0.0, 0.013, 0.0)
			fork_ink.rotation.y = fork_angle
			fork_ink.scale = Vector3(0.14, 1.0, fork_len * 0.94)
			root.add_child(fork_ink)

	# Small levitating obsidian rock shards vibrating around the Conqueror pressure rim
	var shards: Array = []
	for s_idx in range(8):
		var ang := (float(s_idx) / 8.0) * TAU + 0.31
		var dist := radius * (0.44 + float(s_idx % 3) * 0.17)
		var sh := _create_vfx_mesh(_shard_mesh, seam_mat if (s_idx % 3 == 0) else stone_mat)
		sh.position = Vector3(cos(ang) * dist, 0.11 + float(s_idx % 2) * 0.07, sin(ang) * dist)
		var sc := 0.13 + float(s_idx % 3) * 0.045
		sh.scale = Vector3(sc, sc * 1.25, sc * 0.80)
		sh.rotation = Vector3(float(s_idx) * 0.6, ang, float(s_idx) * 0.4)
		root.add_child(sh)
		shards.append({"node": sh, "base_y": sh.position.y, "phase": float(s_idx) * 1.1})

	_active_vfx.append({
		"node": root,
		"kind": "haki_ground_crack",
		"shards": shards,
		"age": 0.0,
		"duration": maxf(dur, 0.25),
	})
	return root


## Wave 2 Signature VFX #2: Lee Sin Sleek Translucent Golden Chi Light Pillar + Thin Ionian Floor Rune Rings
func spawn_spirit_ward_pillar(pos: Vector3, duration: float = 1.6) -> Node3D:
	_ensure_resources()
	var root := Node3D.new()
	root.name = "SpiritWardPillarVFX"
	add_child(root)
	root.global_position = Vector3(pos.x, maxf(pos.y, 0.03), pos.z)

	var gold_beam_mat := _make_emissive_mat(COL_LEE_CHI_GOLD, 1.95, true, 0.38)
	gold_beam_mat.vertex_color_use_as_albedo = true
	var core_beam_mat := _make_emissive_mat(COL_LEE_RESONANCE_GOLD, 2.55, true, 0.56)
	core_beam_mat.vertex_color_use_as_albedo = true
	var cyan_rune_mat := _make_emissive_mat(COL_LEE_SONIC_CYAN, 2.6, true, 0.90)
	var gold_rune_mat := _make_emissive_mat(COL_LEE_CHI_GOLD, 2.2, true, 0.80)

	# Sleek translucent golden chi aura column (soft vertical fade keeps Lee Sin 100% visible)
	var beam := _create_vfx_mesh(_ward_pillar_mesh, gold_beam_mat)
	root.add_child(beam)

	# Slender inner golden-platinum chi light core shaft (replaces bulky opaque diamond)
	var core_beam := _create_vfx_mesh(_ward_pillar_mesh, core_beam_mat)
	core_beam.scale = Vector3(0.24, 1.12, 0.24)
	root.add_child(core_beam)

	# Thin rotating cyan Ionian inner floor rune ring
	var base_ring := _create_vfx_mesh(_ring_mesh, cyan_rune_mat)
	base_ring.position = Vector3(0.0, 0.045, 0.0)
	base_ring.scale = Vector3(0.66, 0.22, 0.66)
	root.add_child(base_ring)

	# Thin counter-rotating golden outer floor rune ring
	var outer_ring := _create_vfx_mesh(_ring_mesh, gold_rune_mat)
	outer_ring.position = Vector3(0.0, 0.040, 0.0)
	outer_ring.scale = Vector3(0.94, 0.18, 0.94)
	root.add_child(outer_ring)

	_active_vfx.append({
		"node": root,
		"kind": "spirit_ward",
		"beam": beam,
		"core_beam": core_beam,
		"base_ring": base_ring,
		"outer_ring": outer_ring,
		"age": 0.0,
		"duration": maxf(duration, 0.2),
	})
	return root


## Wave 2 Signature VFX #3: Shanks Future Sight time-split afterimage + left-eye crimson cross glint
func spawn_future_sight_afterimage(pos: Vector3, facing: Vector3 = Vector3.RIGHT, duration: float = 0.45) -> Node3D:
	_ensure_resources()
	var root := Node3D.new()
	root.name = "FutureSightAfterimageVFX"
	add_child(root)
	root.global_position = pos

	var dir := Vector3(facing.x, 0.0, facing.z)
	if dir.length_squared() < 0.0001:
		dir = Vector3.RIGHT
	dir = dir.normalized()
	var yaw := atan2(dir.x, dir.z)

	var silhouette_mat := _make_emissive_mat(COL_SHANKS_AFTERIMAGE, 2.0, true, 0.52)
	var chroma_mat := _make_emissive_mat(COL_SHANKS_EYEGLINT, 2.6, true, 0.38)
	var glint_mat := _make_emissive_mat(COL_SHANKS_EYEGLINT, 4.2)

	# Translucent crimson cloak silhouette + chromatic-aberration time-split twin
	var ghost := Node3D.new()
	ghost.rotation.y = yaw
	root.add_child(ghost)

	var cloak_core := _create_vfx_mesh(_hex_pillar_mesh, silhouette_mat)
	cloak_core.scale = Vector3(1.05, 0.92, 0.52)
	ghost.add_child(cloak_core)

	var chroma_twin := _create_vfx_mesh(_hex_pillar_mesh, chroma_mat)
	chroma_twin.position = Vector3(0.0, 0.02, -0.22)
	chroma_twin.scale = Vector3(0.95, 0.94, 0.44)
	ghost.add_child(chroma_twin)

	# Sharp 4-point left-eye crimson cross flare at head height
	var glint := Node3D.new()
	glint.position = Vector3(0.0, 1.56, 0.0) + dir * 0.22
	glint.rotation.y = yaw
	root.add_child(glint)

	for axis_rot in [Vector3(0.0, 0.0, PI * 0.5), Vector3(0.0, 0.0, -PI * 0.5), Vector3.ZERO, Vector3(0.0, 0.0, PI)]:
		var ray := _create_vfx_mesh(_needle_mesh, glint_mat)
		ray.rotation = axis_rot
		var is_horiz: bool = absf(axis_rot.z) > 1.0 and absf(axis_rot.z) < 2.0
		ray.scale = Vector3(0.08, 1.20 if is_horiz else 0.65, 0.08)
		glint.add_child(ray)

	_active_vfx.append({
		"node": root,
		"kind": "future_sight_afterimage",
		"ghost": ghost,
		"glint": glint,
		"drift_dir": -dir,
		"age": 0.0,
		"duration": maxf(duration, 0.15),
	})
	return root


## Wave 2 Signature VFX #4: Arena Wall-Bounce angular rock shatter burst & oriented shockwave ring
func spawn_wall_bounce_burst(pos: Vector3, normal: Vector3 = Vector3.LEFT, duration: float = 0.55) -> Node3D:
	_ensure_resources()
	var root := Node3D.new()
	root.name = "WallBounceBurstVFX"
	add_child(root)
	root.global_position = pos

	var n := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.LEFT
	var tangent_a := n.cross(Vector3.UP)
	if tangent_a.length_squared() < 0.001:
		tangent_a = Vector3.RIGHT
	tangent_a = tangent_a.normalized()
	var tangent_b := n.cross(tangent_a).normalized()

	# Crisp impact ring aligned to wall normal (restrained & fadeable)
	var ring_holder := Node3D.new()
	if n.dot(Vector3.UP) < 0.99:
		var ax := Vector3.UP.cross(n)
		if ax.length_squared() > 0.0001:
			ring_holder.basis = Basis(ax.normalized(), acos(clampf(Vector3.UP.dot(n), -1.0, 1.0)))
	root.add_child(ring_holder)

	var wb_ring_mat := _make_emissive_mat(COL_LEE_DRAGON_AMBER, 2.4, true, 0.78)
	var ring := _create_vfx_mesh(_ring_mesh, wb_ring_mat)
	ring_holder.add_child(ring)

	# Sharp anime fracture spikes along wall plane
	var spike_mat := _make_emissive_mat(COL_LEE_CHI_PLATINUM, 2.2)
	for sp_i in range(8):
		var ang := (float(sp_i) / 8.0) * TAU
		var sp := _create_vfx_mesh(_needle_mesh, spike_mat)
		var out_dir := tangent_a * cos(ang) + tangent_b * sin(ang)
		sp.position = out_dir * 0.22
		var sp_up := out_dir.normalized()
		var sp_side := n.cross(sp_up).normalized()
		sp.basis = Basis(sp_side, sp_up, n)
		sp.scale = Vector3(0.11, 0.78, 0.11)
		root.add_child(sp)

	# 10 faceted angular rock shards launched along wall normal + spread
	var rock_mat := _make_unshaded_mat(Color(0.32, 0.29, 0.27, 1.0))
	var glow_rock_mat := _make_emissive_mat(COL_LEE_CHI_GOLD, 1.8)
	var rocks: Array = []
	for r_i in range(10):
		var ang := (float(r_i) / 10.0) * TAU + 0.21
		var rk := _create_vfx_mesh(_shard_mesh, glow_rock_mat if (r_i % 4 == 0) else rock_mat)
		var spread_dir := tangent_a * cos(ang) + tangent_b * sin(ang)
		var base_sc := 0.15 + float(r_i % 3) * 0.06
		rk.scale = Vector3.ONE * base_sc
		root.add_child(rk)
		rk.global_position = pos + spread_dir * 0.2
		var launch_vel := n * (5.2 + float(r_i % 4) * 1.4) + spread_dir * (3.2 + float(r_i % 3) * 1.1) + Vector3(0.0, 3.6 + float(r_i % 3) * 1.2, 0.0)
		rocks.append({"node": rk, "vel": launch_vel, "base_scale": base_sc})

	_active_vfx.append({
		"node": root,
		"kind": "wall_bounce_burst",
		"ring": ring_holder,
		"ring_material": wb_ring_mat,
		"rocks": rocks,
		"age": 0.0,
		"duration": maxf(duration, 0.2),
	})
	return root


## Wave 2 Signature VFX #5: Lee Sin Q1 Sonic Wave rotating resonance mark ring on marked target
func spawn_sonic_mark_ring(pos: Vector3, duration: float = 3.0, follow_target: Node3D = null) -> Node3D:
	_ensure_resources()
	var root := Node3D.new()
	root.name = "SonicMarkRingVFX"
	add_child(root)
	root.global_position = pos

	var cyan_mat := _make_emissive_mat(COL_LEE_SONIC_CYAN, 2.5, true, 0.80)
	var gold_mat := _make_emissive_mat(COL_LEE_RESONANCE_GOLD, 2.3, true, 0.74)
	var pip_mat := _make_emissive_mat(COL_LEE_CHI_PLATINUM, 2.8)

	var ring_a := _create_vfx_mesh(_ring_mesh, cyan_mat)
	ring_a.rotation = Vector3(deg_to_rad(24.0), 0.0, deg_to_rad(14.0))
	ring_a.scale = Vector3(0.78, 0.28, 0.78)
	root.add_child(ring_a)

	var ring_b := _create_vfx_mesh(_ring_mesh, gold_mat)
	ring_b.rotation = Vector3(deg_to_rad(-28.0), 0.0, deg_to_rad(-18.0))
	ring_b.scale = Vector3(0.64, 0.24, 0.64)
	root.add_child(ring_b)

	var pips := Node3D.new()
	root.add_child(pips)
	for p_i in range(4):
		var ang := (float(p_i) / 4.0) * TAU
		var pip := _create_vfx_mesh(_shard_mesh, pip_mat)
		pip.position = Vector3(cos(ang) * 0.80, 0.0, sin(ang) * 0.80)
		pip.scale = Vector3(0.08, 0.16, 0.08)
		pips.add_child(pip)

	_active_vfx.append({
		"node": root,
		"kind": "sonic_mark_ring",
		"ring_a": ring_a,
		"ring_b": ring_b,
		"pips": pips,
		"follow_target": follow_target,
		"age": 0.0,
		"duration": maxf(duration, 0.2),
	})
	return root


func spawn_for_hit(hit_info: Dictionary, attacker_pos: Vector3, victim_pos: Vector3) -> void:
	var world_pos: Vector3 = hit_info.get("world_pos", (attacker_pos + victim_pos) * 0.5 + Vector3(0.0, 1.15, 0.0))
	var vfx_tag: String = str(hit_info.get("vfx_tag", ""))
	var move_id: String = str(hit_info.get("move_id", "")).to_lower()
	var behavior_tag: String = str(hit_info.get("behavior_tag", "")).to_lower()
	var guarded: bool = bool(hit_info.get("guarded", false))
	var just_guarded: bool = bool(hit_info.get("just_guarded", false))
	var guard_broken: bool = bool(hit_info.get("guard_broken", false))
	var is_heavy: bool = bool(hit_info.get("is_heavy", false))
	var reaction: String = str(hit_info.get("reaction", "light_stun"))
	var forward := victim_pos - attacker_pos
	if forward.length_squared() < 0.0001:
		forward = Vector3.RIGHT

	if just_guarded:
		spawn_hit_spark(world_pos, COL_LEE_RESONANCE_GOLD, 1.38, true, true)
		return

	if guard_broken:
		spawn_hit_spark(world_pos, COL_HAKI_CRIMSON if move_id.begins_with("shanks") else COL_LEE_DRAGON_AMBER, 1.55, true, false)
		spawn_shockwave_ring(world_pos, COL_HAKI_EDGE if move_id.begins_with("shanks") else COL_LEE_CHI_GOLD, 3.6, 0.30, Vector3.UP)
		if move_id.contains("shanks_charge") or vfx_tag.to_lower().contains("sunder"):
			spawn_haki_ground_crack(victim_pos, 4.2, 2.8)
		return

	if guarded:
		spawn_hit_spark(world_pos, Color(0.42, 0.86, 1.0), 0.9, false, true)
		return

	var tag_lower := vfx_tag.to_lower()
	if move_id.contains("kamusari") or behavior_tag.contains("kamusari") or tag_lower.contains("kamusari"):
		spawn_haki_lightning(world_pos, 2.6, 7, 0.40)
		spawn_blade_slash(world_pos, forward, -10.0, COL_HAKI_CRIMSON, 1.62, 0.26)
		spawn_hit_spark(world_pos, COL_HAKI_EDGE, 1.25, false, false)
	elif move_id.contains("shanks_e") or behavior_tag.contains("conqueror") or tag_lower == "conqueror_haki_dome":
		# Shanks E (Wifi Haki): NEVER spawns a blade slash! Pure Conqueror lightning + spark
		spawn_haki_lightning(world_pos, 2.4, 7, 0.40)
		spawn_hit_spark(world_pos, COL_HAKI_CRIMSON, 1.15, false, false)
	elif move_id.contains("shanks_charge") or tag_lower.contains("sunder"):
		spawn_blade_slash(world_pos, forward, 82.0, COL_HAKI_CRIMSON, 1.45, 0.26)
		spawn_haki_lightning(world_pos, 2.2, 6, 0.38)
		spawn_haki_ground_crack(victim_pos, 4.2, 2.8)
	elif tag_lower.contains("haki") or tag_lower.contains("conq"):
		spawn_haki_lightning(world_pos, 2.1 if is_heavy else 1.6, 6 if is_heavy else 4, 0.36)
		spawn_blade_slash(world_pos, forward, -16.0, COL_HAKI_CRIMSON, 1.28 if is_heavy else 1.02, 0.24)
		spawn_hit_spark(world_pos, COL_HAKI_EDGE, 1.05, false, false)
	elif tag_lower.contains("slash") or tag_lower.contains("sword") or move_id.begins_with("shanks"):
		spawn_blade_slash(world_pos, forward, -20.0, COL_SHANKS_SLASH, 1.18 if is_heavy else 0.94, 0.22)
		spawn_hit_spark(world_pos, COL_HAKI_CRIMSON, 1.05 if is_heavy else 0.85, is_heavy, false)
	elif move_id.contains("dragons_rage") or move_id.contains("lee_r") or tag_lower.contains("dragons_rage"):
		spawn_hit_spark(world_pos, COL_LEE_DRAGON_AMBER, 1.28, false, false)
		spawn_shockwave_ring(world_pos, COL_LEE_DRAGON_AMBER, 2.9, 0.26, forward)
		spawn_shockwave_ring(world_pos, COL_LEE_DRAGON_CYAN, 2.0, 0.20, forward)
	elif move_id.contains("sonic") or tag_lower.contains("sonic"):
		spawn_hit_spark(world_pos, COL_LEE_SONIC_CYAN, 1.05, false, false)
		spawn_shockwave_ring(world_pos, COL_LEE_RESONANCE_GOLD, 1.85, 0.20, forward)
	elif tag_lower.contains("lee") or tag_lower.contains("dragon") or tag_lower.contains("tempest") or move_id.begins_with("lee"):
		spawn_hit_spark(world_pos, COL_LEE_CHI_GOLD, 1.12 if is_heavy else 0.88, is_heavy, false)
		if is_heavy:
			spawn_shockwave_ring(world_pos, COL_LEE_SONIC_CYAN, 2.4, 0.24, forward)
	else:
		spawn_hit_spark(world_pos, COL_LEE_CHI_GOLD, 1.08 if is_heavy else 0.86, is_heavy, false)

	if reaction == "wall_launch" or reaction == "bounce":
		spawn_shockwave_ring(Vector3(victim_pos.x, maxf(victim_pos.y, 0.08), victim_pos.z), COL_LEE_DRAGON_AMBER, 2.1, 0.22, Vector3.UP)


func spawn_for_skill(
	world_pos: Vector3,
	facing_dir: Vector3,
	behavior_tag: String,
	accent_color: Color = COL_LEE_CHI_GOLD
) -> void:
	var tag := behavior_tag.to_lower()
	var dir := facing_dir.normalized() if facing_dir.length_squared() > 0.0001 else Vector3.RIGHT
	var chest_pos := world_pos + Vector3(0.0, 1.15, 0.0)
	if tag.contains("conqueror"):
		# §1.3 Shanks E: 360° Conqueror's Haki lightning (~22% tighter heroic framing) + crisp persistent ground crack
		spawn_haki_lightning(chest_pos, 4.0, 9, 0.52)
		spawn_haki_ground_crack(world_pos, 4.3, 3.5)
	elif tag.contains("kamusari"):
		spawn_blade_slash(chest_pos + dir * 1.05, dir, -10.0, COL_HAKI_CRIMSON, 1.68, 0.28)
		spawn_haki_lightning(chest_pos + dir * 1.2, 2.5, 7, 0.40)
		spawn_haki_ground_crack(world_pos + dir * 1.8, 2.7, 2.4)
	elif tag.contains("red_hair_rush"):
		spawn_blade_slash(chest_pos + dir * 0.85, dir, 20.0, COL_SHANKS_SLASH, 1.40, 0.24)
		spawn_shockwave_ring(world_pos + Vector3(0.0, 0.08, 0.0), COL_HAKI_CRIMSON, 2.6, 0.24, Vector3.UP)
	elif tag.contains("observation") or tag.contains("future_sight"):
		spawn_future_sight_afterimage(world_pos, dir, 0.42)
		spawn_shockwave_ring(chest_pos, COL_SHANKS_EYEGLINT, 1.75, 0.20, Vector3.UP)
	elif tag.contains("sonic_wave"):
		spawn_sonic_wave(chest_pos + dir * 0.75, dir, 22.0, 0.65, COL_LEE_SONIC_CYAN)
	elif tag.contains("tempest"):
		spawn_shockwave_ring(world_pos + Vector3(0.0, 0.10, 0.0), COL_LEE_DRAGON_AMBER, 2.9, 0.26, Vector3.UP)
		spawn_shockwave_ring(world_pos + Vector3(0.0, 0.14, 0.0), COL_LEE_DRAGON_CYAN, 2.1, 0.22, Vector3.UP)
		spawn_hit_spark(world_pos + Vector3(0.0, 0.22, 0.0), COL_LEE_CHI_GOLD, 1.15, false, false)
	elif tag.contains("dragons_rage"):
		spawn_shockwave_ring(world_pos + Vector3(0.0, 0.08, 0.0), COL_LEE_DRAGON_CYAN, 2.3, 0.24, Vector3.UP)
		spawn_hit_spark(chest_pos + dir * 0.85, COL_LEE_CHI_PLATINUM, 1.18, false, false)
	elif tag.contains("safeguard"):
		spawn_spirit_ward_pillar(world_pos, 1.5)
	else:
		spawn_shockwave_ring(world_pos + Vector3(0.0, 0.1, 0.0), accent_color, 2.1, 0.22, Vector3.UP)


func spawn_for_projectile(info: Dictionary) -> Node3D:
	var origin: Vector3 = info.get("origin", Vector3(0.0, 1.15, 0.0))
	var dir: Vector3 = info.get("direction", Vector3.RIGHT)
	var speed: float = float(info.get("speed", 22.0))
	var lifetime: float = float(info.get("lifetime", 0.65))
	var tag: String = str(info.get("vfx_tag", "sonic_wave")).to_lower()
	if tag.contains("haki") or tag.contains("kamusari"):
		spawn_blade_slash(origin, dir, -10.0, COL_HAKI_CRIMSON, 1.50, 0.26)
		return spawn_sonic_wave(origin, dir, speed, lifetime, COL_HAKI_CRIMSON)
	return spawn_sonic_wave(origin, dir, speed, lifetime, COL_LEE_SONIC_CYAN)


func _ensure_resources() -> void:
	if _slash_shader == null:
		_slash_shader = load(SLASH_SHADER_PATH) as Shader
	if _haki_shader == null:
		_haki_shader = load(HAKI_SHADER_PATH) as Shader
	if _crescent_mesh == null:
		_crescent_mesh = _build_crescent_arc_mesh(1.05, 2.30, deg_to_rad(164.0), 32)
	if _bolt_mesh == null:
		_bolt_mesh = QuadMesh.new()
		_bolt_mesh.size = Vector2(1.0, 1.0)
	if _ring_mesh == null:
		_ring_mesh = TorusMesh.new()
		_ring_mesh.inner_radius = 0.968
		_ring_mesh.outer_radius = 1.0
		_ring_mesh.rings = 44
		_ring_mesh.ring_segments = 8
	if _needle_mesh == null:
		_needle_mesh = _build_diamond_needle_mesh()
	if _crack_strip_mesh == null:
		_crack_strip_mesh = _build_jagged_crack_strip_mesh()
	if _shard_mesh == null:
		_shard_mesh = _build_faceted_shard_mesh()
	if _hex_pillar_mesh == null:
		_hex_pillar_mesh = _build_hex_pillar_mesh(0.46, 0.16, 1.95)
	if _ward_pillar_mesh == null:
		_ward_pillar_mesh = _build_ward_pillar_mesh(0.30, 0.15, 2.15, 12)


func _build_crescent_arc_mesh(inner_r: float, outer_r: float, sweep_rad: float, steps: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half_sweep := sweep_rad * 0.5

	for i in range(steps):
		var u0 := float(i) / float(steps)
		var u1 := float(i + 1) / float(steps)
		var a0 := lerpf(-half_sweep, half_sweep, u0)
		var a1 := lerpf(-half_sweep, half_sweep, u1)

		var in0 := Vector3(sin(a0) * inner_r, 0.0, cos(a0) * inner_r)
		var out0 := Vector3(sin(a0) * outer_r, 0.0, cos(a0) * outer_r)
		var in1 := Vector3(sin(a1) * inner_r, 0.0, cos(a1) * inner_r)
		var out1 := Vector3(sin(a1) * outer_r, 0.0, cos(a1) * outer_r)

		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(u0, 0.0))
		st.add_vertex(in0)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(u0, 1.0))
		st.add_vertex(out0)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(u1, 1.0))
		st.add_vertex(out1)

		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(u0, 0.0))
		st.add_vertex(in0)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(u1, 1.0))
		st.add_vertex(out1)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(u1, 0.0))
		st.add_vertex(in1)

	return st.commit()


func _build_diamond_needle_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := Vector3(0.0, 1.0, 0.0)
	var bot := Vector3(0.0, -0.35, 0.0)
	var ring := [
		Vector3(0.35, 0.12, 0.0),
		Vector3(0.0, 0.12, 0.35),
		Vector3(-0.35, 0.12, 0.0),
		Vector3(0.0, 0.12, -0.35),
	]
	for i in range(4):
		var a: Vector3 = ring[i]
		var b: Vector3 = ring[(i + 1) % 4]
		st.add_vertex(top)
		st.add_vertex(a)
		st.add_vertex(b)
		st.add_vertex(bot)
		st.add_vertex(b)
		st.add_vertex(a)
	st.generate_normals()
	return st.commit()


func _build_jagged_crack_strip_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var z_pts := [0.09, 0.26, 0.46, 0.66, 0.85, 1.0]
	var x_off := [0.0, 0.24, -0.20, 0.28, -0.16, 0.0]
	var half_w := [0.24, 0.20, 0.16, 0.11, 0.055, 0.008]

	for i in range(z_pts.size() - 1):
		var l0 := Vector3(x_off[i] - half_w[i], 0.0, z_pts[i])
		var r0 := Vector3(x_off[i] + half_w[i], 0.0, z_pts[i])
		var l1 := Vector3(x_off[i + 1] - half_w[i + 1], 0.0, z_pts[i + 1])
		var r1 := Vector3(x_off[i + 1] + half_w[i + 1], 0.0, z_pts[i + 1])
		st.set_normal(Vector3.UP)
		st.add_vertex(l0)
		st.set_normal(Vector3.UP)
		st.add_vertex(r0)
		st.set_normal(Vector3.UP)
		st.add_vertex(r1)
		st.set_normal(Vector3.UP)
		st.add_vertex(l0)
		st.set_normal(Vector3.UP)
		st.add_vertex(r1)
		st.set_normal(Vector3.UP)
		st.add_vertex(l1)
	return st.commit()


func _build_faceted_shard_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := Vector3(0.0, 0.85, 0.0)
	var bot := Vector3(0.0, -0.65, 0.0)
	var ring := [
		Vector3(0.52, 0.08, 0.12),
		Vector3(0.10, -0.05, 0.48),
		Vector3(-0.48, 0.06, 0.16),
		Vector3(-0.22, 0.02, -0.46),
		Vector3(0.32, -0.04, -0.38),
	]
	var n := ring.size()
	for i in range(n):
		var a: Vector3 = ring[i]
		var b: Vector3 = ring[(i + 1) % n]
		st.add_vertex(top)
		st.add_vertex(a)
		st.add_vertex(b)
		st.add_vertex(bot)
		st.add_vertex(b)
		st.add_vertex(a)
	st.generate_normals()
	return st.commit()


func _build_hex_pillar_mesh(bot_r: float, top_r: float, height: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sides := 6
	for i in range(sides):
		var a0 := (float(i) / float(sides)) * TAU
		var a1 := (float(i + 1) / float(sides)) * TAU
		var b0 := Vector3(cos(a0) * bot_r, 0.0, sin(a0) * bot_r)
		var b1 := Vector3(cos(a1) * bot_r, 0.0, sin(a1) * bot_r)
		var t0 := Vector3(cos(a0) * top_r, height, sin(a0) * top_r)
		var t1 := Vector3(cos(a1) * top_r, height, sin(a1) * top_r)
		st.add_vertex(b0)
		st.add_vertex(b1)
		st.add_vertex(t1)
		st.add_vertex(b0)
		st.add_vertex(t1)
		st.add_vertex(t0)
	st.generate_normals()
	return st.commit()


func _build_ward_pillar_mesh(bot_r: float, top_r: float, height: float, sides: int = 12) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings := [
		{"y": 0.0, "r": bot_r, "a": 0.96},
		{"y": height * 0.26, "r": lerpf(bot_r, top_r, 0.25), "a": 0.72},
		{"y": height * 0.68, "r": lerpf(bot_r, top_r, 0.68), "a": 0.34},
		{"y": height, "r": top_r, "a": 0.0},
	]
	for r_i in range(rings.size() - 1):
		var r0: Dictionary = rings[r_i]
		var r1: Dictionary = rings[r_i + 1]
		var y0: float = float(r0["y"])
		var y1: float = float(r1["y"])
		var rad0: float = float(r0["r"])
		var rad1: float = float(r1["r"])
		var c0 := Color(1.0, 1.0, 1.0, float(r0["a"]))
		var c1 := Color(1.0, 1.0, 1.0, float(r1["a"]))
		for i in range(sides):
			var a0 := (float(i) / float(sides)) * TAU
			var a1 := (float(i + 1) / float(sides)) * TAU
			var b0 := Vector3(cos(a0) * rad0, y0, sin(a0) * rad0)
			var b1 := Vector3(cos(a1) * rad0, y0, sin(a1) * rad0)
			var t0 := Vector3(cos(a0) * rad1, y1, sin(a0) * rad1)
			var t1 := Vector3(cos(a1) * rad1, y1, sin(a1) * rad1)
			st.set_color(c0)
			st.add_vertex(b0)
			st.set_color(c0)
			st.add_vertex(b1)
			st.set_color(c1)
			st.add_vertex(t1)
			st.set_color(c0)
			st.add_vertex(b0)
			st.set_color(c1)
			st.add_vertex(t1)
			st.set_color(c1)
			st.add_vertex(t0)
	st.generate_normals()
	return st.commit()


func _create_vfx_mesh(mesh: Mesh, material: Material = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if material != null:
		mi.material_override = material
	return mi


func _make_emissive_mat(color: Color, energy: float, transparent: bool = false, alpha: float = 1.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(color.r, color.g, color.b, alpha if transparent else 1.0)
	if transparent:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.emission_enabled = true
	mat.emission = Color(color.r, color.g, color.b, 1.0)
	mat.emission_energy_multiplier = energy
	return mat


func _make_unshaded_mat(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = color
	return mat
