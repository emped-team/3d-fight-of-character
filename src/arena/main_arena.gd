class_name MainArena
extends Node3D

## Main Vertical Slice Arena Orchestrator (Lee Sin vs Shanks).
## Safely loads parallel-worker modules (FighterController, CharacterRigAdapter) at runtime via load()
## and connects both Wave 1 & Wave 2 FighterController signals via has_signal() guards.

const TrainingColosseumScript := preload("res://src/arena/training_colosseum.gd")
const CombatCameraScript := preload("res://src/camera/combat_camera.gd")
const GameFeelManagerScript := preload("res://src/vfx/game_feel_manager.gd")
const CombatVFXManagerScript := preload("res://src/vfx/combat_vfx_manager.gd")
const CombatSFXEngineScript := preload("res://src/audio/combat_sfx_engine.gd")
const CombatHUDScript := preload("res://src/ui/combat_hud.gd")

const CEL_SHADER_PATH := "res://shaders/anime_character_cel.gdshader"
const OUTLINE_SHADER_PATH := "res://shaders/anime_outline.gdshader"
const FIGHTER_CONTROLLER_PATH := "res://src/combat/fighter_controller.gd"
const RIG_ADAPTER_PATH := "res://src/rig/character_rig_adapter.gd"

var colosseum: Node3D
var combat_camera: Camera3D
var game_feel: Node
var vfx_manager: Node3D
var sfx_engine: Node
var combat_hud: CanvasLayer

var p1_fighter: Node3D
var p2_fighter: Node3D

var _cel_shader: Shader
var _outline_shader: Shader
var _ai_mode: String = "dummy"
var _has_real_fighters: bool = false
var _tag_combo_window: float = 0.0
var _last_wall_bounce_msec: int = -1000


func _ready() -> void:
	_cel_shader = load(CEL_SHADER_PATH) as Shader
	_outline_shader = load(OUTLINE_SHADER_PATH) as Shader

	_setup_stage_and_systems()
	_setup_fighters_runtime()
	_wire_camera_and_hud()


func _process(delta: float) -> void:
	var real_dt := clampf(delta / maxf(Engine.time_scale, 0.01), 0.0, 0.1)
	if _tag_combo_window > 0.0:
		_tag_combo_window = maxf(_tag_combo_window - real_dt, 0.0)
	if is_instance_valid(combat_hud) and combat_hud.has_method("refresh_from_fighters"):
		combat_hud.call("refresh_from_fighters", delta)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ai_toggle"):
		toggle_ai_mode()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("reset_arena"):
		reset_arena()
		get_viewport().set_input_as_handled()
		return

	# Safe direct key fallback if InputMap actions were stripped in minimal test harnesses
	if event is InputEventKey and event.pressed and not event.echo:
		var key_ev := event as InputEventKey
		if key_ev.keycode == KEY_F5:
			toggle_ai_mode()
		elif key_ev.keycode == KEY_BACKSPACE:
			reset_arena()


func toggle_ai_mode() -> String:
	_ai_mode = "spar" if _ai_mode == "dummy" else "dummy"
	if is_instance_valid(p2_fighter) and _has_real_fighters:
		p2_fighter.set("ai_mode", _ai_mode)
	if is_instance_valid(combat_hud):
		combat_hud.call("set_ai_mode", _ai_mode)
		var label := "AI MODE · SPAR (전투 AI 활성)" if _ai_mode == "spar" else "AI MODE · TRAINING DUMMY"
		var col := Color(1.0, 0.72, 0.24) if _ai_mode == "spar" else Color(0.54, 0.88, 1.0)
		combat_hud.call("show_banner", label, col, 1.1)
	return _ai_mode


