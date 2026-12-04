class_name RosterCatalog
extends RefCounted


static func get_available_ids() -> PackedStringArray:
	return PackedStringArray(["lee_sin", "shanks"])


static func build_profile(roster_id: String) -> FighterProfile:
	match roster_id:
		"lee_sin":
			return _build_lee_sin()
		"shanks":
			return _build_shanks()
		_:
			push_warning("RosterCatalog: unknown roster_id '%s'" % roster_id)
			return null


static func _make_move(
	p_move_id: String,
	p_display_name: String,
	p_anim_clip: String,
	p_startup: float,
	p_active: float,
	p_recovery: float,
	p_damage: float,
	p_hitstop: float,
	p_knockback: Vector3,
	p_reaction: String,
	p_breaks_guard: bool,
	p_hits_otg: bool,
	p_lunge_speed: float,
	p_hitbox_offset: Vector3,
	p_hitbox_radius: float,
	p_vfx_tag: String,
	p_vfx_socket: String
) -> MoveData:
	var m := MoveData.new()
	m.move_id = p_move_id
	m.display_name = p_display_name
	m.anim_clip = p_anim_clip
	m.startup_sec = p_startup
	m.active_sec = p_active
	m.recovery_sec = p_recovery
	m.damage = p_damage
	m.hitstop_sec = p_hitstop
	m.knockback = p_knockback
	m.hit_reaction = p_reaction
	m.breaks_guard = p_breaks_guard
	m.hits_downed_otg = p_hits_otg
	m.lunge_speed = p_lunge_speed
	m.hitbox_offset = p_hitbox_offset
	m.hitbox_radius = p_hitbox_radius
	m.vfx_tag = p_vfx_tag
	m.vfx_socket = p_vfx_socket
	return m


static func _make_skill(
	p_slot: int,
	p_skill_id: String,
	p_display_name: String,
	p_cooldown: float,
	p_behavior_tag: String,
	p_move: MoveData
) -> SkillData:
	var s := SkillData.new()
	s.slot_index = p_slot
	s.skill_id = p_skill_id
	s.display_name = p_display_name
	s.cooldown_sec = p_cooldown
	s.behavior_tag = p_behavior_tag
	s.move = p_move
	return s


