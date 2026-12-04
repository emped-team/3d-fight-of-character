class_name TrainingColosseum
extends Node3D

## PC Forward+ High-Craft Sunlit Sky Colosseum (13.5m radius, AgX + SSAO, zero lower void).

const FLOOR_SHADER_PATH := "res://shaders/arena_floor_grid.gdshader"

@export var arena_radius: float = 13.5

var world_environment: WorldEnvironment
var key_sun_light: DirectionalLight3D
var cool_fill_light: DirectionalLight3D
var warm_rim_light: DirectionalLight3D
var floor_mesh_instance: MeshInstance3D
var floor_body: StaticBody3D
var wall_body: StaticBody3D

var _built: bool = false


func _ready() -> void:
	build_stage()


func build_stage() -> void:
	if _built:
		return
	_built = true
	_setup_environment()
	_setup_lighting()
	_setup_arena_floor()
	_setup_colosseum_perimeter()
	_setup_sky_backdrop_and_clouds()


func get_arena_radius() -> float:
	return arena_radius


func get_spawn_positions() -> Dictionary:
	return {
		"p1": Vector3(-3.2, 0.0, 0.0),
		"p2": Vector3(3.2, 0.0, 0.0),
	}


func _setup_environment() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.14, 0.46, 0.88)
	sky_mat.sky_horizon_color = Color(0.64, 0.83, 0.98)
	sky_mat.sky_curve = 0.16
	sky_mat.ground_horizon_color = Color(0.76, 0.86, 0.96)
	sky_mat.ground_bottom_color = Color(0.54, 0.72, 0.88)
	sky_mat.ground_curve = 0.08
	sky_mat.sun_angle_max = 18.0
	sky_mat.sun_curve = 0.09

	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.68
	env.ambient_light_energy = 0.38

	# PC Forward+ AgX tonemapping + SSAO + restrained HDR glow (threshold 1.35 prevents white blowout)
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.02
	env.tonemap_white = 6.0

	env.ssao_enabled = true
	env.ssao_radius = 0.85
	env.ssao_intensity = 1.35
	env.ssao_power = 1.4

	env.glow_enabled = true
	env.glow_hdr_threshold = 1.35
	env.glow_hdr_scale = 1.55
	env.glow_intensity = 0.34
	env.glow_strength = 0.72
	env.glow_bloom = 0.10
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE

	# Subtle warm daylight aerial depth fog
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_depth_begin = 36.0
	env.fog_depth_end = 155.0
	env.fog_light_color = Color(0.84, 0.91, 0.98)
	env.fog_sky_affect = 0.18

	world_environment = WorldEnvironment.new()
	world_environment.name = "ColosseumWorldEnvironment"
	world_environment.environment = env
	add_child(world_environment)


func _setup_lighting() -> void:
	# Primary sunlit DirectionalLight3D with crisp 4-split soft shadows
	key_sun_light = DirectionalLight3D.new()
	key_sun_light.name = "KeySunLight"
	key_sun_light.rotation_degrees = Vector3(-48.0, -34.0, 0.0)
	key_sun_light.light_color = Color(1.0, 0.96, 0.88)
	key_sun_light.light_energy = 1.55
	key_sun_light.light_indirect_energy = 0.9
	key_sun_light.shadow_enabled = true
	key_sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	key_sun_light.directional_shadow_max_distance = 46.0
	key_sun_light.shadow_bias = 0.03
	key_sun_light.shadow_normal_bias = 1.2
	key_sun_light.shadow_blur = 1.35
	add_child(key_sun_light)

	# Cool sky fill light to keep anime shadows clean without washing out cel contrast
	cool_fill_light = DirectionalLight3D.new()
	cool_fill_light.name = "CoolFillLight"
	cool_fill_light.rotation_degrees = Vector3(-28.0, 140.0, 0.0)
	cool_fill_light.light_color = Color(0.62, 0.78, 1.0)
	cool_fill_light.light_energy = 0.22
	cool_fill_light.shadow_enabled = false
	add_child(cool_fill_light)

	# Warm golden rear rim light so character outlines & silhouettes pop
	warm_rim_light = DirectionalLight3D.new()
	warm_rim_light.name = "WarmRimLight"
	warm_rim_light.rotation_degrees = Vector3(-16.0, 168.0, 0.0)
	warm_rim_light.light_color = Color(1.0, 0.84, 0.62)
	warm_rim_light.light_energy = 0.34
	warm_rim_light.shadow_enabled = false
	add_child(warm_rim_light)


