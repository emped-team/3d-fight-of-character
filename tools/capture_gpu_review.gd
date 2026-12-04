extends SceneTree

## Real-GPU Forward+ Automated Combat & Silhouette Capture Tool (Wave 3).
## Usage:
##   godot --path . --rendering-method forward_plus --script res://tools/capture_gpu_review.gd -- --out-dir <external_scratch_dir>
## Headless dry-run safe: simulates all 7 review scenarios deterministically and exits 0 without crashing.
## Repository pollution guard: strictly refuses to save PNGs inside the project repository.

const MAIN_ARENA_SCENE_PATH := "res://scenes/MainArena.tscn"
const TARGET_SIZE := Vector2i(1280, 720)
const SIM_DT := 1.0 / 60.0

const SHOT_FILES := [
	"00_character_closeup.png",
	"01_arena_idle_silhouette.png",
	"02_shanks_wifi_haki_kneedrop.png",
	"03_shanks_kamusari_strike.png",
	"04_leesin_sonic_and_ward_insec.png",
	"05_leesin_dragons_rage_kick.png",
	"06_shanks_future_sight_counter.png",
	"07_seq_kamusari_1_startup.png",
	"07_seq_kamusari_2_impact2f.png",
	"07_seq_kamusari_3_recoil.png",
	"07_seq_kamusari_4_recovery.png",
]

var _is_headless: bool = false
var _out_dir: String = ""
var _arena: Node3D = null
var _p1: Node3D = null
var _p2: Node3D = null
var _failed: int = 0


func _initialize() -> void:
	_is_headless = (
		DisplayServer.get_name().to_lower() == "headless"
		or RenderingServer.get_current_rendering_driver_name().to_lower() == "dummy"
	)

	if not _parse_and_validate_args():
		Engine.time_scale = 1.0
		quit(2)
		return

	await _run_capture_suite()
	Engine.time_scale = 1.0
	quit(1 if _failed > 0 else 0)


func _parse_and_validate_args() -> bool:
	var user_args := OS.get_cmdline_user_args()
	var all_args := OS.get_cmdline_args()
	var scan := user_args if not user_args.is_empty() else all_args

	for i in range(scan.size()):
		var arg := String(scan[i])
		if arg == "--out-dir" and (i + 1) < scan.size():
			_out_dir = String(scan[i + 1]).strip_edges()
			break
		elif arg.begins_with("--out-dir="):
			_out_dir = arg.substr("--out-dir=".length()).strip_edges()
			break

	if _out_dir.is_empty():
		if _is_headless:
			print("[CAPTURE][DRY-RUN] Headless mode with no --out-dir: running simulation dry-run only.")
			return true
		push_error("[CAPTURE] Missing required --out-dir <external_scratch_path> argument.")
		return false

	var abs_out := _out_dir
	if abs_out.begins_with("res://") or abs_out.begins_with("user://"):
		abs_out = ProjectSettings.globalize_path(abs_out)
	abs_out = abs_out.replace("\\", "/").simplify_path()

	var repo_root := ProjectSettings.globalize_path("res://").replace("\\", "/").simplify_path()
	if repo_root.ends_with("/"):
		repo_root = repo_root.left(repo_root.length() - 1)

	var out_cmp := abs_out.to_lower()
	var repo_cmp := repo_root.to_lower()
	if out_cmp == repo_cmp or out_cmp.begins_with(repo_cmp + "/"):
		push_error("[CAPTURE] REPO POLLUTION BLOCKED: --out-dir must be outside repository root (%s). Got: %s" % [repo_root, abs_out])
		return false

	_out_dir = abs_out
	if not _is_headless:
		var mk_err := DirAccess.make_dir_recursive_absolute(_out_dir)
		if mk_err != OK and not DirAccess.dir_exists_absolute(_out_dir):
			push_error("[CAPTURE] Failed to create external --out-dir: %s (err=%d)" % [_out_dir, mk_err])
			return false

	return true