func reset_arena() -> void:
	var spawns: Dictionary = colosseum.call("get_spawn_positions") if is_instance_valid(colosseum) else {
		"p1": Vector3(-3.2, 0.0, 0.0),
		"p2": Vector3(3.2, 0.0, 0.0),
	}

	_tag_combo_window = 0.0
	_last_wall_bounce_msec = -1000
	if is_instance_valid(vfx_manager):
		vfx_manager.call("clear_all")
	if is_instance_valid(game_feel):
		game_feel.call("reset")
	if is_instance_valid(sfx_engine):
		sfx_engine.call("reset")

	if _has_real_fighters:
		if is_instance_valid(p1_fighter) and p1_fighter.has_method("reset_for_training"):
			p1_fighter.call("reset_for_training", spawns["p1"], Vector3.RIGHT)
		if is_instance_valid(p2_fighter) and p2_fighter.has_method("reset_for_training"):
			p2_fighter.call("reset_for_training", spawns["p2"], Vector3.LEFT)
	else:
		if is_instance_valid(p1_fighter):
			p1_fighter.global_position = spawns["p1"]
		if is_instance_valid(p2_fighter):
			p2_fighter.global_position = spawns["p2"]

	if is_instance_valid(combat_camera):
		combat_camera.call("reset")
	if is_instance_valid(combat_hud):
		combat_hud.call("reset_hud")
		if combat_hud.has_method("clear_transient_banners"):
			combat_hud.call("clear_transient_banners")


func get_ai_mode() -> String:
	return _ai_mode


func connect_fighter_signals(fighter: Node3D) -> void:
	_connect_fighter_signals(fighter)


func _setup_stage_and_systems() -> void:
	colosseum = TrainingColosseumScript.new()
	colosseum.name = "TrainingColosseum"
	add_child(colosseum)

	combat_camera = CombatCameraScript.new()
	combat_camera.name = "CombatCamera"
	add_child(combat_camera)
	combat_camera.make_current()

	game_feel = GameFeelManagerScript.new()
	game_feel.name = "GameFeelManager"
	add_child(game_feel)
	game_feel.call("bind_camera", combat_camera)

	vfx_manager = CombatVFXManagerScript.new()
	vfx_manager.name = "CombatVFXManager"
	add_child(vfx_manager)

	sfx_engine = CombatSFXEngineScript.new()
	sfx_engine.name = "CombatSFXEngine"
	add_child(sfx_engine)

	# Wire Future Sight bullet-time audio lowpass filter (450Hz LPF) cleanly
	if game_feel.has_signal("bullet_time_started"):
		game_feel.connect("bullet_time_started", Callable(self, "_on_bullet_time_started"))
	if game_feel.has_signal("bullet_time_ended"):
		game_feel.connect("bullet_time_ended", Callable(self, "_on_bullet_time_ended"))

	combat_hud = CombatHUDScript.new()
	combat_hud.name = "CombatHUD"
	add_child(combat_hud)


func _setup_fighters_runtime() -> void:
	var spawns: Dictionary = colosseum.call("get_spawn_positions")
	var arena_r: float = float(colosseum.call("get_arena_radius"))

	var fighter_script: Script = null
	if ResourceLoader.exists(FIGHTER_CONTROLLER_PATH):
		fighter_script = load(FIGHTER_CONTROLLER_PATH) as Script

	if fighter_script == null:
		# Graceful fallback during isolated parallel builds when Worker A hasn't landed yet
		_has_real_fighters = false
		p1_fighter = Node3D.new()
		p1_fighter.name = "PreviewAnchorP1"
		add_child(p1_fighter)
		p1_fighter.global_position = spawns["p1"]

		p2_fighter = Node3D.new()
		p2_fighter.name = "PreviewAnchorP2"
		add_child(p2_fighter)
		p2_fighter.global_position = spawns["p2"]
		return

	_has_real_fighters = true
	p1_fighter = _spawn_fighter(fighter_script, "p1", 0, true, "lee_sin", spawns["p1"], Vector3.RIGHT, arena_r)
	p2_fighter = _spawn_fighter(fighter_script, "p2", 1, false, "shanks", spawns["p2"], Vector3.LEFT, arena_r)

	if p1_fighter.has_method("set_opponent"):
		p1_fighter.call("set_opponent", p2_fighter)
	if p2_fighter.has_method("set_opponent"):
		p2_fighter.call("set_opponent", p1_fighter)


