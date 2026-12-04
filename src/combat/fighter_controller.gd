class_name FighterController
extends CharacterBody3D

signal hit_landed(attacker: FighterController, victim: FighterController, hit_info: Dictionary)
signal state_changed(fighter: FighterController, old_state: String, new_state: String)
signal skill_triggered(fighter: FighterController, slot_index: int, skill: SkillData)
signal projectile_spawned(owner_fighter: FighterController, info: Dictionary)
signal swap_completed(fighter: FighterController, new_roster_id: String)
signal ko_triggered(fighter: FighterController)
signal future_sight_triggered(defender: FighterController, attacker: FighterController)
signal ward_spawned(fighter: FighterController, ward_world_pos: Vector3, is_insec_behind: bool)
signal wall_bounce_triggered(victim: FighterController, wall_world_pos: Vector3, bonus_damage: float)

const GRAVITY := 28.0
const DOUBLE_TAP_WINDOW := 0.26
const JUST_GUARD_WINDOW := 0.12
const WALL_BOUNCE_DAMAGE := 8.0

@export var fighter_id: String = "p1"
@export var team_id: int = 0
@export var is_player_controlled: bool = true
@export var ai_mode: String = "dummy"
@export var arena_radius: float = 13.5

var profile: FighterProfile
var hp: float = 100.0
var max_hp: float = 100.0
var shield_hp: float = 0.0
var shield_timer: float = 0.0
var invuln_timer: float = 0.0
var skill_cooldowns: Array[float] = [0.0, 0.0, 0.0, 0.0]
var skill_max_cooldowns: Array[float] = [0.0, 0.0, 0.0, 0.0]
var combo_count: int = 0
var charge_ratio: float = 0.0
var current_state_name: String = "IDLE"
var facing_dir: Vector3 = Vector3.RIGHT

var q_mark_timer: float = 0.0
var e_mark_timer: float = 0.0
var observation_evade_timer: float = 0.0
var flurry_stacks: int = 0
var flurry_timer: float = 0.0
var left_arm_disabled: bool = false
var slow_timer: float = 0.0
var slow_ratio: float = 0.0
var ips_gravity_scale: float = 1.0

var _opponent: FighterController
var _rig_adapter: Node3D
var _elapsed: float = 0.0
var _state_timer: float = 0.0
var _stun_timer: float = 0.0
var _guard_elapsed: float = 0.0
var _d_hold_timer: float = 0.0
var _combo_step: int = 0
var _combo_chain_timer: float = 0.0
var _buffered_combo_next: bool = false
var _air_attack_used: bool = false
var _swap_cd_timer: float = 0.0
var _saved_cooldowns: Dictionary = {}

var _cur_move: MoveData
var _cur_skill_tag: String = ""
var _cur_startup: float = 0.0
var _cur_active: float = 0.0
var _cur_recovery: float = 0.0
var _hits_landed_this_move: int = 0
var _move_has_hit_opponent: bool = false
var _active_flurry_attack: bool = false
var _full_charge_attack: bool = false

var _q_proj: Dictionary = {"active": false}
var _q_recast_pending: bool = false
var _e_recast_pending: bool = false
var _q2_recent_timer: float = 0.0
var _otg_used_this_down: bool = false
var _combo_hits_taken: int = 0
var _combo_move_counts: Dictionary = {}

var _prev_actions: Dictionary = {}
var _last_tap_time: Dictionary = {"left": -10.0, "right": -10.0, "up": -10.0, "down": -10.0}
var _last_btn_press_time: Dictionary = {"jump": -10.0, "guard": -10.0, "attack": -10.0}
var _simulated_this_frame: bool = false
var _in_simulated_step: bool = false
var _ai_timer: float = 0.0
var _ai_slot_cycle: int = 0


func _ready() -> void:
	collision_layer = 2
	collision_mask = 1
	if get_node_or_null("FighterCollider") == null:
		var col := CollisionShape3D.new()
		col.name = "FighterCollider"
		var cap := CapsuleShape3D.new()
		cap.radius = 0.36
		cap.height = 1.76
		col.shape = cap
		col.position = Vector3(0.0, 0.88, 0.0)
		add_child(col)
	if profile == null:
		load_fighter_profile("lee_sin" if team_id == 0 else "shanks")


func _physics_process(delta: float) -> void:
	if _simulated_this_frame:
		_simulated_this_frame = false
		return
	_step_fighter(delta, _gather_live_actions() if is_player_controlled else _compute_ai_actions(delta))


func load_fighter_profile(roster_id: String) -> void:
	var loaded := RosterCatalog.build_profile(roster_id)
	if loaded == null:
		return
	profile = loaded
	max_hp = profile.max_hp
	hp = max_hp
	left_arm_disabled = (profile.roster_id == "shanks")
	skill_cooldowns = [0.0, 0.0, 0.0, 0.0]
	skill_max_cooldowns = [0.0, 0.0, 0.0, 0.0]
	for i in range(mini(profile.skills.size(), 4)):
		skill_max_cooldowns[i] = profile.skills[i].cooldown_sec
	_saved_cooldowns.clear()
	_sync_rig(0.0)


func set_opponent(opp: FighterController) -> void:
	_opponent = opp


func set_rig_adapter(adapter: Node3D) -> void:
	_rig_adapter = adapter
	_sync_rig(0.0)


func reset_for_training(spawn_pos: Vector3, initial_facing: Vector3) -> void:
	_set_my_pos(spawn_pos)
	velocity = Vector3.ZERO
	facing_dir = _flat_dir(initial_facing)
	if profile != null:
		max_hp = profile.max_hp
	hp = max_hp
	shield_hp = 0.0
	shield_timer = 0.0
	invuln_timer = 0.0
	skill_cooldowns = [0.0, 0.0, 0.0, 0.0]
	_saved_cooldowns.clear()
	combo_count = 0
	charge_ratio = 0.0
	q_mark_timer = 0.0
	e_mark_timer = 0.0
	observation_evade_timer = 0.0
	flurry_stacks = 0
	flurry_timer = 0.0
	slow_timer = 0.0
	slow_ratio = 0.0
	ips_gravity_scale = 1.0
	_q_proj = {"active": false}
	_q_recast_pending = false
	_e_recast_pending = false
	_q2_recent_timer = 0.0
	_otg_used_this_down = false
	_combo_hits_taken = 0
	_combo_move_counts.clear()
	_combo_step = 0
	_combo_chain_timer = 0.0
	_d_hold_timer = 0.0
	_prev_actions.clear()
	_set_state("IDLE")
	_sync_rig(0.0)