static func _build_lee_sin() -> FighterProfile:
	var p := FighterProfile.new()
	p.roster_id = "lee_sin"
	p.display_name = "리신 (Lee Sin)"
	p.title = "눈먼 수도승"
	p.weapon_kind = "unarmed"
	p.accent_color = Color(0.96, 0.65, 0.14, 1.0)
	p.secondary_color = Color(0.17, 0.90, 0.85, 1.0)
	p.max_hp = 100.0
	p.walk_speed = 6.0
	p.dash_speed = 14.2
	p.jump_velocity = 11.8

	var d1 := _make_move(
		"lee_d1", "질풍 정권", "unarmed_combo_1",
		0.06, 0.07, 0.13,
		6.5, 0.04, Vector3(1.8, 0.0, 0.0), "light_stun",
		false, false, 5.0,
		Vector3(1.15, 1.05, 0.0), 1.15, "lee_fist_jab", "Hand_L_Weapon"
	)
	var d2 := _make_move(
		"lee_d2", "쌍장 연타", "unarmed_combo_2",
		0.07, 0.09, 0.15,
		8.5, 0.05, Vector3(2.0, 0.0, 0.0), "light_stun",
		false, false, 5.5,
		Vector3(1.25, 1.05, 0.0), 1.20, "lee_palm_flurry", "Hand_R_Weapon"
	)
	var d3 := _make_move(
		"lee_d3", "중단 선풍각", "unarmed_combo_3",
		0.10, 0.10, 0.19,
		11.5, 0.07, Vector3(1.5, 0.0, 0.0), "knee_drop",
		false, false, 6.5,
		Vector3(1.30, 1.00, 0.0), 1.28, "lee_spin_kick", "Foot_R_VFX"
	)
	var d4 := _make_move(
		"lee_d4", "승룡 나선각", "unarmed_combo_4",
		0.12, 0.11, 0.28,
		14.5, 0.09, Vector3(2.8, 10.2, 0.0), "launch",
		false, false, 6.0,
		Vector3(1.30, 1.15, 0.0), 1.32, "lee_rising_kick", "Foot_L_VFX"
	)
	p.ground_combo = [d1, d2, d3, d4]

	p.charge_attack = _make_move(
		"lee_charge", "기공 발경", "unarmed_charge",
		0.13, 0.11, 0.26,
		19.0, 0.11, Vector3(2.4, 0.0, 0.0), "knee_drop",
		true, false, 5.5,
		Vector3(1.35, 1.05, 0.0), 1.45, "lee_chi_burst", "Hand_R_Weapon"
	)
	p.dash_attack = _make_move(
		"lee_dash_d", "질풍 슬라이딩 옆차기", "unarmed_dash_attack",
		0.06, 0.12, 0.20,
		12.0, 0.07, Vector3(3.2, 0.0, 0.0), "light_stun",
		false, false, 15.0,
		Vector3(1.35, 0.90, 0.0), 1.30, "lee_slide_kick", "Foot_R_VFX"
	)
	p.air_attack = _make_move(
		"lee_air_d", "급강하 도끼차기", "unarmed_air_attack",
		0.09, 0.14, 0.18,
		13.5, 0.09, Vector3(2.5, -9.5, 0.0), "bounce",
		false, false, 4.5,
		Vector3(1.15, 0.65, 0.0), 1.40, "lee_axe_drop", "Foot_R_VFX"
	)
	p.counter_attack = _make_move(
		"lee_just_counter", "발경 반격", "unarmed_counter",
		0.04, 0.10, 0.18,
		13.0, 0.09, Vector3(1.8, 0.0, 0.0), "knee_drop",
		true, false, 4.5,
		Vector3(1.25, 1.00, 0.0), 1.65, "lee_counter_palm", "Hand_R_Weapon"
	)

	var sq_move := _make_move(
		"lee_q_sonic", "음파 / 공명의 일격", "lee_skill_q",
		0.11, 0.06, 0.20,
		12.0, 0.05, Vector3(1.4, 0.0, 0.0), "light_stun",
		false, false, 0.0,
		Vector3(1.00, 1.05, 0.0), 0.65, "sonic_wave", "Hand_R_Weapon"
	)
	var sw_move := _make_move(
		"lee_w_safeguard", "방호 (영혼 와드)", "lee_skill_w",
		0.02, 0.10, 0.02,
		0.0, 0.0, Vector3.ZERO, "light_stun",
		false, false, 18.0,
		Vector3.ZERO, 0.0, "safeguard_shield", "Chest_VFX"
	)
	var se_move := _make_move(
		"lee_e_tempest", "폭풍 / 무력화", "lee_skill_e",
		0.13, 0.12, 0.22,
		14.0, 0.08, Vector3(1.2, 8.8, 0.0), "bounce",
		false, true, 1.5,
		Vector3(0.0, 0.50, 0.0), 4.00, "lee_tempest_slam", "Hand_R_Weapon"
	)
	var sr_move := _make_move(
		"lee_r_dragons_rage", "용의 분노", "lee_skill_r",
		0.15, 0.12, 0.30,
		28.0, 0.15, Vector3(24.5, 4.5, 0.0), "wall_launch",
		true, false, 3.5,
		Vector3(1.25, 1.05, 0.0), 2.20, "lee_dragons_rage", "Foot_R_VFX"
	)

	p.skills = [
		_make_skill(0, "lee_q", "음파 / 공명", 9.0, "lee_q_sonic_wave", sq_move),
		_make_skill(1, "lee_w", "방호", 10.5, "lee_w_safeguard", sw_move),
		_make_skill(2, "lee_e", "폭풍 / 무력화", 9.5, "lee_e_tempest", se_move),
		_make_skill(3, "lee_r", "용의 분노", 14.0, "lee_r_dragons_rage", sr_move),
	]
	return p