func _run_capture_suite() -> void:
	if not _is_headless:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(TARGET_SIZE)
		root.content_scale_size = TARGET_SIZE
		root.size = TARGET_SIZE

	await process_frame

	var packed := load(MAIN_ARENA_SCENE_PATH) as PackedScene
	if packed == null:
		push_error("[CAPTURE] Failed to load %s" % MAIN_ARENA_SCENE_PATH)
		_failed += 1
		return

	_arena = packed.instantiate() as Node3D
	if _arena == null:
		push_error("[CAPTURE] Failed to instantiate MainArena.")
		_failed += 1
		return

	root.add_child(_arena)
	await process_frame
	await process_frame

	_p1 = _arena.get("p1_fighter") as Node3D
	_p2 = _arena.get("p2_fighter") as Node3D
	if _p1 == null or _p2 == null:
		push_error("[CAPTURE] MainArena did not spawn p1_fighter / p2_fighter.")
		_failed += 1
		_arena.queue_free()
		await process_frame
		return

	# Disable background physics ticks so step_simulated_input drives 100% deterministic frames
	_p1.set_physics_process(false)
	_p2.set_physics_process(false)

	# Warm up Forward+ shaders, directional shadow maps, and sky irradiance
	await _warmup_render_frames(4)

	await _capture_00_character_closeup()
	await _capture_01_idle_silhouette()
	await _capture_02_shanks_wifi_haki_kneedrop()
	await _capture_03_shanks_kamusari_strike()
	await _capture_04_leesin_sonic_and_ward_insec()
	await _capture_05_leesin_dragons_rage_kick()
	await _capture_06_shanks_future_sight_counter()
	await _capture_07_seq_kamusari_4frames()

	Engine.time_scale = 1.0
	_arena.queue_free()
	await process_frame
	print("[CAPTURE] Completed all %d review scenarios (%s, failed=%d)." % [
		SHOT_FILES.size(),
		"HEADLESS DRY-RUN" if _is_headless else ("SAVED TO " + _out_dir),
		_failed,
	])


# ---------------------------------------------------------------------------
# 7 Canonical Review Scenarios (00 Closeup + 01..06 Combat & Silhouette)
# ---------------------------------------------------------------------------

func _capture_00_character_closeup() -> void:
	_reset_match_clean()
	# Walk inward so Lee Sin & Shanks stand ~1.60m apart in crisp 3/4 closeup framing
	for _i in range(25):
		_sim_step({"move_right": true}, {"move_left": true})
	for _i in range(34):
		_sim_step({}, {})
	# Angle both fighters 3/4 toward the closeup camera so faces, 5-finger hands, empty left sleeve, and Gryphon read clearly
	_p1.set("facing_dir", Vector3(0.52, 0.0, 0.85).normalized())
	_p2.set("facing_dir", Vector3(-0.38, 0.0, 0.92).normalized())
	_sim_step({}, {})
	_reset_hud_banner_and_combo()

	var cam: Camera3D = _arena.get("combat_camera") as Camera3D
	var hud: CanvasLayer = _arena.get("combat_hud") as CanvasLayer
	var saved_cam_xf := cam.global_transform if is_instance_valid(cam) else Transform3D.IDENTITY
	var saved_cam_fov := cam.fov if is_instance_valid(cam) else 45.0
	var saved_cam_proc := cam.is_processing() if is_instance_valid(cam) else false
	var saved_hud_vis := hud.visible if is_instance_valid(hud) else true

	if is_instance_valid(hud):
		hud.visible = false
	if is_instance_valid(cam):
		cam.set_process(false)
		var mid_x := (_p1.global_position.x + _p2.global_position.x) * 0.5
		cam.fov = 34.0
		cam.look_at_from_position(
			Vector3(mid_x + 0.05, 1.34, 3.15),
			Vector3(mid_x, 1.06, 0.0),
			Vector3.UP
		)

	await _present_and_save(SHOT_FILES[0], "Character 3D Closeup (Lee Sin 1.76m vs One-Armed Shanks 1.86m)")

	if is_instance_valid(cam):
		cam.global_transform = saved_cam_xf
		cam.fov = saved_cam_fov
		cam.set_process(saved_cam_proc)
	if is_instance_valid(hud):
		hud.visible = saved_hud_vis


func _capture_01_idle_silhouette() -> void:
	_reset_match_clean()
	# Walk inward slightly for crisp medium-shot silhouette framing (~3.6m apart)
	for _i in range(15):
		_sim_step({"move_right": true}, {"move_left": true})
	for _i in range(40):
		_sim_step({}, {})
	_reset_hud_banner_and_combo()
	_snap_camera_settled()
	await _present_and_save(SHOT_FILES[1], "Idle Silhouette (Lee Sin vs Shanks)")


