extends SceneTree

## Headless Verification Runner for Wave 2 Audio (CombatSFXEngine),
## Strict 2F Impact Frame Gate & Bullet-Time (GameFeelManager),
## Signature VFX (CombatVFXManager), HUD Badges/Recast/Callouts (CombatHUD),
## and MainArena Wave 2 Signal Wiring.

const CombatSFXEngineScript := preload("res://src/audio/combat_sfx_engine.gd")
const GameFeelManagerScript := preload("res://src/vfx/game_feel_manager.gd")
const CombatVFXManagerScript := preload("res://src/vfx/combat_vfx_manager.gd")
const CombatCameraScript := preload("res://src/camera/combat_camera.gd")
const CombatHUDScript := preload("res://src/ui/combat_hud.gd")

const REQUIRED_12_SFX := [
	"shanks_slash",
	"shanks_kamusari",
	"shanks_haki_wifi",
	"shanks_future_sight",
	"lee_martial_snap",
	"lee_sonic_ping",
	"lee_ward_hop",
	"lee_earth_slam",
	"lee_dragons_rage",
	"wall_bounce",
	"guard_clang",
	"tag_swap",
]

var passed: int = 0
var failed: int = 0


class MockWave2Fighter:
	extends Node3D

	signal hit_landed(attacker: Node3D, victim: Node3D, hit_info: Dictionary)
	signal skill_triggered(fighter: Node3D, slot_index: int, skill: Variant)
	signal projectile_spawned(owner_fighter: Node3D, info: Dictionary)
	signal swap_completed(fighter: Node3D, new_roster_id: String)
	signal ko_triggered(fighter: Node3D)
	signal future_sight_triggered(fighter: Node3D)
	signal ward_spawned(fighter: Node3D, ward_pos: Vector3)
	signal wall_bounce_triggered(victim: Node3D, hit_pos: Vector3, wall_normal: Vector3)

	var hp: float = 860.0
	var max_hp: float = 1000.0
	var facing_dir: Vector3 = Vector3.RIGHT
	var skill_cooldowns: Array[float] = [4.0, 0.0, 5.0, 0.0]
	var skill_max_cooldowns: Array[float] = [9.0, 10.5, 9.5, 14.0]
	var combo_count: int = 3
	var charge_ratio: float = 0.0
	var flurry_stacks: int = 2
	var q_mark_timer: float = 2.4
	var e_mark_timer: float = 1.8
	var observation_evade_timer: float = 0.0
	var profile: Dictionary = {
		"roster_id": "lee_sin",
		"display_name": "리신",
		"title": "눈 먼 수도승",
		"accent_color": Color(0.961, 0.651, 0.137),
	}


