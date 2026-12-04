class_name GameFeelManager
extends Node

## Real-time Hit-Stop + Future Sight Bullet-Time manager (guaranteed zero permanent time_scale lock) +
## Strict 2-Frame Sakuga Impact Frame gate (Lore Bible §3.1: 4 signature moves only, per-move tints).

const IMPACT_SHADER_PATH := "res://shaders/impact_frame.gdshader"

const IMPACT_PROFILES := {
	"shanks_q_kamusari": {
		"frame1_accent": Color(1.0, 0.96, 0.96, 1.0),
		"frame2_accent": Color(1.0, 0.118, 0.196, 1.0), # #FF1E32 Conqueror Crimson
		"accent_mix": 0.44,
		"contrast_threshold": 0.44,
		"speedline_density": 96.0,
		"speedline_inner_radius": 0.18,
		"hitstop_sec": 0.14,
		"trauma": 0.85,
		"fov_kick": -6.5,
		"duration_sec": 0.034,
	},
	"shanks_e_conqueror": {
		"frame1_accent": Color(0.96, 0.92, 0.94, 1.0),
		"frame2_accent": Color(0.902, 0.098, 0.180, 1.0), # #E6192E Wifi Haki Crimson
		"accent_mix": 0.40,
		"contrast_threshold": 0.46,
		"speedline_density": 120.0,
		"speedline_inner_radius": 0.14,
		"hitstop_sec": 0.12,
		"trauma": 0.75,
		"fov_kick": -4.4,
		"duration_sec": 0.034,
	},
	"shanks_charge": {
		"frame1_accent": Color(1.0, 0.95, 0.95, 1.0),
		"frame2_accent": Color(0.784, 0.078, 0.157, 1.0), # #C81428 Sunder Dark Crimson
		"accent_mix": 0.38,
		"contrast_threshold": 0.42,
		"speedline_density": 84.0,
		"speedline_inner_radius": 0.20,
		"hitstop_sec": 0.13,
		"trauma": 0.70,
		"fov_kick": -3.8,
		"duration_sec": 0.034,
	},
	"lee_r_dragons_rage": {
		"frame1_accent": Color(0.173, 0.902, 0.847, 1.0), # #2CE6D8 Dragon Cyan
		"frame2_accent": Color(1.0, 0.722, 0.180, 1.0),   # #FFB82E Dragon Amber-Gold
		"accent_mix": 0.46,
		"contrast_threshold": 0.44,
		"speedline_density": 102.0,
		"speedline_inner_radius": 0.16,
		"hitstop_sec": 0.15,
		"trauma": 0.90,
		"fov_kick": -5.8,
		"duration_sec": 0.034,
	},
}

signal hitstop_started(duration: float)
signal hitstop_ended()
signal bullet_time_started(duration_real: float, slow_scale: float)
signal bullet_time_ended()
signal impact_frame_triggered(world_pos: Vector3)

@export var reduce_flashing: bool = false
@export var max_hitstop_sec: float = 0.18
@export var max_bullet_time_sec: float = 0.85
@export var impact_min_interval_sec: float = 0.34

var _camera: Camera3D
var _hitstop_remaining: float = 0.0
var _hitstop_scale: float = 1.0
var _hitstop_active: bool = false

var _bullet_time_remaining: float = 0.0
var _bullet_time_scale: float = 1.0
var _bullet_time_active: bool = false

var _impact_remaining: float = 0.0
var _impact_total: float = 0.0
var _impact_frames_left: int = 0
var _time_since_last_impact: float = 10.0
var _impact_frame1_accent: Color = Color(1.0, 0.96, 0.96, 1.0)
var _impact_frame2_accent: Color = Color(0.95, 0.12, 0.18, 1.0)
var _impact_accent_mix: float = 0.42
var _impact_invert_polarity: float = 0.0
var _last_impact_move_key: String = ""
var _last_impact_accent: Color = Color(0.95, 0.12, 0.18, 1.0)

var _is_headless: bool = false
var _impact_layer: CanvasLayer
var _impact_rect: ColorRect
var _impact_mat: ShaderMaterial


func _ready() -> void:
	_is_headless = DisplayServer.get_name().to_lower() == "headless"
	_setup_impact_overlay()