func _setup_arena_floor() -> void:
	var floor_cyl := CylinderMesh.new()
	floor_cyl.top_radius = arena_radius + 0.15
	floor_cyl.bottom_radius = arena_radius + 0.65
	floor_cyl.height = 1.6
	floor_cyl.radial_segments = 64
	floor_cyl.rings = 2

	floor_mesh_instance = MeshInstance3D.new()
	floor_mesh_instance.name = "ArenaFloorMesh"
	floor_mesh_instance.mesh = floor_cyl
	floor_mesh_instance.position = Vector3(0.0, -0.8, 0.0)

	var floor_shader := load(FLOOR_SHADER_PATH) as Shader
	if floor_shader != null:
		var floor_mat := ShaderMaterial.new()
		floor_mat.shader = floor_shader
		floor_mat.set_shader_parameter("arena_radius", arena_radius)
		floor_mesh_instance.material_override = floor_mat
	else:
		floor_mesh_instance.material_override = _make_stone_material(Color(0.83, 0.79, 0.71), 0.82)
	add_child(floor_mesh_instance)

	# Stepped monumental stone base tiers underneath the main floor
	var tier_mat := _make_stone_material(Color(0.66, 0.63, 0.58), 0.88)
	var accent_mat := _make_stone_material(Color(0.76, 0.63, 0.38), 0.55, 0.25)

	var tier1 := MeshInstance3D.new()
	tier1.name = "ColosseumPlinthUpper"
	var t1_mesh := CylinderMesh.new()
	t1_mesh.top_radius = arena_radius + 1.4
	t1_mesh.bottom_radius = arena_radius + 2.1
	t1_mesh.height = 2.4
	t1_mesh.radial_segments = 48
	tier1.mesh = t1_mesh
	tier1.material_override = tier_mat
	tier1.position = Vector3(0.0, -2.75, 0.0)
	add_child(tier1)

	var tier2 := MeshInstance3D.new()
	tier2.name = "ColosseumPlinthLower"
	var t2_mesh := CylinderMesh.new()
	t2_mesh.top_radius = arena_radius + 2.4
	t2_mesh.bottom_radius = arena_radius + 0.8
	t2_mesh.height = 5.2
	t2_mesh.radial_segments = 32
	tier2.mesh = t2_mesh
	tier2.material_override = _make_stone_material(Color(0.54, 0.53, 0.52), 0.9)
	tier2.position = Vector3(0.0, -6.5, 0.0)
	add_child(tier2)

	var rim_band := MeshInstance3D.new()
	rim_band.name = "OuterGoldTrimBand"
	var rim_mesh := TorusMesh.new()
	rim_mesh.inner_radius = arena_radius + 0.08
	rim_mesh.outer_radius = arena_radius + 0.36
	rim_mesh.rings = 48
	rim_mesh.ring_segments = 12
	rim_band.mesh = rim_mesh
	rim_band.material_override = accent_mat
	rim_band.position = Vector3(0.0, -0.04, 0.0)
	add_child(rim_band)

	# Ground StaticBody3D with top surface cleanly at y = 0.0
	floor_body = StaticBody3D.new()
	floor_body.name = "FloorCollisionBody"
	var floor_col := CollisionShape3D.new()
	var floor_shape := CylinderShape3D.new()
	floor_shape.radius = arena_radius + 0.6
	floor_shape.height = 2.0
	floor_col.shape = floor_shape
	floor_col.position = Vector3(0.0, -1.0, 0.0)
	floor_body.add_child(floor_col)
	add_child(floor_body)


