class_name CombatHUD
extends CanvasLayer

## Stylized Lost Saga-first Fighting Game HUD:
## - Top P1 (Lee Sin) & P2 (Shanks) slanted HP bars with delayed damage trail + status badges
## - Center punchy combo counter popup (real-time tweening survives hit-stop)
## - Bottom 4-skill cooldown deck (Q/SD, W/ASD, E/AD, R/AS) + D-hold guard-break charge gauge
## - Bottom-left Mercenary Tag-Swap slots (1 Lee Sin / 2 Shanks)
## - Top-right compact AI Mode & Controls badge (F5 AI toggle, Backspace Reset)

const SKILL_BIND_LABELS := ["Q / SD", "W / ASD", "E / AD", "R / AS"]
const DEFAULT_LEE_SKILLS := ["음파 / 공명의 일격", "방호 (와드)", "폭풍 / 무력화", "용의 분노"]
const DEFAULT_SHANKS_SKILLS := ["신피 · 카무사리", "견문색 미래시", "패왕색 위압", "붉은 머리 강습"]

const CALLOUT_PRESETS := {
	"future_sight": {
		"title": "견문색 · 미래시 발동!",
		"sub": "FUTURE SIGHT · 10초 앞의 반격",
		"accent": Color(1.0, 0.141, 0.220, 1.0),
	},
	"conqueror_haki": {
		"title": "패왕색 위압!",
		"sub": "CONQUEROR'S HAKI · 강제 무릎꿇기",
		"accent": Color(0.902, 0.098, 0.180, 1.0),
	},
	"kamusari": {
		"title": "신피 · 카무사리!",
		"sub": "DIVINE DEPARTURE · 공간 절단",
		"accent": Color(1.0, 0.118, 0.196, 1.0),
	},
	"wall_bounce": {
		"title": "벽꽝 · WALL BOUNCE!",
		"sub": "+8 추가 피해 · 공중 재추격!",
		"accent": Color(1.0, 0.722, 0.180, 1.0),
	},
	"tag_combo": {
		"title": "태그 콤보 · TAG COMBO!",
		"sub": "용병 교체 연계 추격!",
		"accent": Color(0.173, 0.902, 0.847, 1.0),
	},
	"insec_ward": {
		"title": "영혼 와드 · 인섹 도약!",
		"sub": "배후 포지셔닝 완료",
		"accent": Color(1.0, 0.820, 0.400, 1.0),
	},
	"dragons_rage": {
		"title": "용의 분노 · 이쿠!",
		"sub": "DRAGON'S RAGE · 인섹킥",
		"accent": Color(1.0, 0.722, 0.180, 1.0),
	},
}


class SlantedBar:
	extends Control

	var fill_ratio: float = 1.0
	var trail_ratio: float = 1.0
	var fill_color: Color = Color(0.18, 0.84, 0.66)
	var low_color: Color = Color(0.96, 0.24, 0.22)
	var trail_color: Color = Color(1.0, 0.92, 0.68, 0.92)
	var bg_color: Color = Color(0.08, 0.08, 0.12, 0.92)
	var border_color: Color = Color(0.92, 0.94, 0.98, 0.85)
	var skew_px: float = 14.0
	var fill_from_right: bool = false
	var low_threshold: float = 0.28

	func set_ratio(value: float, snap_trail: bool = false) -> void:
		fill_ratio = clampf(value, 0.0, 1.0)
		if snap_trail or trail_ratio < fill_ratio:
			trail_ratio = fill_ratio
		queue_redraw()

	func tick_trail(real_dt: float) -> void:
		if trail_ratio > fill_ratio:
			trail_ratio = maxf(fill_ratio, trail_ratio - real_dt * 0.65)
			queue_redraw()

	func _draw() -> void:
		var w := size.x
		var h := size.y
		if w <= 4.0 or h <= 4.0:
			return
		var s := clampf(skew_px, -h * 0.85, h * 0.85)
		var inset := absf(s)
		var usable_w := maxf(w - inset, 4.0)

		var x0_top := inset if s > 0.0 else 0.0
		var x0_bot := 0.0 if s > 0.0 else inset

		var bg_poly := PackedVector2Array([
			Vector2(x0_top, 0.0),
			Vector2(x0_top + usable_w, 0.0),
			Vector2(x0_bot + usable_w, h),
			Vector2(x0_bot, h),
		])
		draw_colored_polygon(bg_poly, bg_color)

		# Delayed damage trail bar
		if trail_ratio > 0.002:
			draw_colored_polygon(_make_slice(x0_top, x0_bot, usable_w, h, trail_ratio), trail_color)

		# Active HP / charge fill
		if fill_ratio > 0.002:
			var active_col := fill_color if fill_ratio > low_threshold else fill_color.lerp(low_color, 0.85)
			draw_colored_polygon(_make_slice(x0_top, x0_bot, usable_w, h, fill_ratio), active_col)
			# Crisp anime gloss highlight along upper third
			var gloss := _make_slice(x0_top, x0_bot, usable_w, h * 0.34, fill_ratio)
			draw_colored_polygon(gloss, Color(1.0, 1.0, 1.0, 0.20))

		# Crisp outer frame
		var outline := PackedVector2Array([
			bg_poly[0], bg_poly[1], bg_poly[2], bg_poly[3], bg_poly[0]
		])
		draw_polyline(outline, border_color, 2.0, true)

	func _make_slice(x0_top: float, x0_bot: float, usable_w: float, h: float, ratio: float) -> PackedVector2Array:
		var fw := usable_w * clampf(ratio, 0.0, 1.0)
		if fill_from_right:
			var start := usable_w - fw
			return PackedVector2Array([
				Vector2(x0_top + start, 0.0),
				Vector2(x0_top + usable_w, 0.0),
				Vector2(x0_bot + usable_w, h),
				Vector2(x0_bot + start, h),
			])
		return PackedVector2Array([
			Vector2(x0_top, 0.0),
			Vector2(x0_top + fw, 0.0),
			Vector2(x0_bot + fw, h),
			Vector2(x0_bot, h),
		])