func _capture_02_shanks_wifi_haki_kneedrop() -> void:
	_reset_match_clean()
	# ~4.4m separation (inside 5.2m E radius) keeps Lee Sin's kneeling silhouette clear of central bolts
	for _i in range(11):
		_sim_step({"move_right": true}, {"move_left": true})
	for _i in range(6):
		_sim_step({}, {})
	_reset_hud_banner_and_combo()

	# Shanks triggers E (Wi-Fi Conqueror's Haki — zero sword swing, sword sheathed!)
	_sim_step({}, {"skill_helm": true})
	for _i in range(30):
		_sim_step({}, {})
		if String(_p1.get("current_state_name")) == "KNEE_DROP":
			break

	# Let Lee Sin settle fully onto both knees (Fixing_Kneeling at t=0.625s) while Shanks holds E glare & lightning blazes
	for _i in range(6):
		_sim_step({}, {})
	_clear_impact_flash_keep_vfx()
	await _present_and_save(SHOT_FILES[2], "Shanks E Wi-Fi Haki + Lee Sin Knee-Drop")


func _capture_03_shanks_kamusari_strike() -> void:
	_reset_match_clean()
	for _i in range(3):
		_sim_step({"move_right": true}, {"move_left": true})
	for _i in range(5):
		_sim_step({}, {})
	_reset_hud_banner_and_combo()

	# Shanks triggers Q (Divine Departure / Kamusari)
	_sim_step({}, {"skill_weapon": true})
	for _i in range(26):
		_sim_step({}, {})
		var p1_st := String(_p1.get("current_state_name"))
		if p1_st == "WALL_LAUNCH" or p1_st == "WALL_BOUNCE":
			break

	# Advance 3 steps so Lee Sin separates in airborne recoil & Shanks shows wide one-handed follow-through
	for _i in range(3):
		_sim_step({}, {})
	_clear_impact_flash_keep_vfx()
	await _present_and_save(SHOT_FILES[3], "Shanks Q Kamusari Leap Cleave")


func _capture_04_leesin_sonic_and_ward_insec() -> void:
	_reset_match_clean()
	# Close to ~3.7m (within <=4.8m smart Insec Spirit-Ward threshold)
	for _i in range(15):
		_sim_step({"move_right": true}, {"move_left": true})
	for _i in range(5):
		_sim_step({}, {})
	_reset_hud_banner_and_combo()

	# Step 1: Lee Sin fires Q1 (Sonic Wave) to mark Shanks
	_sim_step({"skill_weapon": true}, {})
	for _i in range(28):
		_sim_step({}, {})
		var mark_t := float(_p2.get("q_mark_timer")) if _p2.get("q_mark_timer") != null else 0.0
		if mark_t > 0.0:
			break

	# Step 2: Immediately press W (Safeguard) -> Spirit Ward behind-back Insec hop + auto 180 turn!
	_sim_step({"skill_armor": true}, {})
	for _i in range(4):
		_sim_step({}, {})
	await _present_and_save(SHOT_FILES[4], "Lee Sin Q1 Sonic Mark + W Spirit-Ward Behind Hop")


func _capture_05_leesin_dragons_rage_kick() -> void:
	_reset_match_clean()
	# Position near right Colosseum perimeter (+10.3m..+11.5m) so Wall-Bounce fires right during Lee's high kick!
	for _i in range(92):
		_sim_step({"move_right": true}, {"move_right": true})
	for _i in range(43):
		_sim_step({"move_right": true}, {})
	for _i in range(4):
		_sim_step({}, {})
	_reset_hud_banner_and_combo()

	# Lee Sin triggers R (Dragon's Rage 360-degree pivot roundhouse kick -> Wall-Bounce!)
	_sim_step({"skill_cloak": true}, {})
	for _i in range(24):
		_sim_step({}, {})
		if String(_p2.get("current_state_name")) == "WALL_BOUNCE":
			break

	_clear_impact_flash_keep_vfx()
	await _present_and_save(SHOT_FILES[5], "Lee Sin R Dragon's Rage 360 Kick + Wall-Bounce")