func _initialize() -> void:
	await _run_all()
	Engine.time_scale = 1.0
	print("AUDIO_VFX_RESULTS: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)


func _run_all() -> void:
	await process_frame
	var tests := [
		"test_combat_sfx_engine_12_core_wavs",
		"test_game_feel_strict_2f_gate_and_bullet_time",
		"test_combat_vfx_new_signatures",
		"test_hud_flurry_recast_and_callouts",
		"test_main_arena_sfx_and_wave2_signal_wiring",
	]
	for t_name in tests:
		var ok = await call(t_name)
		if ok != true:
			failed += 1
			push_error("FAIL %s: aborted before returning true" % t_name)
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


func _pcm_peak_range(wav: AudioStreamWAV, start_sample: int, end_sample: int) -> float:
	var data := wav.data
	var total_samples := data.size() / 2
	var s0 := clampi(start_sample, 0, total_samples)
	var s1 := clampi(end_sample, s0, total_samples)
	var peak := 0.0
	for i in range(s0, s1):
		var v := absf(float(data.decode_s16(i * 2)) / 32768.0)
		if v > peak:
			peak = v
	return peak


func test_combat_sfx_engine_12_core_wavs() -> bool:
	var sfx := CombatSFXEngineScript.new() as Node
	root.add_child(sfx)
	await process_frame

	for sfx_id in REQUIRED_12_SFX:
		assert_true(bool(sfx.call("has_sfx", sfx_id)), "CombatSFXEngine defines '%s'" % sfx_id)
		var wav := sfx.call("get_sfx_stream", sfx_id) as AudioStreamWAV
		assert_true(wav != null, "SFX '%s' returns AudioStreamWAV" % sfx_id)
		if wav == null:
			continue
		assert_eq(wav.mix_rate, 22050, "SFX '%s' mix_rate == 22050" % sfx_id)
		assert_eq(wav.format, AudioStreamWAV.FORMAT_16_BITS, "SFX '%s' format == 16-bit PCM" % sfx_id)
		assert_true(wav.data.size() > 1000, "SFX '%s' PCM buffer non-empty (%d bytes)" % [sfx_id, wav.data.size()])
		var peak := _pcm_peak_range(wav, 0, wav.data.size() / 2)
		assert_true(peak > 0.20, "SFX '%s' has audible peak (%.3f)" % [sfx_id, peak])
		assert_true(bool(sfx.call("play_sfx", sfx_id, 0.06)), "SFX '%s' plays headless without crash" % sfx_id)

	# Verify Kamusari 60ms pre-impact silence ducking -> post-60ms explosion
	var kamusari_wav := sfx.call("get_sfx_stream", "shanks_kamusari") as AudioStreamWAV
	if kamusari_wav != null:
		var pre_60ms_peak := _pcm_peak_range(kamusari_wav, 0, int(0.055 * 22050))
		var post_60ms_peak := _pcm_peak_range(kamusari_wav, int(0.062 * 22050), kamusari_wav.data.size() / 2)
		assert_true(pre_60ms_peak < 0.08, "Kamusari first 60ms is near-silent vacuum (peak=%.3f)" % pre_60ms_peak)
		assert_true(post_60ms_peak > 0.55, "Kamusari post-60ms explodes loudly (peak=%.3f)" % post_60ms_peak)

	# Verify hit/skill routing + bullet-time filter toggle + reset
	assert_eq(str(sfx.call("play_for_hit", {"move_id": "shanks_d1", "guarded": false}, "shanks")), "shanks_slash", "play_for_hit routes Shanks normal -> shanks_slash")
	assert_eq(str(sfx.call("play_for_hit", {"move_id": "lee_d1", "guarded": false}, "lee_sin")), "lee_martial_snap", "play_for_hit routes Lee normal -> lee_martial_snap")
	assert_eq(str(sfx.call("play_for_hit", {"move_id": "lee_d1", "guarded": true}, "lee_sin")), "guard_clang", "play_for_hit routes guarded -> guard_clang")
	assert_eq(str(sfx.call("play_for_skill", "shanks_e_conqueror", "shanks")), "shanks_haki_wifi", "play_for_skill routes Shanks E -> shanks_haki_wifi")
	assert_eq(str(sfx.call("play_for_skill", "lee_w_safeguard", "lee_sin")), "lee_ward_hop", "play_for_skill routes Lee W -> lee_ward_hop")

	sfx.call("set_bullet_time_filter", true)
	assert_eq(bool(sfx.call("is_bullet_time_filter_active")), true, "bullet-time filter state sets true")
	sfx.call("reset")
	assert_eq(bool(sfx.call("is_bullet_time_filter_active")), false, "reset clears bullet-time filter")

	sfx.queue_free()
	await process_frame
	return true


func test_game_feel_strict_2f_gate_and_bullet_time() -> bool:
	var cam := CombatCameraScript.new() as Camera3D
	var gf := GameFeelManagerScript.new() as Node
	root.add_child(cam)
	root.add_child(gf)
	gf.call("bind_camera", cam)
	await process_frame

	# 1. Normal attacks & non-signature skills MUST NEVER trigger 2F impact frame
	var blocked_hits := [
		{"move_id": "shanks_d1", "is_heavy": false, "reaction": "light_stun", "guarded": false},
		{"move_id": "shanks_d4", "is_heavy": true, "reaction": "knockdown", "vfx_tag": "shanks_conq_slash", "guarded": false},
		{"move_id": "lee_d4", "is_heavy": true, "reaction": "launch", "guarded": false},
		{"move_id": "lee_e_tempest", "behavior_tag": "lee_e_tempest", "is_heavy": true, "reaction": "bounce", "guarded": false},
		{"move_id": "shanks_r_red_hair_rush", "behavior_tag": "shanks_r_red_hair_rush", "is_heavy": true, "reaction": "launch", "guarded": false},
		{"move_id": "shanks_q_kamusari", "guarded": true, "guard_broken": false},
		{"move_id": "shanks_charge", "guarded": false, "guard_broken": false, "charge_ratio": 0.4},
	]
	for hit in blocked_hits:
		gf.call("reset")
		gf.call("on_hit_landed", hit, Vector3(-1.5, 0.0, 0.0), Vector3(1.5, 0.0, 0.0))
		assert_eq(
			bool(gf.call("is_impact_frame_active")),
			false,
			"2F gate blocks non-eligible hit '%s' (guarded=%s)" % [str(hit.get("move_id")), str(hit.get("guarded"))]
		)

	# 2. Exactly the 4 §3.1 signature moves trigger 2F impact frame with dedicated per-move tints
	var allowed_cases := [
		{"move_id": "shanks_q_kamusari", "guarded": false, "expected_key": "shanks_q_kamusari", "expected_r": 1.0},
		{"move_id": "shanks_e_conqueror", "guarded": true, "guard_broken": true, "expected_key": "shanks_e_conqueror", "expected_r": 0.902},
		{"move_id": "shanks_charge", "guarded": false, "charge_ratio": 1.0, "expected_key": "shanks_charge", "expected_r": 0.784},
		{"move_id": "lee_r_dragons_rage", "guarded": false, "expected_key": "lee_r_dragons_rage", "expected_r": 1.0},
	]
	for c in allowed_cases:
		gf.call("reset")
		gf.call("on_hit_landed", c, Vector3(-1.5, 0.0, 0.0), Vector3(1.5, 0.0, 0.0))
		assert_eq(bool(gf.call("is_impact_frame_active")), true, "2F gate allows signature '%s'" % c["expected_key"])
		assert_eq(str(gf.call("get_last_impact_move_key")), c["expected_key"], "impact move key matches '%s'" % c["expected_key"])
		var accent: Color = gf.call("get_last_impact_accent")
		assert_approx(accent.r, float(c["expected_r"]), 0.02, "signature '%s' uses dedicated tint" % c["expected_key"])
		for _f in range(6):
			gf.call("step_realtime", 0.04)
		assert_eq(bool(gf.call("is_impact_frame_active")), false, "2F impact clears cleanly for '%s'" % c["expected_key"])
		assert_approx(Engine.time_scale, 1.0, 0.0001, "time_scale == 1.0 after '%s'" % c["expected_key"])

	# 3. Wall bounce feel: 90ms hitstop, NO impact frame inversion, clean recovery
	gf.call("reset")
	gf.call("trigger_wall_bounce_feel", Vector3(13.0, 1.0, 0.0), Vector3.LEFT)
	assert_eq(bool(gf.call("is_hitstop_active")), true, "wall bounce activates 90ms hitstop")
	assert_eq(bool(gf.call("is_impact_frame_active")), false, "wall bounce does NOT trigger B&W impact frame")
	gf.call("step_realtime", 0.12)
	assert_approx(Engine.time_scale, 1.0, 0.0001, "wall bounce recovers Engine.time_scale to 1.0")

	# 4. Future Sight Bullet Time + overlapping hitstop -> guaranteed real-time recovery to 1.0
	gf.call("reset")
	var bt_events := {"started": 0, "ended": 0}
	gf.connect("bullet_time_started", func(_d, _s): bt_events["started"] += 1)
	gf.connect("bullet_time_ended", func(): bt_events["ended"] += 1)

	gf.call("trigger_future_sight_bullet_time", 0.35, 0.22)
	assert_eq(bool(gf.call("is_bullet_time_active")), true, "bullet time activates")
	assert_approx(Engine.time_scale, 0.22, 0.005, "Engine.time_scale slows to 0.22 during Future Sight")
	assert_eq(bt_events["started"], 1, "bullet_time_started emitted")

	# Overlap a shorter 0.10s hitstop inside bullet time
	gf.call("trigger_hitstop", 0.10, 0.04)
	assert_approx(Engine.time_scale, 0.04, 0.005, "overlapping hitstop takes lower time_scale (0.04)")
	gf.call("step_realtime", 0.12)
	assert_eq(bool(gf.call("is_hitstop_active")), false, "overlapping hitstop ends first")
	assert_eq(bool(gf.call("is_bullet_time_active")), true, "bullet time remains active after short hitstop")
	assert_approx(Engine.time_scale, 0.22, 0.005, "time_scale restores to bullet_time 0.22 while still active")

	# Finish remaining bullet time via real_dt
	for _s in range(6):
		gf.call("step_realtime", 0.05)
	assert_eq(bool(gf.call("is_bullet_time_active")), false, "bullet time ends cleanly after 0.35s real_dt")
	assert_eq(bt_events["ended"], 1, "bullet_time_ended emitted")
	assert_approx(Engine.time_scale, 1.0, 0.0001, "Engine.time_scale fully restored to 1.0 (zero lock)")

	gf.queue_free()
	cam.queue_free()
	await process_frame
	return true


func test_combat_vfx_new_signatures() -> bool:
	var vfx := CombatVFXManagerScript.new() as Node3D
	root.add_child(vfx)
	await process_frame

	var n_crack := vfx.call("spawn_haki_ground_crack", Vector3(0.0, 0.0, 0.0), 5.2, 3.5) as Node3D
	var n_ward := vfx.call("spawn_spirit_ward_pillar", Vector3(2.2, 0.0, 0.0)) as Node3D
	var n_after := vfx.call("spawn_future_sight_afterimage", Vector3(-2.0, 0.0, 0.0), Vector3.RIGHT) as Node3D
	var n_wall := vfx.call("spawn_wall_bounce_burst", Vector3(13.0, 1.0, 0.0), Vector3.LEFT) as Node3D
	var n_mark := vfx.call("spawn_sonic_mark_ring", Vector3(3.0, 1.15, 0.0)) as Node3D

	assert_true(n_crack != null and n_crack.get_child_count() >= 10, "spawn_haki_ground_crack creates radial fissures & shards")
	assert_true(n_ward != null and n_ward.get_child_count() >= 3, "spawn_spirit_ward_pillar creates pillar, crystal & base seal")
	assert_true(n_after != null and n_after.get_child_count() >= 2, "spawn_future_sight_afterimage creates mirage & crimson eye glint")
	assert_true(n_wall != null and n_wall.get_child_count() >= 10, "spawn_wall_bounce_burst creates oriented ring & rock shards")
	assert_true(n_mark != null and n_mark.get_child_count() >= 3, "spawn_sonic_mark_ring creates dual rotating rings & orbital pips")
	assert_true(int(vfx.call("get_active_vfx_count")) >= 5, "all 5 new signature VFX tracked in active list")

	# Step past longest duration (3.5s) and verify clean zero auto-cleanup
	for _i in range(42):
		vfx.call("step_vfx", 0.1)
	await process_frame
	assert_eq(int(vfx.call("get_active_vfx_count")), 0, "all 5 new signature VFX auto-clean cleanly to 0")

	vfx.queue_free()
	await process_frame
	return true


func test_hud_flurry_recast_and_callouts() -> bool:
	var hud := CombatHUDScript.new() as CanvasLayer
	var f1 := MockWave2Fighter.new()
	var f2 := MockWave2Fighter.new()
	f2.flurry_stacks = 0
	f2.q_mark_timer = 0.0
	f2.e_mark_timer = 0.0
	f2.profile = {
		"roster_id": "shanks",
		"display_name": "샹크스",
		"title": "붉은 머리",
		"accent_color": Color(0.902, 0.098, 0.180),
	}

	root.add_child(f1)
	root.add_child(f2)
	root.add_child(hud)
	await process_frame

	hud.call("bind_fighters", f1, f2)
	hud.call("refresh_from_fighters", 0.016)

	assert_eq(bool(hud.call("is_flurry_badge_visible", true)), true, "HUD displays Lee Sin Flurry stack badge")
	assert_eq(str(hud.call("get_flurry_badge_text", true)), "질풍격 ×2", "HUD Flurry badge reads '질풍격 ×2'")
	assert_eq(bool(hud.call("is_skill_recast_highlighted", 0)), true, "HUD highlights Q2 recast when q_mark_timer > 0")
	assert_eq(bool(hud.call("is_skill_recast_highlighted", 2)), true, "HUD highlights E2 recast when e_mark_timer > 0")

	# Clear marks & stacks -> badges and highlights turn off cleanly
	f1.flurry_stacks = 0
	f1.q_mark_timer = 0.0
	f1.e_mark_timer = 0.0
	hud.call("refresh_from_fighters", 0.016)
	assert_eq(bool(hud.call("is_flurry_badge_visible", true)), false, "Flurry badge hides when stacks == 0")
	assert_eq(bool(hud.call("is_skill_recast_highlighted", 0)), false, "Q2 recast highlight clears when mark expires")
	assert_eq(bool(hud.call("is_skill_recast_highlighted", 2)), false, "E2 recast highlight clears when mark expires")

	# Test all 4 required central callout banners
	for pair in [
		["future_sight", "견문색"],
		["conqueror_haki", "패왕색"],
		["wall_bounce", "벽꽝"],
		["tag_combo", "태그 콤보"],
	]:
		hud.call("show_callout", pair[0])
		assert_eq(bool(hud.call("is_banner_visible")), true, "callout '%s' shows banner" % pair[0])
		assert_true(str(hud.call("get_banner_text")).contains(pair[1]), "callout '%s' text contains '%s'" % [pair[0], pair[1]])

	hud.queue_free()
	f1.queue_free()
	f2.queue_free()
	await process_frame
	return true


func test_main_arena_sfx_and_wave2_signal_wiring() -> bool:
	var packed := load("res://scenes/MainArena.tscn") as PackedScene
	assert_true(packed != null, "MainArena.tscn loads")
	if packed == null:
		return true

	var arena := packed.instantiate()
	root.add_child(arena)
	await process_frame
	await process_frame

	var sfx = arena.get("sfx_engine")
	var gf = arena.get("game_feel")
	var vfx = arena.get("vfx_manager")
	var hud = arena.get("combat_hud")
	assert_true(sfx != null, "MainArena mounts CombatSFXEngine")
	assert_true(gf != null and vfx != null and hud != null, "MainArena mounts GameFeel, VFX, and HUD")

	# Attach a mock Wave 2 fighter and verify safe signal wiring for future_sight, ward, and wall_bounce
	var mock := MockWave2Fighter.new()
	arena.add_child(mock)
	mock.global_position = Vector3(-2.0, 0.0, 0.0)
	arena.call("connect_fighter_signals", mock)

	# 1. future_sight_triggered -> bullet time + afterimage + banner
	mock.emit_signal("future_sight_triggered", mock)
	assert_eq(bool(gf.call("is_bullet_time_active")), true, "MainArena future_sight_triggered activates bullet time")
	assert_true(int(vfx.call("get_active_vfx_count")) >= 1, "MainArena future_sight_triggered spawns afterimage VFX")
	assert_true(str(hud.call("get_banner_text")).contains("견문색"), "MainArena future_sight_triggered displays Future Sight callout")

	# 2. ward_spawned -> Spirit Ward pillar + banner
	arena.call("reset_arena")
	mock.emit_signal("ward_spawned", mock, Vector3(2.4, 0.0, 0.0))
	assert_true(int(vfx.call("get_active_vfx_count")) >= 1, "MainArena ward_spawned spawns Spirit Ward pillar VFX")
	assert_true(str(hud.call("get_banner_text")).contains("영혼 와드"), "MainArena ward_spawned displays Spirit Ward callout")

	# 3. wall_bounce_triggered -> 90ms hitstop (NO impact frame) + rock burst + banner
	arena.call("reset_arena")
	mock.emit_signal("wall_bounce_triggered", mock, Vector3(13.2, 1.0, 0.0), Vector3.LEFT)
	assert_eq(bool(gf.call("is_hitstop_active")), true, "MainArena wall_bounce_triggered activates hitstop")
	assert_eq(bool(gf.call("is_impact_frame_active")), false, "MainArena wall_bounce_triggered skips B&W impact frame")
	assert_true(int(vfx.call("get_active_vfx_count")) >= 1, "MainArena wall_bounce_triggered spawns rock shatter burst")
	assert_true(str(hud.call("get_banner_text")).contains("벽꽝"), "MainArena wall_bounce_triggered displays Wall Bounce callout")

	# 4. swap_completed -> hit_landed within tag window triggers Tag Combo callout
	arena.call("reset_arena")
	arena.set("p1_fighter", mock)
	mock.emit_signal("swap_completed", mock, "shanks")
	mock.emit_signal("hit_landed", mock, arena.get("p2_fighter"), {
		"move_id": "shanks_d1",
		"guarded": false,
		"guard_broken": false,
		"just_guarded": false,
		"combo_count": 3,
		"reaction": "light_stun",
	})
	assert_true(str(hud.call("get_banner_text")).contains("태그 콤보"), "MainArena swap + follow-up hit triggers Tag Combo callout")

	arena.call("reset_arena")
	assert_approx(Engine.time_scale, 1.0, 0.0001, "MainArena reset_arena guarantees Engine.time_scale == 1.0")
	assert_eq(int(vfx.call("get_active_vfx_count")), 0, "MainArena reset_arena clears all VFX")

	arena.queue_free()
	await process_frame
	await process_frame
	return true