var _p1_fighter: Node
var _p2_fighter: Node
var _built: bool = false

# Top P1/P2 HP + Status widgets
var _p1_name_label: Label
var _p1_hp_label: Label
var _p1_hp_bar: SlantedBar
var _p1_badges: Dictionary = {}

var _p2_name_label: Label
var _p2_hp_label: Label
var _p2_hp_bar: SlantedBar
var _p2_badges: Dictionary = {}

var _p1_alert_timer: float = 0.0
var _p2_alert_timer: float = 0.0

# Center combo popup & banner
var _combo_box: Control
var _combo_count_label: Label
var _combo_sub_label: Label
var _combo_hide_timer: float = 0.0
var _combo_tween: Tween

var _banner_panel: PanelContainer
var _banner_label: Label
var _banner_sub_label: Label
var _banner_timer: float = 0.0
var _banner_tween: Tween

# Bottom 4-skill cards & charge gauge
var _charge_bar: SlantedBar
var _charge_label: Label
var _skill_cards: Array[Dictionary] = []

# Bottom-left mercenary tag slots
var _swap_cards: Dictionary = {}
var _active_roster_id: String = "lee_sin"

# Top-right AI mode & controls badge
var _ai_mode_label: Label
var _ai_mode_panel: PanelContainer
var _current_ai_mode: String = "dummy"


func _ready() -> void:
	layer = 50
	_build_ui()


func _process(delta: float) -> void:
	var real_dt := clampf(delta / maxf(Engine.time_scale, 0.01), 0.0, 0.1)
	if _p1_hp_bar != null:
		_p1_hp_bar.tick_trail(real_dt)
	if _p2_hp_bar != null:
		_p2_hp_bar.tick_trail(real_dt)

	if _combo_hide_timer > 0.0:
		_combo_hide_timer -= real_dt
		if _combo_hide_timer <= 0.0 and _combo_box != null:
			_combo_box.visible = false

	if _banner_timer > 0.0:
		_banner_timer -= real_dt
		if _banner_timer <= 0.0 and _banner_panel != null:
			_banner_panel.visible = false

	if _p1_alert_timer > 0.0:
		_p1_alert_timer -= real_dt
		if _p1_alert_timer <= 0.0:
			_set_badge_visible(_p1_badges, "alert", false)

	if _p2_alert_timer > 0.0:
		_p2_alert_timer -= real_dt
		if _p2_alert_timer <= 0.0:
			_set_badge_visible(_p2_badges, "alert", false)


func bind_fighters(p1: Node, p2: Node) -> void:
	_build_ui()
	_p1_fighter = p1
	_p2_fighter = p2
	refresh_from_fighters(0.0, true)


func refresh_from_fighters(delta: float = 0.0, snap: bool = false) -> void:
	_build_ui()
	if delta > 0.0:
		if _p1_hp_bar != null:
			_p1_hp_bar.tick_trail(delta)
		if _p2_hp_bar != null:
			_p2_hp_bar.tick_trail(delta)

	_sync_fighter_top(_p1_fighter, true, snap)
	_sync_fighter_top(_p2_fighter, false, snap)
	_sync_p1_skills_and_charge(_p1_fighter)


func notify_hit(attacker_is_p1: bool, hit_info: Dictionary) -> void:
	_build_ui()
	var combo := int(hit_info.get("combo_count", 1))
	var guard_broken := bool(hit_info.get("guard_broken", false))
	var just_guarded := bool(hit_info.get("just_guarded", false))
	var guarded := bool(hit_info.get("guarded", false))
	var reaction := str(hit_info.get("reaction", ""))

	var sub_text := ""
	var accent := Color(1.0, 0.86, 0.30)
	if just_guarded:
		sub_text = "JUST GUARD!"
		accent = Color(0.45, 0.94, 1.0)
		_flash_side_alert(not attacker_is_p1, "JUST GUARD", accent)
	elif guard_broken:
		sub_text = "GUARD BREAK!"
		accent = Color(1.0, 0.32, 0.16)
		_flash_side_alert(not attacker_is_p1, "GUARD BREAK", accent)
	elif guarded:
		sub_text = "GUARD"
		accent = Color(0.58, 0.84, 1.0)
	elif reaction == "wall_launch":
		sub_text = "WALL LAUNCH!"
		accent = Color(1.0, 0.52, 0.18)
	elif reaction == "bounce":
		sub_text = "BOUND!"
		accent = Color(1.0, 0.78, 0.24)
	elif reaction == "launch":
		sub_text = "AIR LAUNCH!"
		accent = Color(0.36, 0.96, 0.84)
	elif reaction == "knee_drop":
		sub_text = "KNEE DROP!"
		accent = Color(1.0, 0.62, 0.22)

	if not guarded and combo >= 1:
		_show_combo_popup(combo, sub_text if not sub_text.is_empty() else ("P1 COMBO" if attacker_is_p1 else "P2 COMBO"), accent)
	elif not sub_text.is_empty():
		_show_combo_popup(0, sub_text, accent)


