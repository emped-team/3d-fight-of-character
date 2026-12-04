extends SceneTree

## Headless Combat Core & Lore Authenticity QA Suite (Wave 2: Lee Sin vs Shanks).
## Strictly zero bare assert(); prints pass/fail summary and exits non-zero on failure.

const DT := 0.02

var passed: int = 0
var failed: int = 0


func _initialize() -> void:
	await _run_all()
	Engine.time_scale = 1.0
	print("COMBAT_CORE_RESULTS: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)


func _run_all() -> void:
	await process_frame
	var suite := [
		"test_profiles_and_lore_stats",
		"test_ground_4hit_combo_and_double_tap_dash",
		"test_hold_d_guard_break_and_impact_frame",
		"test_just_guard_counter",
		"test_lee_sin_flurry_passive_speed_and_cdr",
		"test_lee_sin_q1_r_mark_persistence_and_q2_execute",
		"test_lee_sin_q2_w_midflight_cancel",
		"test_lee_sin_w_insec_behind_and_r_wall_bounce",
		"test_lee_sin_e1_tempest_to_e2_cripple",
		"test_shanks_w_observation_from_guard_and_counter",
		"test_shanks_e_wifi_haki_q_kamusari_and_r_rush",
		"test_otg_one_hit_limit_and_ukemi_landing_tech",
		"test_ips_scaling_and_infinite_prevention",
		"test_dream_match_tag_combo_1_shanks_to_leesin",
		"test_dream_match_tag_combo_2_leesin_to_shanks",
		"test_lost_saga_chords_and_spar_ai",
	]
	for t_name in suite:
		var ok = await call(t_name)
		if ok != true:
			failed += 1
			push_error("FAIL %s: aborted early" % t_name)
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


func _make_pair(p1_id: String, p2_id: String, p1_pos: Vector3 = Vector3(-1.0, 0.0, 0.0), p2_pos: Vector3 = Vector3(0.8, 0.0, 0.0)) -> Array[FighterController]:
	var f1 := FighterController.new()
	f1.fighter_id = "p1"
	f1.team_id = 0
	f1.is_player_controlled = true
	f1.arena_radius = 13.5
	root.add_child(f1)
	f1.load_fighter_profile(p1_id)

	var f2 := FighterController.new()
	f2.fighter_id = "p2"
	f2.team_id = 1
	f2.is_player_controlled = false
	f2.ai_mode = "dummy"
	f2.arena_radius = 13.5
	root.add_child(f2)
	f2.load_fighter_profile(p2_id)

	f1.set_opponent(f2)
	f2.set_opponent(f1)
	f1.reset_for_training(p1_pos, Vector3.RIGHT)
	f2.reset_for_training(p2_pos, Vector3.LEFT)
	return [f1, f2]


func _cleanup_pair(pair: Array[FighterController]) -> void:
	for f in pair:
		if is_instance_valid(f):
			f.queue_free()


func _step_both(pair: Array[FighterController], steps: int, a1: Dictionary = {}, a2: Dictionary = {}) -> void:
	for _i in range(steps):
		pair[0].step_simulated_input(DT, a1)
		pair[1].step_simulated_input(DT, a2)


func _tap_p1(pair: Array[FighterController], act: Dictionary, hold_steps: int = 1, wait_steps: int = 1) -> void:
	_step_both(pair, hold_steps, act, {})
	if wait_steps > 0:
		_step_both(pair, wait_steps, {}, {})


func test_profiles_and_lore_stats() -> bool:
	var ids := RosterCatalog.get_available_ids()
	assert_eq(ids.size(), 2, "RosterCatalog has 2 fighters")
	assert_true(ids.has("lee_sin") and ids.has("shanks"), "RosterCatalog exposes lee_sin & shanks")

	var lee := RosterCatalog.build_profile("lee_sin")
	var shanks := RosterCatalog.build_profile("shanks")
	assert_true(lee != null and shanks != null, "Both profiles build")
	assert_approx(lee.walk_speed, 6.0, 0.01, "Lee Sin walk_speed == 6.0")
	assert_approx(lee.dash_speed, 14.2, 0.01, "Lee Sin dash_speed == 14.2")
	assert_approx(shanks.walk_speed, 5.4, 0.01, "Shanks walk_speed == 5.4")
	assert_approx(shanks.dash_speed, 13.2, 0.01, "Shanks dash_speed == 13.2")

	assert_eq(lee.skills.size(), 4, "Lee Sin has 4 skills")
	assert_approx(lee.skills[0].cooldown_sec, 9.0, 0.01, "Lee Q cd 9.0")
	assert_approx(lee.skills[1].cooldown_sec, 10.5, 0.01, "Lee W cd 10.5")
	assert_approx(lee.skills[2].cooldown_sec, 9.5, 0.01, "Lee E cd 9.5")
	assert_approx(lee.skills[3].cooldown_sec, 14.0, 0.01, "Lee R cd 14.0")
	assert_eq(lee.skills[2].move.hits_downed_otg, true, "Lee E1 hits downed OTG")
	assert_eq(lee.skills[3].move.hit_reaction, "wall_launch", "Lee R wall_launch")

	assert_eq(shanks.skills.size(), 4, "Shanks has 4 skills")
	assert_approx(shanks.skills[0].cooldown_sec, 11.0, 0.01, "Shanks Q cd 11.0")
	assert_approx(shanks.skills[1].cooldown_sec, 13.0, 0.01, "Shanks W cd 13.0")
	assert_approx(shanks.skills[2].cooldown_sec, 15.0, 0.01, "Shanks E cd 15.0")
	assert_approx(shanks.skills[3].cooldown_sec, 12.5, 0.01, "Shanks R cd 12.5")
	assert_eq(shanks.skills[0].move.breaks_guard, true, "Shanks Q breaks_guard")
	assert_eq(shanks.skills[0].move.hits_downed_otg, true, "Shanks Q hits_downed_otg")
	assert_eq(shanks.skills[2].move.vfx_socket, "Chest_VFX", "Shanks E uses Chest_VFX (no sword swing)")

	var pair := _make_pair("shanks", "lee_sin")
	assert_eq(pair[0].left_arm_disabled, true, "Shanks left_arm_disabled == true")
	assert_eq(pair[1].left_arm_disabled, false, "Lee Sin left_arm_disabled == false")
	var hint := pair[0].get_visual_pose_hint()
	for req_key in ["state", "move_id", "anim_clip", "phase", "phase_t", "facing_dir", "velocity", "is_grounded", "charge_ratio", "weapon_kind", "vfx_socket", "left_arm_disabled", "flurry_stacks", "e_mark_ready", "q_mark_ready", "is_guarding", "observation_active"]:
		assert_true(hint.has(req_key), "pose_hint has '%s'" % req_key)
	_cleanup_pair(pair)
	return true


func test_ground_4hit_combo_and_double_tap_dash() -> bool:
	var pair := _make_pair("lee_sin", "shanks", Vector3(-1.2, 0.0, 0.0), Vector3(0.0, 0.0, 0.0))
	var hits: Array[Dictionary] = []
	pair[0].hit_landed.connect(func(_a, _v, info: Dictionary): hits.append(info))

	_tap_p1(pair, {"attack": true}, 1, 10)
	_tap_p1(pair, {"attack": true}, 1, 12)
	_tap_p1(pair, {"attack": true}, 1, 16)
	assert_eq(hits.size(), 3, "First 3 D taps land 3 hits")
	if hits.size() >= 3:
		assert_eq(str(hits[2]["reaction"]), "knee_drop", "Lee D3 triggers knee_drop")
	_tap_p1(pair, {"attack": true}, 1, 16)
	assert_eq(hits.size(), 4, "4th D tap completes 4-hit combo")
	if hits.size() >= 4:
		assert_eq(str(hits[3]["reaction"]), "launch", "Lee D4 triggers launch")
	assert_true(pair[1].global_position.y > 0.2, "Victim launched airborne after D4")

	# Double-tap <=0.26s dash + Dash D
	pair[0].reset_for_training(Vector3(-4.0, 0.0, 0.0), Vector3.RIGHT)
	pair[1].reset_for_training(Vector3(-1.8, 0.0, 0.0), Vector3.LEFT)
	_tap_p1(pair, {"move_right": true}, 1, 3)
	_step_both(pair, 3, {"move_right": true}, {})
	assert_eq(pair[0].current_state_name, "DASH", "Double-tap <=0.26s enters DASH")
	_step_both(pair, 1, {"move_right": true, "attack": true}, {})
	_step_both(pair, 12, {}, {})
	assert_true(pair[1].hp < 100.0, "Dash D connects from dash")

	_cleanup_pair(pair)
	return true


func test_hold_d_guard_break_and_impact_frame() -> bool:
	var pair := _make_pair("shanks", "lee_sin", Vector3(-1.0, 0.0, 0.0), Vector3(0.8, 0.0, 0.0))
	var hits: Array[Dictionary] = []
	pair[0].hit_landed.connect(func(_a, _v, info: Dictionary): hits.append(info))

	_step_both(pair, 10, {}, {"guard": true})
	assert_eq(pair[1].current_state_name, "GUARD", "P2 is in GUARD")

	_step_both(pair, 25, {"attack": true}, {"guard": true})
	_step_both(pair, 14, {}, {"guard": true})

	assert_true(hits.size() >= 1, "Shanks Hold-D emits hit_landed")
	var last_hit := hits[hits.size() - 1] if hits.size() > 0 else {}
	assert_eq(bool(last_hit.get("guard_broken", false)), true, "Shanks Hold-D breaks guard")
	assert_eq(bool(last_hit.get("impact_frame", false)), true, "Shanks full Hold-D triggers 2F impact_frame")
	assert_eq(str(last_hit.get("reaction", "")), "bounce", "Shanks full Hold-D causes bounce")
	assert_approx(pair[1].hp, 76.0, 0.05, "Shanks Hold-D deals 24.0 damage")
	_cleanup_pair(pair)
	return true


func test_just_guard_counter() -> bool:
	var pair := _make_pair("lee_sin", "shanks", Vector3(-0.6, 0.0, 0.0), Vector3(0.7, 0.0, 0.0))
	var p1_hits: Array[Dictionary] = []
	var p2_hits: Array[Dictionary] = []
	pair[0].hit_landed.connect(func(_a, _v, info: Dictionary): p1_hits.append(info))
	pair[1].hit_landed.connect(func(_a, _v, info: Dictionary): p2_hits.append(info))

	_step_both(pair, 1, {"attack": true}, {})
	_step_both(pair, 1, {}, {})
	_step_both(pair, 12, {}, {"guard": true})

	assert_true(p1_hits.size() >= 1 and bool(p1_hits[0].get("just_guarded", false)), "P2 triggers Just Guard within 0.12s")
	assert_approx(pair[1].hp, 100.0, 0.01, "Just Guard takes 0 damage")
	assert_true(p2_hits.size() >= 1, "Just Guard automatic counter hits attacker")
	assert_eq(pair[0].current_state_name, "KNEE_DROP", "Just Guard counter inflicts KNEE_DROP")
	assert_approx(pair[0].hp, 86.0, 0.05, "Shanks Just Guard counter deals 14.0 damage")
	_cleanup_pair(pair)
	return true


func test_lee_sin_flurry_passive_speed_and_cdr() -> bool:
	var pair := _make_pair("lee_sin", "shanks", Vector3(-6.0, 0.0, 0.0), Vector3(0.0, 0.0, 0.0))
	pair[1].max_hp = 500.0
	pair[1].hp = 500.0
	pair[0].skill_cooldowns[3] = 10.0

	# Measure unboosted D1 total duration vs Flurry-boosted D1 total duration
	var pair_speed := _make_pair("lee_sin", "shanks", Vector3(-6.0, 0.0, 0.0), Vector3(6.0, 0.0, 0.0))
	_tap_p1(pair_speed, {"attack": true}, 1, 0)
	var unboosted_frames := 0
	while pair_speed[0].current_state_name != "IDLE" and unboosted_frames < 40:
		_step_both(pair_speed, 1, {}, {})
		unboosted_frames += 1
	pair_speed[0].flurry_stacks = 1
	pair_speed[0].flurry_timer = 3.0
	_tap_p1(pair_speed, {"attack": true}, 1, 0)
	var boosted_frames := 0
	while pair_speed[0].current_state_name != "IDLE" and boosted_frames < 40:
		_step_both(pair_speed, 1, {}, {})
		boosted_frames += 1
	assert_true(boosted_frames < unboosted_frames, "Flurry x0.65 startup/recovery finishes faster than unboosted attack")
	_cleanup_pair(pair_speed)

	# Cast W from 6.0m (>4.8m tactical dash -> lands at -1.5m)
	_tap_p1(pair, {"skill_armor": true}, 1, 7)
	assert_eq(pair[0].flurry_stacks, 2, "Casting W grants 2 Flurry stacks")
	assert_true(pair[0].flurry_timer > 2.5, "Flurry timer initialized to 3.0s")

	var cd_before := pair[0].skill_cooldowns[3]
	_tap_p1(pair, {"attack": true}, 1, 8)
	_tap_p1(pair, {"attack": true}, 1, 8)
	var expected_cd := cd_before - 18.0 * DT - 1.6
	assert_eq(pair[0].flurry_stacks, 0, "2 basic attacks consume both Flurry stacks")
	assert_approx(pair[0].skill_cooldowns[3], expected_cd, 0.05, "2 clean Flurry hits reduce all skill CDs by 1.6s")

	pair[0].flurry_stacks = 1
	pair[0].flurry_timer = 3.0
	pair[0].skill_cooldowns[3] = 8.0
	_step_both(pair, 8, {}, {"guard": true})
	var cd_g_before := pair[0].skill_cooldowns[3]
	_step_both(pair, 1, {"attack": true}, {"guard": true})
	_step_both(pair, 7, {}, {"guard": true})
	assert_approx(pair[0].skill_cooldowns[3], cd_g_before - 8.0 * DT - 0.4, 0.05, "Guarded Flurry hit reduces skill CDs by 0.4s")
	_cleanup_pair(pair)
	return true


func test_lee_sin_q1_r_mark_persistence_and_q2_execute() -> bool:
	var pair := _make_pair("lee_sin", "shanks", Vector3(6.0, 0.0, 0.0), Vector3(8.5, 0.0, 0.0))
	var hits: Array[Dictionary] = []
	var wall_bounces: Array[float] = []
	pair[0].hit_landed.connect(func(_a, _v, info: Dictionary): hits.append(info))
	pair[1].wall_bounce_triggered.connect(func(_v, _pos, dmg: float): wall_bounces.append(dmg))

	_tap_p1(pair, {"skill_weapon": true}, 1, 18)
	assert_true(pair[1].q_mark_timer > 2.4, "Q1 attaches 3.0s q_mark_timer to victim")
	assert_approx(pair[1].hp, 88.0, 0.05, "Q1 deals 12.0 damage")

	pair[0].global_position = Vector3(7.3, 0.0, 0.0)
	_tap_p1(pair, {"skill_cloak": true}, 1, 24)
	assert_eq(wall_bounces.size(), 1, "Lee R blasts opponent into wall for WALL_BOUNCE")
	assert_approx(pair[1].hp, 52.0, 0.05, "After Q1(12) + R(28) + Wall(8), P2 HP is 52.0")
	assert_true(pair[1].q_mark_timer > 1.5, "Q1 mark NEVER wiped by R or WALL_BOUNCE!")
	var r_hit := hits[1]
	assert_eq(bool(r_hit.get("impact_frame", false)), true, "Lee R sets impact_frame == true")
	assert_approx(float(r_hit.get("hitstop_sec", 0.0)), 0.15, 0.01, "Lee R hitstop == 0.15s")

	var hp_before_q2 := pair[1].hp
	_tap_p1(pair, {"skill_weapon": true}, 1, 22)
	var q2_dealt := hp_before_q2 - pair[1].hp
	assert_approx(q2_dealt, 14.0 + 14.0 * 0.48, 0.25, "Q2 deals missing-HP execution damage (~20.72 > 14.0)")
	assert_approx(pair[1].q_mark_timer, 0.0, 0.01, "Q2 consumes q_mark_timer")
	_cleanup_pair(pair)
	return true


func test_lee_sin_q2_w_midflight_cancel() -> bool:
	var pair := _make_pair("lee_sin", "shanks", Vector3(-5.0, 0.0, 0.0), Vector3(3.0, 0.0, 0.0))
	var ward_events: Array[bool] = []
	pair[0].ward_spawned.connect(func(_f, _pos, is_insec: bool): ward_events.append(is_insec))

	_tap_p1(pair, {"skill_weapon": true}, 1, 30)
	assert_true(pair[1].q_mark_timer > 2.0, "Long-range Q1 marks target")
	var hp_after_q1 := pair[1].hp

	_tap_p1(pair, {"skill_weapon": true}, 1, 3)
	assert_eq(pair[0].current_state_name, "SKILL_Q2", "Lee Sin is mid-flight in SKILL_Q2")
	_tap_p1(pair, {"skill_armor": true}, 1, 2)

	assert_eq(ward_events.size(), 1, "Mid-flight W cancel spawns Spirit Ward")
	assert_eq(ward_events[0], true, "Mid-flight W cancel triggers Insec behind positioning")
	assert_approx(pair[1].hp, hp_after_q1, 0.01, "Canceled Q2 did not deal Q2 impact damage")
	assert_true(pair[0].global_position.x > pair[1].global_position.x + 1.2, "Lee Sin landed 1.5m behind P2")
	assert_true(pair[0].facing_dir.x < -0.9, "Lee Sin auto-rotated 180 deg to face P2's back")
	_cleanup_pair(pair)
	return true


func test_lee_sin_w_insec_behind_and_r_wall_bounce() -> bool:
	var pair := _make_pair("lee_sin", "shanks", Vector3(-8.5, 0.0, 0.0), Vector3(-6.0, 0.0, 0.0))
	var obs := {"ward_insec": false, "wall_bounced": false}
	pair[0].ward_spawned.connect(func(_f, _pos, is_insec: bool): obs["ward_insec"] = is_insec)
	pair[1].wall_bounce_triggered.connect(func(_v, _pos, _dmg): obs["wall_bounced"] = true)

	_tap_p1(pair, {"skill_armor": true}, 1, 1)
	assert_eq(bool(obs["ward_insec"]), true, "Close-range W (<=4.8m) triggers behind-opponent ward")
	assert_approx(pair[0].shield_hp, 12.0, 0.05, "W grants 12% HP shield")
	assert_true(pair[0].invuln_timer > 0.15, "W grants 0.22s invulnerability")
	assert_approx(pair[0].global_position.x, -4.5, 0.1, "W places Lee Sin 1.5m behind opponent")
	assert_approx(pair[0].facing_dir.x, -1.0, 0.05, "W auto-flips facing_dir 180 deg")

	_tap_p1(pair, {"skill_cloak": true}, 1, 28)
	assert_eq(bool(obs["wall_bounced"]), true, "Immediate R after W delivers opponent into opposite wall for WALL_BOUNCE")
	assert_eq(pair[1].current_state_name, "WALL_BOUNCE", "Victim enters WALL_BOUNCE state")
	assert_true(pair[1].velocity.x > 4.0 and pair[1].global_position.y > 0.5, "Victim rebounds toward arena center & upward")
	assert_approx(pair[1].hp, 64.0, 0.05, "R(28) + WallBounce(8) = 36 total damage")
	_cleanup_pair(pair)
	return true


func test_lee_sin_e1_tempest_to_e2_cripple() -> bool:
	var pair := _make_pair("lee_sin", "shanks", Vector3(-1.0, 0.0, 0.0), Vector3(1.5, 0.0, 0.0))

	_tap_p1(pair, {"skill_helm": true}, 1, 16)
	assert_true(pair[1].e_mark_timer > 2.4, "E1 attaches 3.0s e_mark_timer")
	assert_eq(pair[1].current_state_name, "BOUNCE", "E1 launches grounded target into BOUNCE")

	pair[1].global_position = Vector3(1.5, 0.0, 0.0)
	pair[1].velocity = Vector3.ZERO
	pair[1].current_state_name = "IDLE"

	_tap_p1(pair, {"skill_helm": true}, 1, 14)
	assert_eq(pair[1].current_state_name, "KNEE_DROP", "E2 Cripple inflicts KNEE_DROP")
	assert_approx(pair[1].slow_ratio, 0.35, 0.01, "E2 applies 35% slow")
	assert_true(pair[1].slow_timer > 2.0, "E2 slow lasts 2.5s")
	assert_eq(pair[0].flurry_stacks, 2, "E2 refreshes Flurry stacks to 2")

	pair[1]._stun_timer = 0.0
	pair[1].step_simulated_input(DT, {})
	pair[1].is_player_controlled = true
	pair[1].step_simulated_input(DT, {"move_right": true})
	assert_approx(absf(pair[1].velocity.x), 5.4 * 0.65, 0.08, "35% slow reduces Shanks walk speed to 65%")
	_cleanup_pair(pair)
	return true


func test_shanks_w_observation_from_guard_and_counter() -> bool:
	var pair := _make_pair("shanks", "lee_sin", Vector3(0.0, 0.0, 0.0), Vector3(1.1, 0.0, 0.0))
	pair[1].is_player_controlled = true
	var obs := {"fs_count": 0}
	pair[0].future_sight_triggered.connect(func(_def, _att): obs["fs_count"] = int(obs["fs_count"]) + 1)

	_step_both(pair, 4, {"guard": true}, {})
	assert_eq(pair[0].current_state_name, "GUARD", "Shanks enters GUARD")
	_step_both(pair, 1, {"guard": true, "skill_armor": true}, {})
	assert_true(pair[0].observation_evade_timer > 0.50, "Shanks W activates immediately out of GUARD")

	_step_both(pair, 1, {}, {"skill_cloak": true})
	_step_both(pair, 12, {}, {})

	assert_eq(int(obs["fs_count"]), 1, "future_sight_triggered signal emitted")
	assert_approx(pair[0].hp, 100.0, 0.01, "Shanks takes ZERO damage during Observation Haki")
	assert_approx(pair[1].hp, 80.0, 0.05, "Automatic Future Sight counter deals 20.0 damage")
	assert_eq(pair[1].current_state_name, "KNEE_DROP", "Future Sight counter inflicts KNEE_DROP")
	assert_approx(pair[0].global_position.x, pair[1].global_position.x + 1.6, 0.25, "Shanks teleports 1.6m behind attacker")
	assert_true(pair[0].facing_dir.x < -0.9, "Shanks faces attacker's back after Future Sight")
	_cleanup_pair(pair)
	return true


func test_shanks_e_wifi_haki_q_kamusari_and_r_rush() -> bool:
	var pair := _make_pair("shanks", "lee_sin", Vector3(-4.0, 0.0, 0.0), Vector3(-8.5, 0.0, 0.0))
	var hits: Array[Dictionary] = []
	var obs := {"wall_bounces": 0}
	pair[0].hit_landed.connect(func(_a, _v, info: Dictionary): hits.append(info))
	pair[1].wall_bounce_triggered.connect(func(_v, _pos, _dmg): obs["wall_bounces"] = int(obs["wall_bounces"]) + 1)

	# P2 in GUARD 4.5m behind Shanks (Shanks facing RIGHT, E still hits 360-deg!)
	pair[0].facing_dir = Vector3.RIGHT
	_step_both(pair, 8, {}, {"guard": true})
	_step_both(pair, 1, {"skill_helm": true}, {"guard": true})
	_step_both(pair, 14, {}, {"guard": true})

	assert_eq(hits.size(), 1, "Shanks E hits 360-degree target at 4.5m")
	assert_eq(bool(hits[0].get("guard_broken", false)), true, "Shanks E crushes guard")
	assert_eq(bool(hits[0].get("impact_frame", false)), true, "Shanks E triggers impact_frame")
	assert_eq(pair[1].current_state_name, "KNEE_DROP", "Shanks E forces KNEE_DROP")
	assert_true(pair[1]._stun_timer > 1.0, "Shanks E knee_drop lasts 1.15s")
	assert_approx(pair[1].hp, 84.0, 0.05, "Shanks E deals 16.0 damage")

	# Hit-cancel E into Q Kamusari -> auto-faces P2 at -8.5, slices 34 dmg -> wall_launch into -13.5 wall!
	_tap_p1(pair, {"skill_weapon": true}, 1, 28)
	assert_true(int(obs["wall_bounces"]) >= 1, "Shanks Q Kamusari blasts victim into wall for WALL_BOUNCE")
	assert_approx(pair[1].hp, 42.0, 0.05, "E(16) + Q(34) + Wall(8) leaves P2 at 42.0 HP")

	# Reset & test Shanks R 2-hit launch
	hits.clear()
	pair[0].reset_for_training(Vector3(-2.0, 0.0, 0.0), Vector3.RIGHT)
	pair[1].reset_for_training(Vector3(1.5, 0.0, 0.0), Vector3.LEFT)
	_tap_p1(pair, {"skill_cloak": true}, 1, 18)
	assert_eq(hits.size(), 2, "Shanks R lands 2 ascending slashes")
	assert_eq(pair[1].current_state_name, "LAUNCH", "Shanks R 2nd hit launches target")
	assert_approx(pair[1].hp, 76.0, 0.05, "Shanks R deals 9 + 15 = 24 total damage")
	_cleanup_pair(pair)
	return true


func test_otg_one_hit_limit_and_ukemi_landing_tech() -> bool:
	var pair := _make_pair("lee_sin", "shanks", Vector3(0.0, 0.0, 0.0), Vector3(1.2, 0.0, 0.0))

	pair[1]._stun_timer = 0.90
	pair[1]._set_state("KNOCKDOWN")

	_tap_p1(pair, {"attack": true}, 1, 10)
	assert_approx(pair[1].hp, 100.0, 0.01, "Non-OTG basic attack cannot hit KNOCKDOWN target")

	_tap_p1(pair, {"skill_helm": true}, 1, 12)
	assert_approx(pair[1].hp, 86.0, 0.05, "1st OTG E1 hits downed opponent for 14.0")

	_step_both(pair, 38, {}, {})
	assert_eq(pair[1].current_state_name, "KNOCKDOWN", "P2 lands back in KNOCKDOWN")
	pair[0].e_mark_timer = 0.0
	pair[1].e_mark_timer = 0.0
	pair[0]._e_recast_pending = false
	pair[0].skill_cooldowns[2] = 0.0
	var hp_down := pair[1].hp
	_tap_p1(pair, {"skill_helm": true}, 1, 12)
	assert_approx(pair[1].hp, hp_down, 0.01, "2nd OTG in same knockdown sequence is strictly blocked")

	pair[0].reset_for_training(Vector3(0.0, 0.0, 0.0), Vector3.RIGHT)
	pair[1].reset_for_training(Vector3(1.0, 0.0, 0.0), Vector3.LEFT)
	pair[1].is_player_controlled = true
	pair[1].global_position = Vector3(1.0, 0.5, 0.0)
	pair[1].velocity = Vector3(0.0, -6.0, 0.0)
	pair[1]._set_state("LAUNCH")
	_step_both(pair, 8, {}, {})
	_step_both(pair, 1, {}, {"jump": true})
	assert_eq(pair[1].current_state_name, "UKEMI", "Pressing Jump near ground from LAUNCH triggers UKEMI")
	assert_true(pair[1].invuln_timer > 0.2, "UKEMI grants landing invulnerability")
	_cleanup_pair(pair)
	return true


func test_ips_scaling_and_infinite_prevention() -> bool:
	var pair := _make_pair("lee_sin", "shanks", Vector3(0.0, 0.0, 0.0), Vector3(0.9, 0.0, 0.0))
	pair[1].max_hp = 500.0
	pair[1].hp = 500.0
	var hit_scales: Array[float] = []
	var obs := {"ips_escaped": false}
	pair[0].hit_landed.connect(func(_a, _v, info: Dictionary):
		hit_scales.append(float(info.get("ips_damage_scale", 1.0)))
		if bool(info.get("ips_triggered", false)):
			obs["ips_escaped"] = true
	)

	for _loop in range(4):
		while pair[0].current_state_name != "IDLE":
			_step_both(pair, 1, {}, {})
		pair[0]._combo_step = 0
		pair[0].global_position = pair[1].global_position - Vector3(0.9, 0.0, 0.0)
		_tap_p1(pair, {"attack": true}, 1, 9)
		if bool(obs["ips_escaped"]):
			break
		_tap_p1(pair, {"attack": true}, 1, 10)
		if bool(obs["ips_escaped"]):
			break
		_tap_p1(pair, {"attack": true}, 1, 16)
		if bool(obs["ips_escaped"]):
			break

	assert_true(hit_scales.size() >= 6, "Combo reached multi-hit scaling threshold")
	assert_true(hit_scales[hit_scales.size() - 1] < 0.85, "IPS scales down combo damage after hit 3")
	assert_eq(bool(obs["ips_escaped"]), true, "IPS detects repeated loop and forces automatic escape")
	assert_true(pair[1].current_state_name in ["UKEMI", "IDLE"], "Victim escaped infinite loop via IPS UKEMI")
	_cleanup_pair(pair)
	return true


func test_dream_match_tag_combo_1_shanks_to_leesin() -> bool:
	# Lore §4.1: Shanks E (Conqueror knee_drop 1.15s) -> 1 Tag Lee Sin -> W (behind) -> R (wall bounce) -> Q1 -> Q2!
	var pair := _make_pair("shanks", "lee_sin", Vector3(-9.5, 0.0, 0.0), Vector3(-7.0, 0.0, 0.0))
	pair[1].max_hp = 120.0
	pair[1].hp = 120.0
	var swaps: Array[String] = []
	var obs := {"wall_bounces": 0}
	pair[0].swap_completed.connect(func(_f, new_id: String): swaps.append(new_id))
	pair[1].wall_bounce_triggered.connect(func(_v, _pos, _dmg): obs["wall_bounces"] = int(obs["wall_bounces"]) + 1)

	# 1. Shanks E -> knee_drop 1.15s
	_tap_p1(pair, {"skill_helm": true}, 1, 13)
	assert_eq(pair[1].current_state_name, "KNEE_DROP", "Dream Combo 1: Shanks E puts P2 in KNEE_DROP")

	# 2. Hit-cancel tag swap [1] -> Lee Sin!
	_tap_p1(pair, {"swap_1": true}, 1, 1)
	assert_eq(pair[0].profile.roster_id, "lee_sin", "Dream Combo 1: Tag swapped to Lee Sin")
	assert_eq(swaps.size(), 1, "swap_completed emitted")

	# 3. W Insec behind-leap -> lands at -5.5 facing LEFT (-X) toward -13.5 wall!
	_tap_p1(pair, {"skill_armor": true}, 1, 1)
	assert_true(pair[0].global_position.x > pair[1].global_position.x + 1.0, "Dream Combo 1: Lee Sin W lands behind P2")

	# 4. R Dragon's Rage reverse delivery -> kicks P2 into -13.5 wall (~6.1m away)!
	_tap_p1(pair, {"skill_cloak": true}, 1, 22)
	assert_eq(int(obs["wall_bounces"]), 1, "Dream Combo 1: Lee Sin R reverse-delivers P2 into wall")

	# 5. Finish rebounding target with Q1 -> Q2 missing-HP execution!
	_tap_p1(pair, {"skill_weapon": true}, 1, 18)
	assert_true(pair[1].q_mark_timer > 1.5, "Dream Combo 1: Q1 marks rebounding target")
	var hp_pre_q2 := pair[1].hp
	_tap_p1(pair, {"skill_weapon": true}, 1, 20)
	assert_true(pair[1].hp < hp_pre_q2 - 15.0, "Dream Combo 1: Q2 executes marked target")
	assert_true(pair[0].combo_count >= 4, "Dream Combo 1 maintains continuous tag combo counter")
	_cleanup_pair(pair)
	return true


func test_dream_match_tag_combo_2_leesin_to_shanks() -> bool:
	# Lore §4.2: Lee Sin Q1 -> Q2 -> W(behind) -> R(wall bounce) -> 2 Tag Shanks -> Q(Kamusari)!
	var pair := _make_pair("lee_sin", "shanks", Vector3(-9.5, 0.0, 0.0), Vector3(-6.5, 0.0, 0.0))
	pair[1].max_hp = 140.0
	pair[1].hp = 140.0
	var obs := {"kamusari_landed": false, "wall_bounces": 0}
	pair[0].hit_landed.connect(func(_a, _v, info: Dictionary):
		if str(info.get("move_id", "")) == "shanks_q_kamusari" and bool(info.get("impact_frame", false)):
			obs["kamusari_landed"] = true
	)
	pair[1].wall_bounce_triggered.connect(func(_v, _pos, _dmg): obs["wall_bounces"] = int(obs["wall_bounces"]) + 1)

	_tap_p1(pair, {"skill_weapon": true}, 1, 14)
	assert_true(pair[1].q_mark_timer > 2.0, "Dream Combo 2: Lee Q1 marks target")
	_tap_p1(pair, {"skill_weapon": true}, 1, 12)

	_tap_p1(pair, {"skill_armor": true}, 1, 1)
	_tap_p1(pair, {"skill_cloak": true}, 1, 22)
	assert_eq(int(obs["wall_bounces"]), 1, "Dream Combo 2: Lee R triggers WALL_BOUNCE")

	_tap_p1(pair, {"swap_2": true}, 1, 1)
	assert_eq(pair[0].profile.roster_id, "shanks", "Dream Combo 2: Tag swapped to Shanks")
	_tap_p1(pair, {"skill_weapon": true}, 1, 20)
	assert_eq(bool(obs["kamusari_landed"]), true, "Dream Combo 2: Shanks Q Kamusari lands with 2F impact_frame")
	_cleanup_pair(pair)
	return true


func test_lost_saga_chords_and_spar_ai() -> bool:
	var pair := _make_pair("shanks", "lee_sin", Vector3(-1.5, 0.0, 0.0), Vector3(1.5, 0.0, 0.0))
	var triggered_slots: Array[int] = []
	pair[0].skill_triggered.connect(func(_f, slot: int, _sk): triggered_slots.append(slot))

	_tap_p1(pair, {"jump": true, "guard": true, "attack": true}, 1, 42)
	assert_true(triggered_slots.has(1), "ASD chord triggers Slot 1 (Armor)")

	pair[0].reset_for_training(Vector3(-1.5, 0.0, 0.0), Vector3.RIGHT)
	pair[1].reset_for_training(Vector3(1.5, 0.0, 0.0), Vector3.LEFT)
	_tap_p1(pair, {"guard": true, "attack": true}, 1, 36)
	assert_true(triggered_slots.has(0), "SD chord triggers Slot 0 (Weapon)")

	pair[0].reset_for_training(Vector3(-1.5, 0.0, 0.0), Vector3.RIGHT)
	pair[1].reset_for_training(Vector3(1.5, 0.0, 0.0), Vector3.LEFT)
	_tap_p1(pair, {"jump": true, "attack": true}, 1, 36)
	assert_true(triggered_slots.has(2), "AD chord triggers Slot 2 (Helm)")

	pair[0].reset_for_training(Vector3(-1.5, 0.0, 0.0), Vector3.RIGHT)
	pair[1].reset_for_training(Vector3(1.5, 0.0, 0.0), Vector3.LEFT)
	_tap_p1(pair, {"jump": true, "guard": true}, 1, 36)
	assert_true(triggered_slots.has(3), "AS chord triggers Slot 3 (Cloak)")

	pair[0].reset_for_training(Vector3(-3.0, 0.0, 0.0), Vector3.RIGHT)
	pair[1].reset_for_training(Vector3(3.0, 0.0, 0.0), Vector3.LEFT)
	pair[1].is_player_controlled = false
	pair[1].ai_mode = "spar"
	var p2_start_x := pair[1].global_position.x
	_step_both(pair, 60, {}, {})
	assert_true(pair[1].global_position.x < p2_start_x - 0.5 or pair[0].hp < 100.0, "Spar AI actively closes distance and engages")

	_cleanup_pair(pair)
	return true