func _exit_tree() -> void:
	# Hard safety invariant: never leave Engine.time_scale modified on scene exit
	Engine.time_scale = 1.0


func bind_camera(cam: Camera3D) -> void:
	_camera = cam


func is_hitstop_active() -> bool:
	return _hitstop_active


func is_bullet_time_active() -> bool:
	return _bullet_time_active


func is_impact_frame_active() -> bool:
	return _impact_remaining > 0.0 or _impact_frames_left > 0


func get_last_impact_move_key() -> String:
	return _last_impact_move_key


func get_last_impact_accent() -> Color:
	return _last_impact_accent


func get_impact_invert_polarity() -> float:
	return _impact_invert_polarity


func is_impact_frame_allowed(hit_info: Dictionary) -> bool:
	return not resolve_impact_frame_profile(hit_info).is_empty()


func resolve_impact_frame_profile(hit_info: Dictionary) -> Dictionary:
	var just_guarded: bool = bool(hit_info.get("just_guarded", false))
	var guard_broken: bool = bool(hit_info.get("guard_broken", false))
	var guarded: bool = bool(hit_info.get("guarded", false))
	if just_guarded or (guarded and not guard_broken):
		return {}

	var move_id: String = str(hit_info.get("move_id", "")).to_lower()
	var behavior_tag: String = str(hit_info.get("behavior_tag", "")).to_lower()
	var skill_id: String = str(hit_info.get("skill_id", "")).to_lower()
	var vfx_tag: String = str(hit_info.get("vfx_tag", "")).to_lower()

	var matched_key := ""
	if (
		behavior_tag == "shanks_q_kamusari"
		or move_id in ["shanks_q_kamusari", "shanks_q"]
		or skill_id in ["shanks_q", "shanks_q_kamusari"]
		or move_id.contains("kamusari")
		or behavior_tag.contains("kamusari")
		or vfx_tag.contains("kamusari")
	):
		matched_key = "shanks_q_kamusari"
	elif (
		behavior_tag == "shanks_e_conqueror"
		or move_id in ["shanks_e_conqueror", "shanks_e", "shanks_e_haki_burst"]
		or skill_id in ["shanks_e", "shanks_e_conqueror"]
		or vfx_tag == "conqueror_haki_dome"
	):
		matched_key = "shanks_e_conqueror"
	elif (
		behavior_tag == "shanks_charge"
		or move_id in ["shanks_charge", "shanks_charge_cleave"]
		or vfx_tag in ["shanks_sunder_crack", "haki_guard_break"]
	):
		if hit_info.has("is_full_charge") and not bool(hit_info.get("is_full_charge")) and not guard_broken:
			return {}
		if hit_info.has("charge_ratio") and float(hit_info.get("charge_ratio", 1.0)) < 0.85 and not guard_broken:
			return {}
		matched_key = "shanks_charge"
	elif (
		behavior_tag == "lee_r_dragons_rage"
		or move_id in ["lee_r_dragons_rage", "lee_r", "lee_r_kick"]
		or skill_id in ["lee_r", "lee_r_dragons_rage"]
		or move_id.contains("dragons_rage")
		or behavior_tag.contains("dragons_rage")
		or vfx_tag.contains("dragons_rage")
	):
		matched_key = "lee_r_dragons_rage"

	if matched_key.is_empty():
		return {}

	var out: Dictionary = (IMPACT_PROFILES[matched_key] as Dictionary).duplicate(true)
	out["key"] = matched_key
	return out


func trigger_hitstop(duration_sec: float, slow_scale: float = 0.05) -> void:
	var clamped_dur := clampf(duration_sec, 0.0, max_hitstop_sec)
	if clamped_dur <= 0.001:
		return
	var clamped_scale := clampf(slow_scale, 0.02, 1.0)
	# Overlapping hits extend only if longer; never prematurely cut an active freeze
	_hitstop_remaining = maxf(_hitstop_remaining, clamped_dur)
	_hitstop_scale = minf(_hitstop_scale, clamped_scale) if _hitstop_active else clamped_scale
	var newly_started := not _hitstop_active
	_hitstop_active = true
	_recompute_time_scale()
	if newly_started:
		hitstop_started.emit(clamped_dur)