func try_tag_swap(target_roster_id: String) -> bool:
	if profile == null or profile.roster_id == target_roster_id or _swap_cd_timer > 0.0:
		return false
	if not RosterCatalog.get_available_ids().has(target_roster_id):
		return false
	if current_state_name in ["HITSTUN", "KNEE_DROP", "LAUNCH", "BOUNCE", "BOUNCE_SLAM", "KNOCKDOWN", "WALL_LAUNCH", "WALL_BOUNCE", "KO"]:
		return false
	var in_neutral := current_state_name in ["IDLE", "WALK", "DASH", "JUMP", "GUARD", "SKILL_W"]
	if not in_neutral and not (_move_has_hit_opponent or _get_move_phase() == "recovery"):
		return false

	var hp_ratio := clampf(hp / maxf(max_hp, 1.0), 0.01, 1.0)
	_saved_cooldowns[profile.roster_id] = skill_cooldowns.duplicate()
	var next_prof := RosterCatalog.build_profile(target_roster_id)
	if next_prof == null:
		return false
	profile = next_prof
	max_hp = profile.max_hp
	hp = max_hp * hp_ratio
	left_arm_disabled = (profile.roster_id == "shanks")
	for i in range(4):
		skill_max_cooldowns[i] = profile.skills[i].cooldown_sec if i < profile.skills.size() else 0.0
	var saved: Array = _saved_cooldowns.get(target_roster_id, [0.0, 0.0, 0.0, 0.0])
	skill_cooldowns = [float(saved[0]), float(saved[1]), float(saved[2]), float(saved[3])]

	flurry_stacks = 0
	flurry_timer = 0.0
	observation_evade_timer = 0.0
	charge_ratio = 0.0
	_d_hold_timer = 0.0
	_q_recast_pending = false
	_e_recast_pending = false
	_q2_recent_timer = 0.0
	_cur_move = null
	_cur_skill_tag = ""
	_move_has_hit_opponent = false
	_swap_cd_timer = 0.35
	velocity.x = 0.0
	velocity.z = 0.0
	_set_state("IDLE" if _is_grounded() else "JUMP")
	swap_completed.emit(self, target_roster_id)
	_sync_rig(0.0)
	return true


func get_visual_pose_hint() -> Dictionary:
	var phase := _get_move_phase()
	var is_lee := profile != null and profile.roster_id == "lee_sin"
	return {
		"state": current_state_name,
		"move_id": _cur_move.move_id if _cur_move != null else "",
		"anim_clip": _cur_move.anim_clip if _cur_move != null else current_state_name.to_lower(),
		"phase": phase,
		"phase_t": _get_move_phase_t(phase),
		"facing_dir": facing_dir,
		"velocity": velocity,
		"is_grounded": _is_grounded(),
		"charge_ratio": charge_ratio,
		"weapon_kind": profile.weapon_kind if profile != null else "unarmed",
		"vfx_socket": _cur_move.vfx_socket if _cur_move != null else "Hand_R_Weapon",
		"left_arm_disabled": left_arm_disabled,
		"flurry_stacks": flurry_stacks,
		"e_mark_ready": is_lee and is_instance_valid(_opponent) and _opponent.e_mark_timer > 0.0,
		"q_mark_ready": is_lee and is_instance_valid(_opponent) and _opponent.q_mark_timer > 0.0,
		"is_guarding": current_state_name == "GUARD",
		"observation_active": observation_evade_timer > 0.0,
	}


func step_simulated_input(delta: float, actions: Dictionary) -> void:
	_simulated_this_frame = true
	_in_simulated_step = true
	var use_acts := _compute_ai_actions(delta) if (actions.is_empty() and not is_player_controlled and ai_mode == "spar") else actions
	_step_fighter(delta, use_acts)
	_in_simulated_step = false


func _step_fighter(delta: float, raw_actions: Dictionary) -> void:
	var dt := maxf(delta, 0.0)
	_elapsed += dt
	_state_timer += dt
	var norm := _normalize_actions(raw_actions)
	_tick_timers(dt)
	_tick_projectile(dt)

	if current_state_name != "KO":
		if _just_pressed("swap_1", norm):
			try_tag_swap("lee_sin")
		elif _just_pressed("swap_2", norm):
			try_tag_swap("shanks")

		if _just_pressed("jump", norm) and _can_trigger_ukemi():
			_enter_ukemi(norm)
			_apply_physics_and_arena(dt)
			_prev_actions = norm
			_sync_rig(dt)
			return

		match current_state_name:
			"IDLE", "WALK": _step_neutral(norm)
			"DASH": _step_dash(norm)
			"JUMP": _step_jump(norm)
			"GUARD": _step_guard(dt, norm)
			"CHARGE_PREP", "CHARGE": _step_charge(dt, norm)
			"ATTACK", "SKILL", "COUNTER_ATTACK", "FUTURE_SIGHT_COUNTER": _step_active_move(dt, norm)
			"SKILL_Q2": _step_lee_q2(dt, norm)
			"SKILL_W": _step_lee_w(norm)
			"SKILL_W_OBSERVATION":
				velocity.x = 0.0
				velocity.z = 0.0
				if observation_evade_timer <= 0.0 and _state_timer >= 0.79:
					_cur_move = null
					_cur_skill_tag = ""
					_set_state("IDLE")
			"UKEMI":
				if _state_timer >= 0.24:
					velocity.x = 0.0
					velocity.z = 0.0
					_set_state("IDLE")
			"HITSTUN", "KNEE_DROP":
				velocity.x = move_toward(velocity.x, 0.0, 18.0 * dt)
				velocity.z = move_toward(velocity.z, 0.0, 18.0 * dt)
				if _stun_timer <= 0.0:
					_recover_to_idle()
			"LAUNCH", "BOUNCE", "WALL_BOUNCE":
				if _state_timer > 0.08 and _is_grounded() and velocity.y <= 0.0:
					velocity = Vector3.ZERO
					_stun_timer = 0.90
					_set_state("KNOCKDOWN")
			"BOUNCE_SLAM":
				if _is_grounded() and velocity.y <= 0.0:
					var bp := _my_pos()
					bp.y = 0.08
					_set_my_pos(bp)
					velocity.y = 9.0
					_set_state("BOUNCE")
			"WALL_LAUNCH":
				if _state_timer >= 1.20:
					velocity = Vector3.ZERO
					_stun_timer = 0.90
					_set_state("KNOCKDOWN")
			"KNOCKDOWN":
				velocity.x = move_toward(velocity.x, 0.0, 22.0 * dt)
				velocity.z = move_toward(velocity.z, 0.0, 22.0 * dt)
				if _stun_timer <= 0.0:
					invuln_timer = maxf(invuln_timer, 0.20)
					_recover_to_idle()

	_apply_physics_and_arena(dt)
	_prev_actions = norm
	_sync_rig(dt)