func notify_skill(fighter_is_p1: bool, slot_index: int, skill_name: String) -> void:
	_build_ui()
	if fighter_is_p1 and slot_index >= 0 and slot_index < _skill_cards.size():
		var card: Dictionary = _skill_cards[slot_index]
		var panel: PanelContainer = card["panel"]
		var tw := create_tween()
		tw.set_ignore_time_scale(true)
		panel.scale = Vector2(1.12, 1.12)
		tw.tween_property(panel, "scale", Vector2.ONE, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if not skill_name.is_empty():
		var col := Color(0.34, 0.96, 0.84) if fighter_is_p1 else Color(1.0, 0.30, 0.28)
		show_banner(skill_name, col, 0.85)


func notify_swap(new_roster_id: String) -> void:
	_build_ui()
	_active_roster_id = new_roster_id
	_update_swap_highlight()
	var label := "TAG IN · 리신 (LEE SIN)" if new_roster_id == "lee_sin" else "TAG IN · 샹크스 (SHANKS)"
	var col := Color(0.30, 0.94, 0.78) if new_roster_id == "lee_sin" else Color(1.0, 0.28, 0.26)
	show_banner(label, col, 1.0)
	refresh_from_fighters(0.0, true)


func set_ai_mode(mode_name: String) -> void:
	_build_ui()
	_current_ai_mode = mode_name.to_lower()
	if _ai_mode_label != null:
		if _current_ai_mode == "spar":
			_ai_mode_label.text = "AI: SPAR (대전)"
			_ai_mode_label.add_theme_color_override("font_color", Color(1.0, 0.82, 0.32))
		else:
			_ai_mode_label.text = "AI: DUMMY (연습)"
			_ai_mode_label.add_theme_color_override("font_color", Color(0.68, 0.90, 1.0))
	if _ai_mode_panel != null:
		var style := _ai_mode_panel.get_theme_stylebox("panel") as StyleBoxFlat
		if style != null:
			style.border_color = Color(1.0, 0.45, 0.22, 0.92) if _current_ai_mode == "spar" else Color(0.42, 0.76, 1.0, 0.82)


func show_banner(text: String, accent: Color = Color(1.0, 0.86, 0.30), duration: float = 1.25, subtitle: String = "") -> void:
	_build_ui()
	if _banner_panel == null or _banner_label == null:
		return
	_banner_label.text = text
	_banner_label.add_theme_color_override("font_color", accent)
	if _banner_sub_label != null:
		_banner_sub_label.text = subtitle
		_banner_sub_label.visible = not subtitle.is_empty()
	var style := _banner_panel.get_theme_stylebox("panel") as StyleBoxFlat
	if style != null:
		style.border_color = accent
	_banner_panel.visible = true
	_banner_timer = maxf(duration, 0.3)

	if _banner_tween != null and _banner_tween.is_valid():
		_banner_tween.kill()
	if is_inside_tree():
		_banner_panel.scale = Vector2(1.14, 0.86)
		_banner_tween = create_tween()
		_banner_tween.set_ignore_time_scale(true)
		_banner_tween.tween_property(_banner_panel, "scale", Vector2.ONE, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func show_callout(callout_kind: String, custom_subtitle: String = "", duration: float = 1.35) -> void:
	var key := callout_kind.to_lower()
	if CALLOUT_PRESETS.has(key):
		var preset: Dictionary = CALLOUT_PRESETS[key]
		var sub: String = custom_subtitle if not custom_subtitle.is_empty() else str(preset["sub"])
		show_banner(str(preset["title"]), preset["accent"] as Color, duration, sub)
	else:
		show_banner(callout_kind, Color(1.0, 0.86, 0.30), duration, custom_subtitle)


func is_flurry_badge_visible(is_p1: bool = true) -> bool:
	var badges := _p1_badges if is_p1 else _p2_badges
	if badges.has("flurry"):
		return (badges["flurry"]["panel"] as PanelContainer).visible
	return false


func get_flurry_badge_text(is_p1: bool = true) -> String:
	var badges := _p1_badges if is_p1 else _p2_badges
	if badges.has("flurry"):
		return (badges["flurry"]["label"] as Label).text
	return ""


func is_skill_recast_highlighted(slot_index: int) -> bool:
	if slot_index < 0 or slot_index >= _skill_cards.size():
		return false
	return bool(_skill_cards[slot_index].get("recast_active", false))


func get_banner_text() -> String:
	return _banner_label.text if _banner_label != null else ""


func is_banner_visible() -> bool:
	return _banner_panel != null and _banner_panel.visible


func clear_transient_banners() -> void:
	_build_ui()
	if _combo_tween != null and _combo_tween.is_valid():
		_combo_tween.kill()
	_combo_hide_timer = 0.0
	if _combo_box != null:
		_combo_box.visible = false
		_combo_box.scale = Vector2.ONE
	if _combo_count_label != null:
		_combo_count_label.text = ""
	if _combo_sub_label != null:
		_combo_sub_label.text = ""

	if _banner_tween != null and _banner_tween.is_valid():
		_banner_tween.kill()
	_banner_timer = 0.0
	if _banner_panel != null:
		_banner_panel.visible = false
		_banner_panel.scale = Vector2.ONE
	if _banner_label != null:
		_banner_label.text = ""
	if _banner_sub_label != null:
		_banner_sub_label.text = ""
		_banner_sub_label.visible = false

	_p1_alert_timer = 0.0
	_p2_alert_timer = 0.0
	_set_badge_visible(_p1_badges, "alert", false)
	_set_badge_visible(_p2_badges, "alert", false)


func reset_hud() -> void:
	clear_transient_banners()
	refresh_from_fighters(0.0, true)


func _build_ui() -> void:
	if _built:
		return
	_built = true

	var root := Control.new()
	root.name = "CombatHUDRoot"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_build_top_bars(root)
	_build_top_right_guide(root)
	_build_center_combo_and_banner(root)
	_build_bottom_skill_deck(root)
	_build_swap_slots(root)
	set_ai_mode(_current_ai_mode)
	_update_swap_highlight()


func _build_top_bars(root: Control) -> void:
	# Center VS emblem (x: center -50..+50)
	var vs_panel := _make_panel(Color(0.07, 0.07, 0.11, 0.92), Color(0.95, 0.78, 0.34, 0.95), 2, 6)
	vs_panel.set_anchors_preset(Control.PRESET_TOP_WIDE)
	vs_panel.anchor_left = 0.5
	vs_panel.anchor_right = 0.5
	vs_panel.offset_left = -48
	vs_panel.offset_right = 48
	vs_panel.offset_top = 12
	vs_panel.offset_bottom = 74
	root.add_child(vs_panel)

	var vs_vbox := VBoxContainer.new()
	vs_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vs_vbox.add_theme_constant_override("separation", -2)
	vs_panel.add_child(vs_vbox)

	var vs_lbl := _make_label("VS", 22, Color(1.0, 0.88, 0.42), HORIZONTAL_ALIGNMENT_CENTER)
	var sub_lbl := _make_label("ARENA", 10, Color(0.80, 0.85, 0.94), HORIZONTAL_ALIGNMENT_CENTER)
	vs_vbox.add_child(vs_lbl)
	vs_vbox.add_child(sub_lbl)

	# P1 Left HP Assembly (width 380px: center -438..-58)
	var p1_box := VBoxContainer.new()
	p1_box.name = "P1StatusBox"
	p1_box.anchor_left = 0.5
	p1_box.anchor_right = 0.5
	p1_box.offset_left = -438
	p1_box.offset_right = -58
	p1_box.offset_top = 12
	p1_box.offset_bottom = 104
	p1_box.add_theme_constant_override("separation", 4)
	root.add_child(p1_box)

	var p1_hdr := HBoxContainer.new()
	p1_box.add_child(p1_hdr)
	_p1_name_label = _make_label("P1 · 리신 (LEE SIN)", 15, Color(0.96, 0.98, 1.0), HORIZONTAL_ALIGNMENT_LEFT)
	_p1_name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_p1_hp_label = _make_label("1000 / 1000", 13, Color(0.76, 0.95, 0.88), HORIZONTAL_ALIGNMENT_RIGHT)
	p1_hdr.add_child(_p1_name_label)
	p1_hdr.add_child(_p1_hp_label)

	_p1_hp_bar = SlantedBar.new()
	_p1_hp_bar.custom_minimum_size = Vector2(380, 24)
	_p1_hp_bar.fill_color = Color(0.18, 0.84, 0.68)
	_p1_hp_bar.skew_px = 14.0
	_p1_hp_bar.fill_from_right = true
	p1_box.add_child(_p1_hp_bar)

	var p1_badge_row := HBoxContainer.new()
	p1_badge_row.add_theme_constant_override("separation", 6)
	p1_box.add_child(p1_badge_row)
	_p1_badges = _create_status_badges(p1_badge_row)

	# P2 Right HP Assembly (width 380px: center +58..+438 -> ends at 1078 on 1280px, clear of top-right guide)
	var p2_box := VBoxContainer.new()
	p2_box.name = "P2StatusBox"
	p2_box.anchor_left = 0.5
	p2_box.anchor_right = 0.5
	p2_box.offset_left = 58
	p2_box.offset_right = 438
	p2_box.offset_top = 12
	p2_box.offset_bottom = 104
	p2_box.add_theme_constant_override("separation", 4)
	root.add_child(p2_box)

	var p2_hdr := HBoxContainer.new()
	p2_box.add_child(p2_hdr)
	_p2_hp_label = _make_label("1000 / 1000", 13, Color(1.0, 0.80, 0.78), HORIZONTAL_ALIGNMENT_LEFT)
	_p2_name_label = _make_label("P2 · 샹크스 (SHANKS)", 15, Color(0.98, 0.95, 0.96), HORIZONTAL_ALIGNMENT_RIGHT)
	_p2_name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p2_hdr.add_child(_p2_hp_label)
	p2_hdr.add_child(_p2_name_label)

	_p2_hp_bar = SlantedBar.new()
	_p2_hp_bar.custom_minimum_size = Vector2(380, 24)
	_p2_hp_bar.fill_color = Color(0.92, 0.22, 0.26)
	_p2_hp_bar.skew_px = -14.0
	_p2_hp_bar.fill_from_right = false
	p2_box.add_child(_p2_hp_bar)

	var p2_badge_row := HBoxContainer.new()
	p2_badge_row.alignment = BoxContainer.ALIGNMENT_END
	p2_badge_row.add_theme_constant_override("separation", 6)
	p2_box.add_child(p2_badge_row)
	_p2_badges = _create_status_badges(p2_badge_row)


func _create_status_badges(parent: HBoxContainer) -> Dictionary:
	var out := {}
	var specs := [
		{"key": "flurry", "text": "질풍격 ×2", "bg": Color(0.32, 0.21, 0.04, 0.96), "border": Color(0.961, 0.651, 0.137)},
		{"key": "mark", "text": "표식 Q2", "bg": Color(0.08, 0.34, 0.36, 0.94), "border": Color(0.173, 0.902, 0.847)},
		{"key": "e_mark", "text": "폭풍 E2", "bg": Color(0.28, 0.22, 0.06, 0.94), "border": Color(1.0, 0.722, 0.180)},
		{"key": "obs", "text": "견문색", "bg": Color(0.36, 0.08, 0.10, 0.94), "border": Color(1.0, 0.141, 0.220)},
		{"key": "alert", "text": "GUARD BREAK", "bg": Color(0.48, 0.08, 0.08, 0.96), "border": Color(1.0, 0.36, 0.22)},
		{"key": "combo", "text": "COMBO x0", "bg": Color(0.16, 0.14, 0.26, 0.92), "border": Color(0.98, 0.82, 0.34)},
	]
	for spec in specs:
		var pill := _make_panel(spec["bg"], spec["border"], 1, 4)
		pill.visible = false
		var lbl := _make_label(spec["text"], 11, Color(0.98, 0.98, 1.0), HORIZONTAL_ALIGNMENT_CENTER)
		lbl.custom_minimum_size = Vector2(68, 18)
		pill.add_child(lbl)
		parent.add_child(pill)
		out[spec["key"]] = {"panel": pill, "label": lbl}
	return out


func _build_top_right_guide(root: Control) -> void:
	_ai_mode_panel = _make_panel(Color(0.07, 0.08, 0.13, 0.88), Color(0.42, 0.76, 1.0, 0.85), 2, 6)
	_ai_mode_panel.name = "TopRightModeBadge"
	_ai_mode_panel.anchor_left = 1.0
	_ai_mode_panel.anchor_right = 1.0
	_ai_mode_panel.offset_left = -182
	_ai_mode_panel.offset_right = -12
	_ai_mode_panel.offset_top = 12
	_ai_mode_panel.offset_bottom = 104
	root.add_child(_ai_mode_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 2)
	_ai_mode_panel.add_child(vbox)

	_ai_mode_label = _make_label("AI: DUMMY (연습)", 12, Color(0.68, 0.90, 1.0), HORIZONTAL_ALIGNMENT_LEFT)
	var f5_lbl := _make_label("[F5] AI 전환", 11, Color(0.92, 0.94, 0.98), HORIZONTAL_ALIGNMENT_LEFT)
	var bs_lbl := _make_label("[Backspace] 리셋", 11, Color(0.92, 0.94, 0.98), HORIZONTAL_ALIGNMENT_LEFT)
	var ctrl_lbl := _make_label("A점프 · S방어 · D공격", 10, Color(0.72, 0.78, 0.86), HORIZONTAL_ALIGNMENT_LEFT)
	vbox.add_child(_ai_mode_label)
	vbox.add_child(f5_lbl)
	vbox.add_child(bs_lbl)
	vbox.add_child(ctrl_lbl)


func _build_center_combo_and_banner(root: Control) -> void:
	_combo_box = VBoxContainer.new()
	_combo_box.name = "ComboPopup"
	_combo_box.anchor_left = 0.5
	_combo_box.anchor_right = 0.5
	_combo_box.offset_left = -140
	_combo_box.offset_right = 140
	_combo_box.offset_top = 126
	_combo_box.offset_bottom = 208
	_combo_box.pivot_offset = Vector2(140, 40)
	_combo_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_combo_box.visible = false
	root.add_child(_combo_box)

	_combo_count_label = _make_label("3 HIT!", 36, Color(1.0, 0.88, 0.32), HORIZONTAL_ALIGNMENT_CENTER)
	_combo_sub_label = _make_label("AIR COMBO", 14, Color(0.98, 0.98, 1.0), HORIZONTAL_ALIGNMENT_CENTER)
	_combo_box.add_child(_combo_count_label)
	_combo_box.add_child(_combo_sub_label)

	_banner_panel = _make_panel(Color(0.05, 0.05, 0.09, 0.94), Color(1.0, 0.86, 0.30), 2, 6)
	_banner_panel.name = "ActionBanner"
	_banner_panel.anchor_left = 0.5
	_banner_panel.anchor_right = 0.5
	_banner_panel.offset_left = -210
	_banner_panel.offset_right = 210
	_banner_panel.offset_top = 80
	_banner_panel.offset_bottom = 124
	_banner_panel.pivot_offset = Vector2(210, 22)
	_banner_panel.visible = false
	root.add_child(_banner_panel)

	var banner_vbox := VBoxContainer.new()
	banner_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	banner_vbox.add_theme_constant_override("separation", 0)
	_banner_panel.add_child(banner_vbox)

	_banner_label = _make_label("", 15, Color(1.0, 0.88, 0.36), HORIZONTAL_ALIGNMENT_CENTER)
	_banner_sub_label = _make_label("", 10, Color(0.90, 0.93, 0.98), HORIZONTAL_ALIGNMENT_CENTER)
	_banner_sub_label.visible = false
	banner_vbox.add_child(_banner_label)
	banner_vbox.add_child(_banner_sub_label)


func _build_bottom_skill_deck(root: Control) -> void:
	var deck := VBoxContainer.new()
	deck.name = "BottomSkillDeck"
	deck.anchor_left = 0.5
	deck.anchor_right = 0.5
	deck.anchor_top = 1.0
	deck.anchor_bottom = 1.0
	deck.offset_left = -246
	deck.offset_right = 246
	deck.offset_top = -114
	deck.offset_bottom = -12
	deck.add_theme_constant_override("separation", 6)
	root.add_child(deck)

	# D-Hold Guard Break Charge Gauge
	var charge_row := HBoxContainer.new()
	charge_row.add_theme_constant_override("separation", 8)
	deck.add_child(charge_row)

	_charge_label = _make_label("D CHARGE", 11, Color(0.95, 0.84, 0.45), HORIZONTAL_ALIGNMENT_LEFT)
	_charge_label.custom_minimum_size = Vector2(96, 16)
	charge_row.add_child(_charge_label)

	_charge_bar = SlantedBar.new()
	_charge_bar.custom_minimum_size = Vector2(384, 14)
	_charge_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_charge_bar.fill_color = Color(1.0, 0.72, 0.18)
	_charge_bar.low_color = Color(1.0, 0.72, 0.18)
	_charge_bar.low_threshold = 0.0
	_charge_bar.skew_px = 10.0
	_charge_bar.set_ratio(0.0, true)
	charge_row.add_child(_charge_bar)

	# 4 Lost Saga Equipment Skill Cards
	var skill_row := HBoxContainer.new()
	skill_row.add_theme_constant_override("separation", 10)
	skill_row.alignment = BoxContainer.ALIGNMENT_CENTER
	deck.add_child(skill_row)

	_skill_cards.clear()
	for i in range(4):
		var card_panel := _make_panel(Color(0.08, 0.09, 0.14, 0.92), Color(0.38, 0.92, 0.84, 0.92), 2, 6)
		card_panel.custom_minimum_size = Vector2(114, 74)
		card_panel.pivot_offset = Vector2(57, 37)
		skill_row.add_child(card_panel)

		var overlay_holder := Control.new()
		overlay_holder.set_anchors_preset(Control.PRESET_FULL_RECT)
		card_panel.add_child(overlay_holder)

		var content := VBoxContainer.new()
		content.set_anchors_preset(Control.PRESET_FULL_RECT)
		content.alignment = BoxContainer.ALIGNMENT_CENTER
		content.add_theme_constant_override("separation", 2)
		overlay_holder.add_child(content)

		var key_lbl := _make_label(SKILL_BIND_LABELS[i], 11, Color(1.0, 0.88, 0.42), HORIZONTAL_ALIGNMENT_CENTER)
		var name_lbl := _make_label(DEFAULT_LEE_SKILLS[i], 12, Color(0.96, 0.98, 1.0), HORIZONTAL_ALIGNMENT_CENTER)
		name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var state_lbl := _make_label("READY", 10, Color(0.45, 0.98, 0.78), HORIZONTAL_ALIGNMENT_CENTER)
		content.add_child(key_lbl)
		content.add_child(name_lbl)
		content.add_child(state_lbl)

		var cd_mask := ColorRect.new()
		cd_mask.color = Color(0.03, 0.04, 0.08, 0.72)
		cd_mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cd_mask.anchor_left = 0.0
		cd_mask.anchor_right = 1.0
		cd_mask.anchor_top = 0.0
		cd_mask.anchor_bottom = 0.0
		cd_mask.visible = false
		overlay_holder.add_child(cd_mask)

		var cd_num := _make_label("", 20, Color(1.0, 0.94, 0.82), HORIZONTAL_ALIGNMENT_CENTER)
		cd_num.set_anchors_preset(Control.PRESET_FULL_RECT)
		cd_num.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		cd_num.visible = false
		overlay_holder.add_child(cd_num)

		_skill_cards.append({
			"panel": card_panel,
			"name_label": name_lbl,
			"state_label": state_lbl,
			"cd_mask": cd_mask,
			"cd_num": cd_num,
			"recast_active": false,
		})


func _build_swap_slots(root: Control) -> void:
	var swap_wrap := VBoxContainer.new()
	swap_wrap.name = "MercenarySwapDeck"
	swap_wrap.anchor_left = 0.0
	swap_wrap.anchor_top = 1.0
	swap_wrap.anchor_bottom = 1.0
	swap_wrap.offset_left = 16
	swap_wrap.offset_right = 266
	swap_wrap.offset_top = -90
	swap_wrap.offset_bottom = -12
	swap_wrap.add_theme_constant_override("separation", 4)
	root.add_child(swap_wrap)

	var title := _make_label("용병 교체 · TAG SWAP", 10, Color(0.82, 0.86, 0.94), HORIZONTAL_ALIGNMENT_LEFT)
	swap_wrap.add_child(title)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	swap_wrap.add_child(row)

	var slots := [
		{"id": "lee_sin", "key": "[1]", "name": "리신", "accent": Color(0.24, 0.90, 0.76)},
		{"id": "shanks", "key": "[2]", "name": "샹크스", "accent": Color(0.96, 0.24, 0.28)},
	]
	_swap_cards.clear()
	for spec in slots:
		var panel := _make_panel(Color(0.08, 0.09, 0.14, 0.90), spec["accent"], 2, 6)
		panel.custom_minimum_size = Vector2(118, 54)
		row.add_child(panel)

		var vbox := VBoxContainer.new()
		vbox.alignment = BoxContainer.ALIGNMENT_CENTER
		vbox.add_theme_constant_override("separation", 0)
		panel.add_child(vbox)

		var main_lbl := _make_label("%s %s" % [spec["key"], spec["name"]], 13, Color(0.98, 0.98, 1.0), HORIZONTAL_ALIGNMENT_CENTER)
		var tag_lbl := _make_label("READY", 10, spec["accent"], HORIZONTAL_ALIGNMENT_CENTER)
		vbox.add_child(main_lbl)
		vbox.add_child(tag_lbl)

		_swap_cards[spec["id"]] = {
			"panel": panel,
			"tag_label": tag_lbl,
			"accent": spec["accent"],
		}


func _sync_fighter_top(fighter: Node, is_p1: bool, snap: bool) -> void:
	var name_lbl := _p1_name_label if is_p1 else _p2_name_label
	var hp_lbl := _p1_hp_label if is_p1 else _p2_hp_label
	var hp_bar := _p1_hp_bar if is_p1 else _p2_hp_bar
	var badges := _p1_badges if is_p1 else _p2_badges

	if not is_instance_valid(fighter):
		return

	var hp_val := _read_float(fighter, "hp", 1000.0)
	var max_hp_val := maxf(_read_float(fighter, "max_hp", 1000.0), 1.0)
	var ratio := clampf(hp_val / max_hp_val, 0.0, 1.0)
	if hp_bar != null:
		hp_bar.set_ratio(ratio, snap)
	if hp_lbl != null:
		hp_lbl.text = "%d / %d" % [int(round(hp_val)), int(round(max_hp_val))]

	var profile = fighter.get("profile")
	if profile != null:
		var disp_name := str(profile.get("display_name"))
		var title := str(profile.get("title"))
		var roster_id := str(profile.get("roster_id"))
		var accent = profile.get("accent_color")
		if accent is Color and hp_bar != null:
			hp_bar.fill_color = accent
		if name_lbl != null and not disp_name.is_empty():
			var prefix := "P1 · " if is_p1 else "P2 · "
			name_lbl.text = prefix + disp_name + ("" if title.is_empty() else " · " + title)
		if is_p1 and not roster_id.is_empty() and roster_id != _active_roster_id:
			_active_roster_id = roster_id
			_update_swap_highlight()

	var flurry_stacks := int(_read_float(fighter, "flurry_stacks", 0.0))
	_set_badge_visible(badges, "flurry", flurry_stacks > 0, "질풍격 ×%d" % flurry_stacks)

	var q_mark := _read_float(fighter, "q_mark_timer", 0.0)
	_set_badge_visible(badges, "mark", q_mark > 0.01, "표식 %.1fs" % q_mark)

	var e_mark := _read_float(fighter, "e_mark_timer", 0.0)
	_set_badge_visible(badges, "e_mark", e_mark > 0.01, "폭풍 %.1fs" % e_mark)

	var obs_t := _read_float(fighter, "observation_evade_timer", 0.0)
	_set_badge_visible(badges, "obs", obs_t > 0.01, "견문색 %.1fs" % obs_t)

	var combo := int(_read_float(fighter, "combo_count", 0.0))
	_set_badge_visible(badges, "combo", combo >= 2, "COMBO x%d" % combo)


func _sync_p1_skills_and_charge(fighter: Node) -> void:
	if not is_instance_valid(fighter):
		return

	var charge := clampf(_read_float(fighter, "charge_ratio", 0.0), 0.0, 1.0)
	if _charge_bar != null:
		_charge_bar.fill_color = Color(1.0, 0.30, 0.16) if charge >= 0.85 else Color(1.0, 0.76, 0.20)
		_charge_bar.set_ratio(charge, true)
	if _charge_label != null:
		if charge >= 0.85:
			_charge_label.text = "BREAK READY!"
			_charge_label.add_theme_color_override("font_color", Color(1.0, 0.36, 0.20))
		elif charge > 0.02:
			_charge_label.text = "CHARGING %d%%" % int(round(charge * 100.0))
			_charge_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.34))
		else:
			_charge_label.text = "D CHARGE"
			_charge_label.add_theme_color_override("font_color", Color(0.84, 0.86, 0.92))

	var cds = fighter.get("skill_cooldowns")
	var max_cds = fighter.get("skill_max_cooldowns")
	var profile = fighter.get("profile")
	var skills = profile.get("skills") if profile != null else null
	var roster_id := str(profile.get("roster_id")) if profile != null else _active_roster_id
	var fallback_names := DEFAULT_SHANKS_SKILLS if roster_id == "shanks" else DEFAULT_LEE_SKILLS
	var accent: Color = Color(0.96, 0.26, 0.28) if roster_id == "shanks" else Color(0.26, 0.92, 0.80)

	var is_lee := roster_id == "lee_sin"
	var q2_timer := maxf(_read_float(fighter, "q_mark_timer", 0.0), _read_float(_p2_fighter, "q_mark_timer", 0.0)) if is_lee else 0.0
	var q2_ready := is_lee and (q2_timer > 0.01 or _read_bool(fighter, "q2_ready", false) or _read_bool(fighter, "can_recast_q2", false))
	var e2_timer := maxf(_read_float(fighter, "e_mark_timer", 0.0), _read_float(_p2_fighter, "e_mark_timer", 0.0)) if is_lee else 0.0
	var e2_ready := is_lee and (e2_timer > 0.01 or _read_bool(fighter, "e2_ready", false) or _read_bool(fighter, "can_recast_e2", false))

	for i in range(mini(_skill_cards.size(), 4)):
		var card: Dictionary = _skill_cards[i]
		var name_lbl: Label = card["name_label"]
		var state_lbl: Label = card["state_label"]
		var cd_mask: ColorRect = card["cd_mask"]
		var cd_num: Label = card["cd_num"]
		var panel: PanelContainer = card["panel"]

		var skill_name: String = fallback_names[i]
		if skills is Array and i < skills.size() and skills[i] != null:
			var dn := str(skills[i].get("display_name"))
			if not dn.is_empty():
				skill_name = dn

		var cd := 0.0
		var max_cd := 1.0
		if cds is Array and i < cds.size():
			cd = maxf(float(cds[i]), 0.0)
		if max_cds is Array and i < max_cds.size():
			max_cd = maxf(float(max_cds[i]), 0.1)

		var style := panel.get_theme_stylebox("panel") as StyleBoxFlat
		var recast_q2 := (i == 0 and q2_ready)
		var recast_e2 := (i == 2 and e2_ready)
		card["recast_active"] = recast_q2 or recast_e2

		if recast_q2:
			name_lbl.text = "공명의 일격 (Q2)"
			cd_mask.visible = false
			cd_num.visible = false
			state_lbl.text = ("RECAST Q2! %.1fs" % q2_timer) if q2_timer > 0.01 else "RECAST Q2!"
			state_lbl.add_theme_color_override("font_color", Color(1.0, 0.820, 0.400))
			if style != null:
				style.bg_color = Color(0.05, 0.24, 0.28, 0.96)
				style.border_color = Color(0.173, 0.902, 0.847)
				style.set_border_width_all(3)
		elif recast_e2:
			name_lbl.text = "무력화 (E2)"
			cd_mask.visible = false
			cd_num.visible = false
			state_lbl.text = ("RECAST E2! %.1fs" % e2_timer) if e2_timer > 0.01 else "RECAST E2!"
			state_lbl.add_theme_color_override("font_color", Color(0.173, 0.902, 0.847))
			if style != null:
				style.bg_color = Color(0.28, 0.17, 0.04, 0.96)
				style.border_color = Color(1.0, 0.722, 0.180)
				style.set_border_width_all(3)
		elif cd > 0.05:
			name_lbl.text = skill_name
			var frac := clampf(cd / max_cd, 0.0, 1.0)
			cd_mask.visible = true
			cd_mask.anchor_bottom = frac
			cd_num.visible = true
			cd_num.text = "%.1f" % cd
			state_lbl.text = "COOLING"
			state_lbl.add_theme_color_override("font_color", Color(0.62, 0.66, 0.74))
			if style != null:
				style.bg_color = Color(0.08, 0.09, 0.14, 0.92)
				style.border_color = Color(0.32, 0.34, 0.42, 0.85)
				style.set_border_width_all(2)
		else:
			name_lbl.text = skill_name
			cd_mask.visible = false
			cd_num.visible = false
			state_lbl.text = "READY"
			state_lbl.add_theme_color_override("font_color", accent)
			if style != null:
				style.bg_color = Color(0.08, 0.09, 0.14, 0.92)
				style.border_color = accent
				style.set_border_width_all(2)