func trigger_future_sight_bullet_time(duration_real: float = 0.35, slow_scale: float = 0.22) -> void:
	var clamped_dur := clampf(duration_real, 0.05, max_bullet_time_sec)
	var clamped_scale := clampf(slow_scale, 0.08, 0.85)
	_bullet_time_remaining = maxf(_bullet_time_remaining, clamped_dur)
	_bullet_time_scale = minf(_bullet_time_scale, clamped_scale) if _bullet_time_active else clamped_scale
	var newly_started := not _bullet_time_active
	_bullet_time_active = true
	_recompute_time_scale()
	if is_instance_valid(_camera):
		if _camera.has_method("add_fov_kick"):
			_camera.call("add_fov_kick", -3.4)
		if _camera.has_method("add_trauma"):
			_camera.call("add_trauma", 0.22)
	if newly_started:
		bullet_time_started.emit(clamped_dur, _bullet_time_scale)


func trigger_wall_bounce_feel(_world_pos: Vector3, wall_normal: Vector3 = Vector3.LEFT) -> void:
	# Lore Bible §3.1: Wall bounce gets 90ms hitstop + 0.65 trauma, strictly NO B&W inversion frame
	trigger_hitstop(0.09, 0.05)
	if is_instance_valid(_camera):
		if _camera.has_method("add_trauma"):
			_camera.call("add_trauma", 0.65)
		if _camera.has_method("add_directional_punch"):
			_camera.call("add_directional_punch", wall_normal, 0.55)
		if _camera.has_method("add_fov_kick"):
			_camera.call("add_fov_kick", -2.8)


func trigger_impact_frame(
	world_pos: Vector3,
	duration_sec: float = 0.034,
	accent: Color = Color(0.95, 0.12, 0.18, 1.0),
	frame1_accent: Color = Color(-1.0, -1.0, -1.0, 1.0),
	shader_overrides: Dictionary = {}
) -> void:
	if reduce_flashing:
		return
	# WCAG 2.3.1 photosensitivity rail: <= 3 high-contrast flashes per second
	if _time_since_last_impact < impact_min_interval_sec:
		return
	_time_since_last_impact = 0.0
	_impact_total = clampf(duration_sec, 0.024, 0.075)
	_impact_remaining = _impact_total
	_impact_frames_left = 2
	_impact_frame2_accent = accent
	_impact_frame1_accent = accent if frame1_accent.r < 0.0 else frame1_accent
	_impact_accent_mix = float(shader_overrides.get("accent_mix", 0.42))
	# Lore Bible §3.1: Frame 1 = high-contrast B&W inversion (invert_polarity = 1.0)
	_impact_invert_polarity = 1.0
	_last_impact_accent = accent
	impact_frame_triggered.emit(world_pos)

	# Headless safe skip: track logical timer without invoking screen_texture pass
	if _is_headless or _impact_rect == null or _impact_mat == null:
		return

	var focus_uv := Vector2(0.5, 0.5)
	if is_instance_valid(_camera) and _camera.is_inside_tree():
		var vp := _camera.get_viewport()
		if vp != null:
			var vp_size := vp.get_visible_rect().size
			if vp_size.x > 1.0 and vp_size.y > 1.0 and not _camera.is_position_behind(world_pos):
				var screen_pt := _camera.unproject_position(world_pos)
				focus_uv = Vector2(
					clampf(screen_pt.x / vp_size.x, 0.08, 0.92),
					clampf(screen_pt.y / vp_size.y, 0.08, 0.92)
				)

	_impact_mat.set_shader_parameter("focus_uv", focus_uv)
	_impact_mat.set_shader_parameter("accent_color", _impact_frame1_accent)
	_impact_mat.set_shader_parameter("accent_mix", clampf(_impact_accent_mix * 0.45, 0.12, 0.28))
	_impact_mat.set_shader_parameter("contrast_threshold", float(shader_overrides.get("contrast_threshold", 0.45)))
	_impact_mat.set_shader_parameter("speedline_density", float(shader_overrides.get("speedline_density", 86.0)))
	_impact_mat.set_shader_parameter("speedline_inner_radius", float(shader_overrides.get("speedline_inner_radius", 0.20)))
	_impact_mat.set_shader_parameter("invert_polarity", 1.0)
	_impact_mat.set_shader_parameter("intensity", 0.96)
	_impact_rect.visible = true