func _tick_timers(dt: float) -> void:
	for i in range(4):
		skill_cooldowns[i] = maxf(0.0, skill_cooldowns[i] - dt)
	shield_timer = maxf(0.0, shield_timer - dt)
	if shield_timer <= 0.0: shield_hp = 0.0
	invuln_timer = maxf(0.0, invuln_timer - dt)
	q_mark_timer = maxf(0.0, q_mark_timer - dt)
	e_mark_timer = maxf(0.0, e_mark_timer - dt)
	if _q_recast_pending and (not is_instance_valid(_opponent) or _opponent.q_mark_timer <= 0.0):
		_q_recast_pending = false
		skill_cooldowns[0] = skill_max_cooldowns[0]
	if _e_recast_pending and (not is_instance_valid(_opponent) or _opponent.e_mark_timer <= 0.0):
		_e_recast_pending = false
		skill_cooldowns[2] = skill_max_cooldowns[2]
	_q2_recent_timer = maxf(0.0, _q2_recent_timer - dt)
	observation_evade_timer = maxf(0.0, observation_evade_timer - dt)
	flurry_timer = maxf(0.0, flurry_timer - dt)
	if flurry_timer <= 0.0: flurry_stacks = 0
	slow_timer = maxf(0.0, slow_timer - dt)
	if slow_timer <= 0.0: slow_ratio = 0.0
	_combo_chain_timer = maxf(0.0, _combo_chain_timer - dt)
	if _combo_chain_timer <= 0.0 and current_state_name != "ATTACK": _combo_step = 0
	_stun_timer = maxf(0.0, _stun_timer - dt)
	_swap_cd_timer = maxf(0.0, _swap_cd_timer - dt)


func _step_neutral(norm: Dictionary) -> void:
	var slot := _detect_skill_slot_input(norm)
	if slot >= 0 and _try_cast_skill(slot, norm): return
	if norm["guard"]:
		velocity = Vector3.ZERO
		_guard_elapsed = 0.0
		_face_opponent_if_valid()
		_set_state("GUARD")
		return
	if _just_pressed("jump", norm) and _is_grounded():
		_air_attack_used = false
		velocity.y = profile.jump_velocity
		_set_state("JUMP")
		return
	if _just_pressed("attack", norm):
		if _combo_step > 0 and _combo_step < profile.ground_combo.size() and _combo_chain_timer > 0.0:
			_face_opponent_if_valid()
			_start_move(profile.ground_combo[_combo_step], "ATTACK", "", true)
			_combo_step += 1
		else:
			_combo_step = 0
			_d_hold_timer = 0.0
			charge_ratio = 0.0
			velocity = Vector3.ZERO
			_face_opponent_if_valid()
			_set_state("CHARGE_PREP")
		return

	var tapped_dir := _check_double_tap_dash(norm)
	if tapped_dir.length_squared() > 0.01:
		facing_dir = tapped_dir
		_set_state("DASH")
		return
	var move_dir := _read_move_dir(norm)
	if move_dir.length_squared() > 0.01:
		facing_dir = move_dir
		var spd := profile.walk_speed * (1.0 - slow_ratio)
		velocity.x = move_dir.x * spd
		velocity.z = move_dir.z * spd
		_set_state("WALK")
	else:
		velocity.x = 0.0
		velocity.z = 0.0
		_set_state("IDLE")


func _step_dash(norm: Dictionary) -> void:
	var slot := _detect_skill_slot_input(norm)
	if slot >= 0 and _try_cast_skill(slot, norm): return
	if _just_pressed("jump", norm) and _is_grounded():
		_air_attack_used = false
		velocity.y = profile.jump_velocity
		_set_state("JUMP")
		return
	if _just_pressed("attack", norm) and profile.dash_attack != null:
		_start_move(profile.dash_attack, "ATTACK", "", true)
		return
	if norm["guard"]:
		velocity = Vector3.ZERO
		_guard_elapsed = 0.0
		_set_state("GUARD")
		return
	var move_dir := _read_move_dir(norm)
	if move_dir.length_squared() > 0.01: facing_dir = move_dir
	var spd := profile.dash_speed * (1.0 - slow_ratio)
	velocity.x = facing_dir.x * spd
	velocity.z = facing_dir.z * spd
	if (_state_timer >= 0.22 and move_dir.length_squared() < 0.01) or _state_timer >= 0.55:
		velocity.x = 0.0
		velocity.z = 0.0
		_set_state("IDLE")


func _step_jump(norm: Dictionary) -> void:
	var slot := _detect_skill_slot_input(norm)
	if slot in [0, 1] and profile != null and profile.roster_id == "lee_sin" and _try_cast_skill(slot, norm): return
	if _just_pressed("attack", norm) and not _air_attack_used and profile.air_attack != null:
		_air_attack_used = true
		_face_opponent_if_valid()
		_start_move(profile.air_attack, "ATTACK", "", true)
		return
	var move_dir := _read_move_dir(norm)
	if move_dir.length_squared() > 0.01:
		facing_dir = move_dir
		var air_spd := profile.walk_speed * 0.92 * (1.0 - slow_ratio)
		velocity.x = move_dir.x * air_spd
		velocity.z = move_dir.z * air_spd
	if _state_timer > 0.06 and _is_grounded() and velocity.y <= 0.0:
		_air_attack_used = false
		velocity.x = 0.0
		velocity.z = 0.0
		_set_state("IDLE")


func _step_guard(dt: float, norm: Dictionary) -> void:
	_guard_elapsed += dt
	velocity.x = 0.0
	velocity.z = 0.0
	var slot := _detect_skill_slot_input(norm)
	if slot >= 0 and _try_cast_skill(slot, norm): return
	if not norm["guard"]: _set_state("IDLE")


func _step_charge(dt: float, norm: Dictionary) -> void:
	_d_hold_timer += dt
	var full_time := 0.45 if (profile != null and profile.roster_id == "shanks") else 0.38
	if _d_hold_timer >= 0.14:
		if current_state_name != "CHARGE": _set_state("CHARGE")
		charge_ratio = clampf((_d_hold_timer - 0.14) / maxf(full_time - 0.14, 0.1), 0.0, 1.0)
	if (not norm["attack"]) or _d_hold_timer >= (full_time + 0.08):
		if _d_hold_timer < 0.14:
			charge_ratio = 0.0
			_combo_step = 1
			_start_move(profile.ground_combo[0], "ATTACK", "", true)
		elif charge_ratio >= 0.99:
			_full_charge_attack = true
			charge_ratio = 0.0
			_start_move(profile.charge_attack, "ATTACK", "", false)
		else:
			var partial := profile.charge_attack.duplicate() as MoveData
			partial.damage *= 0.65
			partial.breaks_guard = false
			partial.hit_reaction = "knee_drop"
			charge_ratio = 0.0
			_full_charge_attack = false
			_start_move(partial, "ATTACK", "", false)