func _show_combo_popup(combo: int, sub_text: String, accent: Color) -> void:
	if _combo_box == null:
		return
	if combo >= 1:
		_combo_count_label.text = "%d HIT!" % combo
		_combo_count_label.visible = true
	else:
		_combo_count_label.visible = false
	_combo_count_label.add_theme_color_override("font_color", accent)
	_combo_sub_label.text = sub_text
	_combo_box.visible = true
	_combo_hide_timer = 1.6

	if _combo_tween != null and _combo_tween.is_valid():
		_combo_tween.kill()
	_combo_box.scale = Vector2(1.32, 0.78)
	_combo_tween = create_tween()
	_combo_tween.set_ignore_time_scale(true)
	_combo_tween.tween_property(_combo_box, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _flash_side_alert(is_p1: bool, text: String, accent: Color) -> void:
	var badges := _p1_badges if is_p1 else _p2_badges
	_set_badge_visible(badges, "alert", true, text)
	if badges.has("alert"):
		var panel: PanelContainer = badges["alert"]["panel"]
		var style := panel.get_theme_stylebox("panel") as StyleBoxFlat
		if style != null:
			style.border_color = accent
	if is_p1:
		_p1_alert_timer = 1.4
	else:
		_p2_alert_timer = 1.4


func _set_badge_visible(badges: Dictionary, key: String, show_it: bool, text_override: String = "") -> void:
	if not badges.has(key):
		return
	var entry: Dictionary = badges[key]
	var panel: PanelContainer = entry["panel"]
	var lbl: Label = entry["label"]
	panel.visible = show_it
	if show_it and not text_override.is_empty():
		lbl.text = text_override


func _update_swap_highlight() -> void:
	for roster_id in _swap_cards.keys():
		var card: Dictionary = _swap_cards[roster_id]
		var panel: PanelContainer = card["panel"]
		var tag_lbl: Label = card["tag_label"]
		var accent: Color = card["accent"]
		var is_active: bool = (roster_id == _active_roster_id)
		var style := panel.get_theme_stylebox("panel") as StyleBoxFlat
		if style != null:
			style.border_color = Color(1.0, 0.88, 0.36) if is_active else Color(0.32, 0.36, 0.44, 0.75)
			style.bg_color = Color(0.14, 0.15, 0.22, 0.96) if is_active else Color(0.07, 0.08, 0.12, 0.78)
		tag_lbl.text = "ACTIVE" if is_active else "TAG READY"
		tag_lbl.add_theme_color_override("font_color", accent if is_active else Color(0.62, 0.66, 0.74))


func _read_float(obj: Object, prop: String, fallback: float) -> float:
	if obj == null:
		return fallback
	var v = obj.get(prop)
	if v is float or v is int:
		return float(v)
	return fallback


func _read_bool(obj: Object, prop: String, fallback: bool) -> bool:
	if obj == null:
		return fallback
	var v = obj.get(prop)
	if v is bool:
		return v
	return fallback


func _make_panel(bg: Color, border: Color, border_w: int, radius: int) -> PanelContainer:
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(border_w)
	style.set_corner_radius_all(radius)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 4
	style.content_margin_bottom = 4
	panel.add_theme_stylebox_override("panel", style)
	return panel


func _make_label(text: String, font_size: int, color: Color, align: HorizontalAlignment) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.horizontal_alignment = align
	lbl.add_theme_font_size_override("font_size", font_size)
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_color_override("font_outline_color", Color(0.04, 0.04, 0.08, 0.95))
	lbl.add_theme_constant_override("outline_size", 3)
	return lbl