func on_hit_landed(hit_info: Dictionary, attacker_pos: Vector3, victim_pos: Vector3) -> void:
	var guarded: bool = bool(hit_info.get("guarded", false))
	var just_guarded: bool = bool(hit_info.get("just_guarded", false))
	var guard_broken: bool = bool(hit_info.get("guard_broken", false))
	var is_heavy: bool = bool(hit_info.get("is_heavy", false))
	var reaction: String = str(hit_info.get("reaction", "light_stun"))
	var requested_hitstop: float = float(hit_info.get("hitstop_sec", 0.04))
	var world_pos: Vector3 = hit_info.get("world_pos", (attacker_pos + victim_pos) * 0.5 + Vector3(0.0, 1.1, 0.0))
	var dir := victim_pos - attacker_pos
	if dir.length_squared() < 0.001:
		dir = Vector3.RIGHT

	if just_guarded:
		trigger_hitstop(maxf(requested_hitstop, 0.055), 0.06)
		if is_instance_valid(_camera) and _camera.has_method("add_trauma"):
			_camera.call("add_trauma", 0.34)
			if _camera.has_method("add_fov_kick"):
				_camera.call("add_fov_kick", -2.2)
		return

	if guarded and not guard_broken:
		trigger_hitstop(minf(maxf(requested_hitstop, 0.022), 0.035), 0.14)
		if is_instance_valid(_camera) and _camera.has_method("add_trauma"):
			_camera.call("add_trauma", 0.15)
			if _camera.has_method("add_directional_punch"):
				_camera.call("add_directional_punch", dir, 0.16)
		return

	# Strict §3.1 2-Frame Impact Frame gate: ONLY the 4 iconic finisher/conqueror moves trigger it
	var impact_profile := resolve_impact_frame_profile(hit_info)
	if not impact_profile.is_empty():
		var final_hs := maxf(requested_hitstop, float(impact_profile["hitstop_sec"]))
		trigger_hitstop(final_hs, 0.035)
		if is_instance_valid(_camera):
			if _camera.has_method("add_trauma"):
				_camera.call("add_trauma", float(impact_profile["trauma"]))
			if _camera.has_method("add_directional_punch"):
				_camera.call("add_directional_punch", dir, 0.65)
			if _camera.has_method("add_fov_kick"):
				_camera.call("add_fov_kick", float(impact_profile["fov_kick"]))
		_last_impact_move_key = str(impact_profile["key"])
		trigger_impact_frame(
			world_pos,
			float(impact_profile["duration_sec"]),
			impact_profile["frame2_accent"] as Color,
			impact_profile["frame1_accent"] as Color,
			impact_profile
		)
		return

	# All other hits (normals, combos, non-signature skills): juicy hitstop & shake, ZERO flash spam
	var heavy_feel := (
		is_heavy
		or guard_broken
		or reaction in ["wall_launch", "launch", "bounce", "knockdown", "knee_drop"]
		or requested_hitstop >= 0.08
	)
	var final_hitstop := maxf(requested_hitstop, 0.075) if heavy_feel else requested_hitstop
	trigger_hitstop(final_hitstop, 0.05 if heavy_feel else 0.08)

	if is_instance_valid(_camera):
		if _camera.has_method("add_trauma"):
			_camera.call("add_trauma", 0.50 if heavy_feel else 0.24)
		if _camera.has_method("add_directional_punch"):
			_camera.call("add_directional_punch", dir, 0.42 if heavy_feel else 0.22)
		if heavy_feel and _camera.has_method("add_fov_kick"):
			_camera.call("add_fov_kick", -3.2 if guard_broken else -2.2)


func reset() -> void:
	_hitstop_remaining = 0.0
	_hitstop_scale = 1.0
	_hitstop_active = false
	var was_bt := _bullet_time_active
	_bullet_time_remaining = 0.0
	_bullet_time_scale = 1.0
	_bullet_time_active = false
	_impact_remaining = 0.0
	_impact_total = 0.0
	_impact_frames_left = 0
	_impact_invert_polarity = 0.0
	_time_since_last_impact = 10.0
	_last_impact_move_key = ""
	Engine.time_scale = 1.0
	if _impact_rect != null:
		_impact_rect.visible = false
	if _impact_mat != null:
		_impact_mat.set_shader_parameter("intensity", 0.0)
	if was_bt:
		bullet_time_ended.emit()