func _step_active_move(dt: float, norm: Dictionary) -> void:
	if _cur_move == null:
		_set_state("IDLE")
		return
	if current_state_name == "ATTACK":
		if _just_pressed("attack", norm) and _combo_step > 0 and _combo_step < profile.ground_combo.size():
			_buffered_combo_next = true
		var slot := _detect_skill_slot_input(norm)
		if slot >= 0 and (_move_has_hit_opponent or _get_move_phase() == "recovery") and _try_cast_skill(slot, norm): return
	elif current_state_name == "SKILL":
		var nslot := _detect_skill_slot_input(norm)
		if nslot >= 0 and (_get_move_phase() == "recovery" or _move_has_hit_opponent) and _try_cast_skill(nslot, norm): return

	var phase := _get_move_phase()
	if phase == "startup":
		var sp := (_cur_move.lunge_speed if _state_timer >= 0.02 else 0.0) if _cur_skill_tag == "shanks_q_kamusari" else _cur_move.lunge_speed * 0.35
		velocity.x = facing_dir.x * sp
		velocity.z = facing_dir.z * sp
	elif phase == "active":
		if _cur_skill_tag == "lee_q_sonic_wave":
			if _hits_landed_this_move == 0:
				_hits_landed_this_move = 1
				_spawn_sonic_wave_projectile()
		else:
			velocity.x = facing_dir.x * _cur_move.lunge_speed
			velocity.z = facing_dir.z * _cur_move.lunge_speed
			_check_active_melee_hit()
	else:
		velocity.x = move_toward(velocity.x, 0.0, 28.0 * dt)
		velocity.z = move_toward(velocity.z, 0.0, 28.0 * dt)
		if _buffered_combo_next and _combo_step > 0 and _combo_step < profile.ground_combo.size():
			_buffered_combo_next = false
			var next_m := profile.ground_combo[_combo_step]
			_combo_step += 1
			_face_opponent_if_valid()
			_start_move(next_m, "ATTACK", "", true)
			return

	if _state_timer >= (_cur_startup + _cur_active + _cur_recovery):
		if _cur_skill_tag == "lee_e_tempest" and not _move_has_hit_opponent:
			skill_cooldowns[2] = skill_max_cooldowns[2]
		if current_state_name == "ATTACK" and _combo_step > 0 and _combo_step < 4:
			_combo_chain_timer = 0.32
		else:
			_combo_step = 0
		_cur_move = null
		_cur_skill_tag = ""
		_full_charge_attack = false
		velocity.x = 0.0
		velocity.z = 0.0
		_set_state("IDLE" if _is_grounded() else "JUMP")


func _try_cast_skill(slot: int, norm: Dictionary) -> bool:
	if profile == null or slot < 0 or slot >= profile.skills.size(): return false
	var sk := profile.skills[slot]
	var tag := sk.behavior_tag

	if tag == "lee_q_sonic_wave":
		if is_instance_valid(_opponent) and _opponent.q_mark_timer > 0.0:
			_opponent.q_mark_timer = 0.0
			_q_recast_pending = false
			skill_cooldowns[0] = sk.cooldown_sec
			_grant_lee_flurry()
			_q2_recent_timer = 0.8
			_cur_move = sk.move
			_cur_skill_tag = "lee_q2_resonating"
			_move_has_hit_opponent = false
			skill_triggered.emit(self, 0, sk)
			_set_state("SKILL_Q2")
			return true
		if skill_cooldowns[0] > 0.0 or bool(_q_proj.get("active", false)): return false
		_grant_lee_flurry()
		_face_opponent_if_valid()
		skill_triggered.emit(self, 0, sk)
		_start_move(sk.move, "SKILL", tag, false)
		return true

	if tag == "lee_w_safeguard":
		if skill_cooldowns[1] > 0.0: return false
		skill_cooldowns[1] = sk.cooldown_sec
		shield_hp = max_hp * 0.12
		shield_timer = 2.5
		invuln_timer = maxf(invuln_timer, 0.22)
		_grant_lee_flurry()
		var was_q2 := (current_state_name == "SKILL_Q2") or (_q2_recent_timer > 0.0)
		var is_insec := is_instance_valid(_opponent) and (_horiz_dist_to(_opponent) <= 4.8 or was_q2)
		var ward_pos: Vector3
		if is_insec:
			var opp_xz := Vector3(_opponent._my_pos().x, 0.0, _opponent._my_pos().z)
			var across := opp_xz - Vector3(_my_pos().x, 0.0, _my_pos().z)
			across = _flat_dir(-_opponent.facing_dir if across.length_squared() < 0.02 else across)
			ward_pos = _clamp_to_arena(opp_xz + across * 1.5, arena_radius - 0.20)
			_set_my_pos(Vector3(ward_pos.x, 0.0, ward_pos.z))
			facing_dir = _flat_dir(opp_xz - ward_pos)
		else:
			var d_dir := _read_move_dir(norm)
			if d_dir.length_squared() < 0.01: d_dir = facing_dir
			ward_pos = _clamp_to_arena(Vector3(_my_pos().x, 0.0, _my_pos().z) + d_dir * 4.5, arena_radius - 0.40)
			_set_my_pos(Vector3(ward_pos.x, 0.0, ward_pos.z))
			facing_dir = d_dir
		velocity = Vector3.ZERO
		_cur_move = sk.move
		_cur_skill_tag = tag
		skill_triggered.emit(self, 1, sk)
		ward_spawned.emit(self, ward_pos, is_insec)
		_set_state("SKILL_W")
		return true

	if tag == "lee_e_tempest":
		if is_instance_valid(_opponent) and _opponent.e_mark_timer > 0.0:
			_opponent.e_mark_timer = 0.0
			_e_recast_pending = false
			skill_cooldowns[2] = sk.cooldown_sec
			_grant_lee_flurry()
			var e2 := _make_runtime_move("lee_e2_cripple", "lee_skill_e", 0.09, 0.06, 0.16, 8.0, 0.06, Vector3(1.0, 0.0, 0.0), "knee_drop", false, 8.0, "lee_cripple_resonance")
			skill_triggered.emit(self, 2, sk)
			_start_move(e2, "SKILL", "lee_e2_cripple", false)
			return true
		if skill_cooldowns[2] > 0.0: return false
		_grant_lee_flurry()
		skill_triggered.emit(self, 2, sk)
		_start_move(sk.move, "SKILL", tag, false)
		return true

	if skill_cooldowns[slot] > 0.0: return false
	skill_cooldowns[slot] = sk.cooldown_sec
	if tag == "lee_r_dragons_rage": _grant_lee_flurry()
	if tag == "shanks_w_observation":
		observation_evade_timer = 0.55
		velocity.x = 0.0
		velocity.z = 0.0
		_cur_move = sk.move
		_cur_skill_tag = tag
		skill_triggered.emit(self, slot, sk)
		_set_state("SKILL_W_OBSERVATION")
		return true
	_face_opponent_if_valid()
	skill_triggered.emit(self, slot, sk)
	_start_move(sk.move, "SKILL", tag, false)
	return true