func _spawn_fighter(
	fighter_script: Script,
	fid: String,
	team_id: int,
	is_player: bool,
	roster_id: String,
	spawn_pos: Vector3,
	facing: Vector3,
	arena_r: float
) -> Node3D:
	var fighter := fighter_script.new() as Node3D
	fighter.name = "Fighter_%s" % fid.to_upper()
	fighter.set("fighter_id", fid)
	fighter.set("team_id", team_id)
	fighter.set("is_player_controlled", is_player)
	fighter.set("ai_mode", _ai_mode)
	fighter.set("arena_radius", arena_r)
	add_child(fighter)

	if fighter.has_method("load_fighter_profile"):
		fighter.call("load_fighter_profile", roster_id)
	_attach_or_rebind_rig(fighter, roster_id)
	if fighter.has_method("reset_for_training"):
		fighter.call("reset_for_training", spawn_pos, facing)

	_connect_fighter_signals(fighter)
	return fighter


func _attach_or_rebind_rig(fighter: Node3D, roster_id: String) -> void:
	if not ResourceLoader.exists(RIG_ADAPTER_PATH):
		return
	var rig_script := load(RIG_ADAPTER_PATH) as Script
	if rig_script == null:
		return

	var adapter: Node3D = null
	if fighter.has_meta("rig_adapter"):
		var existing = fighter.get_meta("rig_adapter")
		if is_instance_valid(existing):
			adapter = existing as Node3D

	if adapter == null:
		adapter = rig_script.new() as Node3D
		adapter.name = "CharacterRigAdapter"
		fighter.add_child(adapter)
		fighter.set_meta("rig_adapter", adapter)

	var accent := Color(0.24, 0.88, 0.76) if roster_id == "lee_sin" else Color(0.94, 0.18, 0.22)
	var secondary := Color(0.96, 0.78, 0.26) if roster_id == "lee_sin" else Color(0.12, 0.11, 0.16)
	var weapon_kind := "unarmed" if roster_id == "lee_sin" else "sword"

	var profile = fighter.get("profile")
	if profile != null:
		var p_acc = profile.get("accent_color")
		var p_sec = profile.get("secondary_color")
		var p_wpn = profile.get("weapon_kind")
		if p_acc is Color:
			accent = p_acc
		if p_sec is Color:
			secondary = p_sec
		if p_wpn is String and not p_wpn.is_empty():
			weapon_kind = p_wpn

	if adapter.has_method("bind_character"):
		adapter.call("bind_character", roster_id, accent, secondary, weapon_kind)
	if adapter.has_method("apply_cel_shader") and _cel_shader != null and _outline_shader != null:
		adapter.call("apply_cel_shader", _cel_shader, _outline_shader)
	if fighter.has_method("set_rig_adapter"):
		fighter.call("set_rig_adapter", adapter)


func _connect_fighter_signals(fighter: Node3D) -> void:
	var signal_map := {
		"hit_landed": "_on_fighter_hit_landed",
		"state_changed": "_on_fighter_state_changed",
		"skill_triggered": "_on_fighter_skill_triggered",
		"projectile_spawned": "_on_fighter_projectile_spawned",
		"swap_completed": "_on_fighter_swap_completed",
		"ko_triggered": "_on_fighter_ko_triggered",
		"future_sight_triggered": "_on_fighter_future_sight_triggered",
		"ward_spawned": "_on_fighter_ward_spawned",
		"wall_bounce_triggered": "_on_fighter_wall_bounce_triggered",
	}
	for sig_name in signal_map.keys():
		if fighter.has_signal(sig_name):
			var cb := Callable(self, signal_map[sig_name])
			if not fighter.is_connected(sig_name, cb):
				fighter.connect(sig_name, cb)


func _wire_camera_and_hud() -> void:
	if is_instance_valid(combat_camera):
		combat_camera.call("set_targets", p1_fighter, p2_fighter)
	if is_instance_valid(combat_hud):
		combat_hud.call("bind_fighters", p1_fighter, p2_fighter)
		combat_hud.call("set_ai_mode", _ai_mode)


func _on_bullet_time_started(_duration: float, _slow_scale: float) -> void:
	if is_instance_valid(sfx_engine) and sfx_engine.has_method("set_bullet_time_filter"):
		sfx_engine.call("set_bullet_time_filter", true)