func _process(delta: float) -> void:
	# Always advance with real-time delta so hit-stop & bullet-time recover cleanly even at low time_scale
	var real_dt := clampf(delta / maxf(Engine.time_scale, 0.01), 0.0, 0.1)
	step_realtime(real_dt)


func step_realtime(real_dt: float) -> void:
	var dt := maxf(real_dt, 0.0)
	_time_since_last_impact += dt

	var time_scale_dirty := false
	if _hitstop_active:
		_hitstop_remaining -= dt
		if _hitstop_remaining <= 0.0:
			_hitstop_remaining = 0.0
			_hitstop_scale = 1.0
			_hitstop_active = false
			time_scale_dirty = true
			hitstop_ended.emit()

	if _bullet_time_active:
		_bullet_time_remaining -= dt
		if _bullet_time_remaining <= 0.0:
			_bullet_time_remaining = 0.0
			_bullet_time_scale = 1.0
			_bullet_time_active = false
			time_scale_dirty = true
			bullet_time_ended.emit()

	if time_scale_dirty:
		_recompute_time_scale()

	if _impact_remaining > 0.0 or _impact_frames_left > 0:
		var was_first_frame := _impact_frames_left >= 2
		if _impact_frames_left > 0:
			_impact_frames_left -= 1
		# Advance wall-clock timer after first frame has been presented so hitches never swallow the flash
		if not was_first_frame:
			_impact_remaining = maxf(_impact_remaining - dt, 0.0)
		if _impact_remaining <= 0.0 and _impact_frames_left <= 0:
			_impact_remaining = 0.0
			_impact_frames_left = 0
			_impact_invert_polarity = 0.0
			if _impact_rect != null:
				_impact_rect.visible = false
			if _impact_mat != null:
				_impact_mat.set_shader_parameter("intensity", 0.0)
		elif _impact_total > 0.001:
			# Lore Bible §3.1 2-frame sakuga order:
			# Frame 1 = high-contrast B&W inversion (invert_polarity = 1.0)
			# Frame 2 = pitch-black + signature move color accent (invert_polarity = 0.0)
			var elapsed_ratio := 1.0 - (_impact_remaining / _impact_total)
			var is_frame2 := (not was_first_frame and elapsed_ratio >= 0.42)
			_impact_invert_polarity = 0.0 if is_frame2 else 1.0
			if not _is_headless and _impact_mat != null:
				_impact_mat.set_shader_parameter("invert_polarity", _impact_invert_polarity)
				_impact_mat.set_shader_parameter("accent_color", _impact_frame2_accent if is_frame2 else _impact_frame1_accent)
				_impact_mat.set_shader_parameter("accent_mix", _impact_accent_mix if is_frame2 else clampf(_impact_accent_mix * 0.45, 0.12, 0.28))
				_impact_mat.set_shader_parameter("intensity", 0.96)


func _recompute_time_scale() -> void:
	var target := 1.0
	if _bullet_time_active:
		target = minf(target, _bullet_time_scale)
	if _hitstop_active:
		target = minf(target, _hitstop_scale)
	Engine.time_scale = clampf(target, 0.02, 1.0)


func _setup_impact_overlay() -> void:
	_impact_layer = CanvasLayer.new()
	_impact_layer.name = "ImpactFrameLayer"
	_impact_layer.layer = 40
	add_child(_impact_layer)

	_impact_rect = ColorRect.new()
	_impact_rect.name = "ImpactFrameRect"
	_impact_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_impact_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_impact_rect.color = Color(1.0, 1.0, 1.0, 1.0)
	_impact_rect.visible = false

	var impact_shader := load(IMPACT_SHADER_PATH) as Shader
	if impact_shader != null and not _is_headless:
		_impact_mat = ShaderMaterial.new()
		_impact_mat.shader = impact_shader
		_impact_mat.set_shader_parameter("intensity", 0.0)
		_impact_rect.material = _impact_mat

	_impact_layer.add_child(_impact_rect)