func _step_lee_q2(dt: float, norm: Dictionary) -> void:
	if _detect_skill_slot_input(norm) == 1 and _try_cast_skill(1, norm): return
	if not is_instance_valid(_opponent):
		_set_state("IDLE")
		return
	var opp_p := _opponent._my_pos()
	var my_p := _my_pos()
	var to_opp := opp_p - my_p
	if Vector2(to_opp.x, to_opp.z).length() > 0.05: facing_dir = _flat_dir(to_opp)
	if to_opp.length() <= maxf(0.92, 28.0 * dt) or _state_timer >= 0.90:
		_set_my_pos(Vector3(opp_p.x, 0.0 if opp_p.y <= 0.25 else opp_p.y, opp_p.z) - facing_dir * 0.72)
		velocity = Vector3.ZERO
		var miss := clampf(1.0 - (_opponent.hp / maxf(_opponent.max_hp, 1.0)), 0.0, 1.0)
		var opp_air := not _opponent._is_grounded() or _opponent.current_state_name in ["LAUNCH", "BOUNCE", "WALL_LAUNCH", "WALL_BOUNCE"]
		var q2_m := _make_runtime_move("lee_q2_resonating", "lee_skill_q", 0.02, 0.06, 0.12, 14.0 + 14.0 * miss, 0.09, Vector3(2.0, 5.5, 0.0) if opp_air else Vector3(1.6, 0.0, 0.0), "launch" if opp_air else "knee_drop", false, 1.5, "lee_resonating_strike")
		_opponent._receive_hit(self, q2_m, false)
		_move_has_hit_opponent = true
		_q2_recent_timer = 0.8
		_cur_move = null
		_cur_skill_tag = ""
		_set_state("IDLE" if _is_grounded() else "JUMP")
	else:
		velocity = to_opp.normalized() * 28.0
		_set_my_pos(my_p + velocity * dt)


func _step_lee_w(norm: Dictionary) -> void:
	var slot := _detect_skill_slot_input(norm)
	if slot >= 0 and slot != 1 and _try_cast_skill(slot, norm): return
	if _just_pressed("attack", norm):
		_combo_step = 1
		_start_move(profile.ground_combo[0], "ATTACK", "", true)
		return
	if _state_timer >= 0.12:
		_cur_move = null
		_cur_skill_tag = ""
		_set_state("IDLE")


func _spawn_sonic_wave_projectile() -> void:
	_face_opponent_if_valid()
	var dir := _flat_dir(facing_dir)
	var origin := _my_pos() + dir * 0.75 + Vector3(0.0, 1.05, 0.0)
	if is_instance_valid(_opponent):
		var aim := (_opponent._my_pos() + Vector3(0.0, 1.0, 0.0)) - origin
		if aim.length_squared() > 0.05: dir = aim.normalized()
	_q_proj = {"active": true, "pos": origin, "dir": dir, "traveled": 0.0}
	projectile_spawned.emit(self, {"origin": origin, "direction": dir, "speed": 22.0, "lifetime": 13.0 / 22.0, "vfx_tag": "sonic_wave"})


func _tick_projectile(dt: float) -> void:
	if not bool(_q_proj.get("active", false)): return
	var step_d := 22.0 * dt
	var pos: Vector3 = _q_proj["pos"] + _q_proj["dir"] * step_d
	var traveled: float = float(_q_proj["traveled"]) + step_d
	_q_proj["pos"] = pos
	_q_proj["traveled"] = traveled

	if is_instance_valid(_opponent) and _opponent.current_state_name != "KO":
		var opp_p := _opponent._my_pos()
		if Vector2(pos.x - opp_p.x, pos.z - opp_p.z).length() <= 1.13 and absf(pos.y - (opp_p.y + 1.0)) <= 1.85:
			_q_proj["active"] = false
			var q1_move := profile.skills[0].move if (profile != null and profile.skills.size() > 0) else MoveData.new()
			var res := _opponent._receive_hit(self, q1_move, false)
			if bool(res.get("connected", false)) and not bool(res.get("evaded", false)):
				_opponent.q_mark_timer = 3.0
				_q_recast_pending = true
				_move_has_hit_opponent = true
			else:
				skill_cooldowns[0] = skill_max_cooldowns[0]
			return
	if traveled >= 13.0:
		_q_proj["active"] = false
		skill_cooldowns[0] = skill_max_cooldowns[0]


func _check_active_melee_hit() -> void:
	if _cur_move == null or not is_instance_valid(_opponent) or _opponent.current_state_name == "KO": return
	var is_rush_2hit := (_cur_skill_tag == "shanks_r_red_hair_rush")
	if _hits_landed_this_move >= (2 if is_rush_2hit else 1): return
	if is_rush_2hit and _hits_landed_this_move == 1 and (_state_timer - _cur_startup) < (_cur_active * 0.48): return

	var fwd := _flat_dir(facing_dir)
	var right := Vector3(-fwd.z, 0.0, fwd.x)
	var hb := _my_pos() + fwd * _cur_move.hitbox_offset.x + Vector3(0.0, _cur_move.hitbox_offset.y, 0.0) + right * _cur_move.hitbox_offset.z
	var opp_p := _opponent._my_pos()
	var pad := 0.0 if _cur_move.hitbox_offset.x == 0.0 else 0.48
	if Vector2(hb.x - opp_p.x, hb.z - opp_p.z).length() > (_cur_move.hitbox_radius + pad) or absf(hb.y - (opp_p.y + 0.90)) > (_cur_move.hitbox_radius + 1.20):
		return

	var hit_move := _cur_move
	if is_rush_2hit:
		hit_move = _cur_move.duplicate() as MoveData
		hit_move.damage = 9.0 if _hits_landed_this_move == 0 else 15.0
		hit_move.hitstop_sec = 0.06 if _hits_landed_this_move == 0 else 0.10
		hit_move.hit_reaction = "light_stun" if _hits_landed_this_move == 0 else "launch"
		hit_move.knockback = Vector3(2.8, 0.5, 0.0) if _hits_landed_this_move == 0 else Vector3(3.2, 10.8, 0.0)

	var res := _opponent._receive_hit(self, hit_move, _full_charge_attack)
	if not bool(res.get("ignored", false)):
		_hits_landed_this_move += 1
		if bool(res.get("connected", false)):
			_move_has_hit_opponent = true
			if _active_flurry_attack:
				_active_flurry_attack = false
				var cdr := 0.4 if bool(res.get("guarded", false)) else 0.8
				for i in range(4): skill_cooldowns[i] = maxf(0.0, skill_cooldowns[i] - cdr)
			if _cur_skill_tag == "lee_e_tempest" and not bool(res.get("guarded", false)):
				_opponent.e_mark_timer = 3.0
				_e_recast_pending = true
			elif _cur_skill_tag == "lee_e2_cripple" and not bool(res.get("guarded", false)):
				_opponent.slow_ratio = 0.35
				_opponent.slow_timer = 2.5


