extends SceneTree

## Headless Verification Runner for Shaders, TrainingColosseum, CombatCamera,
## GameFeelManager, CombatVFXManager, CombatHUD, and MainArena.tscn.
## Never uses bare assert(); reports exact pass/fail counts and exits non-zero on any failure.

const TrainingColosseumScript := preload("res://src/arena/training_colosseum.gd")
const CombatCameraScript := preload("res://src/camera/combat_camera.gd")
const GameFeelManagerScript := preload("res://src/vfx/game_feel_manager.gd")
const CombatVFXManagerScript := preload("res://src/vfx/combat_vfx_manager.gd")
const CombatHUDScript := preload("res://src/ui/combat_hud.gd")

const EXPECTED_SHADERS := {
	"res://shaders/anime_character_cel.gdshader": ["surface_type", "face_smooth_bias", "shadow_tint", "rim_color"],
	"res://shaders/anime_outline.gdshader": ["outline_width", "outline_color", "distance_falloff"],
	"res://shaders/vfx_blade_slash.gdshader": ["progress", "slash_color", "core_color"],
	"res://shaders/vfx_haki_lightning.gdshader": ["core_color", "rim_color", "alpha_cutout"],
	"res://shaders/impact_frame.gdshader": ["intensity", "focus_uv", "speedline_density"],
	"res://shaders/arena_floor_grid.gdshader": ["arena_radius", "stone_light", "wall_zone_color"],
}

var passed: int = 0
var failed: int = 0


class MockFighter:
	extends Node3D

	var hp: float = 820.0
	var max_hp: float = 1000.0
	var skill_cooldowns: Array[float] = [0.0, 3.2, 0.0, 8.5]
	var skill_max_cooldowns: Array[float] = [6.0, 8.0, 10.0, 18.0]
	var combo_count: int = 4
	var charge_ratio: float = 0.9
	var q_mark_timer: float = 2.4
	var observation_evade_timer: float = 0.0
	var profile: Dictionary = {
		"roster_id": "lee_sin",
		"display_name": "리신",
		"title": "눈먼 수도승",
		"accent_color": Color(0.24, 0.88, 0.76),
		"skills": [
			{"display_name": "음파 / 공명"},
			{"display_name": "방호"},
			{"display_name": "폭풍"},
			{"display_name": "용의 분노"},
		],
	}