func _on_bullet_time_ended() -> void:
	if is_instance_valid(sfx_engine) and sfx_engine.has_method("set_bullet_time_filter"):
		sfx_engine.call("set_bullet_time_filter", false)


func _on_fighter_hit_landed(attacker: Node3D, victim: Node3D, hit_info: Dictionary) -> void:
	var att_pos := attacker.global_position if is_instance_valid(attacker) else Vector3.ZERO
	var vic_pos := victim.global_position if is_instance_valid(victim) else Vector3.ZERO
	var att_roster := _get_fighter_roster_id(attacker)

	if is_instance_valid(game_feel):
		game_feel.call("on_hit_landed", hit_info, att_pos, vic_pos)
	if is_instance_valid(vfx_manager):
		vfx_manager.call("spawn_for_hit", hit_info, att_pos, vic_pos)
		var guarded := bool(hit_info.get("guarded", false))
		var move_l := str(hit_info.get("move_id", "")).to_lower()
		var vfx_l := str(hit_info.get("vfx_tag", "")).to_lower()
		var is_q1_sonic := (
			(move_l.contains("sonic") or vfx_l.contains("sonic"))
			and not move_l.contains("q2")
			and not move_l.contains("resonat")
		)
		if is_q1_sonic and not guarded:
			vfx_manager.call("spawn_sonic_mark_ring", vic_pos + Vector3(0.0, 1.15, 0.0), 3.0, victim)
	if is_instance_valid(sfx_engine) and sfx_engine.has_method("play_for_hit"):
		sfx_engine.call("play_for_hit", hit_info, att_roster)
	if is_instance_valid(victim) and victim.has_meta("rig_adapter"):
		var rig = victim.get_meta("rig_adapter")
		if is_instance_valid(rig) and rig.has_method("trigger_hit_flash"):
			rig.call("trigger_hit_flash", 0.09)
	if is_instance_valid(combat_hud):
		var is_p1 := (attacker == p1_fighter)
		combat_hud.call("notify_hit", is_p1, hit_info)
		_emit_hit_callout_if_signature(is_p1, hit_info)


func _on_fighter_state_changed(fighter: Node3D, _old_state: String, new_state: String) -> void:
	if not is_instance_valid(fighter) or not is_instance_valid(vfx_manager):
		return
	var state_l := new_state.to_lower()
	if state_l.contains("wall_bounce") or state_l.contains("wall_splat") or state_l == "splat":
		var now_ms := Time.get_ticks_msec()
		if now_ms - _last_wall_bounce_msec >= 150:
			var pos := fighter.global_position + Vector3(0.0, 1.0, 0.0)
			var inward := Vector3(-pos.x, 0.0, -pos.z)
			inward = inward.normalized() if inward.length_squared() > 0.001 else Vector3.LEFT
			_handle_wall_bounce(pos, inward)
	elif state_l.contains("bounce"):
		vfx_manager.call("spawn_shockwave_ring", Vector3(fighter.global_position.x, 0.08, fighter.global_position.z), Color(0.98, 0.80, 0.32), 2.6, 0.28, Vector3.UP)


func _on_fighter_skill_triggered(fighter: Node3D, slot_index: int, skill: Variant) -> void:
	if not is_instance_valid(fighter):
		return
	var facing: Vector3 = _get_fighter_facing(fighter)
	var roster_id := _get_fighter_roster_id(fighter)

	var behavior_tag := ""
	var display_name := ""
	if skill != null:
		behavior_tag = str(skill.get("behavior_tag"))
		display_name = str(skill.get("display_name"))

	var accent := Color(0.28, 0.94, 0.84) if fighter == p1_fighter else Color(0.98, 0.18, 0.22)
	var profile = fighter.get("profile")
	if profile != null and profile.get("accent_color") is Color:
		accent = profile.get("accent_color")

	if is_instance_valid(vfx_manager):
		vfx_manager.call("spawn_for_skill", fighter.global_position, facing, behavior_tag, accent)
	if is_instance_valid(sfx_engine) and sfx_engine.has_method("play_for_skill"):
		sfx_engine.call("play_for_skill", behavior_tag, roster_id)
	if is_instance_valid(combat_hud):
		combat_hud.call("notify_skill", fighter == p1_fighter, slot_index, display_name)
		if behavior_tag.to_lower().contains("conqueror"):
			combat_hud.call("show_callout", "conqueror_haki")