func _receive_hit(attacker: FighterController, move: MoveData, is_full_charge: bool) -> Dictionary:
	if current_state_name == "KO" or invuln_timer > 0.0: return {"ignored": true, "connected": false}
	if current_state_name == "KNOCKDOWN":
		if not move.hits_downed_otg or _otg_used_this_down: return {"ignored": true, "connected": false}
		_otg_used_this_down = true

	if observation_evade_timer > 0.0:
		observation_evade_timer = 0.0
		future_sight_triggered.emit(self, attacker)
		var att_p := attacker._my_pos()
		var behind := _clamp_to_arena(Vector3(att_p.x, 0.0, att_p.z) - _flat_dir(attacker.facing_dir) * 1.6, arena_radius - 0.30)
		_set_my_pos(Vector3(behind.x, 0.0, behind.z))
		facing_dir = _flat_dir(Vector3(att_p.x, 0.0, att_p.z) - behind)
		invuln_timer = 0.28
		var cm := _make_runtime_move("shanks_w_counter", "sword_counter", 0.02, 0.08, 0.14, 20.0, 0.11, Vector3(1.6, 0.0, 0.0), "knee_drop", true, 2.0, "shanks_observation_haki")
		_cur_move = cm
		_cur_startup = 0.02
		_cur_active = 0.08
		_cur_recovery = 0.14
		_hits_landed_this_move = 1
		_set_state("FUTURE_SIGHT_COUNTER")
		attacker._receive_hit(self, cm, false)
		return {"ignored": false, "connected": false, "evaded": true}

	var world_pos := (_my_pos() + attacker._my_pos()) * 0.5 + Vector3(0.0, 1.05, 0.0)
	var att_dir := _flat_dir(_my_pos() - attacker._my_pos())
	if att_dir.length_squared() < 0.01: att_dir = _flat_dir(attacker.facing_dir)

	if current_state_name == "GUARD" and not move.breaks_guard:
		var is_jg := _guard_elapsed <= JUST_GUARD_WINDOW
		if not is_jg: velocity = att_dir * 2.6
		attacker.hit_landed.emit(attacker, self, {
			"damage": 0.0, "reaction": "none" if is_jg else "guard", "guarded": true, "guard_broken": false,
			"just_guarded": is_jg, "hitstop_sec": 0.08 if is_jg else 0.04, "world_pos": world_pos,
			"vfx_tag": move.vfx_tag, "move_id": move.move_id, "combo_count": 0, "is_heavy": false, "impact_frame": false,
		})
		if is_jg:
			invuln_timer = 0.26
			facing_dir = _flat_dir(attacker._my_pos() - _my_pos())
			if profile != null and profile.counter_attack != null:
				_start_move(profile.counter_attack, "COUNTER_ATTACK", "", false)
		return {"ignored": false, "connected": true, "guarded": true, "just_guarded": is_jg}

	var was_guard_broken := (current_state_name == "GUARD" and move.breaks_guard)
	# Lore Bible §2.3: Counter-hit during opponent attack/skill startup or active promotes Lee Sin Dash D to knee_drop
	var is_counter_hit := (
		_get_move_phase() in ["startup", "active"]
		or current_state_name in ["CHARGE_PREP", "CHARGE", "SKILL_Q2"]
	)
	var effective_move := move
	if move.move_id == "lee_dash_d" and is_counter_hit:
		effective_move = move.duplicate() as MoveData
		effective_move.hit_reaction = "knee_drop"

	var prev_hits := _combo_hits_taken
	var repeat_cnt := int(_combo_move_counts.get(effective_move.move_id, 0)) + 1
	_combo_move_counts[effective_move.move_id] = repeat_cnt
	_combo_hits_taken += 1

	var dmg_scale := 1.0 if prev_hits < 3 else maxf(0.30, 1.0 - 0.08 * float(prev_hits - 2))
	ips_gravity_scale = 1.0 if prev_hits < 3 else (1.0 + float(prev_hits - 2) * 0.15)
	var ips_triggered := (_combo_hits_taken >= 11) or (_combo_hits_taken >= 5 and repeat_cnt >= 3)

	var final_dmg := effective_move.damage * dmg_scale
	if shield_hp > 0.0 and shield_timer > 0.0:
		var absorbed := minf(shield_hp, final_dmg)
		shield_hp -= absorbed
		final_dmg -= absorbed
	hp = maxf(0.0, hp - final_dmg)
	attacker.combo_count += 1

	var is_imp := effective_move.move_id in ["shanks_q_kamusari", "shanks_e_conqueror", "lee_r_dragons_rage"] or (effective_move.move_id == "shanks_charge" and is_full_charge)
	var is_heavy := is_imp or was_guard_broken or effective_move.damage >= 18.0 or effective_move.hit_reaction in ["wall_launch", "bounce", "launch"]
	attacker.hit_landed.emit(attacker, self, {
		"damage": final_dmg, "reaction": "ips_escape" if ips_triggered else effective_move.hit_reaction,
		"guarded": false, "guard_broken": was_guard_broken, "just_guarded": false,
		"counter_hit": is_counter_hit,
		"hitstop_sec": effective_move.hitstop_sec, "world_pos": world_pos, "vfx_tag": effective_move.vfx_tag,
		"move_id": effective_move.move_id, "combo_count": attacker.combo_count, "is_heavy": is_heavy,
		"impact_frame": is_imp, "ips_triggered": ips_triggered, "ips_damage_scale": dmg_scale,
	})

	if hp <= 0.0:
		velocity = att_dir * 4.5
		_set_state("KO")
		ko_triggered.emit(self)
		return {"ignored": false, "connected": true, "guarded": false}
	if ips_triggered:
		invuln_timer = 0.40
		velocity = att_dir * 7.5 + Vector3(0.0, 5.2, 0.0)
		var ip := _my_pos()
		ip.y = maxf(ip.y, 0.12)
		_set_my_pos(ip)
		_reset_combo_victim_tracking()
		_set_state("UKEMI")
		return {"ignored": false, "connected": true, "guarded": false, "ips_triggered": true}

	_apply_hit_reaction(effective_move, att_dir)
	return {"ignored": false, "connected": true, "guarded": false}


func _apply_hit_reaction(move: MoveData, att_dir: Vector3) -> void:
	charge_ratio = 0.0
	_cur_move = null
	_cur_skill_tag = ""
	facing_dir = -att_dir
	var p := _my_pos()
	match move.hit_reaction:
		"knee_drop":
			_stun_timer = 1.15 if move.move_id == "shanks_e_conqueror" else 1.08
			velocity = att_dir * minf(move.knockback.x, 1.8)
			_set_state("KNEE_DROP")
		"launch":
			p.y = maxf(p.y, 0.10)
			_set_my_pos(p)
			velocity = att_dir * move.knockback.x + Vector3(0.0, maxf(move.knockback.y, 9.8), 0.0)
			_set_state("LAUNCH")
		"bounce":
			if p.y > 0.25 and move.knockback.y < 0.0:
				velocity = att_dir * move.knockback.x + Vector3(0.0, move.knockback.y, 0.0)
				_set_state("BOUNCE_SLAM")
			else:
				p.y = maxf(p.y, 0.10)
				_set_my_pos(p)
				velocity = att_dir * maxf(move.knockback.x, 1.4) + Vector3(0.0, maxf(absf(move.knockback.y), 8.8), 0.0)
				_set_state("BOUNCE")
		"wall_launch":
			p.y = maxf(p.y, 0.45)
			_set_my_pos(p)
			velocity = att_dir * maxf(move.knockback.x, 22.0) + Vector3(0.0, maxf(move.knockback.y, 4.5), 0.0)
			_set_state("WALL_LAUNCH")
		"knockdown":
			p.y = 0.0
			_set_my_pos(p)
			_stun_timer = 0.95
			velocity = att_dir * (move.knockback.x * 0.40)
			_set_state("KNOCKDOWN")
		_:
			_stun_timer = maxf(_stun_timer, 0.34)
			velocity.x = att_dir.x * move.knockback.x
			velocity.z = att_dir.z * move.knockback.x
			if current_state_name != "KNEE_DROP": _set_state("HITSTUN")


