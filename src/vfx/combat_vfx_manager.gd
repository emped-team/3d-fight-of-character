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
var _afterimage_shader: Shader
var _crescent_mesh: ArrayMesh
var _bolt_mesh: QuadMesh
var _ring_mesh: TorusMesh
var _needle_mesh: ArrayMesh
var _crack_strip_mesh: ArrayMesh
var _shard_mesh: ArrayMesh
var _afterimage_silhouette_mesh: ArrayMesh
var _ward_pillar_mesh: ArrayMesh
var _dragon_spiral_mesh: ArrayMesh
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
				node.rotate_z(dt * 12.0)
				var sw_spiral_a: Node3D = entry.get("spiral_a")
				var sw_spiral_b: Node3D = entry.get("spiral_b")
				if is_instance_valid(sw_spiral_a):
					sw_spiral_a.rotate_z(-dt * 18.0)
				if is_instance_valid(sw_spiral_b):
					sw_spiral_b.rotate_z(dt * 22.0)
				var pulse := 1.0 + sin(age * 28.0) * 0.06
				var fade_s := 1.0 - smoothstep(0.76, 1.0, t)
				node.scale = Vector3.ONE * maxf(pulse * fade_s, 0.05)
			"dragon_rage_blast":
				var burst_ease := 1.0 - pow(1.0 - minf(t / 0.22, 1.0), 3.0)
				var blast_fade := 1.0 - smoothstep(0.46, 1.0, t)
				var base_sc: float = float(entry.get("base_scale", 1.0))
				var xy_sc := base_sc * lerpf(0.76, 1.06, burst_ease)
				var z_sc := base_sc * lerpf(0.64, 1.18, burst_ease)
				node.scale = Vector3(xy_sc, xy_sc, z_sc)
				var sp_outer: Node3D = entry.get("spiral_outer")
				var sp_inner: Node3D = entry.get("spiral_inner")
				var spark_cross: Node3D = entry.get("spark_cross")
				var core_lance: Node3D = entry.get("core_lance")
				if is_instance_valid(sp_outer):
					sp_outer.rotate_z(dt * 17.5)
				if is_instance_valid(sp_inner):
					sp_inner.rotate_z(-dt * 23.0)
				if is_instance_valid(spark_cross):
					var cross_s := lerpf(1.30, 0.28, smoothstep(0.08, 0.85, t))
					spark_cross.scale = Vector3.ONE * maxf(cross_s, 0.04)
					spark_cross.rotate_z(dt * 4.5)
				if is_instance_valid(core_lance):
					var lance_w := maxf(1.0 - smoothstep(0.28, 0.92, t), 0.02)
					core_lance.scale = Vector3(0.085 * lance_w, 1.75, 0.085 * lance_w)
				var blast_mats: Array = entry.get("materials", [])
				for m_info in blast_mats:
					var bm: Material = m_info["mat"]
					if bm is StandardMaterial3D:
						var stdm := bm as StandardMaterial3D
						var bc: Color = m_info["base_color"]
						var is_trans := bool(m_info.get("transparent", true))
						stdm.albedo_color = Color(bc.r, bc.g, bc.b, (float(m_info["base_alpha"]) * blast_fade) if is_trans else 1.0)
						stdm.emission_energy_multiplier = float(m_info["base_energy"]) * blast_fade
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
				var glint: Node3D = entry.get("glint")
				var drift_dir: Vector3 = entry.get("drift_dir", Vector3.LEFT)
				var fade := 1.0 - smoothstep(0.22, 1.0, t)
				var tiers: Array = entry.get("tiers", [])
				for tier_data in tiers:
					var tier_node: Node3D = tier_data["node"]
					if is_instance_valid(tier_node):
						var base_off: Vector3 = tier_data["base_offset"]
						var drift_mul: float = float(tier_data["drift_mul"])
						tier_node.position = base_off + drift_dir * (t * drift_mul)
					var tier_mat: Material = tier_data["material"]
					var base_a: float = float(tier_data["base_alpha"])
					if tier_mat is ShaderMaterial:
						(tier_mat as ShaderMaterial).set_shader_parameter("alpha_scale", base_a * fade)
					elif tier_mat is StandardMaterial3D:
						var sm := tier_mat as StandardMaterial3D
						sm.albedo_color.a = base_a * fade
						sm.emission_energy_multiplier = float(tier_data.get("base_energy", 2.2)) * fade
				if is_instance_valid(glint):
					var glint_s := (1.0 - pow(1.0 - minf(t / 0.16, 1.0), 2.0)) * (1.0 - smoothstep(0.32, 0.82, t))
					glint.scale = Vector3(maxf(glint_s * 1.5, 0.01), maxf(glint_s * 1.1, 0.01), maxf(glint_s, 0.01))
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
	bolt_count: int = 7,
	duration: float = 0.34
) -> Node3D:
	_ensure_resources()
	var root := Node3D.new()
	root.name = "HakiLightningVFX"
	add_child(root)
	root.global_position = world_pos

	# Snappy anime crackle lifetime (shortened & capped so bolts flash sharply without lingering clutter)
	var snappy_dur := clampf(duration * 0.68, 0.18, 0.55)
	var mats: Array = []
	var count := mini(maxi(bolt_count, 3), 7)
	for i in range(count):
		var angle := (float(i) / float(count)) * TAU + float(i % 2) * 0.22
		var pitch := deg_to_rad(-14.0 + float((i * 29) % 42))

		var pivot := Node3D.new()
		pivot.rotation = Vector3(pitch, angle, deg_to_rad(float((i * 41) % 52) - 26.0))
		root.add_child(pivot)

		var mat: ShaderMaterial = null
		if _haki_shader != null:
			mat = ShaderMaterial.new()
			mat.shader = _haki_shader
			mat.set_shader_parameter("core_color", COL_HAKI_CORE)
			mat.set_shader_parameter("rim_color", COL_HAKI_CRIMSON)
			mat.set_shader_parameter("emission_strength", 3.3)
			mat.set_shader_parameter("progress", 0.0)
			mat.set_shader_parameter("seed", float(i) * 3.7 + 1.0)
			# 35% sharper & thinner bolts (eliminates spiderweb/briar clutter)
			mat.set_shader_parameter("bolt_thickness", 0.112)
			mat.set_shader_parameter("core_ratio", 0.50)
			mat.set_shader_parameter("bolt_jaggedness", 0.125)
			mat.set_shader_parameter("bolt_frequency", 13.0)
			mat.set_shader_parameter("flicker_fps", 22.0)
			mats.append(mat)

		# Sleek crossed ribbon pair (35% narrower height, crisp heroic silhouette framing)
		for cross_idx in range(2):
			var strip := _create_vfx_mesh(
				_bolt_mesh,
				mat if mat != null else _make_emissive_mat(COL_HAKI_CRIMSON, 3.0)
			)
			strip.scale = Vector3(radius * 0.78, 0.43, 1.0)
			strip.position = Vector3(radius * 0.36, 0.0, 0.0)
			strip.rotation = Vector3(PI * 0.5 * float(cross_idx), 0.0, 0.0)
			pivot.add_child(strip)

	# Restrained ground conqueror pressure ring
	spawn_shockwave_ring(
		Vector3(world_pos.x, maxf(world_pos.y - 0.85, 0.055), world_pos.z),
		COL_HAKI_CRIMSON,
		radius * 0.80,
		snappy_dur * 0.72,
		Vector3.UP
	)

	_active_vfx.append({
		"node": root,
		"kind": "haki",
		"materials": mats,
		"base_scale": 1.0,
		"age": 0.0,
		"duration": snappy_dur,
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

	var wave_mat := _make_emissive_mat(color, 3.1, true, 0.94)
	var gold_mat := _make_emissive_mat(COL_LEE_RESONANCE_GOLD, 2.9, true, 0.90)
	var core_mat := _make_emissive_mat(COL_LEE_CHI_PLATINUM, 3.2, false, 1.0)
	var spiral_a_mat := _make_emissive_mat(color, 3.5, true, 0.95)
	spiral_a_mat.vertex_color_use_as_albedo = true
	var spiral_b_mat := _make_emissive_mat(COL_LEE_RESONANCE_GOLD, 3.3, true, 0.92)
	spiral_b_mat.vertex_color_use_as_albedo = true

	# Razor-sharp platinum energy arrowhead core along -Z flight direction (zero foggy cone veil)
	var core_head := _create_vfx_mesh(_needle_mesh, core_mat)
	core_head.rotation = Vector3(-PI * 0.5, 0.0, 0.0)
	core_head.scale = Vector3(0.11, 0.62, 0.11)
	core_head.position = Vector3(0.0, 0.0, -0.08)
	root.add_child(core_head)

	# Sleek twin counter-wound cyan + gold dragon-chi helical ribbons
	var spiral_a := _create_vfx_mesh(_dragon_spiral_mesh, spiral_a_mat)
	spiral_a.scale = Vector3(0.36, 0.36, -0.44)
	spiral_a.position = Vector3(0.0, 0.0, -0.14)
	root.add_child(spiral_a)

	var spiral_b := _create_vfx_mesh(_dragon_spiral_mesh, spiral_b_mat)
	spiral_b.rotation = Vector3(0.0, 0.0, PI)
	spiral_b.scale = Vector3(0.28, 0.28, -0.40)
	spiral_b.position = Vector3(0.0, 0.0, -0.10)
	root.add_child(spiral_b)

	# Bold concentric cyan-gold resonance rings perpendicular to flight path
	for r_idx in range(3):
		var ring := _create_vfx_mesh(
			_ring_mesh,
			core_mat if r_idx == 0 else (wave_mat if r_idx == 1 else gold_mat)
		)
		ring.rotation = Vector3(PI * 0.5, 0.0, 0.0)
		var ring_scale := 0.30 + float(r_idx) * 0.15
		ring.scale = Vector3(ring_scale, 0.48, ring_scale)
		ring.position = Vector3(0.0, 0.0, float(r_idx) * 0.24)
		root.add_child(ring)

	_active_vfx.append({
		"node": root,
		"kind": "sonic_wave",
		"spiral_a": spiral_a,
		"spiral_b": spiral_b,
		"velocity": dir * speed,
		"age": 0.0,
		"duration": maxf(lifetime, 0.12),
	})
	return root


## Razor-Sharp Lee Sin Twin Helical Dragon-Chi Energy Ribbons + Manga Spark Cross (Zero Foggy Cone Veil)
func spawn_dragon_rage_blast(
	world_pos: Vector3,
	forward_dir: Vector3,
	scale_mul: float = 1.0,
	duration: float = 0.44,
	outer_color: Color = COL_LEE_DRAGON_AMBER,
	inner_color: Color = COL_LEE_DRAGON_CYAN
) -> Node3D:
	_ensure_resources()
	var root := Node3D.new()
	root.name = "DragonRageBlastVFX"
	add_child(root)
	root.global_position = world_pos

	var dir := Vector3(forward_dir.x, forward_dir.y * 0.35, forward_dir.z)
	if dir.length_squared() < 0.0001:
		dir = Vector3.RIGHT
	dir = dir.normalized()
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 else Vector3.FORWARD
	root.global_transform = Transform3D(Basis.looking_at(dir, up), world_pos)

	var mat_spiral_outer := _make_emissive_mat(outer_color, 4.0, true, 0.96)
	mat_spiral_outer.vertex_color_use_as_albedo = true
	var mat_spiral_inner := _make_emissive_mat(inner_color, 3.8, true, 0.94)
	mat_spiral_inner.vertex_color_use_as_albedo = true
	var mat_core_lance := _make_emissive_mat(COL_LEE_CHI_PLATINUM, 3.6, true, 0.92)
	var mat_cross_core := _make_emissive_mat(COL_LEE_CHI_PLATINUM, 4.2, false, 1.0)
	var mat_cross_accent := _make_emissive_mat(outer_color, 3.6, false, 1.0)
	var mat_muzzle_ring := _make_emissive_mat(inner_color, 3.0, true, 0.92)

	# Sleek high-luminance golden-amber & cyan counter-wound twin helical ribbons (occlusion <= 15%)
	var spiral_outer := _create_vfx_mesh(_dragon_spiral_mesh, mat_spiral_outer)
	root.add_child(spiral_outer)

	var spiral_inner := _create_vfx_mesh(_dragon_spiral_mesh, mat_spiral_inner)
	spiral_inner.rotation = Vector3(0.0, 0.0, PI)
	spiral_inner.scale = Vector3(0.72, 0.72, 0.92)
	root.add_child(spiral_inner)

	# Razor-thin platinum trajectory shock lance along -Z kick vector
	var core_lance := _create_vfx_mesh(_needle_mesh, mat_core_lance)
	core_lance.rotation = Vector3(-PI * 0.5, 0.0, 0.0)
	core_lance.scale = Vector3(0.085, 1.75, 0.085)
	core_lance.position = Vector3(0.0, 0.0, -0.32)
	root.add_child(core_lance)

	# Crisp compact impulse ring right at the kick contact point
	var muzzle_ring := _create_vfx_mesh(_ring_mesh, mat_muzzle_ring)
	muzzle_ring.rotation = Vector3(PI * 0.5, 0.0, 0.0)
	muzzle_ring.scale = Vector3(0.46, 0.58, 0.46)
	muzzle_ring.position = Vector3(0.0, 0.0, -0.06)
	root.add_child(muzzle_ring)

	# Sharp anime manga impact spark cross right at foot-to-target strike origin
	var spark_cross := Node3D.new()
	spark_cross.name = "ImpactSparkCross"
	spark_cross.position = Vector3(0.0, 0.0, -0.08)
	root.add_child(spark_cross)
	var cross_angles := [0.0, PI * 0.5, PI, -PI * 0.5, PI * 0.25, -PI * 0.25, PI * 0.75, -PI * 0.75]
	for c_i in range(cross_angles.size()):
		var is_primary := c_i < 4
		var ray := _create_vfx_mesh(_needle_mesh, mat_cross_core if is_primary else mat_cross_accent)
		ray.rotation = Vector3(0.0, 0.0, float(cross_angles[c_i]))
		var ray_len := (0.92 if (c_i % 2 == 0) else 0.76) if is_primary else 0.54
		var ray_w := 0.095 if is_primary else 0.070
		ray.scale = Vector3(ray_w, ray_len, ray_w)
		spark_cross.add_child(ray)

	root.scale = Vector3.ONE * maxf(scale_mul, 0.2)

	_active_vfx.append({
		"node": root,
		"kind": "dragon_rage_blast",
		"spiral_outer": spiral_outer,
		"spiral_inner": spiral_inner,
		"spark_cross": spark_cross,
		"core_lance": core_lance,
		"base_scale": maxf(scale_mul, 0.2),
		"materials": [
			{"mat": mat_spiral_outer, "base_alpha": 0.96, "base_energy": 4.0, "base_color": outer_color, "transparent": true},
			{"mat": mat_spiral_inner, "base_alpha": 0.94, "base_energy": 3.8, "base_color": inner_color, "transparent": true},
			{"mat": mat_core_lance, "base_alpha": 0.92, "base_energy": 3.6, "base_color": COL_LEE_CHI_PLATINUM, "transparent": true},
			{"mat": mat_muzzle_ring, "base_alpha": 0.92, "base_energy": 3.0, "base_color": inner_color, "transparent": true},
			{"mat": mat_cross_core, "base_alpha": 1.0, "base_energy": 4.2, "base_color": COL_LEE_CHI_PLATINUM, "transparent": false},
			{"mat": mat_cross_accent, "base_alpha": 1.0, "base_energy": 3.6, "base_color": outer_color, "transparent": false},
		],
		"age": 0.0,
		"duration": maxf(duration, 0.14),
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

	# 12 sleek tectonic radiating pitch-black obsidian + glowing crimson fissure lines
	var crack_count := 12
	for i in range(crack_count):
		var angle := (float(i) / float(crack_count)) * TAU + float(i % 3) * 0.11
		var ray_len := radius * (0.76 + float((i * 17) % 5) * 0.050)

		var crack_glow := _create_vfx_mesh(_crack_strip_mesh, rim_mat if (i % 3 == 0) else seam_mat)
		crack_glow.rotation.y = angle
		crack_glow.scale = Vector3(0.22, 1.0, ray_len)
		crack_glow.position.y = 0.004
		root.add_child(crack_glow)

		var crack_ink := _create_vfx_mesh(_crack_strip_mesh, core_mat)
		crack_ink.rotation.y = angle
		crack_ink.scale = Vector3(0.12, 1.0, ray_len * 0.96)
		crack_ink.position.y = 0.014
		root.add_child(crack_ink)

		# 6 secondary diagonal fork fissures branching cleanly mid-radius
		if i % 2 == 0:
			var fork_origin := Vector3(sin(angle) * (radius * 0.36), 0.0, cos(angle) * (radius * 0.36))
			var fork_angle := angle + (0.44 if (i % 4 == 0) else -0.44)
			var fork_len := radius * 0.36

			var fork_glow := _create_vfx_mesh(_crack_strip_mesh, seam_mat)
			fork_glow.position = fork_origin + Vector3(0.0, 0.003, 0.0)
			fork_glow.rotation.y = fork_angle
			fork_glow.scale = Vector3(0.15, 1.0, fork_len)
			root.add_child(fork_glow)

			var fork_ink := _create_vfx_mesh(_crack_strip_mesh, core_mat)
			fork_ink.position = fork_origin + Vector3(0.0, 0.013, 0.0)
			fork_ink.rotation.y = fork_angle
			fork_ink.scale = Vector3(0.08, 1.0, fork_len * 0.94)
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


## Stylized 3-Tier Humanoid Afterimage (Real Pose-Baked Fighter Snapshot + Crimson Fresnel Rim Silhouette)
func spawn_afterimage(
	pos: Vector3,
	facing: Vector3 = Vector3.RIGHT,
	duration: float = 0.45,
	source_actor: Node3D = null
) -> Node3D:
	return spawn_future_sight_afterimage(pos, facing, duration, source_actor)


## Wave 2 Signature VFX #3: Shanks Future Sight time-split humanoid ghost + left-eye crimson cross glint
func spawn_future_sight_afterimage(
	pos: Vector3,
	facing: Vector3 = Vector3.RIGHT,
	duration: float = 0.45,
	source_actor: Node3D = null
) -> Node3D:
	_ensure_resources()
	# Replace overlapping stale afterimages at the exact same spot so W standby + W evade never double-stack
	var prev_idx := _active_vfx.size() - 1
	while prev_idx >= 0:
		var prev_entry := _active_vfx[prev_idx]
		if str(prev_entry.get("kind", "")) == "future_sight_afterimage":
			var prev_node: Node3D = prev_entry.get("node")
			if is_instance_valid(prev_node) and prev_node.global_position.distance_to(pos) <= 0.95:
				prev_node.queue_free()
				_active_vfx.remove_at(prev_idx)
		prev_idx -= 1

	var root := Node3D.new()
	root.name = "FutureSightAfterimageVFX"
	add_child(root)
	root.global_position = pos

	var dir := Vector3(facing.x, 0.0, facing.z)
	if dir.length_squared() < 0.0001:
		dir = Vector3.RIGHT
	dir = dir.normalized()
	var yaw := atan2(dir.x, dir.z)

	var actor := source_actor if (source_actor != null and is_instance_valid(source_actor)) else _find_actor_near_pos(pos, 1.35)
	var baked_meshes: Array[Dictionary] = []
	if actor != null:
		baked_meshes = _capture_actor_pose_meshes(actor, pos)

	# 3-tier chromatic time-split crimson Fresnel Rim ghost cascade (ZERO primitive hex pillars)
	var ghost := Node3D.new()
	ghost.name = "HumanoidGhostCascade"
	root.add_child(ghost)

	var tier_specs := [
		{
			"offset": Vector3.ZERO,
			"drift_mul": 0.24,
			"alpha": 0.72,
			"core": Color(0.14, 0.015, 0.04, 1.0),
			"rim": COL_SHANKS_EYEGLINT,
			"energy": 2.9,
		},
		{
			"offset": -dir * 0.22,
			"drift_mul": 0.50,
			"alpha": 0.44,
			"core": Color(0.28, 0.025, 0.07, 1.0),
			"rim": COL_HAKI_EDGE,
			"energy": 2.4,
		},
		{
			"offset": -dir * 0.46,
			"drift_mul": 0.80,
			"alpha": 0.24,
			"core": Color(0.08, 0.01, 0.03, 1.0),
			"rim": COL_SHANKS_AFTERIMAGE,
			"energy": 1.9,
		},
	]

	var tiers: Array = []
	for t_i in range(tier_specs.size()):
		var spec: Dictionary = tier_specs[t_i]
		var tier_mat := _make_afterimage_mat(
			spec["core"] as Color,
			spec["rim"] as Color,
			float(spec["energy"]),
			float(spec["alpha"])
		)
		var tier_node := Node3D.new()
		tier_node.position = spec["offset"] as Vector3
		ghost.add_child(tier_node)

		if not baked_meshes.is_empty():
			for part in baked_meshes:
				var mi := _create_vfx_mesh(part["mesh"] as Mesh, tier_mat)
				mi.transform = part["local_xf"] as Transform3D
				tier_node.add_child(mi)
		else:
			var fallback_mi := _create_vfx_mesh(_afterimage_silhouette_mesh, tier_mat)
			fallback_mi.rotation.y = yaw
			tier_node.add_child(fallback_mi)

		tiers.append({
			"node": tier_node,
			"material": tier_mat,
			"base_offset": spec["offset"] as Vector3,
			"drift_mul": float(spec["drift_mul"]),
			"base_alpha": float(spec["alpha"]),
			"base_energy": float(spec["energy"]),
		})

	# Sharp 4-point left-eye crimson cross flare at head height
	var glint_mat := _make_emissive_mat(COL_SHANKS_EYEGLINT, 4.2)
	var glint := Node3D.new()
	glint.name = "EyeGlintFlare"
	glint.position = Vector3(0.0, 1.56, 0.0) + dir * 0.22
	glint.rotation.y = yaw
	root.add_child(glint)

	for axis_rot in [Vector3(0.0, 0.0, PI * 0.5), Vector3(0.0, 0.0, -PI * 0.5), Vector3.ZERO, Vector3(0.0, 0.0, PI)]:
		var ray := _create_vfx_mesh(_needle_mesh, glint_mat)
		ray.rotation = axis_rot
		var is_horiz: bool = absf(axis_rot.z) > 1.0 and absf(axis_rot.z) < 2.0
		ray.scale = Vector3(0.075, 1.15 if is_horiz else 0.62, 0.075)
		glint.add_child(ray)

	_active_vfx.append({
		"node": root,
		"kind": "future_sight_afterimage",
		"tiers": tiers,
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

	var cyan_mat := _make_emissive_mat(COL_LEE_SONIC_CYAN, 2.9, true, 0.92)
	var gold_mat := _make_emissive_mat(COL_LEE_RESONANCE_GOLD, 2.7, true, 0.88)
	var pip_mat := _make_emissive_mat(COL_LEE_CHI_PLATINUM, 3.0)

	var ring_a := _create_vfx_mesh(_ring_mesh, cyan_mat)
	ring_a.rotation = Vector3(deg_to_rad(24.0), 0.0, deg_to_rad(14.0))
	ring_a.scale = Vector3(0.76, 0.34, 0.76)
	root.add_child(ring_a)

	var ring_b := _create_vfx_mesh(_ring_mesh, gold_mat)
	ring_b.rotation = Vector3(deg_to_rad(-28.0), 0.0, deg_to_rad(-18.0))
	ring_b.scale = Vector3(0.62, 0.30, 0.62)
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
		spawn_haki_lightning(world_pos, 2.3, 6, 0.34)
		spawn_blade_slash(world_pos, forward, -10.0, COL_HAKI_CRIMSON, 1.64, 0.26)
		spawn_hit_spark(world_pos, COL_HAKI_EDGE, 1.25, false, false)
		spawn_haki_ground_crack(victim_pos, 2.4, 0.85)
	elif move_id.contains("shanks_e") or behavior_tag.contains("conqueror") or tag_lower == "conqueror_haki_dome":
		# Shanks E (Wifi Haki): NEVER spawns a blade slash! Pure Conqueror lightning + spark
		spawn_haki_lightning(world_pos, 2.1, 5, 0.32)
		spawn_hit_spark(world_pos, COL_HAKI_CRIMSON, 1.15, false, false)
	elif move_id.contains("shanks_charge") or tag_lower.contains("sunder"):
		spawn_blade_slash(world_pos, forward, 82.0, COL_HAKI_CRIMSON, 1.45, 0.26)
		spawn_haki_lightning(world_pos, 2.0, 5, 0.32)
		spawn_haki_ground_crack(victim_pos, 3.8, 2.4)
	elif tag_lower.contains("haki") or tag_lower.contains("conq"):
		spawn_haki_lightning(world_pos, 1.9 if is_heavy else 1.45, 5 if is_heavy else 4, 0.30)
		spawn_blade_slash(world_pos, forward, -16.0, COL_HAKI_CRIMSON, 1.28 if is_heavy else 1.02, 0.24)
		spawn_hit_spark(world_pos, COL_HAKI_EDGE, 1.05, false, false)
	elif tag_lower.contains("slash") or tag_lower.contains("sword") or move_id.begins_with("shanks"):
		spawn_blade_slash(world_pos, forward, -20.0, COL_SHANKS_SLASH, 1.18 if is_heavy else 0.94, 0.22)
		spawn_hit_spark(world_pos, COL_HAKI_CRIMSON, 1.05 if is_heavy else 0.85, is_heavy, false)
	elif move_id.contains("dragons_rage") or move_id.contains("lee_r") or tag_lower.contains("dragons_rage"):
		var blast_origin := world_pos - forward.normalized() * 0.24
		spawn_dragon_rage_blast(blast_origin, forward, 1.06, 0.42, COL_LEE_DRAGON_AMBER, COL_LEE_DRAGON_CYAN)
		spawn_hit_spark(world_pos, COL_LEE_DRAGON_AMBER, 1.15, false, false)
		spawn_shockwave_ring(world_pos, COL_LEE_DRAGON_AMBER, 1.95, 0.22, forward)
	elif move_id.contains("sonic") or move_id.contains("q2") or move_id.contains("resonat") or tag_lower.contains("sonic") or tag_lower.contains("resonat"):
		spawn_dragon_rage_blast(world_pos - forward.normalized() * 0.16, forward, 0.46, 0.24, COL_LEE_SONIC_CYAN, COL_LEE_RESONANCE_GOLD)
		spawn_hit_spark(world_pos, COL_LEE_SONIC_CYAN, 1.02, false, false)
		spawn_shockwave_ring(world_pos, COL_LEE_RESONANCE_GOLD, 1.55, 0.20, forward)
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
		# §1.3 Shanks E: 360° sharp Conqueror's Haki lightning + sleek persistent ground crack
		spawn_haki_lightning(chest_pos, 3.3, 7, 0.42)
		spawn_haki_ground_crack(world_pos, 4.0, 3.5)
	elif tag.contains("kamusari"):
		# Causal windup: crisp Conqueror's Haki charge lightning & foot pressure ring (blade slash fires on cleave/impact)
		spawn_haki_lightning(chest_pos + dir * 0.65, 1.85, 5, 0.24)
		spawn_shockwave_ring(world_pos + Vector3(0.0, 0.08, 0.0), COL_HAKI_CRIMSON, 1.9, 0.22, Vector3.UP)
	elif tag.contains("red_hair_rush"):
		spawn_blade_slash(chest_pos + dir * 0.85, dir, 20.0, COL_SHANKS_SLASH, 1.40, 0.24)
		spawn_shockwave_ring(world_pos + Vector3(0.0, 0.08, 0.0), COL_HAKI_CRIMSON, 2.6, 0.24, Vector3.UP)
	elif tag.contains("observation") or tag.contains("future_sight"):
		spawn_future_sight_afterimage(world_pos, dir, 0.42)
		spawn_shockwave_ring(chest_pos, COL_SHANKS_EYEGLINT, 1.65, 0.20, Vector3.UP)
	elif tag.contains("sonic_wave"):
		spawn_sonic_wave(chest_pos + dir * 0.75, dir, 22.0, 0.65, COL_LEE_SONIC_CYAN)
	elif tag.contains("tempest"):
		spawn_shockwave_ring(world_pos + Vector3(0.0, 0.10, 0.0), COL_LEE_DRAGON_AMBER, 2.9, 0.26, Vector3.UP)
		spawn_shockwave_ring(world_pos + Vector3(0.0, 0.14, 0.0), COL_LEE_DRAGON_CYAN, 2.1, 0.22, Vector3.UP)
		spawn_hit_spark(world_pos + Vector3(0.0, 0.22, 0.0), COL_LEE_CHI_GOLD, 1.15, false, false)
	elif tag.contains("dragons_rage"):
		# Crisp pivot floor ring + strike-point spark on cast; main twin-helix ribbon fires on impact
		spawn_shockwave_ring(world_pos + Vector3(0.0, 0.08, 0.0), COL_LEE_DRAGON_CYAN, 1.85, 0.22, Vector3.UP)
		spawn_hit_spark(chest_pos + dir * 0.72, COL_LEE_CHI_PLATINUM, 0.96, false, false)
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
	if _afterimage_shader == null:
		_afterimage_shader = _build_afterimage_shader()
	if _crescent_mesh == null:
		_crescent_mesh = _build_crescent_arc_mesh(1.05, 2.30, deg_to_rad(164.0), 32)
	if _bolt_mesh == null:
		_bolt_mesh = QuadMesh.new()
		_bolt_mesh.size = Vector2(1.0, 1.0)
	if _ring_mesh == null:
		_ring_mesh = TorusMesh.new()
		_ring_mesh.inner_radius = 0.912
		_ring_mesh.outer_radius = 1.0
		_ring_mesh.rings = 48
		_ring_mesh.ring_segments = 10
	if _needle_mesh == null:
		_needle_mesh = _build_diamond_needle_mesh()
	if _crack_strip_mesh == null:
		_crack_strip_mesh = _build_jagged_crack_strip_mesh()
	if _shard_mesh == null:
		_shard_mesh = _build_faceted_shard_mesh()
	if _afterimage_silhouette_mesh == null:
		_afterimage_silhouette_mesh = _build_humanoid_afterimage_mesh()
	if _ward_pillar_mesh == null:
		_ward_pillar_mesh = _build_ward_pillar_mesh(0.30, 0.15, 2.15, 12)
	if _dragon_spiral_mesh == null:
		_dragon_spiral_mesh = _build_dragon_chi_spiral_mesh(2.30, 0.14, 0.58, 2.45)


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


func _find_actor_near_pos(pos: Vector3, max_dist: float) -> Node3D:
	var parent_node := get_parent()
	if parent_node == null:
		return null
	var best: Node3D = null
	var best_d := max_dist
	for prop_name in ["p1_fighter", "p2_fighter"]:
		var cand: Variant = parent_node.get(prop_name)
		if cand is Node3D and is_instance_valid(cand):
			var c_node := cand as Node3D
			var d := Vector2(c_node.global_position.x - pos.x, c_node.global_position.z - pos.z).length()
			if d <= best_d:
				best_d = d
				best = c_node
	return best


func _collect_rig_meshes(node: Node, out_list: Array[MeshInstance3D]) -> void:
	if node is Node3D and not (node as Node3D).visible:
		return
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null and not bool(mi.get_meta("skip_cel_shader", false)):
			var n_low := mi.name.to_lower()
			if not ("eyelash" in n_low or "eyehighlight" in n_low or "eyeline" in n_low or "aura" in n_low or "glint" in n_low):
				out_list.append(mi)
	for child in node.get_children():
		_collect_rig_meshes(child, out_list)


func _capture_actor_pose_meshes(actor: Node3D, anchor_pos: Vector3) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if actor == null or not is_instance_valid(actor) or not actor.is_inside_tree():
		return result
	var rig_root: Node = null
	if actor.has_meta("rig_adapter"):
		var ra: Variant = actor.get_meta("rig_adapter")
		if ra is Node and is_instance_valid(ra):
			rig_root = ra as Node
	if rig_root == null:
		rig_root = actor.get_node_or_null("CharacterRigAdapter")
	if rig_root == null:
		return result

	var meshes: Array[MeshInstance3D] = []
	_collect_rig_meshes(rig_root, meshes)
	var inv_anchor := Transform3D(Basis.IDENTITY, -anchor_pos)
	var has_skinned := false
	var baked_any_skinned := false
	for mi in meshes:
		if not mi.is_inside_tree():
			continue
		var part_mesh: Mesh = null
		if mi.skin != null:
			has_skinned = true
			var skin_ref := mi.get_skin_reference()
			if skin_ref != null and skin_ref.get_skeleton().is_valid() and mi.has_method("bake_mesh_from_current_skeleton_pose"):
				var baked: Variant = mi.call("bake_mesh_from_current_skeleton_pose")
				if baked is ArrayMesh and (baked as ArrayMesh).get_surface_count() > 0:
					part_mesh = baked as ArrayMesh
					baked_any_skinned = true
		else:
			part_mesh = mi.mesh
		if part_mesh != null:
			result.append({
				"mesh": part_mesh,
				"local_xf": inv_anchor * mi.global_transform,
			})
	# Never fall back to sword-only or unposed T-pose fragments if skinned body could not be baked
	if has_skinned and not baked_any_skinned:
		return []
	return result


func _build_afterimage_shader() -> Shader:
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled, depth_draw_never, blend_mix;

uniform vec4 core_color : source_color = vec4(0.14, 0.015, 0.04, 1.0);
uniform vec4 rim_color : source_color = vec4(1.0, 0.14, 0.24, 1.0);
uniform float rim_power : hint_range(1.0, 6.0) = 2.1;
uniform float emission_strength : hint_range(0.5, 6.0) = 2.9;
uniform float alpha_scale : hint_range(0.0, 1.0) = 0.72;
uniform float scanline_strength : hint_range(0.0, 1.0) = 0.20;

void fragment() {
	float ndotv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fresnel = pow(1.0 - ndotv, rim_power);
	float scan = 1.0 - scanline_strength * (0.5 + 0.5 * sin(FRAGCOORD.y * 0.55));
	vec3 col = mix(core_color.rgb, rim_color.rgb, fresnel);
	ALBEDO = col;
	EMISSION = rim_color.rgb * (emission_strength * (0.24 + 0.96 * fresnel)) * scan;
	ALPHA = clamp(mix(0.24, 0.94, fresnel) * alpha_scale * scan, 0.0, 1.0);
}
"""
	return sh


func _make_afterimage_mat(core_col: Color, rim_col: Color, energy: float, alpha: float) -> Material:
	if _afterimage_shader != null:
		var sm := ShaderMaterial.new()
		sm.shader = _afterimage_shader
		sm.set_shader_parameter("core_color", core_col)
		sm.set_shader_parameter("rim_color", rim_col)
		sm.set_shader_parameter("rim_power", 2.05)
		sm.set_shader_parameter("emission_strength", energy)
		sm.set_shader_parameter("alpha_scale", alpha)
		sm.set_shader_parameter("scanline_strength", 0.20)
		return sm
	return _make_emissive_mat(rim_col, energy, true, alpha)


func _append_lofted_silhouette(st: SurfaceTool, rings: Array, sides: int) -> void:
	for r_i in range(rings.size() - 1):
		var r0: Dictionary = rings[r_i]
		var r1: Dictionary = rings[r_i + 1]
		var c0: Vector3 = r0["center"]
		var c1: Vector3 = r1["center"]
		var rx0: float = float(r0["rx"])
		var rz0: float = float(r0["rz"])
		var rx1: float = float(r1["rx"])
		var rz1: float = float(r1["rz"])
		for i in range(sides):
			var a0 := (float(i) / float(sides)) * TAU
			var a1 := (float(i + 1) / float(sides)) * TAU
			var b0 := c0 + Vector3(cos(a0) * rx0, 0.0, sin(a0) * rz0)
			var b1 := c0 + Vector3(cos(a1) * rx0, 0.0, sin(a1) * rz0)
			var t0 := c1 + Vector3(cos(a0) * rx1, 0.0, sin(a0) * rz1)
			var t1 := c1 + Vector3(cos(a1) * rx1, 0.0, sin(a1) * rz1)
			st.add_vertex(b0)
			st.add_vertex(b1)
			st.add_vertex(t1)
			st.add_vertex(b0)
			st.add_vertex(t1)
			st.add_vertex(t0)


## Stylized anime humanoid + flowing cloak silhouette fallback (1.84m proportions, zero primitive hex pillars)
func _build_humanoid_afterimage_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# 1. Head + neck + broad shoulders + flowing Yonko coat torso
	var upper_rings := [
		{"center": Vector3(0.0, 0.34, -0.14), "rx": 0.30, "rz": 0.24},
		{"center": Vector3(0.0, 0.68, -0.08), "rx": 0.24, "rz": 0.18},
		{"center": Vector3(0.0, 0.96, -0.02), "rx": 0.17, "rz": 0.13},
		{"center": Vector3(0.0, 1.24, 0.01), "rx": 0.22, "rz": 0.14},
		{"center": Vector3(0.0, 1.41, 0.00), "rx": 0.26, "rz": 0.14},
		{"center": Vector3(0.0, 1.48, 0.01), "rx": 0.075, "rz": 0.070},
		{"center": Vector3(0.0, 1.56, 0.02), "rx": 0.068, "rz": 0.068},
		{"center": Vector3(0.0, 1.62, 0.03), "rx": 0.095, "rz": 0.105},
		{"center": Vector3(0.0, 1.72, 0.02), "rx": 0.115, "rz": 0.125},
		{"center": Vector3(0.0, 1.81, 0.00), "rx": 0.085, "rz": 0.095},
		{"center": Vector3(0.0, 1.85, -0.01), "rx": 0.025, "rz": 0.025},
	]
	_append_lofted_silhouette(st, upper_rings, 14)

	# 2. Forward right leg stride
	var leg_r := [
		{"center": Vector3(0.11, 0.00, 0.12), "rx": 0.055, "rz": 0.085},
		{"center": Vector3(0.11, 0.42, 0.08), "rx": 0.065, "rz": 0.070},
		{"center": Vector3(0.10, 0.86, 0.02), "rx": 0.088, "rz": 0.090},
	]
	_append_lofted_silhouette(st, leg_r, 10)

	# 3. Trailing left leg stride
	var leg_l := [
		{"center": Vector3(-0.12, 0.00, -0.14), "rx": 0.055, "rz": 0.085},
		{"center": Vector3(-0.11, 0.42, -0.09), "rx": 0.065, "rz": 0.070},
		{"center": Vector3(-0.10, 0.86, -0.02), "rx": 0.088, "rz": 0.090},
	]
	_append_lofted_silhouette(st, leg_l, 10)

	# 4. Extended right sword arm silhouette
	var arm_r := [
		{"center": Vector3(0.24, 1.38, 0.02), "rx": 0.065, "rz": 0.065},
		{"center": Vector3(0.32, 1.18, 0.12), "rx": 0.052, "rz": 0.052},
		{"center": Vector3(0.35, 1.00, 0.24), "rx": 0.042, "rz": 0.042},
	]
	_append_lofted_silhouette(st, arm_r, 8)

	st.generate_normals()
	return st.commit()


## Razor-Sharp 3D Helical Dragon-Chi Energy Ribbon along -Z (Frenet-aligned ribbon, occlusion <= 15%)
func _build_dragon_chi_spiral_mesh(length_z: float, r_start: float, r_end: float, turns: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var steps := 64

	for i in range(steps):
		var u0 := float(i) / float(steps)
		var u1 := float(i + 1) / float(steps)

		var ang0 := u0 * turns * TAU
		var ang1 := u1 * turns * TAU
		var rad0 := lerpf(r_start, r_end, pow(u0, 0.72))
		var rad1 := lerpf(r_start, r_end, pow(u1, 0.72))
		var z0 := -u0 * length_z
		var z1 := -u1 * length_z

		var taper0 := pow(sin(u0 * PI), 0.65)
		var taper1 := pow(sin(u1 * PI), 0.65)
		var half_w0 := 0.068 * taper0
		var half_w1 := 0.068 * taper1
		var fin_h0 := 0.044 * taper0
		var fin_h1 := 0.044 * taper1

		var rdir0 := Vector3(cos(ang0), sin(ang0), 0.0)
		var rdir1 := Vector3(cos(ang1), sin(ang1), 0.0)
		var c0 := rdir0 * rad0 + Vector3(0.0, 0.0, z0)
		var c1 := rdir1 * rad1 + Vector3(0.0, 0.0, z1)

		var tan0 := Vector3(-sin(ang0) * rad0 * turns * TAU, cos(ang0) * rad0 * turns * TAU, -length_z).normalized()
		var tan1 := Vector3(-sin(ang1) * rad1 * turns * TAU, cos(ang1) * rad1 * turns * TAU, -length_z).normalized()
		var bin0 := tan0.cross(rdir0).normalized()
		var bin1 := tan1.cross(rdir1).normalized()

		var core_col0 := Color(1.0, 1.0, 1.0, clampf(taper0 * 1.25, 0.0, 1.0))
		var core_col1 := Color(1.0, 1.0, 1.0, clampf(taper1 * 1.25, 0.0, 1.0))
		var edge_col0 := Color(1.0, 1.0, 1.0, clampf(taper0 * 0.72, 0.0, 1.0))
		var edge_col1 := Color(1.0, 1.0, 1.0, clampf(taper1 * 0.72, 0.0, 1.0))

		# Strip A: smooth binormal-aligned calligraphic ribbon blade (zero twisting kinks)
		var p0_a := c0 + bin0 * half_w0
		var p0_b := c0 - bin0 * half_w0
		var p1_a := c1 + bin1 * half_w1
		var p1_b := c1 - bin1 * half_w1
		st.set_color(edge_col0); st.add_vertex(p0_a)
		st.set_color(core_col0); st.add_vertex(p0_b)
		st.set_color(core_col1); st.add_vertex(p1_b)
		st.set_color(edge_col0); st.add_vertex(p0_a)
		st.set_color(core_col1); st.add_vertex(p1_b)
		st.set_color(edge_col1); st.add_vertex(p1_a)

		# Strip B: crisp radial cross-fin perpendicular to Strip A for 360-degree readability
		var f0_in := c0 - rdir0 * (fin_h0 * 0.55)
		var f0_out := c0 + rdir0 * fin_h0
		var f1_in := c1 - rdir1 * (fin_h1 * 0.55)
		var f1_out := c1 + rdir1 * fin_h1
		st.set_color(edge_col0); st.add_vertex(f0_in)
		st.set_color(core_col0); st.add_vertex(f0_out)
		st.set_color(core_col1); st.add_vertex(f1_out)
		st.set_color(edge_col0); st.add_vertex(f0_in)
		st.set_color(core_col1); st.add_vertex(f1_out)
		st.set_color(edge_col1); st.add_vertex(f1_in)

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