func _setup_colosseum_perimeter() -> void:
	var stone_light_mat := _make_stone_material(Color(0.84, 0.81, 0.74), 0.80)
	var stone_mid_mat := _make_stone_material(Color(0.72, 0.68, 0.62), 0.86)
	var gold_trim_mat := _make_stone_material(Color(0.82, 0.66, 0.34), 0.45, 0.38)
	var banner_crimson_mat := _make_stone_material(Color(0.76, 0.16, 0.18), 0.78)
	var banner_jade_mat := _make_stone_material(Color(0.18, 0.56, 0.52), 0.78)

	var perimeter_visuals := Node3D.new()
	perimeter_visuals.name = "ColosseumPerimeter"
	add_child(perimeter_visuals)

	wall_body = StaticBody3D.new()
	wall_body.name = "WallPerimeterCollision"
	add_child(wall_body)

	var segments := 16
	var seg_angle := TAU / float(segments)
	var seg_width := 2.0 * arena_radius * tan(seg_angle * 0.5) + 0.35

	var pillar_shaft_mesh := CylinderMesh.new()
	pillar_shaft_mesh.top_radius = 0.42
	pillar_shaft_mesh.bottom_radius = 0.48
	pillar_shaft_mesh.height = 5.4
	pillar_shaft_mesh.radial_segments = 16

	var pillar_base_mesh := BoxMesh.new()
	pillar_base_mesh.size = Vector3(1.25, 0.65, 1.25)

	var pillar_cap_mesh := BoxMesh.new()
	pillar_cap_mesh.size = Vector3(1.38, 0.48, 1.38)

	var wall_shape_shared := BoxShape3D.new()
	wall_shape_shared.size = Vector3(seg_width, 6.4, 0.8)

	for i in range(segments):
		var a0 := float(i) * seg_angle
		var a1 := float(i + 1) * seg_angle
		var amid := (a0 + a1) * 0.5

		var dir_mid := Vector3(cos(amid), 0.0, sin(amid))
		var wall_pos := dir_mid * (arena_radius + 0.4)
		var wall_rot_y := atan2(-dir_mid.x, -dir_mid.z)

		# Perimeter collision wall at exact arena_radius for wall-splat & containment
		var wall_col := CollisionShape3D.new()
		wall_col.name = "WallSeg_%02d" % i
		wall_col.shape = wall_shape_shared
		wall_col.position = Vector3(wall_pos.x, 3.2, wall_pos.z)
		wall_col.rotation = Vector3(0.0, wall_rot_y, 0.0)
		wall_body.add_child(wall_col)

		# Keep front camera arc (+Z) low so camera never loses sightlines to fighters
		var is_front_arc := dir_mid.z > 0.36
		var curb_height := 0.42 if is_front_arc else 1.05
		var curb_mesh := BoxMesh.new()
		curb_mesh.size = Vector3(seg_width + 0.15, curb_height, 0.68)

		var curb := MeshInstance3D.new()
		curb.name = "Balustrade_%02d" % i
		curb.mesh = curb_mesh
		curb.material_override = stone_mid_mat
		curb.position = Vector3(dir_mid.x * (arena_radius + 0.45), curb_height * 0.5, dir_mid.z * (arena_radius + 0.45))
		curb.rotation = Vector3(0.0, wall_rot_y, 0.0)
		perimeter_visuals.add_child(curb)

		var cap_mesh := BoxMesh.new()
		cap_mesh.size = Vector3(seg_width + 0.25, 0.16, 0.86)
		var cap := MeshInstance3D.new()
		cap.mesh = cap_mesh
		cap.material_override = stone_light_mat
		cap.position = Vector3(dir_mid.x * (arena_radius + 0.45), curb_height + 0.08, dir_mid.z * (arena_radius + 0.45))
		cap.rotation = Vector3(0.0, wall_rot_y, 0.0)
		perimeter_visuals.add_child(cap)

		# Grand columns & lintels on sides and rear (-Z / +-X)
		var dir_v := Vector3(cos(a0), 0.0, sin(a0))
		if dir_v.z <= 0.40:
			var p_pos := dir_v * (arena_radius + 0.92)
			var p_rot := atan2(-dir_v.x, -dir_v.z)

			var pedestal := MeshInstance3D.new()
			pedestal.mesh = pillar_base_mesh
			pedestal.material_override = stone_mid_mat
			pedestal.position = Vector3(p_pos.x, 0.325, p_pos.z)
			pedestal.rotation = Vector3(0.0, p_rot, 0.0)
			perimeter_visuals.add_child(pedestal)

			var shaft := MeshInstance3D.new()
			shaft.name = "ColosseumPillar_%02d" % i
			shaft.mesh = pillar_shaft_mesh
			shaft.material_override = stone_light_mat
			shaft.position = Vector3(p_pos.x, 3.35, p_pos.z)
			perimeter_visuals.add_child(shaft)

			var capital := MeshInstance3D.new()
			capital.mesh = pillar_cap_mesh
			capital.material_override = stone_light_mat
			capital.position = Vector3(p_pos.x, 6.22, p_pos.z)
			capital.rotation = Vector3(0.0, p_rot, 0.0)
			perimeter_visuals.add_child(capital)

			# Architrave stone beam linking neighboring rear columns
			var dir_next := Vector3(cos(a1), 0.0, sin(a1))
			if dir_next.z <= 0.40:
				var lintel_mesh := BoxMesh.new()
				lintel_mesh.size = Vector3(seg_width + 0.55, 0.62, 0.96)
				var lintel := MeshInstance3D.new()
				lintel.mesh = lintel_mesh
				lintel.material_override = stone_light_mat
				lintel.position = Vector3(dir_mid.x * (arena_radius + 0.92), 6.72, dir_mid.z * (arena_radius + 0.92))
				lintel.rotation = Vector3(0.0, wall_rot_y, 0.0)
				perimeter_visuals.add_child(lintel)

				# Stylized hanging tournament banners on every other back arch
				if i % 2 == 0:
					var banner_mesh := BoxMesh.new()
					banner_mesh.size = Vector3(1.15, 2.8, 0.08)
					var banner := MeshInstance3D.new()
					banner.mesh = banner_mesh
					banner.material_override = banner_crimson_mat if (i % 4 == 0) else banner_jade_mat
					banner.position = Vector3(dir_mid.x * (arena_radius + 1.05), 4.85, dir_mid.z * (arena_radius + 1.05))
					banner.rotation = Vector3(0.0, wall_rot_y, 0.0)
					perimeter_visuals.add_child(banner)

					var rod_mesh := CylinderMesh.new()
					rod_mesh.top_radius = 0.05
					rod_mesh.bottom_radius = 0.05
					rod_mesh.height = 1.45
					var rod := MeshInstance3D.new()
					rod.mesh = rod_mesh
					rod.material_override = gold_trim_mat
					rod.position = Vector3(dir_mid.x * (arena_radius + 1.05), 6.28, dir_mid.z * (arena_radius + 1.05))
					rod.rotation = Vector3(0.0, wall_rot_y, PI * 0.5)
					perimeter_visuals.add_child(rod)