func _apply_physics_and_arena(dt: float) -> void:
	if current_state_name == "SKILL_Q2": return
	var pos := _my_pos()
	if current_state_name == "WALL_LAUNCH":
		velocity.y -= GRAVITY * 0.18 * dt
		pos += velocity * dt
		pos.y = maxf(pos.y, 0.35)
		if Vector2(pos.x, pos.z).length() >= (arena_radius - 0.38):
			var wall_dir := Vector3(pos.x, 0.0, pos.z).normalized()
			var wall_pos := wall_dir * arena_radius + Vector3(0.0, pos.y, 0.0)
			pos.x = wall_dir.x * (arena_radius - 0.42)
			pos.z = wall_dir.z * (arena_radius - 0.42)
			_set_my_pos(pos)
			hp = maxf(0.0, hp - WALL_BOUNCE_DAMAGE)
			wall_bounce_triggered.emit(self, wall_pos, WALL_BOUNCE_DAMAGE)
			if hp <= 0.0:
				velocity = -wall_dir * 4.0
				_set_state("KO")
				ko_triggered.emit(self)
			else:
				velocity = -wall_dir * 7.8 + Vector3(0.0, 9.6, 0.0)
				_set_state("WALL_BOUNCE")
			return
		_set_my_pos(pos)
		return

	if not _is_grounded() or velocity.y > 0.0:
		var g_mul := ips_gravity_scale if current_state_name in ["LAUNCH", "BOUNCE", "WALL_BOUNCE"] else 1.0
		velocity.y -= GRAVITY * g_mul * dt

	if is_inside_tree() and not _in_simulated_step:
		move_and_slide()
		pos = global_position
	else:
		pos += velocity * dt

	if pos.y <= 0.0 and velocity.y <= 0.0:
		pos.y = 0.0
		velocity.y = 0.0
	if current_state_name in ["ATTACK", "SKILL"] and is_instance_valid(_opponent) and _cur_skill_tag != "shanks_q_kamusari":
		var op := _opponent._my_pos()
		var sep := Vector2(pos.x - op.x, pos.z - op.z)
		if sep.length() < 0.78 and sep.length() > 0.001 and absf(pos.y - op.y) < 1.2:
			var push := sep.normalized() * 0.78
			pos.x = op.x + push.x
			pos.z = op.z + push.y
	pos = _clamp_to_arena(pos, arena_radius - 0.38)
	_set_my_pos(pos)


func _start_move(move: MoveData, state_label: String, skill_tag: String, allow_flurry: bool) -> void:
	_cur_move = move
	_cur_skill_tag = skill_tag
	_cur_startup = move.startup_sec
	_cur_active = move.active_sec
	_cur_recovery = move.recovery_sec
	_hits_landed_this_move = 0
	_move_has_hit_opponent = false
	_buffered_combo_next = false
	_active_flurry_attack = false
	if allow_flurry and flurry_stacks > 0 and profile != null and profile.roster_id == "lee_sin":
		flurry_stacks -= 1
		if flurry_stacks <= 0: flurry_timer = 0.0
		_cur_startup *= 0.65
		_cur_recovery *= 0.65
		_active_flurry_attack = true
	_set_state(state_label)


func _make_runtime_move(id: String, clip: String, st: float, ac: float, rc: float, dmg: float, hs: float, kb: Vector3, rx: String, brk: bool, rad: float, vfx: String) -> MoveData:
	var m := MoveData.new()
	m.move_id = id
	m.anim_clip = clip
	m.startup_sec = st
	m.active_sec = ac
	m.recovery_sec = rc
	m.damage = dmg
	m.hitstop_sec = hs
	m.knockback = kb
	m.hit_reaction = rx
	m.breaks_guard = brk
	m.hitbox_offset = Vector3.ZERO
	m.hitbox_radius = rad
	m.vfx_tag = vfx
	return m


func _grant_lee_flurry() -> void:
	flurry_stacks = 2
	flurry_timer = 3.0


func _can_trigger_ukemi() -> bool:
	if current_state_name in ["LAUNCH", "BOUNCE", "WALL_BOUNCE"]:
		return _state_timer > 0.12 and velocity.y <= 0.0 and _my_pos().y <= 1.15
	return current_state_name == "KNOCKDOWN" and _state_timer <= 0.22


func _enter_ukemi(norm: Dictionary) -> void:
	var tech_dir := _read_move_dir(norm)
	if tech_dir.length_squared() < 0.01: tech_dir = -facing_dir
	invuln_timer = 0.30
	var p := _my_pos()
	p.y = maxf(p.y, 0.08)
	_set_my_pos(p)
	velocity = tech_dir * 6.4 + Vector3(0.0, 4.4, 0.0)
	_reset_combo_victim_tracking()
	_set_state("UKEMI")


func _recover_to_idle() -> void:
	_reset_combo_victim_tracking()
	velocity = Vector3.ZERO
	_set_state("IDLE")


func _reset_combo_victim_tracking() -> void:
	_otg_used_this_down = false
	_combo_hits_taken = 0
	_combo_move_counts.clear()
	ips_gravity_scale = 1.0
	if is_instance_valid(_opponent): _opponent.combo_count = 0


func _detect_skill_slot_input(norm: Dictionary) -> int:
	if _just_pressed("skill_weapon", norm): return 0
	if _just_pressed("skill_armor", norm): return 1
	if _just_pressed("skill_helm", norm): return 2
	if _just_pressed("skill_cloak", norm): return 3
	var a_on := bool(norm["jump"])
	var s_on := bool(norm["guard"])
	var d_on := bool(norm["attack"])
	if not (_just_pressed("jump", norm) or _just_pressed("guard", norm) or _just_pressed("attack", norm)): return -1
	if a_on and s_on and d_on: return 1
	if s_on and d_on and not a_on: return 0
	if a_on and d_on and not s_on and absf(float(_last_btn_press_time["jump"]) - float(_last_btn_press_time["attack"])) <= 0.06: return 2
	if a_on and s_on and not d_on and (_just_pressed("jump", norm) or absf(float(_last_btn_press_time["jump"]) - float(_last_btn_press_time["guard"])) <= 0.06): return 3
	return -1