func _capture_06_shanks_future_sight_counter() -> void:
	_reset_match_clean()
	# Close to melee strike range (~1.85m)
	for _i in range(23):
		_sim_step({"move_right": true}, {"move_left": true})
	for _i in range(4):
		_sim_step({}, {})
	_reset_hud_banner_and_combo()

	# Shanks activates W (Observation Future Sight standby)
	_sim_step({}, {"skill_armor": true})
	_sim_step({}, {})
	_sim_step({}, {})

	# Lee Sin taps D jab (press 1 frame -> release next frame) right into Shanks's Future Sight window!
	_sim_step({"attack": true}, {})
	for _i in range(18):
		_sim_step({}, {})
		if String(_p2.get("current_state_name")) == "FUTURE_SIGHT_COUNTER":
			break

	# Step 5 frames so Lee Sin settles onto both knees while Shanks holds his reverse Haki slash behind him
	for _i in range(5):
		_sim_step({}, {})
	_clear_impact_flash_keep_vfx()
	await _present_and_save(SHOT_FILES[6], "Shanks W Observation Future-Sight Counter")


func _capture_07_seq_kamusari_4frames() -> void:
	_reset_match_clean()
	for _i in range(3):
		_sim_step({"move_right": true}, {"move_left": true})
	for _i in range(5):
		_sim_step({}, {})
	_reset_hud_banner_and_combo()
	_snap_camera_settled()

	# Shanks triggers Q (Divine Departure / Kamusari) — single uninterrupted 4-frame sequence
	_sim_step({}, {"skill_weapon": true})

	# Frame 1/4: Mid-startup crouch dash & Conqueror's Haki windup (before contact)
	for _i in range(6):
		_sim_step({}, {})
	await _present_and_save(SHOT_FILES[7], "Kamusari Seq 1/4: Startup Windup & Haki Surge")

	# Frame 2/4: Exact impact contact — preserve live 2F B&W impact inversion frame (NO _clear_impact_flash_keep_vfx!)
	var gf: Node = _arena.get("game_feel") as Node
	for _i in range(18):
		_sim_step({}, {})
		var impact_live := is_instance_valid(gf) and gf.has_method("is_impact_frame_active") and bool(gf.call("is_impact_frame_active"))
		var p1_st := String(_p1.get("current_state_name"))
		if impact_live or p1_st == "WALL_LAUNCH" or p1_st == "WALL_BOUNCE":
			break
	await _present_and_save(SHOT_FILES[8], "Kamusari Seq 2/4: Contact Moment (Live 2F Impact Frame)")

	# Frame 3/4: Airborne recoil + full-color Kamusari crimson blade slash arc (2F flash expires naturally)
	for _i in range(5):
		_sim_step({}, {})
	await _present_and_save(SHOT_FILES[9], "Kamusari Seq 3/4: Airborne Recoil & Blade Slash Trail")

	# Frame 4/4: Wall-Bounce impact & landing recovery (capture cleanly with both fighters unclipped in frame)
	for _i in range(42):
		_sim_step({}, {})
		var p1_st := String(_p1.get("current_state_name"))
		if p1_st == "WALL_BOUNCE" or p1_st == "KNOCKDOWN":
			break
	for _i in range(28):
		_sim_step({}, {})
		if String(_p1.get("current_state_name")) == "KNOCKDOWN":
			break
	await _present_and_save(SHOT_FILES[10], "Kamusari Seq 4/4: Wall-Bounce Landing & Shanks Recovery")


# ---------------------------------------------------------------------------
# Simulation & Viewport Capture Helpers
# ---------------------------------------------------------------------------

func _reset_match_clean() -> void:
	Engine.time_scale = 1.0
	if _arena != null and _arena.has_method("reset_arena"):
		_arena.call("reset_arena")
	_reset_hud_banner_and_combo()


func _reset_hud_banner_and_combo() -> void:
	if is_instance_valid(_p1):
		_p1.set("combo_count", 0)
	if is_instance_valid(_p2):
		_p2.set("combo_count", 0)
	var hud: Node = _arena.get("combat_hud") as Node
	if is_instance_valid(hud):
		if hud.has_method("reset_hud"):
			hud.call("reset_hud")
		var bp: Variant = hud.get("_banner_panel")
		if bp is Control:
			(bp as Control).visible = false
		var cb: Variant = hud.get("_combo_box")
		if cb is Control:
			(cb as Control).visible = false


func _snap_camera_settled() -> void:
	var cam: Node = _arena.get("combat_camera") as Node
	if is_instance_valid(cam) and cam.has_method("step_camera"):
		for _i in range(20):
			cam.call("step_camera", 0.05)