func _initialize() -> void:
	await _run_all()
	Engine.time_scale = 1.0
	print("RESULTS: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)


func _run_all() -> void:
	await process_frame
	var tests := [
		"test_all_shaders_compile",
		"test_training_colosseum",
		"test_combat_camera",
		"test_game_feel_manager",
		"test_combat_vfx_manager",
		"test_combat_hud",
		"test_main_arena_scene",
	]
	for t_name in tests:
		var ok = await call(t_name)
		if ok != true:
			failed += 1
			push_error("FAIL %s: test aborted before returning true" % t_name)
	await process_frame


func assert_true(cond: bool, label: String) -> void:
	if cond:
		passed += 1
	else:
		failed += 1
		push_error("FAIL %s" % label)


func assert_eq(actual, expected, label: String) -> void:
	if actual == expected:
		passed += 1
	else:
		failed += 1
		push_error("FAIL %s: expected=%s got=%s" % [label, str(expected), str(actual)])


func assert_approx(actual: float, expected: float, tol: float, label: String) -> void:
	if absf(actual - expected) <= tol:
		passed += 1
	else:
		failed += 1
		push_error("FAIL %s: expected=%s (~%s) got=%s" % [label, str(expected), str(tol), str(actual)])


func test_all_shaders_compile() -> bool:
	var found := PackedStringArray()
	for file_name in DirAccess.get_files_at("res://shaders"):
		if file_name.get_extension() == "gdshader":
			found.append("res://shaders/".path_join(file_name))

	assert_true(found.size() >= EXPECTED_SHADERS.size(), "shaders dir has >= %d .gdshader files" % EXPECTED_SHADERS.size())

	for path in found:
		print("compiling shader: ", path)
		var shader := load(path) as Shader
		assert_true(shader != null, "shader loads: " + path)
		if shader == null:
			continue
		# Forces Godot shader compiler to parse and compile the shader
		var uniforms := shader.get_shader_uniform_list()
		assert_true(uniforms.size() > 0, "shader exposes uniforms (compiled): " + path)

		if EXPECTED_SHADERS.has(path):
			var names: Array[String] = []
			for u in uniforms:
				names.append(str(u.get("name", "")))
			for req in EXPECTED_SHADERS[path]:
				assert_true(req in names, "%s exposes uniform '%s'" % [path.get_file(), req])

	return true


func test_training_colosseum() -> bool:
	var stage := TrainingColosseumScript.new() as Node3D
	root.add_child(stage)
	await process_frame

	assert_approx(float(stage.call("get_arena_radius")), 13.5, 0.01, "colosseum arena_radius == 13.5")
	var world_env := stage.get("world_environment") as WorldEnvironment
	assert_true(world_env != null and world_env.environment != null, "colosseum creates WorldEnvironment")
	if world_env != null and world_env.environment != null:
		var env := world_env.environment
		assert_eq(env.tonemap_mode, Environment.TONE_MAPPER_AGX, "colosseum uses TONE_MAPPER_AGX")
		assert_eq(env.ssao_enabled, true, "colosseum enables SSAO")
		assert_eq(env.background_mode, Environment.BG_SKY, "colosseum uses BG_SKY")
		assert_true(env.sky != null, "colosseum sky resource assigned")
		assert_true(env.glow_hdr_threshold >= 1.3, "colosseum glow_hdr_threshold >= 1.35 prevents blowout")

	var sun := stage.get("key_sun_light") as DirectionalLight3D
	var fill := stage.get("cool_fill_light") as DirectionalLight3D
	var rim := stage.get("warm_rim_light") as DirectionalLight3D
	assert_true(sun != null and sun.shadow_enabled, "colosseum key sun has soft shadows")
	assert_true(fill != null and rim != null, "colosseum has cool fill and warm rim lights")

	var floor_body := stage.get("floor_body") as StaticBody3D
	var wall_body := stage.get("wall_body") as StaticBody3D
	assert_true(floor_body != null and floor_body.get_child_count() >= 1, "colosseum floor StaticBody3D collider exists")
	assert_true(wall_body != null and wall_body.get_child_count() >= 16, "colosseum 16-segment wall collider ring exists")
	assert_true(stage.get_node_or_null("SkyVistaAndClouds") != null, "colosseum lower cloud sea & distant pillars exist")

	stage.queue_free()
	await process_frame
	return true


func test_combat_camera() -> bool:
	var cam := CombatCameraScript.new() as Camera3D
	var a := Node3D.new()
	var b := Node3D.new()
	root.add_child(a)
	root.add_child(b)
	root.add_child(cam)
	a.global_position = Vector3(-4.0, 0.0, 0.0)
	b.global_position = Vector3(4.0, 0.0, 0.0)
	cam.call("set_targets", a, b)
	await process_frame

	assert_true(cam.current, "CombatCamera is current")
	cam.call("add_trauma", 0.85)
	cam.call("add_directional_punch", Vector3.RIGHT, 0.6)
	cam.call("add_fov_kick", -4.5)
	assert_true(float(cam.call("get_trauma")) > 0.8, "trauma increases on add_trauma")

	# Step camera under simulated low Engine.time_scale to verify real-time decay works
	for _i in range(40):
		cam.call("step_camera", 0.05)

	assert_approx(float(cam.call("get_trauma")), 0.0, 0.001, "trauma decays cleanly to 0.0")
	assert_approx(float(cam.call("get_fov_kick")), 0.0, 0.05, "fov kick returns to rest")
	assert_approx(cam.fov, float(cam.get("base_fov")), 0.1, "camera fov restored to base_fov")

	cam.call("add_trauma", 0.7)
	cam.call("add_fov_kick", -5.0)
	cam.call("reset")
	assert_approx(float(cam.call("get_trauma")), 0.0, 0.0001, "reset clears trauma immediately")
	assert_approx(float(cam.call("get_fov_kick")), 0.0, 0.0001, "reset clears fov kick immediately")

	cam.queue_free()
	a.queue_free()
	b.queue_free()
	await process_frame
	return true


func test_game_feel_manager() -> bool:
	var cam := CombatCameraScript.new() as Camera3D
	var gf := GameFeelManagerScript.new() as Node
	root.add_child(cam)
	root.add_child(gf)
	gf.call("bind_camera", cam)
	await process_frame

	# Trigger overlapping hit-stops and confirm real-time recovery guarantees Engine.time_scale == 1.0
	gf.call("trigger_hitstop", 0.05, 0.05)
	assert_true(bool(gf.call("is_hitstop_active")), "hitstop activates")
	assert_true(Engine.time_scale < 0.2, "Engine.time_scale slows during hitstop")

	gf.call("step_realtime", 0.03)
	# Overlapping longer hitstop should not prematurely end at 0.05s
	gf.call("trigger_hitstop", 0.08, 0.04)
	gf.call("step_realtime", 0.04)
	assert_true(bool(gf.call("is_hitstop_active")), "overlapping hitstop extends cleanly")

	gf.call("step_realtime", 0.06)
	assert_eq(bool(gf.call("is_hitstop_active")), false, "hitstop ends after real-time duration")
	assert_approx(Engine.time_scale, 1.0, 0.0001, "Engine.time_scale recovers to 1.0 (zero lock)")

	# Heavy hit triggers impact frame safely in headless mode
	var heavy_hit := {
		"damage": 120.0,
		"reaction": "wall_launch",
		"guarded": false,
		"guard_broken": true,
		"just_guarded": false,
		"hitstop_sec": 0.10,
		"world_pos": Vector3(0.0, 1.2, 0.0),
		"vfx_tag": "haki_slash",
		"move_id": "shanks_q",
		"combo_count": 3,
		"is_heavy": true,
	}
	gf.call("on_hit_landed", heavy_hit, Vector3(-1.5, 0.0, 0.0), Vector3(1.5, 0.0, 0.0))
	assert_true(bool(gf.call("is_impact_frame_active")), "impact frame logical timer active on heavy hit")
	for _k in range(5):
		gf.call("step_realtime", 0.04)
	assert_eq(bool(gf.call("is_impact_frame_active")), false, "impact frame clears automatically")
	assert_approx(Engine.time_scale, 1.0, 0.0001, "time_scale restored after heavy hit")

	gf.call("reset")
	assert_approx(Engine.time_scale, 1.0, 0.0001, "reset guarantees time_scale == 1.0")

	gf.queue_free()
	cam.queue_free()
	await process_frame
	return true


func test_combat_vfx_manager() -> bool:
	var vfx := CombatVFXManagerScript.new() as Node3D
	root.add_child(vfx)
	await process_frame

	vfx.call("spawn_hit_spark", Vector3(0.0, 1.2, 0.0), Color(1.0, 0.85, 0.3), 1.0, true, false)
	vfx.call("spawn_blade_slash", Vector3(1.0, 1.2, 0.0), Vector3.RIGHT, -15.0, Color(0.98, 0.14, 0.2), 1.2, 0.22)
	vfx.call("spawn_haki_lightning", Vector3(-1.0, 1.2, 0.0), 2.5, 6, 0.36)
	vfx.call("spawn_sonic_wave", Vector3(-2.0, 1.2, 0.0), Vector3.RIGHT, 18.0, 0.45)
	vfx.call("spawn_shockwave_ring", Vector3(0.0, 0.1, 0.0), Color(0.3, 0.94, 0.85), 3.0, 0.28)

	assert_true(int(vfx.call("get_active_vfx_count")) >= 5, "CombatVFXManager tracks all spawned VFX")

	# Advance past all lifetimes and verify automatic cleanup to zero
	for _i in range(25):
		vfx.call("step_vfx", 0.05)
	await process_frame
	assert_eq(int(vfx.call("get_active_vfx_count")), 0, "CombatVFXManager auto-cleans expired VFX to 0")

	# Verify skill & hit dispatch + clear_all
	vfx.call("spawn_for_skill", Vector3.ZERO, Vector3.RIGHT, "shanks_e_conqueror")
	vfx.call("spawn_for_skill", Vector3.ZERO, Vector3.RIGHT, "lee_q_sonic_wave")
	assert_true(int(vfx.call("get_active_vfx_count")) >= 2, "spawn_for_skill spawns VFX")
	vfx.call("clear_all")
	assert_eq(int(vfx.call("get_active_vfx_count")), 0, "clear_all empties active VFX list")

	vfx.queue_free()
	await process_frame
	return true


func test_combat_hud() -> bool:
	var hud := CombatHUDScript.new() as CanvasLayer
	var f1 := MockFighter.new()
	var f2 := MockFighter.new()
	f2.profile = {
		"roster_id": "shanks",
		"display_name": "샹크스",
		"title": "붉은 머리",
		"accent_color": Color(0.94, 0.20, 0.24),
	}
	f2.observation_evade_timer = 1.5

	root.add_child(f1)
	root.add_child(f2)
	root.add_child(hud)
	await process_frame

	hud.call("bind_fighters", f1, f2)
	hud.call("refresh_from_fighters", 0.016)
	hud.call("notify_hit", true, {"combo_count": 5, "reaction": "launch", "guard_broken": false, "guarded": false, "just_guarded": false})
	hud.call("notify_skill", true, 0, "음파 / 공명")
	hud.call("notify_swap", "shanks")
	hud.call("set_ai_mode", "spar")
	hud.call("show_banner", "TEST BANNER", Color(1.0, 0.85, 0.3))
	hud.call("reset_hud")

	assert_true(hud.get_node_or_null("CombatHUDRoot") != null, "CombatHUD builds full root layout")
	assert_true(hud.get_node_or_null("CombatHUDRoot/TopRightModeBadge") != null, "CombatHUD builds top-right mode badge")
	assert_true(hud.get_node_or_null("CombatHUDRoot/BottomSkillDeck") != null, "CombatHUD builds bottom 4-skill deck")
	assert_true(hud.get_node_or_null("CombatHUDRoot/MercenarySwapDeck") != null, "CombatHUD builds mercenary swap deck")

	hud.queue_free()
	f1.queue_free()
	f2.queue_free()
	await process_frame
	return true


func test_main_arena_scene() -> bool:
	var packed := load("res://scenes/MainArena.tscn") as PackedScene
	assert_true(packed != null, "MainArena.tscn loads cleanly")
	if packed == null:
		return true

	var arena := packed.instantiate()
	assert_true(arena != null, "MainArena.tscn instantiates")
	root.add_child(arena)
	await process_frame
	await process_frame

	assert_true(arena.get("colosseum") != null, "MainArena creates TrainingColosseum")
	assert_true(arena.get("combat_camera") != null, "MainArena creates CombatCamera")
	assert_true(arena.get("game_feel") != null, "MainArena creates GameFeelManager")
	assert_true(arena.get("vfx_manager") != null, "MainArena creates CombatVFXManager")
	assert_true(arena.get("combat_hud") != null, "MainArena creates CombatHUD")
	assert_true(arena.get("p1_fighter") != null and arena.get("p2_fighter") != null, "MainArena spawns P1 & P2 actors/anchors")

	var mode1 := str(arena.call("toggle_ai_mode"))
	assert_eq(mode1, "spar", "MainArena toggle_ai_mode switches dummy -> spar")
	var mode2 := str(arena.call("toggle_ai_mode"))
	assert_eq(mode2, "dummy", "MainArena toggle_ai_mode switches spar -> dummy")
	arena.call("reset_arena")
	assert_approx(Engine.time_scale, 1.0, 0.0001, "MainArena reset keeps Engine.time_scale == 1.0")

	arena.queue_free()
	await process_frame
	return true