func _normalize_actions(raw: Dictionary) -> Dictionary:
	var out := {
		"left": bool(raw.get("move_left", raw.get("left", false))),
		"right": bool(raw.get("move_right", raw.get("right", false))),
		"up": bool(raw.get("move_up", raw.get("up", false))),
		"down": bool(raw.get("move_down", raw.get("down", false))),
		"jump": bool(raw.get("jump", raw.get("a", false))),
		"guard": bool(raw.get("guard", raw.get("s", false))),
		"attack": bool(raw.get("attack", raw.get("d", false))),
		"skill_weapon": bool(raw.get("skill_weapon", raw.get("q", false))),
		"skill_armor": bool(raw.get("skill_armor", raw.get("w", false))),
		"skill_helm": bool(raw.get("skill_helm", raw.get("e", false))),
		"skill_cloak": bool(raw.get("skill_cloak", raw.get("r", false))),
		"swap_1": bool(raw.get("swap_1", raw.get("1", false))),
		"swap_2": bool(raw.get("swap_2", raw.get("2", false))),
	}
	for k in ["jump", "guard", "attack"]:
		if out[k] and not bool(_prev_actions.get(k, false)): _last_btn_press_time[k] = _elapsed
	return out


func _gather_live_actions() -> Dictionary:
	var out := {}
	for act in ["move_left", "move_right", "move_up", "move_down", "jump", "guard", "attack", "skill_weapon", "skill_armor", "skill_helm", "skill_cloak", "swap_1", "swap_2"]:
		out[act] = InputMap.has_action(act) and Input.is_action_pressed(act)
	return out


func _compute_ai_actions(dt: float) -> Dictionary:
	if ai_mode != "spar" or not is_instance_valid(_opponent) or _opponent.current_state_name == "KO": return {}
	_ai_timer += dt
	var to_opp := _opponent._my_pos() - _my_pos()
	var dist := Vector2(to_opp.x, to_opp.z).length()
	if _can_trigger_ukemi(): return {"jump": int(_ai_timer * 10.0) % 2 == 0}
	if dist < 2.8 and _opponent._get_move_phase() in ["startup", "active"]:
		return {"skill_armor": true} if (profile != null and profile.roster_id == "shanks" and skill_cooldowns[1] <= 0.0) else {"guard": true}
	if dist > 2.3:
		var m := {"move_right": to_opp.x > 0.25, "move_left": to_opp.x < -0.25, "move_down": to_opp.z > 0.25, "move_up": to_opp.z < -0.25}
		if profile != null and profile.roster_id == "lee_sin" and skill_cooldowns[0] <= 0.0 and int(_ai_timer * 6.0) % 5 == 0: m["skill_weapon"] = true
		return m
	var pulse := int(_ai_timer * 8.0) % 2 == 0
	var sk_keys := ["skill_weapon", "skill_helm", "skill_cloak"]
	var slot_map := [0, 2, 3]
	var pick := _ai_slot_cycle % 3
	if pulse and skill_cooldowns[slot_map[pick]] <= 0.0:
		_ai_slot_cycle += 1
		return {sk_keys[pick]: true}
	return {"attack": pulse}


func _check_double_tap_dash(norm: Dictionary) -> Vector3:
	var dirs := {"left": Vector3.LEFT, "right": Vector3.RIGHT, "up": Vector3.FORWARD, "down": Vector3.BACK}
	for k in dirs.keys():
		if _just_pressed(k, norm):
			var prev_t := float(_last_tap_time[k])
			_last_tap_time[k] = _elapsed
			if (_elapsed - prev_t) <= DOUBLE_TAP_WINDOW:
				_last_tap_time[k] = -10.0
				var m := _read_move_dir(norm)
				return m if m.length_squared() > 0.01 else dirs[k]
	return Vector3.ZERO


func _read_move_dir(norm: Dictionary) -> Vector3:
	var v := Vector3((1.0 if norm["right"] else 0.0) - (1.0 if norm["left"] else 0.0), 0.0, (1.0 if norm["down"] else 0.0) - (1.0 if norm["up"] else 0.0))
	return v.normalized() if v.length_squared() > 0.001 else Vector3.ZERO


func _just_pressed(key: String, norm: Dictionary) -> bool:
	return bool(norm.get(key, false)) and not bool(_prev_actions.get(key, false))


func _get_move_phase() -> String:
	if _cur_move == null or not (current_state_name in ["ATTACK", "SKILL", "COUNTER_ATTACK", "FUTURE_SIGHT_COUNTER"]): return "none"
	if _state_timer < _cur_startup: return "startup"
	if _state_timer < (_cur_startup + _cur_active): return "active"
	return "recovery"


func _get_move_phase_t(phase: String) -> float:
	if phase == "startup": return clampf(_state_timer / maxf(_cur_startup, 0.001), 0.0, 1.0)
	if phase == "active": return clampf((_state_timer - _cur_startup) / maxf(_cur_active, 0.001), 0.0, 1.0)
	if phase == "recovery": return clampf((_state_timer - _cur_startup - _cur_active) / maxf(_cur_recovery, 0.001), 0.0, 1.0)
	return 0.0


func _set_state(next_state: String) -> void:
	if current_state_name == next_state and next_state in ["IDLE", "WALK"]: return
	var old := current_state_name
	current_state_name = next_state
	_state_timer = 0.0
	if old != next_state: state_changed.emit(self, old, next_state)


func _is_grounded() -> bool:
	return (is_inside_tree() and not _in_simulated_step and is_on_floor()) or (_my_pos().y <= 0.02 and velocity.y <= 0.05)


func _my_pos() -> Vector3: return global_position if is_inside_tree() else position


func _set_my_pos(p: Vector3) -> void:
	if is_inside_tree(): global_position = p
	else: position = p


func _horiz_dist_to(other: FighterController) -> float:
	var a := _my_pos()
	var b := other._my_pos()
	return Vector2(a.x - b.x, a.z - b.z).length()


func _face_opponent_if_valid() -> void:
	if is_instance_valid(_opponent):
		var d := _opponent._my_pos() - _my_pos()
		if Vector2(d.x, d.z).length_squared() > 0.001: facing_dir = _flat_dir(d)


func _flat_dir(v: Vector3) -> Vector3:
	var f := Vector3(v.x, 0.0, v.z)
	return f.normalized() if f.length_squared() > 0.0001 else Vector3.RIGHT


func _clamp_to_arena(p: Vector3, max_r: float) -> Vector3:
	var h := Vector2(p.x, p.z)
	if h.length() > max_r:
		var c := h.normalized() * max_r
		return Vector3(c.x, p.y, c.y)
	return p


func _sync_rig(dt: float) -> void:
	if is_instance_valid(_rig_adapter) and _rig_adapter.has_method("sync_pose"):
		_rig_adapter.call("sync_pose", get_visual_pose_hint(), dt)