func _on_fighter_projectile_spawned(_owner_fighter: Node3D, info: Dictionary) -> void:
	if is_instance_valid(vfx_manager):
		vfx_manager.call("spawn_for_projectile", info)
	if is_instance_valid(sfx_engine):
		var tag := str(info.get("vfx_tag", "sonic_wave")).to_lower()
		var sfx_id := "shanks_kamusari" if (tag.contains("haki") or tag.contains("kamusari")) else "lee_sonic_ping"
		sfx_engine.call("play_sfx", sfx_id, 0.05)


func _on_fighter_swap_completed(fighter: Node3D, new_roster_id: String) -> void:
	if is_instance_valid(fighter):
		_attach_or_rebind_rig(fighter, new_roster_id)
		if is_instance_valid(vfx_manager):
			var swap_col := Color(0.173, 0.902, 0.847) if new_roster_id == "lee_sin" else Color(0.902, 0.098, 0.180)
			vfx_manager.call("spawn_shockwave_ring", fighter.global_position + Vector3(0.0, 0.15, 0.0), swap_col, 3.0, 0.30, Vector3.UP)
	if is_instance_valid(sfx_engine):
		sfx_engine.call("play_sfx", "tag_swap", 0.04)
	if fighter == p1_fighter:
		_tag_combo_window = 2.2
		if is_instance_valid(combat_hud):
			combat_hud.call("notify_swap", new_roster_id)


func _on_fighter_future_sight_triggered(a0: Variant = null, a1: Variant = null, a2: Variant = null, _a3: Variant = null) -> void:
	var pos := Vector3.ZERO
	var facing := Vector3.RIGHT
	for arg in [a0, a1, a2]:
		if arg is Node3D and is_instance_valid(arg):
			pos = (arg as Node3D).global_position
			facing = _get_fighter_facing(arg as Node3D)
			break
	for arg in [a0, a1, a2]:
		if arg is Vector3:
			pos = arg
			break

	if is_instance_valid(game_feel):
		game_feel.call("trigger_future_sight_bullet_time", 0.35, 0.22)
	if is_instance_valid(vfx_manager):
		vfx_manager.call("spawn_future_sight_afterimage", pos, facing, 0.48)
	if is_instance_valid(sfx_engine):
		sfx_engine.call("play_sfx", "shanks_future_sight", 0.03)
	if is_instance_valid(combat_hud):
		combat_hud.call("show_callout", "future_sight")


func _on_fighter_ward_spawned(a0: Variant = null, a1: Variant = null, a2: Variant = null, _a3: Variant = null) -> void:
	var ward_pos := Vector3.ZERO
	var found_vec := false
	for arg in [a0, a1, a2]:
		if arg is Vector3:
			ward_pos = arg
			found_vec = true
			break
	if not found_vec:
		for arg in [a0, a1, a2]:
			if arg is Node3D and is_instance_valid(arg):
				ward_pos = (arg as Node3D).global_position
				break

	if is_instance_valid(vfx_manager):
		vfx_manager.call("spawn_spirit_ward_pillar", ward_pos)
	if is_instance_valid(sfx_engine):
		sfx_engine.call("play_sfx", "lee_ward_hop", 0.05)
	if is_instance_valid(combat_hud):
		combat_hud.call("show_callout", "insec_ward", "", 0.95)