static func _build_shanks() -> FighterProfile:
	var p := FighterProfile.new()
	p.roster_id = "shanks"
	p.display_name = "샹크스 (Shanks)"
	p.title = "붉은 머리 사황"
	p.weapon_kind = "sword"
	p.accent_color = Color(0.90, 0.10, 0.18, 1.0)
	p.secondary_color = Color(0.08, 0.04, 0.07, 1.0)
	p.max_hp = 100.0
	p.walk_speed = 5.4
	p.dash_speed = 13.2
	p.jump_velocity = 11.5

	var d1 := _make_move(
		"shanks_d1", "사황 발도", "sword_combo_1",
		0.08, 0.09, 0.16,
		8.0, 0.05, Vector3(2.0, 0.0, 0.0), "light_stun",
		false, false, 5.5,
		Vector3(1.50, 1.05, 0.0), 1.40, "shanks_slash_1", "Hand_R_Weapon"
	)
	var d2 := _make_move(
		"shanks_d2", "역수 횡참", "sword_combo_2",
		0.09, 0.10, 0.18,
		10.0, 0.06, Vector3(2.4, 0.0, 0.0), "light_stun",
		false, false, 6.0,
		Vector3(1.55, 1.05, 0.0), 1.45, "shanks_slash_2", "Hand_R_Weapon"
	)
	var d3 := _make_move(
		"shanks_d3", "패기 충격 강타", "sword_combo_3",
		0.12, 0.11, 0.22,
		13.0, 0.08, Vector3(1.8, 0.0, 0.0), "knee_drop",
		false, false, 6.5,
		Vector3(1.65, 1.05, 0.0), 1.50, "shanks_haki_shock", "Hand_R_Weapon"
	)
	var d4 := _make_move(
		"shanks_d4", "패왕색 휘감기 일섬", "sword_combo_4",
		0.15, 0.12, 0.32,
		18.0, 0.11, Vector3(11.5, 4.2, 0.0), "knockdown",
		false, false, 9.0,
		Vector3(1.80, 1.10, 0.0), 1.65, "shanks_conq_slash", "Hand_R_Weapon"
	)
	p.ground_combo = [d1, d2, d3, d4]

	p.charge_attack = _make_move(
		"shanks_charge", "패왕색 응축 일도양단", "sword_charge",
		0.16, 0.14, 0.34,
		24.0, 0.13, Vector3(3.2, 9.2, 0.0), "bounce",
		true, false, 7.0,
		Vector3(2.10, 1.00, 0.0), 2.10, "shanks_sunder_crack", "Hand_R_Weapon"
	)
	p.dash_attack = _make_move(
		"shanks_dash_d", "순신 돌파 참격", "sword_dash_attack",
		0.07, 0.11, 0.22,
		14.0, 0.07, Vector3(2.2, 0.0, 0.0), "knee_drop",
		false, false, 14.5,
		Vector3(1.60, 1.00, 0.0), 1.45, "shanks_dash_slash", "Hand_R_Weapon"
	)
	p.air_attack = _make_move(
		"shanks_air_d", "패왕색 천격 내려베기", "sword_air_attack",
		0.10, 0.15, 0.20,
		15.0, 0.09, Vector3(3.5, -9.0, 0.0), "bounce",
		false, false, 4.0,
		Vector3(1.40, 0.70, 0.0), 1.50, "shanks_air_cleave", "Hand_R_Weapon"
	)
	p.counter_attack = _make_move(
		"shanks_just_counter", "패왕색 역베기 반격", "sword_counter",
		0.04, 0.11, 0.18,
		14.0, 0.10, Vector3(2.0, 0.0, 0.0), "knee_drop",
		true, false, 5.0,
		Vector3(1.55, 1.05, 0.0), 1.70, "shanks_haki_counter", "Hand_R_Weapon"
	)

	var sq_move := _make_move(
		"shanks_q_kamusari", "신피 (카무사리)", "shanks_skill_q",
		0.18, 0.14, 0.36,
		34.0, 0.14, Vector3(22.0, 5.8, 0.0), "wall_launch",
		true, true, 24.0,
		Vector3(2.40, 1.00, 0.0), 2.80, "shanks_kamusari_haki", "Hand_R_Weapon"
	)
	var sw_move := _make_move(
		"shanks_w_observation", "견문색 미래시", "shanks_skill_w",
		0.04, 0.55, 0.24,
		20.0, 0.11, Vector3(1.8, 0.0, 0.0), "knee_drop",
		true, false, 0.0,
		Vector3(1.50, 1.05, 0.0), 2.00, "shanks_observation_haki", "Head_Top"
	)
	var se_move := _make_move(
		"shanks_e_conqueror", "패왕색 위압", "shanks_skill_e_haki",
		0.20, 0.18, 0.26,
		16.0, 0.12, Vector3(0.4, 0.0, 0.0), "knee_drop",
		true, false, 0.0,
		Vector3(0.0, 1.00, 0.0), 5.20, "shanks_conqueror_dome", "Chest_VFX"
	)
	var sr_move := _make_move(
		"shanks_r_rush", "붉은 머리 강습", "shanks_skill_r",
		0.12, 0.22, 0.28,
		24.0, 0.10, Vector3(3.2, 10.8, 0.0), "launch",
		false, false, 18.5,
		Vector3(1.65, 1.05, 0.0), 1.85, "shanks_red_hair_slash", "Hand_R_Weapon"
	)

	p.skills = [
		_make_skill(0, "shanks_q", "카무사리", 11.0, "shanks_q_kamusari", sq_move),
		_make_skill(1, "shanks_w", "견문색 미래시", 13.0, "shanks_w_observation", sw_move),
		_make_skill(2, "shanks_e", "패왕색 위압", 15.0, "shanks_e_conqueror", se_move),
		_make_skill(3, "shanks_r", "붉은 머리 강습", 12.5, "shanks_r_red_hair_rush", sr_move),
	]
	return p