func _setup_sky_backdrop_and_clouds() -> void:
	# Eliminates lower void completely with luminous sunlit cloud sea + distant floating sky-pillars
	var vista_root := Node3D.new()
	vista_root.name = "SkyVistaAndClouds"
	add_child(vista_root)

	var cloud_sea_mat := StandardMaterial3D.new()
	cloud_sea_mat.albedo_color = Color(0.86, 0.92, 0.98)
	cloud_sea_mat.roughness = 0.95
	cloud_sea_mat.metallic = 0.0
	cloud_sea_mat.emission_enabled = true
	cloud_sea_mat.emission = Color(0.78, 0.87, 0.96)
	cloud_sea_mat.emission_energy_multiplier = 0.28

	# Bright atmospheric lower cloud floor so no camera angle ever sees dark void
	var horizon_disc := MeshInstance3D.new()
	horizon_disc.name = "LowerCloudHorizonDeck"
	var disc_mesh := CylinderMesh.new()
	disc_mesh.top_radius = 195.0
	disc_mesh.bottom_radius = 195.0
	disc_mesh.height = 1.0
	disc_mesh.radial_segments = 48
	horizon_disc.mesh = disc_mesh
	horizon_disc.material_override = cloud_sea_mat
	horizon_disc.position = Vector3(0.0, -21.0, 0.0)
	vista_root.add_child(horizon_disc)

	# Stylized layered cloud bands circling below and around the colosseum
	var cloud_band_mat := StandardMaterial3D.new()
	cloud_band_mat.albedo_color = Color(0.96, 0.97, 1.0)
	cloud_band_mat.roughness = 0.92
	cloud_band_mat.emission_enabled = true
	cloud_band_mat.emission = Color(0.92, 0.95, 1.0)
	cloud_band_mat.emission_energy_multiplier = 0.22

	var cloud_rings := [
		{"r_in": 20.0, "r_out": 36.0, "y": -9.5},
		{"r_in": 38.0, "r_out": 68.0, "y": -13.5},
		{"r_in": 70.0, "r_out": 125.0, "y": -17.0},
	]
	for idx in range(cloud_rings.size()):
		var spec: Dictionary = cloud_rings[idx]
		var band := MeshInstance3D.new()
		band.name = "CloudBandRing_%d" % idx
		var torus := TorusMesh.new()
		torus.inner_radius = float(spec["r_in"])
		torus.outer_radius = float(spec["r_out"])
		torus.rings = 36
		torus.ring_segments = 10
		band.mesh = torus
		band.material_override = cloud_band_mat
		band.position = Vector3(0.0, float(spec["y"]), 0.0)
		band.scale = Vector3(1.0, 0.18, 1.0)
		vista_root.add_child(band)

	# Distant floating sky-colosseum monuments & sunlit pillars for deep horizon parallax
	var distant_stone_mat := _make_stone_material(Color(0.78, 0.77, 0.75), 0.88)
	var monolith_count := 12
	for m in range(monolith_count):
		var angle := (float(m) / float(monolith_count)) * TAU + 0.22
		# Place distant monuments along the scenic backdrop & flanks in front of the +Z quarter-view camera
		if sin(angle) > 0.12:
			continue
		var dist := 38.0 + float((m * 11) % 30)
		var height := 14.0 + float((m * 7) % 18)
		var y_base := -14.0 + float((m * 5) % 9)
		var pos := Vector3(cos(angle) * dist, y_base + height * 0.5, sin(angle) * dist)

		var monolith := MeshInstance3D.new()
		monolith.name = "FloatingPillar_%02d" % m
		var col_mesh := CylinderMesh.new()
		col_mesh.top_radius = 1.6 + float(m % 3) * 0.55
		col_mesh.bottom_radius = 2.4 + float(m % 3) * 0.7
		col_mesh.height = height
		col_mesh.radial_segments = 10
		monolith.mesh = col_mesh
		monolith.material_override = distant_stone_mat
		monolith.position = pos
		vista_root.add_child(monolith)

		# Floating cap slab on alternating distant monuments
		if m % 2 == 0:
			var slab := MeshInstance3D.new()
			var slab_mesh := BoxMesh.new()
			slab_mesh.size = Vector3(6.2, 1.1, 4.4)
			slab.mesh = slab_mesh
			slab.material_override = distant_stone_mat
			slab.position = Vector3(pos.x, pos.y + height * 0.5 + 0.55, pos.z)
			slab.rotation = Vector3(0.0, -angle, 0.0)
			vista_root.add_child(slab)


func _make_stone_material(color: Color, rough: float, metal: float = 0.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = rough
	mat.metallic = metal
	return mat