func _sim_step(p1_actions: Dictionary, p2_actions: Dictionary) -> void:
	if is_instance_valid(_p1) and _p1.has_method("step_simulated_input"):
		_p1.call("step_simulated_input", SIM_DT, p1_actions)
	if is_instance_valid(_p2) and _p2.has_method("step_simulated_input"):
		_p2.call("step_simulated_input", SIM_DT, p2_actions)

	var vfx: Node = _arena.get("vfx_manager") as Node
	if is_instance_valid(vfx) and vfx.has_method("step_vfx"):
		vfx.call("step_vfx", SIM_DT)

	var gf: Node = _arena.get("game_feel") as Node
	if is_instance_valid(gf) and gf.has_method("step_realtime"):
		gf.call("step_realtime", SIM_DT)

	var cam: Node = _arena.get("combat_camera") as Node
	if is_instance_valid(cam) and cam.has_method("step_camera"):
		cam.call("step_camera", SIM_DT)

	var hud: Node = _arena.get("combat_hud") as Node
	if is_instance_valid(hud) and hud.has_method("refresh_from_fighters"):
		hud.call("refresh_from_fighters", SIM_DT)


func _clear_impact_flash_keep_vfx() -> void:
	# Advance GameFeelManager past the 2-frame B&W screen inversion so Forward+ full-color scene + VFX read cleanly
	var gf: Node = _arena.get("game_feel") as Node
	if is_instance_valid(gf) and gf.has_method("is_impact_frame_active") and gf.has_method("step_realtime"):
		var guard_iters := 0
		while bool(gf.call("is_impact_frame_active")) and guard_iters < 6:
			gf.call("step_realtime", 0.022)
			guard_iters += 1
	Engine.time_scale = 1.0


func _warmup_render_frames(count: int) -> void:
	for _i in range(count):
		await process_frame
		if not _is_headless:
			await RenderingServer.frame_post_draw


func _present_and_save(file_name: String, label: String) -> void:
	# Pause automatic VFX/HUD decay during the 2 presentation draw frames so peak VFX stays frozen on screen
	var vfx: Node = _arena.get("vfx_manager") as Node
	var gf: Node = _arena.get("game_feel") as Node
	if is_instance_valid(vfx):
		vfx.set_process(false)
	if is_instance_valid(gf):
		gf.set_process(false)
	Engine.time_scale = 1.0

	var p1_state := String(_p1.get("current_state_name")) if is_instance_valid(_p1) else "?"
	var p2_state := String(_p2.get("current_state_name")) if is_instance_valid(_p2) else "?"
	var vfx_cnt := int(vfx.call("get_active_vfx_count")) if (is_instance_valid(vfx) and vfx.has_method("get_active_vfx_count")) else 0

	await process_frame
	if _is_headless:
		print("[CAPTURE][DRY-RUN] %s | %s | P1=%s P2=%s VFX=%d" % [file_name, label, p1_state, p2_state, vfx_cnt])
		if is_instance_valid(vfx):
			vfx.set_process(true)
		if is_instance_valid(gf):
			gf.set_process(true)
		return

	await RenderingServer.frame_post_draw

	var vp := _arena.get_viewport()
	if vp == null or vp.get_texture() == null:
		push_error("[CAPTURE] Viewport texture unavailable for %s" % file_name)
		_failed += 1
	else:
		var img := vp.get_texture().get_image()
		if img == null or img.is_empty():
			push_error("[CAPTURE] Empty image captured for %s" % file_name)
			_failed += 1
		else:
			if img.get_width() != TARGET_SIZE.x or img.get_height() != TARGET_SIZE.y:
				img.resize(TARGET_SIZE.x, TARGET_SIZE.y, Image.INTERPOLATE_LANCZOS)
			var out_path := _out_dir.path_join(file_name)
			var err := img.save_png(out_path)
			if err != OK:
				push_error("[CAPTURE] Failed to save %s (err=%d)" % [out_path, err])
				_failed += 1
			else:
				print("[CAPTURE][SAVED] %s (%dx%d) | P1=%s P2=%s VFX=%d" % [
					out_path, img.get_width(), img.get_height(), p1_state, p2_state, vfx_cnt
				])

	if is_instance_valid(vfx):
		vfx.set_process(true)
	if is_instance_valid(gf):
		gf.set_process(true)