func _on_fighter_wall_bounce_triggered(a0: Variant = null, a1: Variant = null, a2: Variant = null, _a3: Variant = null) -> void:
	var hit_pos := Vector3.ZERO
	var wall_normal := Vector3.ZERO
	var vecs: Array[Vector3] = []
	var victim_node: Node3D = null
	for arg in [a0, a1, a2]:
		if arg is Node3D and is_instance_valid(arg) and victim_node == null:
			victim_node = arg as Node3D
		elif arg is Vector3:
			vecs.append(arg as Vector3)

	if vecs.size() >= 2:
		hit_pos = vecs[0]
		wall_normal = vecs[1]
	elif vecs.size() == 1:
		hit_pos = vecs[0]
	elif victim_node != null:
		hit_pos = victim_node.global_position + Vector3(0.0, 1.0, 0.0)

	if wall_normal.length_squared() < 0.001:
		var inward := Vector3(-hit_pos.x, 0.0, -hit_pos.z)
		wall_normal = inward.normalized() if inward.length_squared() > 0.001 else Vector3.LEFT

	_handle_wall_bounce(hit_pos, wall_normal)


func _on_fighter_ko_triggered(fighter: Node3D) -> void:
	var pos := fighter.global_position + Vector3(0.0, 1.1, 0.0) if is_instance_valid(fighter) else Vector3.ZERO
	if is_instance_valid(game_feel):
		game_feel.call("trigger_hitstop", 0.14, 0.03)
		game_feel.call("trigger_impact_frame", pos, 0.068, Color(1.0, 0.86, 0.28))
	if is_instance_valid(combat_camera):
		combat_camera.call("add_trauma", 0.9)
		combat_camera.call("add_fov_kick", -5.5)
	if is_instance_valid(vfx_manager):
		vfx_manager.call("spawn_shockwave_ring", pos, Color(1.0, 0.84, 0.26), 5.2, 0.48, Vector3.UP)
	if is_instance_valid(sfx_engine):
		sfx_engine.call("play_sfx", "wall_bounce", 0.04)
	if is_instance_valid(combat_hud):
		var winner := "P1 VICTORY · K.O.!" if fighter == p2_fighter else "P2 VICTORY · K.O.!"
		combat_hud.call("show_banner", winner, Color(1.0, 0.86, 0.28), 2.5)


func _handle_wall_bounce(hit_pos: Vector3, wall_normal: Vector3) -> void:
	_last_wall_bounce_msec = Time.get_ticks_msec()
	if is_instance_valid(game_feel):
		game_feel.call("trigger_wall_bounce_feel", hit_pos, wall_normal)
	if is_instance_valid(vfx_manager):
		vfx_manager.call("spawn_wall_bounce_burst", hit_pos, wall_normal)
	if is_instance_valid(sfx_engine):
		sfx_engine.call("play_sfx", "wall_bounce", 0.06)
	if is_instance_valid(combat_hud):
		combat_hud.call("show_callout", "wall_bounce")


func _emit_hit_callout_if_signature(is_p1: bool, hit_info: Dictionary) -> void:
	var guarded := bool(hit_info.get("guarded", false))
	var guard_broken := bool(hit_info.get("guard_broken", false))
	if guarded and not guard_broken:
		return

	var combo := int(hit_info.get("combo_count", 1))
	if is_p1 and _tag_combo_window > 0.0 and combo >= 2:
		_tag_combo_window = 0.0
		combat_hud.call("show_callout", "tag_combo")
		return

	var move_l := str(hit_info.get("move_id", "")).to_lower()
	var beh_l := str(hit_info.get("behavior_tag", "")).to_lower()
	if move_l.contains("kamusari") or beh_l.contains("kamusari"):
		combat_hud.call("show_callout", "kamusari")
	elif move_l.contains("shanks_e") or beh_l.contains("conqueror"):
		combat_hud.call("show_callout", "conqueror_haki")
	elif move_l.contains("dragons_rage") or beh_l.contains("dragons_rage") or move_l == "lee_r":
		combat_hud.call("show_callout", "dragons_rage")


func _get_fighter_roster_id(fighter: Node3D) -> String:
	if not is_instance_valid(fighter):
		return ""
	var profile = fighter.get("profile")
	if profile != null:
		return str(profile.get("roster_id"))
	return ""


func _get_fighter_facing(fighter: Node3D) -> Vector3:
	if is_instance_valid(fighter):
		var raw = fighter.get("facing_dir")
		if raw is Vector3 and (raw as Vector3).length_squared() > 0.001:
			return raw as Vector3
	return Vector3.RIGHT
