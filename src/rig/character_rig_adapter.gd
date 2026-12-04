class_name CharacterRigAdapter
extends Node3D

const MODE_REAL_GLB := "real_glb"
const MODE_GRAYBOX_PROXY := "dev_graybox_proxy"
const SHARED_COMBAT_ANIM_PATH := "res://assets/animations/shared_humanoid_combat.glb"
const DEFAULT_CEL_SHADER_PATH := "res://shaders/anime_character_cel.gdshader"
const DEFAULT_OUTLINE_SHADER_PATH := "res://shaders/anime_outline.gdshader"

const CANONICAL_SOCKETS: PackedStringArray = [
	"Hand_R_Weapon",
	"Hand_L_Weapon",
	"Back_Weapon",
	"Foot_R_VFX",
	"Foot_L_VFX",
	"Chest_VFX",
	"Head_Top",
]

var mode: String = ""
var current_roster_id: String = ""
var weapon_kind: String = "unarmed"

var _visual_root: Node3D = null
var _model_root: Node3D = null
var _skeleton: Skeleton3D = null
var _anim_player: AnimationPlayer = null
var _clip_lookup: Dictionary = {}
var _active_clip: StringName = &""
var _active_state_key: String = ""
var _reaction_elapsed: float = 0.0
var _land_recover_timer: float = 0.0
var _was_grounded: bool = true
var _synced_this_frame: bool = false

var _socket_nodes: Dictionary = {}
var _mesh_instances: Array[MeshInstance3D] = []

# Real GLB & Aura sub-nodes
var _shanks_gryphon_drawn: Node3D = null
var _shanks_gryphon_sheathed: Node3D = null
var _shanks_blade_haki_aura: Node3D = null
var _shanks_eye_glint: Node3D = null

var _lee_flurry_aura_r: Node3D = null
var _lee_flurry_aura_l: Node3D = null
var _lee_shield_aura: Node3D = null
var _q_mark_aura: Node3D = null
var _aura_spin_time: float = 0.0

# Minimal fallback proxy pivots (only used if a unit test binds a non-existent custom roster ID)
var _gb_pelvis: Node3D = null
var _gb_torso: Node3D = null
var _gb_arm_r: Node3D = null
var _gb_arm_l: Node3D = null

# Shader & hit-flash state
var _cached_cel_shader: Shader = null
var _cached_outline_shader: Shader = null
var _white_fallback_tex: ImageTexture = null
var _hit_flash_timer: float = 0.0
var _hit_flash_material: StandardMaterial3D = null


func _process(delta: float) -> void:
	if _hit_flash_timer > 0.0:
		_tick_hit_flash(delta)
	if not _synced_this_frame and mode == MODE_REAL_GLB and _anim_player != null:
		_anim_player.advance(delta)
	_synced_this_frame = false
	_tick_ambient_vfx(delta)


func bind_character(
	roster_id: String,
	accent_color: Color,
	secondary_color: Color,
	in_weapon_kind: String
) -> Dictionary:
	current_roster_id = roster_id
	weapon_kind = in_weapon_kind
	_clear_rig()

	_visual_root = Node3D.new()
	_visual_root.name = "VisualRoot"
	add_child(_visual_root)

	var model_path := "res://assets/characters/%s/model.glb" % roster_id
	var loaded_model := _load_gltf_scene(model_path)
	if loaded_model != null and _has_valid_mesh(loaded_model):
		mode = MODE_REAL_GLB
		_setup_real_glb_rig(loaded_model)
	else:
		if loaded_model != null:
			loaded_model.free()
		mode = MODE_GRAYBOX_PROXY
		_setup_minimal_fallback_rig(roster_id, accent_color, secondary_color)

	_ensure_default_forward_plus_shaders()
	if _cached_cel_shader != null:
		apply_cel_shader(_cached_cel_shader, _cached_outline_shader)

	# Evaluate initial lore-authentic idle pose immediately so frame 0 is never stuck in T-pose
	sync_pose({"state": "IDLE", "is_grounded": true, "instant": true}, 0.0)

	return {
		"mode": mode,
		"roster_id": roster_id,
		"sockets": _socket_nodes.duplicate(),
	}


func is_socket_enabled(socket_name: String) -> bool:
	if current_roster_id == "shanks" and socket_name == "Hand_L_Weapon":
		return false
	var target: Variant = _socket_nodes.get(socket_name, null)
	return target is Node3D and is_instance_valid(target)


func sync_pose(pose_hint: Dictionary, delta: float) -> void:
	if _visual_root == null:
		return
	_synced_this_frame = true

	if _hit_flash_timer > 0.0:
		_tick_hit_flash(delta)

	var raw_facing: Variant = pose_hint.get("facing_dir", null)
	if raw_facing is Vector3:
		_align_visual_facing(raw_facing as Vector3)

	if mode == MODE_REAL_GLB:
		_sync_real_glb_pose(pose_hint, delta)
		_enforce_shanks_one_arm_glb_guard()
	elif mode == MODE_GRAYBOX_PROXY:
		_sync_minimal_fallback_pose(pose_hint)

	_sync_status_auras(pose_hint, delta)


func get_socket_global_position(socket_name: String) -> Vector3:
	var effective_name := socket_name
	if current_roster_id == "shanks" and socket_name == "Hand_L_Weapon":
		effective_name = "Hand_R_Weapon"

	var target: Node3D = _socket_nodes.get(effective_name, null) as Node3D
	if target != null and is_instance_valid(target):
		return target.global_position if target.is_inside_tree() else target.position
	if is_inside_tree():
		return global_position + _fallback_socket_offset(effective_name)
	return position + _fallback_socket_offset(effective_name)


func trigger_hit_flash(duration: float = 0.08) -> void:
	_hit_flash_timer = maxf(duration, 0.01)
	if _hit_flash_material == null:
		_hit_flash_material = StandardMaterial3D.new()
		_hit_flash_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_hit_flash_material.albedo_color = Color(1.0, 0.96, 0.90, 1.0)
	_set_hit_flash_active(true)


func apply_cel_shader(cel_shader: Shader, outline_shader: Shader) -> void:
	_cached_cel_shader = cel_shader
	_cached_outline_shader = outline_shader
	if cel_shader == null:
		return

	var white_tex := _get_white_fallback_tex()
	var cel_uniforms := _collect_shader_uniform_names(cel_shader)
	var outline_uniforms := _collect_shader_uniform_names(outline_shader) if outline_shader != null else {}

	for mi in _mesh_instances:
		if mi == null or not is_instance_valid(mi) or mi.mesh == null:
			continue
		if bool(mi.get_meta("skip_cel_shader", false)):
			continue

		var surf_type_meta := int(mi.get_meta("surface_type", -1))
		var surf_count := mi.mesh.get_surface_count()
		for s_idx in range(surf_count):
			var orig_mat: Material = mi.get_surface_override_material(s_idx)
			if orig_mat == null:
				orig_mat = mi.mesh.surface_get_material(s_idx)
			if orig_mat == null and mi.material_override != null:
				orig_mat = mi.material_override

			var base_col := Color(0.85, 0.85, 0.88, 1.0)
			var base_tex: Texture2D = null
			var is_alpha_cutout := false
			var surf_type := maxi(surf_type_meta, 0)
			var face_bias := 0.0
			var outline_w := 0.0058
			var em_col := Color(0.0, 0.0, 0.0, 1.0)
			var em_strength := 0.0

			if orig_mat is BaseMaterial3D:
				var bm := orig_mat as BaseMaterial3D
				base_col = bm.albedo_color
				base_tex = bm.albedo_texture
				is_alpha_cutout = bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
				if surf_type_meta < 0 and bm.metallic >= 0.45:
					surf_type = 3
				if bm.emission_enabled:
					em_col = bm.emission
					em_strength = clampf(bm.emission_energy_multiplier, 0.0, 4.0)
			elif orig_mat is ShaderMaterial:
				var sm := orig_mat as ShaderMaterial
				for cname in ["albedo_color", "base_color", "albedo", "tint_color"]:
					var cv: Variant = sm.get_shader_parameter(cname)
					if cv is Color:
						base_col = cv
						break
				for tname in ["albedo_texture", "base_texture", "main_tex"]:
					var tv: Variant = sm.get_shader_parameter(tname)
					if tv is Texture2D and tv != white_tex:
						base_tex = tv
						break
				var st_param: Variant = sm.get_shader_parameter("surface_type")
				if surf_type_meta < 0 and st_param is int:
					surf_type = int(st_param)
				var fb_param: Variant = sm.get_shader_parameter("face_smooth_bias")
				if fb_param is float or fb_param is int:
					face_bias = float(fb_param)
				var ec_param: Variant = sm.get_shader_parameter("emission_color")
				var es_param: Variant = sm.get_shader_parameter("emission_strength")
				if ec_param is Color:
					em_col = ec_param
				if es_param is float or es_param is int:
					em_strength = float(es_param)

			var mat_name_low := orig_mat.resource_name.to_lower() if orig_mat != null else ""
			if "lash" in mat_name_low or "brow" in mat_name_low or "alpha" in mat_name_low:
				is_alpha_cutout = true
			if surf_type_meta < 0:
				if "metal" in mat_name_low or "blade" in mat_name_low or "gold" in mat_name_low:
					surf_type = 3
					outline_w = 0.0046
				elif "hair" in mat_name_low or "braid" in mat_name_low:
					surf_type = 2
					outline_w = 0.0048
				elif "faceskin" in mat_name_low or "face" in mat_name_low:
					surf_type = 1
					face_bias = 0.68
					outline_w = 0.0042
				elif "skin" in mat_name_low:
					surf_type = 1
					face_bias = 0.16
					outline_w = 0.0052

			var cel_mat := ShaderMaterial.new()
			cel_mat.resource_name = orig_mat.resource_name if orig_mat != null else "CelMat"
			cel_mat.shader = cel_shader
			for cname in ["albedo_color", "base_color", "albedo", "tint_color", "color"]:
				if cel_uniforms.has(cname):
					cel_mat.set_shader_parameter(cname, base_col)
			var use_tex: Texture2D = base_tex if base_tex != null else white_tex
			for tname in ["albedo_texture", "base_texture", "tex_albedo", "main_tex"]:
				if cel_uniforms.has(tname):
					cel_mat.set_shader_parameter(tname, use_tex)
			if cel_uniforms.has("surface_type"):
				cel_mat.set_shader_parameter("surface_type", surf_type)
			if cel_uniforms.has("face_smooth_bias"):
				cel_mat.set_shader_parameter("face_smooth_bias", face_bias)
			if em_strength > 0.001:
				if cel_uniforms.has("emission_color"):
					cel_mat.set_shader_parameter("emission_color", em_col)
				if cel_uniforms.has("emission_strength"):
					cel_mat.set_shader_parameter("emission_strength", em_strength)

			if outline_shader != null and not is_alpha_cutout:
				var out_mat := ShaderMaterial.new()
				out_mat.shader = outline_shader
				for oc_name in ["outline_color", "line_color", "color"]:
					if outline_uniforms.has(oc_name):
						out_mat.set_shader_parameter(oc_name, Color(0.055, 0.042, 0.078, 1.0))
				if outline_uniforms.has("outline_width"):
					out_mat.set_shader_parameter("outline_width", outline_w)
				cel_mat.next_pass = out_mat

			mi.set_surface_override_material(s_idx, cel_mat)
		mi.material_override = null


# ---------------------------------------------------------------------------
# Internal: Cleanup, Shaders & GLTF Loading
# ---------------------------------------------------------------------------

func _get_white_fallback_tex() -> ImageTexture:
	if _white_fallback_tex == null:
		var img := Image.create(2, 2, false, Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		_white_fallback_tex = ImageTexture.create_from_image(img)
	return _white_fallback_tex


func _ensure_default_forward_plus_shaders() -> void:
	if _cached_cel_shader == null and ResourceLoader.exists(DEFAULT_CEL_SHADER_PATH):
		_cached_cel_shader = load(DEFAULT_CEL_SHADER_PATH) as Shader
	if _cached_outline_shader == null and ResourceLoader.exists(DEFAULT_OUTLINE_SHADER_PATH):
		_cached_outline_shader = load(DEFAULT_OUTLINE_SHADER_PATH) as Shader


func _clear_rig() -> void:
	_socket_nodes.clear()
	_mesh_instances.clear()
	_clip_lookup.clear()
	_active_clip = &""
	_active_state_key = ""
	_reaction_elapsed = 0.0
	_land_recover_timer = 0.0
	_was_grounded = true
	_skeleton = null
	_anim_player = null
	_model_root = null

	_shanks_gryphon_drawn = null
	_shanks_gryphon_sheathed = null
	_shanks_blade_haki_aura = null
	_shanks_eye_glint = null

	_lee_flurry_aura_r = null
	_lee_flurry_aura_l = null
	_lee_shield_aura = null
	_q_mark_aura = null

	_gb_pelvis = null
	_gb_torso = null
	_gb_arm_r = null
	_gb_arm_l = null
	_hit_flash_timer = 0.0

	for child in get_children():
		remove_child(child)
		child.free()
	_visual_root = null


func _load_gltf_scene(res_path: String) -> Node3D:
	if ResourceLoader.exists(res_path):
		var res := ResourceLoader.load(res_path)
		if res is PackedScene:
			var inst := (res as PackedScene).instantiate()
			if inst is Node3D:
				return inst as Node3D
			if inst != null:
				inst.free()

	var abs_path := ProjectSettings.globalize_path(res_path)
	if FileAccess.file_exists(res_path) or FileAccess.file_exists(abs_path):
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(abs_path, state) == OK:
			var gen := doc.generate_scene(state)
			if gen is Node3D:
				return gen as Node3D
			if gen != null:
				gen.free()
	return null


func _has_valid_mesh(root: Node) -> bool:
	if root is MeshInstance3D and (root as MeshInstance3D).mesh != null:
		return true
	for ch in root.get_children():
		if _has_valid_mesh(ch):
			return true
	return false


# ---------------------------------------------------------------------------
# Internal: Real GLB + 46-Clip AnimationPlayer + BoneAttachment3D Sockets
# ---------------------------------------------------------------------------

func _setup_real_glb_rig(model_root: Node3D) -> void:
	_model_root = model_root
	_model_root.name = "CharacterModel"
	_visual_root.add_child(_model_root)

	var skels := _model_root.find_children("*", "Skeleton3D", true, false)
	if not skels.is_empty():
		_skeleton = skels[0] as Skeleton3D

	var players := _model_root.find_children("*", "AnimationPlayer", true, false)
	if not players.is_empty():
		_anim_player = players[0] as AnimationPlayer
	else:
		_anim_player = AnimationPlayer.new()
		_anim_player.name = "AnimationPlayer"
		_model_root.add_child(_anim_player)
		_anim_player.root_node = NodePath("..")

	_anim_player.callback_mode_process = AnimationPlayer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	_prepare_mutable_animation_library(_anim_player)
	_merge_shared_combat_animations(_model_root)
	_index_animation_clips()
	_wire_real_glb_sockets()
	_discover_character_gear_nodes(_model_root)
	_enforce_shanks_one_arm_glb_guard()
	_collect_meshes_recursive(_model_root)
	_attach_shared_status_auras_for_real_glb()


func _discover_character_gear_nodes(model_root: Node3D) -> void:
	for n in model_root.find_children("*", "Node3D", true, false):
		var nl := n.name.to_lower()
		if "gryphon_saber" in nl:
			_shanks_gryphon_drawn = n as Node3D
		elif "gryphon_sheathed_hilt" in nl:
			_shanks_gryphon_sheathed = n as Node3D
			_shanks_gryphon_sheathed.visible = false

	# Attach Conqueror's Haki blade coating aura to RightHand bone so heavy Haki slashes ignite cleanly
	if current_roster_id == "shanks" and _skeleton != null:
		var rh_idx := _skeleton.find_bone("RightHand")
		if rh_idx >= 0:
			var ba_haki := BoneAttachment3D.new()
			ba_haki.name = "Attach_Gryphon_Haki"
			ba_haki.bone_idx = rh_idx
			ba_haki.bone_name = _skeleton.get_bone_name(rh_idx)
			_skeleton.add_child(ba_haki)
			_shanks_blade_haki_aura = _build_gryphon_haki_blade_aura()
			ba_haki.add_child(_shanks_blade_haki_aura)


func _attach_shared_status_auras_for_real_glb() -> void:
	var chest_sock: Node3D = _socket_nodes.get("Chest_VFX", null) as Node3D
	if chest_sock != null:
		_q_mark_aura = _build_sonic_mark_aura()
		chest_sock.add_child(_q_mark_aura)
		if current_roster_id == "lee_sin":
			_lee_shield_aura = _build_safeguard_shield_aura()
			chest_sock.add_child(_lee_shield_aura)

	if current_roster_id == "lee_sin":
		var hand_r: Node3D = _socket_nodes.get("Hand_R_Weapon", null) as Node3D
		var hand_l: Node3D = _socket_nodes.get("Hand_L_Weapon", null) as Node3D
		if hand_r != null:
			_lee_flurry_aura_r = _build_flurry_hand_aura("Flurry_Aura_R")
			hand_r.add_child(_lee_flurry_aura_r)
		if hand_l != null:
			_lee_flurry_aura_l = _build_flurry_hand_aura("Flurry_Aura_L")
			hand_l.add_child(_lee_flurry_aura_l)
	elif current_roster_id == "shanks":
		var head_sock: Node3D = _socket_nodes.get("Head_Top", null) as Node3D
		if head_sock != null:
			_shanks_eye_glint = _build_crimson_eye_glint()
			_shanks_eye_glint.position = Vector3(0.045, -0.10, 0.12)
			head_sock.add_child(_shanks_eye_glint)


func _enforce_shanks_one_arm_glb_guard() -> void:
	if current_roster_id != "shanks":
		return
	# Permanently keep Hand_L_Weapon null on Shanks (Lore §1.1.1)
	_socket_nodes["Hand_L_Weapon"] = null

	if _visual_root != null:
		for n in _visual_root.find_children("*", "Node3D", true, false):
			var nl := n.name.to_lower()
			if nl == "hand_l_weapon" or nl == "attach_hand_l_weapon" or "weapon_l" in nl or "left_weapon" in nl:
				(n as Node3D).visible = false

	if _skeleton != null:
		for bname in ["LeftLowerArm", "LeftHand", "LowerArm_L", "Hand_L", "mixamorig:LeftForeArm", "mixamorig:LeftHand"]:
			var b_idx := _skeleton.find_bone(bname)
			if b_idx >= 0:
				_skeleton.set_bone_pose_scale(b_idx, Vector3.ONE * 0.0001)


func _prepare_mutable_animation_library(player: AnimationPlayer) -> AnimationLibrary:
	var lib := AnimationLibrary.new()
	if player.has_animation_library(&""):
		var orig := player.get_animation_library(&"")
		for anim_name in orig.get_animation_list():
			var dup_anim := orig.get_animation(anim_name).duplicate(true) as Animation
			_configure_clip_loop_mode(String(anim_name), dup_anim)
			lib.add_animation(anim_name, dup_anim)
		player.remove_animation_library(&"")
	for other_lib_name in player.get_animation_library_list():
		if other_lib_name == &"":
			continue
		var olib := player.get_animation_library(other_lib_name)
		for anim_name in olib.get_animation_list():
			if not lib.has_animation(anim_name):
				var dup_anim := olib.get_animation(anim_name).duplicate(true) as Animation
				_configure_clip_loop_mode(String(anim_name), dup_anim)
				lib.add_animation(anim_name, dup_anim)
	player.add_animation_library(&"", lib)
	return lib


const STRIPPED_LOOP_CLIPS: PackedStringArray = [
	"idle",
	"idle_talking",
	"idle_torch",
	"sword_idle",
	"spell_simple_idle",
	"crouch_idle",
	"crouch_fwd",
	"walk",
	"walk_formal",
	"jog_fwd",
	"sprint",
	"jump",
	"swim_fwd",
	"swim_idle",
	"sitting_idle",
	"sitting_talking",
	"pistol_idle",
	"push",
	"dance",
	"driving",
]


func _configure_clip_loop_mode(clip_name: String, anim: Animation) -> void:
	var low := clip_name.to_lower()
	if low.ends_with("_loop") or low in STRIPPED_LOOP_CLIPS:
		anim.loop_mode = Animation.LOOP_LINEAR
	else:
		anim.loop_mode = Animation.LOOP_NONE


func _merge_shared_combat_animations(model_root: Node3D) -> void:
	if _anim_player == null or _skeleton == null:
		return
	var dst_lib := _anim_player.get_animation_library(&"")
	if dst_lib != null and dst_lib.get_animation_list().size() >= 46:
		return

	var shared_scene := _load_gltf_scene(SHARED_COMBAT_ANIM_PATH)
	if shared_scene == null:
		return

	var shared_players := shared_scene.find_children("*", "AnimationPlayer", true, false)
	if shared_players.is_empty():
		shared_scene.free()
		return

	var src_player := shared_players[0] as AnimationPlayer
	var anim_root: Node = _anim_player.get_node_or_null(_anim_player.root_node)
	if anim_root == null:
		anim_root = model_root
	var skel_rel_path := String(anim_root.get_path_to(_skeleton))

	for lib_name in src_player.get_animation_library_list():
		var s_lib := src_player.get_animation_library(lib_name)
		for clip_name in s_lib.get_animation_list():
			if dst_lib.has_animation(clip_name):
				continue
			var retargeted := _retarget_clip_to_skeleton(s_lib.get_animation(clip_name), skel_rel_path)
			if retargeted != null and retargeted.get_track_count() > 0:
				_configure_clip_loop_mode(String(clip_name), retargeted)
				dst_lib.add_animation(clip_name, retargeted)

	shared_scene.free()


func _retarget_clip_to_skeleton(src_anim: Animation, skel_rel_path: String) -> Animation:
	var out := src_anim.duplicate(true) as Animation
	for t_idx in range(out.get_track_count() - 1, -1, -1):
		var np := out.track_get_path(t_idx)
		if np.get_subname_count() == 0:
			continue
		var bone_name := String(np.get_subname(0))
		if current_roster_id == "shanks" and (
			"LeftUpperArm" in bone_name
			or "LeftLowerArm" in bone_name
			or "LeftHand" in bone_name
			or "LeftThumb" in bone_name
			or "LeftIndex" in bone_name
			or "LeftMiddle" in bone_name
			or "LeftRing" in bone_name
			or "LeftLittle" in bone_name
		):
			out.remove_track(t_idx)
			continue
		if _skeleton.find_bone(bone_name) < 0:
			out.remove_track(t_idx)
			continue
		out.track_set_path(t_idx, NodePath("%s:%s" % [skel_rel_path, bone_name]))
	return out


func _index_animation_clips() -> void:
	_clip_lookup.clear()
	if _anim_player == null:
		return
	for raw_name in _anim_player.get_animation_list():
		if raw_name == "RESET":
			continue
		var sn := StringName(raw_name)
		var low := String(raw_name).to_lower()
		_clip_lookup[low] = sn
		# Strip NLA/Library prefixes if any
		var tail := low.get_slice("/", low.get_slice_count("/") - 1)
		if not _clip_lookup.has(tail):
			_clip_lookup[tail] = sn


func _find_clip(candidates: Array[String]) -> StringName:
	for cand in candidates:
		var cl := cand.to_lower()
		if _clip_lookup.has(cl):
			return _clip_lookup[cl]
		if cl.ends_with("_loop"):
			var stripped := cl.trim_suffix("_loop")
			if _clip_lookup.has(stripped):
				return _clip_lookup[stripped]
	for cand in candidates:
		var cl := cand.to_lower()
		if cl.is_empty():
			continue
		var stripped := cl.trim_suffix("_loop") if cl.ends_with("_loop") else cl
		for k in _clip_lookup.keys():
			var ks := String(k)
			if ks.contains(cl) or (not stripped.is_empty() and ks.contains(stripped)):
				return _clip_lookup[k]
	return &""


func _wire_real_glb_sockets() -> void:
	var fallback_bones := {
		"Hand_R_Weapon": ["RightHand"],
		"Hand_L_Weapon": ["LeftHand"],
		"Back_Weapon": ["UpperChest", "Chest", "Spine"],
		"Foot_R_VFX": ["RightFoot"],
		"Foot_L_VFX": ["LeftFoot"],
		"Chest_VFX": ["Chest", "UpperChest", "Spine"],
		"Head_Top": ["Head", "Neck"],
	}
	var fallback_local_offsets := {
		"Hand_R_Weapon": Vector3(0.0, 0.0, 0.06),
		"Hand_L_Weapon": Vector3(0.0, 0.0, 0.06),
		"Back_Weapon": Vector3(0.0, 0.05, -0.14),
		"Foot_R_VFX": Vector3(0.0, -0.05, 0.04),
		"Foot_L_VFX": Vector3(0.0, -0.05, 0.04),
		"Chest_VFX": Vector3(0.0, 0.04, 0.08),
		"Head_Top": Vector3(0.0, 0.18, 0.0),
	}

	for sock_name in CANONICAL_SOCKETS:
		if current_roster_id == "shanks" and sock_name == "Hand_L_Weapon":
			_socket_nodes["Hand_L_Weapon"] = null
			continue

		if _skeleton != null:
			var exact_idx := _skeleton.find_bone(sock_name)
			var chosen_idx := exact_idx
			var local_off := Vector3.ZERO
			if chosen_idx < 0:
				var cands: Array = fallback_bones.get(sock_name, [])
				for cand in cands:
					var idx := _skeleton.find_bone(String(cand))
					if idx >= 0:
						chosen_idx = idx
						local_off = fallback_local_offsets.get(sock_name, Vector3.ZERO)
						break
			if chosen_idx >= 0:
				var ba := BoneAttachment3D.new()
				ba.name = "Attach_%s" % sock_name
				ba.bone_idx = chosen_idx
				ba.bone_name = _skeleton.get_bone_name(chosen_idx)
				_skeleton.add_child(ba)
				var marker := Marker3D.new()
				marker.name = sock_name
				marker.position = local_off
				ba.add_child(marker)
				_socket_nodes[sock_name] = marker
				continue

		var fb_marker := Marker3D.new()
		fb_marker.name = sock_name
		fb_marker.position = _fallback_socket_offset(sock_name)
		_visual_root.add_child(fb_marker)
		_socket_nodes[sock_name] = fb_marker


# ---------------------------------------------------------------------------
# Internal: 46-Clip Combat Pose & Skill Synchronization (Real GLB)
# ---------------------------------------------------------------------------

func _sync_real_glb_pose(pose_hint: Dictionary, delta: float) -> void:
	if _anim_player == null or _clip_lookup.is_empty():
		return

	var is_shanks := current_roster_id == "shanks"
	var is_lee := current_roster_id == "lee_sin"

	var state_low := String(pose_hint.get("state", "idle")).to_lower()
	var move_low := String(pose_hint.get("move_id", "")).to_lower()
	var clip_low := String(pose_hint.get("anim_clip", "")).to_lower()
	var btag_low := String(pose_hint.get("behavior_tag", "")).to_lower()
	var action_key := "%s|%s|%s|%s" % [state_low, move_low, clip_low, btag_low]

	var phase := String(pose_hint.get("phase", "none")).to_lower()
	var phase_t := clampf(float(pose_hint.get("phase_t", 0.0)), 0.0, 1.0)
	var charge_ratio := clampf(float(pose_hint.get("charge_ratio", 0.0)), 0.0, 1.0)
	var is_grounded := bool(pose_hint.get("is_grounded", true))
	var vfx_socket := String(pose_hint.get("vfx_socket", ""))
	var vel: Vector3 = pose_hint.get("velocity", Vector3.ZERO) if pose_hint.get("velocity") is Vector3 else Vector3.ZERO
	var horiz_speed := Vector2(vel.x, vel.z).length()
	var obs_timer := _read_hint_or_parent_float(pose_hint, "observation_evade_timer", 0.0)
	if bool(pose_hint.get("observation_active", false)):
		obs_timer = maxf(obs_timer, 0.25)

	# Landing recovery window for Jump_Land
	if not _was_grounded and is_grounded:
		_land_recover_timer = 0.14
	elif _land_recover_timer > 0.0:
		_land_recover_timer = maxf(0.0, _land_recover_timer - delta)
	_was_grounded = is_grounded

	if state_low != _active_state_key:
		_active_state_key = state_low
		_reaction_elapsed = 0.0
	else:
		_reaction_elapsed += maxf(delta, 0.0)

	# Reset per-frame auxiliary visual spin on _model_root unless Dragon's Rage 360 kick is active
	if _model_root != null:
		_model_root.rotation = Vector3.ZERO

	var sword_sheathed := false
	var blade_haki_on := false
	var shanks_glint_on := false

	# -----------------------------------------------------------------------
	# 1. Hit Reactions (Hit_Chest, Fixing_Kneeling, Jump_Loop, Death01, Roll)
	# -----------------------------------------------------------------------
	if state_low.contains("down") or state_low == "ko":
		var death_clip := _find_clip(["Death01", "Hit_Chest"])
		var seek_t := clampf(0.44 + _reaction_elapsed * 3.4, 0.44, 1.65)
		_seek_clip(death_clip, seek_t)
	elif state_low.contains("knee"):
		# Genuine double-knee collapse clip (Fixing_Kneeling: knees rest on stone floor at t=0.625s!)
		var knee_clip := _find_clip(["Fixing_Kneeling", "Crouch_Idle_Loop"])
		var seek_t := clampf(0.36 + _reaction_elapsed * 3.8, 0.36, 0.625)
		_seek_clip(knee_clip, seek_t)
	elif state_low.contains("ukemi"):
		var roll_clip := _find_clip(["Roll", "Jump_Land"])
		var seek_t := clampf(0.08 + _reaction_elapsed * 4.8, 0.08, 1.32)
		_seek_clip(roll_clip, seek_t)
	elif state_low.contains("wall") or state_low.contains("bounce") or state_low.contains("launch"):
		var air_hit_clip := _find_clip(["Jump_Loop", "Hit_Chest"])
		_play_loop_or_advance(air_hit_clip, delta, 1.15)
		_apply_air_hit_torso_tilt(state_low)
	elif state_low.contains("hit") or state_low.contains("stun"):
		var stun_clip := _find_clip(["Hit_Chest", "Hit_Head"])
		var seek_t := clampf(0.04 + _reaction_elapsed * 1.15, 0.04, 0.31)
		_seek_clip(stun_clip, seek_t)

	# -----------------------------------------------------------------------
	# 2. Shanks W Observation Future Sight Standby (Sword_Idle)
	# -----------------------------------------------------------------------
	elif is_shanks and obs_timer > 0.01 and not (
		action_key.contains("counter")
		or action_key.contains("riposte")
		or action_key.contains("kamusari")
	):
		shanks_glint_on = true
		var w_clip := _find_clip(["Sword_Idle", "Idle_Loop"])
		_play_loop_or_advance(w_clip, delta, 0.65)
		_apply_shanks_calm_lowered_sword_pose(0.65)

	# -----------------------------------------------------------------------
	# 3. Guard / Block
	# -----------------------------------------------------------------------
	elif state_low.contains("guard") or state_low.contains("block"):
		if is_shanks:
			blade_haki_on = true
			var guard_sh := _find_clip(["Sword_Attack", "Sword_Idle"])
			_seek_clip(guard_sh, 0.90)  # One-handed diagonal Armament Haki parry
		else:
			var guard_lee := _find_clip(["Punch_Enter", "Idle_Loop"])
			_seek_clip(guard_lee, 0.42)  # High twin-forearm martial guard

	# -----------------------------------------------------------------------
	# 4. Hold-D Guard-Break Charge Windup
	# -----------------------------------------------------------------------
	elif charge_ratio > 0.01 or state_low.contains("charge"):
		if is_shanks:
			blade_haki_on = true
			shanks_glint_on = charge_ratio > 0.45
			var ch_sh := _find_clip(["Sword_Attack", "Sword_Idle"])
			_seek_clip(ch_sh, lerpf(0.05, 0.30, charge_ratio))
		else:
			var ch_lee := _find_clip(["Spell_Simple_Enter", "Punch_Enter"])
			_seek_clip(ch_lee, lerpf(0.08, 0.46, charge_ratio))

	# -----------------------------------------------------------------------
	# 5. Attacks & Signature Skills
	# -----------------------------------------------------------------------
	elif (
		phase in ["startup", "active", "recovery"]
		or state_low in ["attack", "skill", "counter_attack", "future_sight_counter", "skill_q2", "skill_w"]
		or state_low.contains("attack")
		or state_low.contains("skill")
	):
		if is_shanks:
			var is_e_haki := (
				action_key.contains("conqueror")
				or action_key.contains("haki_burst")
				or action_key.contains("skill_e")
				or action_key.contains("shanks_e")
			)
			var is_w_obs := (
				(action_key.contains("observation") or action_key.contains("foresight") or action_key.contains("skill_w"))
				and not action_key.contains("counter")
				and not action_key.contains("riposte")
			)
			var is_q_kamusari := action_key.contains("kamusari") or action_key.contains("shanks_q") or action_key.contains("skill_q")
			var is_r_rush := action_key.contains("red_hair") or action_key.contains("shanks_r") or action_key.contains("skill_r")

			if is_e_haki:
				# LORE §1.3.3 ABSOLUTE RULE: NEVER DRAW OR SWING SWORD ON E!
				sword_sheathed = true
				shanks_glint_on = true
				var talk_clip := _find_clip(["Idle_Talking_Loop", "Spell_Simple_Enter", "Idle_Loop"])
				var ht := _eval_phased_time(phase, phase_t, 0.05, 0.24, 0.62, 1.05)
				_seek_clip(talk_clip, ht)
			elif is_w_obs:
				shanks_glint_on = true
				var sw_idle := _find_clip(["Sword_Idle", "Idle_Loop"])
				_play_loop_or_advance(sw_idle, delta, 0.65)
				_apply_shanks_calm_lowered_sword_pose(0.65)
			elif is_q_kamusari:
				blade_haki_on = true
				shanks_glint_on = true
				var kam_clip := _find_clip(["Sword_Attack"])
				var kt := _eval_phased_time(phase, phase_t, 0.12, 0.35, 0.68, 1.18)
				_seek_clip(kam_clip, kt)
			elif is_r_rush:
				blade_haki_on = true
				shanks_glint_on = phase != "recovery"
				var rush_clip := _find_clip(["Sword_Attack"])
				var rt := _eval_phased_time(phase, phase_t, 0.16, 0.36, 1.02, 1.42)
				_seek_clip(rush_clip, rt)
			else:
				# Shanks D1..D4, Hold D, Dash D, Air D, Just Counter, Future Sight Counter
				blade_haki_on = (
					action_key.contains("3")
					or action_key.contains("4")
					or action_key.contains("charge")
					or action_key.contains("counter")
					or action_key.contains("riposte")
				)
				shanks_glint_on = action_key.contains("counter") or action_key.contains("riposte")
				var seg_b := (
					action_key.contains("d2")
					or action_key.contains("combo_2")
					or action_key.contains("d4")
					or action_key.contains("combo_4")
					or action_key.contains("counter")
					or action_key.contains("riposte")
				)
				var sw_atk := _find_clip(["Sword_Attack"])
				var st := (
					_eval_phased_time(phase, phase_t, 0.54, 0.74, 0.98, 1.36)
					if seg_b
					else _eval_phased_time(phase, phase_t, 0.10, 0.34, 0.62, 0.88)
				)
				_seek_clip(sw_atk, st)
		elif is_lee:
			var is_r_dragon := action_key.contains("dragons_rage") or action_key.contains("lee_r") or action_key.contains("skill_r")
			var is_q2_fly := state_low == "skill_q2" or action_key.contains("q2") or action_key.contains("resonating")
			var is_q1_sonic := not is_q2_fly and (action_key.contains("sonic") or action_key.contains("lee_q") or action_key.contains("skill_q"))
			var is_w_ward := state_low == "skill_w" or action_key.contains("safeguard") or action_key.contains("lee_w") or action_key.contains("skill_w")
			var is_e2_cripple := action_key.contains("cripple") or action_key.contains("e2")
			var is_e1_tempest := not is_e2_cripple and (action_key.contains("tempest") or action_key.contains("lee_e") or action_key.contains("skill_e"))

			if is_r_dragon:
				var r_clip := _find_clip(["Sword_Attack", "Jump_Start"])
				var rt := _eval_phased_time(phase, phase_t, 0.08, 0.32, 0.66, 1.15)
				_seek_clip(r_clip, rt)
				_apply_leesin_kick_pose_override("roundhouse_360", phase, phase_t, false)
			elif is_q2_fly:
				var q2_clip := _find_clip(["Jump_Start", "Jump_Loop"])
				_seek_clip(q2_clip, 0.45)
				_apply_leesin_kick_pose_override("flying", "active", 0.5, false)
			elif is_q1_sonic:
				var q1_clip := _find_clip(["Spell_Simple_Shoot", "Punch_Cross"])
				var qt := _eval_phased_time(phase, phase_t, 0.00, 0.06, 0.26, 0.50)
				_seek_clip(q1_clip, qt)
			elif is_w_ward:
				var w_clip := _find_clip(["Jump_Land", "Sprint_Loop"])
				_seek_clip(w_clip, clampf(0.10 + _reaction_elapsed * 2.5, 0.10, 0.55))
			elif is_e1_tempest:
				# E1 Tempest deep crouch ground slam!
				var e1_clip := _find_clip(["Crouch_Idle_Loop", "Jump_Land"])
				var et := _eval_phased_time(phase, phase_t, 0.02, 0.22, 0.58, 1.05)
				_seek_clip(e1_clip, et)
				_apply_leesin_ground_slam_arm(phase, phase_t)
			elif is_e2_cripple:
				var e2_clip := _find_clip(["Spell_Simple_Shoot", "Spell_Simple_Enter"])
				_seek_clip(e2_clip, _eval_phased_time(phase, phase_t, 0.00, 0.08, 0.28, 0.48))
			elif action_key.contains("d1") or action_key.contains("combo_1"):
				var jab_clip := _find_clip(["Punch_Jab"])
				_seek_clip(jab_clip, _eval_phased_time(phase, phase_t, 0.04, 0.16, 0.34, 0.78))
			elif action_key.contains("d2") or action_key.contains("combo_2"):
				var cross_clip := _find_clip(["Punch_Cross"])
				_seek_clip(cross_clip, _eval_phased_time(phase, phase_t, 0.12, 0.24, 0.48, 0.94))
			elif action_key.contains("charge") or action_key.contains("counter"):
				var palm_clip := _find_clip(["Push_Loop", "Punch_Cross"])
				_seek_clip(palm_clip, _eval_phased_time(phase, phase_t, 0.02, 0.16, 0.46, 0.80))
			else:
				# D3 (spin kick), D4 (rising kick), Dash D (slide kick), Air D (axe drop kick)
				var use_left_leg := vfx_socket == "Foot_L_VFX" or action_key.contains("d4") or action_key.contains("combo_4")
				var base_kick_clip := _find_clip(["Jump_Start"] if use_left_leg or not is_grounded else ["Sword_Attack", "Jump_Start"])
				_seek_clip(base_kick_clip, _eval_phased_time(phase, phase_t, 0.08, 0.28, 0.58, 0.96))
				var kick_style := "axe" if not is_grounded else ("rising" if use_left_leg else "roundhouse")
				_apply_leesin_kick_pose_override(kick_style, phase, phase_t, use_left_leg)
		else:
			var gen_atk := _find_clip(["Punch_Jab", "Sword_Attack"])
			_seek_clip(gen_atk, _eval_phased_time(phase, phase_t, 0.04, 0.20, 0.45, 0.80))

	# -----------------------------------------------------------------------
	# 6. Airborne Jump / Fall (Jump_Start / Jump_Loop)
	# -----------------------------------------------------------------------
	elif not is_grounded:
		if vel.y > 2.2:
			var js_clip := _find_clip(["Jump_Start", "Jump_Loop"])
			_seek_clip(js_clip, clampf(0.12 + _reaction_elapsed * 1.4, 0.12, 0.55))
		else:
			var jl_clip := _find_clip(["Jump_Loop"])
			_play_loop_or_advance(jl_clip, delta, 1.0)

	# -----------------------------------------------------------------------
	# 7. Locomotion (Sprint_Loop / Jog_Fwd_Loop / Walk_Formal_Loop)
	# -----------------------------------------------------------------------
	elif horiz_speed > 0.35:
		if horiz_speed > 7.5 or state_low.contains("dash"):
			var dash_clip := _find_clip(["Sprint_Loop", "Jog_Fwd_Loop"])
			_play_loop_or_advance(dash_clip, delta, 1.32)
		elif is_shanks:
			# Composed Yonko stride!
			var walk_sh := _find_clip(["Walk_Formal_Loop", "Walk_Loop"])
			_play_loop_or_advance(walk_sh, delta, 1.05)
		else:
			var walk_lee := _find_clip(["Jog_Fwd_Loop", "Walk_Loop"])
			_play_loop_or_advance(walk_lee, delta, 1.08)

	# -----------------------------------------------------------------------
	# 8. Landing Settle & Neutral Idle (Punch_Enter / Sword_Idle)
	# -----------------------------------------------------------------------
	elif _land_recover_timer > 0.01:
		var land_clip := _find_clip(["Jump_Land", "Idle_Loop"])
		_seek_clip(land_clip, lerpf(0.42, 0.12, _land_recover_timer / 0.14))
	else:
		if is_shanks:
			# Composed tall Yonko idle stance (1.86m silhouette, Gryphon calmly lowered at right side)
			var sh_idle := _find_clip(["Idle", "Idle_Loop", "Sword_Idle"])
			_play_loop_or_advance(sh_idle, delta, 0.85)
			_apply_shanks_calm_lowered_sword_pose(0.45)
		else:
			# Grounded Ionian Monk martial focus stance (real looping animation, zero T-pose, non-boxer)
			var lee_idle := _find_clip(["Spell_Simple_Idle", "Idle", "Idle_Loop"])
			_play_loop_or_advance(lee_idle, delta, 0.85)

	# Toggle Shanks's drawn Gryphon vs sheathed waist hilt + Haki blade coating
	if is_shanks:
		if _shanks_gryphon_drawn != null:
			_shanks_gryphon_drawn.visible = not sword_sheathed
		if _shanks_gryphon_sheathed != null:
			_shanks_gryphon_sheathed.visible = sword_sheathed
		if _shanks_blade_haki_aura != null:
			_shanks_blade_haki_aura.visible = blade_haki_on and not sword_sheathed
		if _shanks_eye_glint != null:
			_shanks_eye_glint.visible = shanks_glint_on or obs_timer > 0.01


func _eval_phased_time(
	phase: String,
	phase_t: float,
	t_start: float,
	t_act_start: float,
	t_act_end: float,
	t_end: float
) -> float:
	match phase:
		"startup":
			return lerpf(t_start, t_act_start, phase_t)
		"active":
			return lerpf(t_act_start, t_act_end, phase_t)
		"recovery":
			return lerpf(t_act_end, t_end, phase_t)
	return t_act_start


func _seek_clip(clip_name: StringName, time_sec: float) -> void:
	if clip_name == &"" or _anim_player == null or not _anim_player.has_animation(clip_name):
		return
	var anim := _anim_player.get_animation(clip_name)
	var clamped_t := clampf(time_sec, 0.0, maxf(anim.length - 0.001, 0.0))
	if _active_clip != clip_name or _anim_player.current_animation != String(clip_name):
		_anim_player.play(clip_name, 0.0, 1.0)
		_active_clip = clip_name
	_anim_player.speed_scale = 0.0
	_anim_player.seek(clamped_t, true)
	_anim_player.advance(0.0)


func _play_loop_or_advance(clip_name: StringName, delta: float, speed_scale: float) -> void:
	if clip_name == &"" or _anim_player == null or not _anim_player.has_animation(clip_name):
		return
	if _active_clip != clip_name or _anim_player.current_animation != String(clip_name) or not _anim_player.is_playing():
		var is_first_clip := _active_clip == &""
		_anim_player.speed_scale = speed_scale
		_anim_player.play(clip_name, 0.0 if (is_first_clip or delta <= 0.0) else 0.05, 1.0)
		_active_clip = clip_name
		if is_first_clip:
			_anim_player.seek(0.15, true)
		_anim_player.advance(0.0)
	else:
		_anim_player.speed_scale = speed_scale
	if delta > 0.0:
		_anim_player.advance(delta)


func _apply_shanks_calm_lowered_sword_pose(weight: float) -> void:
	# Gently relaxes Shanks's posture and lowers Gryphon's blade tip calmly toward the floor in Sword_Idle
	if _skeleton == null:
		return
	var rh_idx := _skeleton.find_bone("RightHand")
	if rh_idx >= 0:
		var q_rh := _skeleton.get_bone_pose_rotation(rh_idx)
		var tilt_down := Quaternion.from_euler(Vector3(deg_to_rad(32.0 * weight), 0.0, deg_to_rad(-14.0 * weight)))
		_skeleton.set_bone_pose_rotation(rh_idx, q_rh * tilt_down)


func _apply_leesin_kick_pose_override(
	kick_style: String,
	phase: String,
	phase_t: float,
	use_left_leg: bool
) -> void:
	if _skeleton == null:
		return
	var w := 1.0
	if phase == "startup":
		w = clampf(0.35 + 0.65 * phase_t, 0.0, 1.0)
	elif phase == "recovery":
		w = clampf(1.0 - phase_t * 0.85, 0.0, 1.0)

	# 360-degree pivot body yaw spin on R (Dragon's Rage)!
	if kick_style == "roundhouse_360" and _model_root != null:
		var yaw_deg := 0.0
		if phase == "startup":
			yaw_deg = lerpf(0.0, -55.0, phase_t)
		elif phase == "active":
			yaw_deg = lerpf(-55.0, 155.0, phase_t)
		else:
			yaw_deg = lerpf(155.0, 360.0, phase_t)
		_model_root.rotation_degrees.y = yaw_deg

	var thigh_name := "LeftUpperLeg" if use_left_leg else "RightUpperLeg"
	var shin_name := "LeftLowerLeg" if use_left_leg else "RightLowerLeg"
	var spine_idx := _skeleton.find_bone("Spine")
	var thigh_idx := _skeleton.find_bone(thigh_name)
	var shin_idx := _skeleton.find_bone(shin_name)

	if spine_idx >= 0:
		var q_sp := _skeleton.get_bone_pose_rotation(spine_idx)
		var lean := Quaternion.from_euler(Vector3(deg_to_rad(-22.0 * w), 0.0, deg_to_rad((18.0 if use_left_leg else -18.0) * w)))
		_skeleton.set_bone_pose_rotation(spine_idx, q_sp * lean)

	if thigh_idx >= 0:
		# Replace thigh swing cleanly toward forward/high-side kick arc without >90 deg twist
		var pitch_rad := deg_to_rad(86.0 if kick_style != "axe" else 95.0)
		var roll_rad := deg_to_rad((24.0 if use_left_leg else -24.0) if kick_style.begins_with("roundhouse") else 0.0)
		var target_thigh_q := Quaternion.from_euler(Vector3(-pitch_rad, 0.0, roll_rad))
		var cur_q := _skeleton.get_bone_pose_rotation(thigh_idx)
		_skeleton.set_bone_pose_rotation(thigh_idx, cur_q.slerp(target_thigh_q, w))

	if shin_idx >= 0:
		# Snap knee straight during active whip impact, slight chamber in startup/recovery
		var chamber_rad := deg_to_rad(10.0 if phase == "active" else 42.0)
		var target_shin_q := Quaternion.from_euler(Vector3(chamber_rad, 0.0, 0.0))
		var cur_sq := _skeleton.get_bone_pose_rotation(shin_idx)
		_skeleton.set_bone_pose_rotation(shin_idx, cur_sq.slerp(target_shin_q, w))


func _apply_leesin_ground_slam_arm(phase: String, phase_t: float) -> void:
	if _skeleton == null:
		return
	var w := 1.0 if phase == "active" else (phase_t if phase == "startup" else (1.0 - phase_t))
	var ra_idx := _skeleton.find_bone("RightUpperArm")
	var rf_idx := _skeleton.find_bone("RightLowerArm")
	if ra_idx >= 0:
		var q := _skeleton.get_bone_pose_rotation(ra_idx)
		var slam_q := Quaternion.from_euler(Vector3(deg_to_rad(38.0 * w), 0.0, deg_to_rad(-24.0 * w)))
		_skeleton.set_bone_pose_rotation(ra_idx, q * slam_q)
	if rf_idx >= 0:
		var qf := _skeleton.get_bone_pose_rotation(rf_idx)
		_skeleton.set_bone_pose_rotation(rf_idx, qf.slerp(Quaternion.IDENTITY, 0.65 * w))


func _apply_air_hit_torso_tilt(state_low: String) -> void:
	if _skeleton == null:
		return
	var sp_idx := _skeleton.find_bone("Spine")
	if sp_idx >= 0:
		var pitch := 26.0 if state_low.contains("bounce") else -26.0
		var q := _skeleton.get_bone_pose_rotation(sp_idx)
		_skeleton.set_bone_pose_rotation(sp_idx, q * Quaternion.from_euler(Vector3(deg_to_rad(pitch), 0.0, 0.0)))


# ---------------------------------------------------------------------------
# Internal: Minimal Fallback Proxy (Zero Baseplate, Zero Label3D!)
# ---------------------------------------------------------------------------

func _setup_minimal_fallback_rig(
	roster_id: String,
	accent_color: Color,
	secondary_color: Color
) -> void:
	# Strictly zero floor baseplate and zero Label3D!
	var mat_body := _make_solid_mat(accent_color.lerp(Color(0.20, 0.22, 0.26), 0.35))
	var mat_trim := _make_solid_mat(secondary_color)

	_gb_pelvis = Node3D.new()
	_gb_pelvis.name = "Pelvis_Pivot"
	_gb_pelvis.position = Vector3(0.0, 0.88, 0.0)
	_visual_root.add_child(_gb_pelvis)

	_gb_torso = Node3D.new()
	_gb_torso.name = "Torso_Pivot"
	_gb_pelvis.add_child(_gb_torso)

	var core := _make_box_marker("Torso_Core", Vector3(0.34, 0.50, 0.20), mat_body)
	core.position = Vector3(0.0, 0.30, 0.0)
	_gb_torso.add_child(core)

	var sash := _make_box_marker("Waist_Trim", Vector3(0.36, 0.10, 0.22), mat_trim)
	sash.position = Vector3(0.0, 0.06, 0.0)
	_gb_torso.add_child(sash)

	_gb_arm_r = Node3D.new()
	_gb_arm_r.position = Vector3(-0.23, 0.48, 0.0)
	_gb_torso.add_child(_gb_arm_r)
	_socket_nodes["Hand_R_Weapon"] = _add_socket_marker(_gb_arm_r, "Hand_R_Weapon", Vector3(0.0, -0.46, 0.04))

	if roster_id == "shanks":
		_socket_nodes["Hand_L_Weapon"] = null
	else:
		_gb_arm_l = Node3D.new()
		_gb_arm_l.position = Vector3(0.23, 0.48, 0.0)
		_gb_torso.add_child(_gb_arm_l)
		_socket_nodes["Hand_L_Weapon"] = _add_socket_marker(_gb_arm_l, "Hand_L_Weapon", Vector3(0.0, -0.46, 0.04))

	_socket_nodes["Chest_VFX"] = _add_socket_marker(_gb_torso, "Chest_VFX", Vector3(0.0, 0.34, 0.12))
	_socket_nodes["Back_Weapon"] = _add_socket_marker(_gb_torso, "Back_Weapon", Vector3(0.0, 0.36, -0.14))
	_socket_nodes["Head_Top"] = _add_socket_marker(_gb_torso, "Head_Top", Vector3(0.0, 0.86, 0.0))
	_socket_nodes["Foot_R_VFX"] = _add_socket_marker(_gb_pelvis, "Foot_R_VFX", Vector3(-0.12, -0.86, 0.04))
	_socket_nodes["Foot_L_VFX"] = _add_socket_marker(_gb_pelvis, "Foot_L_VFX", Vector3(0.12, -0.86, 0.04))


func _sync_minimal_fallback_pose(pose_hint: Dictionary) -> void:
	if _gb_pelvis == null or _gb_torso == null:
		return
	var st := String(pose_hint.get("state", "idle")).to_lower()
	_gb_pelvis.position.y = 0.44 if st.contains("knee") else (0.16 if st.contains("down") else 0.88)


# ---------------------------------------------------------------------------
# Internal: Stylized Status & Haki Blade Auras
# ---------------------------------------------------------------------------

func _build_gryphon_haki_blade_aura() -> Node3D:
	var root := Node3D.new()
	root.name = "Gryphon_Conqueror_Haki_Aura"
	root.visible = false

	# Aligned to RightHand local grip (-0.026, +0.096, +0.08..+1.10)
	var core_mi := MeshInstance3D.new()
	core_mi.name = "Haki_Obsidian_Core"
	var core_box := BoxMesh.new()
	core_box.size = Vector3(0.022, 0.068, 1.04)
	core_mi.mesh = core_box
	core_mi.material_override = _make_emissive_mat(Color(0.04, 0.01, 0.02), 0.25)
	core_mi.position = Vector3(-0.026, 0.068, 0.60)
	core_mi.set_meta("skip_cel_shader", true)
	root.add_child(core_mi)
	_mesh_instances.append(core_mi)

	var edge_mi := MeshInstance3D.new()
	edge_mi.name = "Haki_Crimson_Edge"
	var edge_box := BoxMesh.new()
	edge_box.size = Vector3(0.012, 0.095, 1.10)
	edge_mi.mesh = edge_box
	edge_mi.material_override = _make_emissive_mat(Color(0.95, 0.10, 0.18), 3.2)
	edge_mi.position = Vector3(-0.026, 0.072, 0.62)
	edge_mi.set_meta("skip_cel_shader", true)
	root.add_child(edge_mi)
	_mesh_instances.append(edge_mi)

	return root


func _build_flurry_hand_aura(node_name: String) -> Node3D:
	var root := Node3D.new()
	root.name = node_name
	root.visible = false

	var torus_outer := TorusMesh.new()
	torus_outer.inner_radius = 0.13
	torus_outer.outer_radius = 0.165
	torus_outer.rings = 24
	torus_outer.ring_segments = 8

	var torus_inner := TorusMesh.new()
	torus_inner.inner_radius = 0.09
	torus_inner.outer_radius = 0.118
	torus_inner.rings = 20
	torus_inner.ring_segments = 8

	var r1 := MeshInstance3D.new()
	r1.mesh = torus_outer
	r1.material_override = _make_emissive_mat(Color(0.96, 0.65, 0.14), 2.8)
	r1.rotation_degrees = Vector3(68.0, 18.0, 0.0)
	r1.set_meta("skip_cel_shader", true)
	root.add_child(r1)
	_mesh_instances.append(r1)

	var r2 := MeshInstance3D.new()
	r2.mesh = torus_inner
	r2.material_override = _make_emissive_mat(Color(1.0, 0.95, 0.80), 3.2)
	r2.rotation_degrees = Vector3(-52.0, -24.0, 35.0)
	r2.set_meta("skip_cel_shader", true)
	root.add_child(r2)
	_mesh_instances.append(r2)

	return root


func _build_crimson_eye_glint() -> Node3D:
	var root := Node3D.new()
	root.name = "Crimson_Haki_Glint"
	root.visible = false

	var mat_glint := _make_emissive_mat(Color(1.0, 0.14, 0.22), 4.2)
	var mat_core := _make_emissive_mat(Color(1.0, 0.94, 0.94), 4.5)

	var h_bar := _make_box_marker("Glint_H_Spike", Vector3(0.42, 0.020, 0.020), mat_glint)
	h_bar.set_meta("skip_cel_shader", true)
	root.add_child(h_bar)

	var v_bar := _make_box_marker("Glint_V_Spike", Vector3(0.020, 0.28, 0.020), mat_glint)
	v_bar.set_meta("skip_cel_shader", true)
	root.add_child(v_bar)

	var core_diamond := _make_box_marker("Glint_Core", Vector3(0.050, 0.050, 0.026), mat_core)
	core_diamond.rotation_degrees = Vector3(0.0, 0.0, 45.0)
	core_diamond.set_meta("skip_cel_shader", true)
	root.add_child(core_diamond)

	return root


func _build_sonic_mark_aura() -> Node3D:
	var root := Node3D.new()
	root.name = "Sonic_Q1_Mark_Aura"
	root.visible = false

	var torus := TorusMesh.new()
	torus.inner_radius = 0.46
	torus.outer_radius = 0.52
	torus.rings = 32
	torus.ring_segments = 8

	var r_cyan := MeshInstance3D.new()
	r_cyan.mesh = torus
	r_cyan.material_override = _make_emissive_mat(Color(0.18, 0.92, 0.86), 2.9)
	r_cyan.rotation_degrees = Vector3(76.0, 0.0, 14.0)
	r_cyan.set_meta("skip_cel_shader", true)
	root.add_child(r_cyan)
	_mesh_instances.append(r_cyan)

	var r_gold := MeshInstance3D.new()
	r_gold.mesh = torus
	r_gold.scale = Vector3(0.82, 0.82, 0.82)
	r_gold.material_override = _make_emissive_mat(Color(1.0, 0.82, 0.36), 2.6)
	r_gold.rotation_degrees = Vector3(-68.0, 25.0, -18.0)
	r_gold.set_meta("skip_cel_shader", true)
	root.add_child(r_gold)
	_mesh_instances.append(r_gold)

	return root


func _build_safeguard_shield_aura() -> Node3D:
	var root := Node3D.new()
	root.name = "Safeguard_Spirit_Shield"
	root.visible = false

	var torus := TorusMesh.new()
	torus.inner_radius = 0.54
	torus.outer_radius = 0.59
	torus.rings = 24
	torus.ring_segments = 6

	for idx in range(2):
		var ring := MeshInstance3D.new()
		ring.mesh = torus
		ring.material_override = _make_emissive_mat(
			Color(1.0, 0.80, 0.28) if idx == 0 else Color(0.24, 0.92, 0.84),
			2.4
		)
		ring.rotation_degrees = Vector3(18.0 if idx == 0 else -22.0, float(idx) * 45.0, 72.0 if idx == 1 else -14.0)
		ring.set_meta("skip_cel_shader", true)
		root.add_child(ring)
		_mesh_instances.append(ring)

	return root


func _sync_status_auras(pose_hint: Dictionary, delta: float) -> void:
	var flurry_stacks := int(round(_read_hint_or_parent_float(pose_hint, "flurry_stacks", 0.0)))
	var q_mark := _read_hint_or_parent_float(pose_hint, "q_mark_timer", 0.0)
	var shield_hp := _read_hint_or_parent_float(pose_hint, "shield_hp", 0.0)
	var shield_timer := _read_hint_or_parent_float(pose_hint, "shield_timer", 0.0)
	var move_low := String(pose_hint.get("move_id", "")).to_lower()
	var btag_low := String(pose_hint.get("behavior_tag", "")).to_lower()

	if _lee_flurry_aura_r != null:
		_lee_flurry_aura_r.visible = flurry_stacks > 0
	if _lee_flurry_aura_l != null:
		_lee_flurry_aura_l.visible = flurry_stacks > 0

	if _lee_shield_aura != null:
		_lee_shield_aura.visible = (
			shield_hp > 0.1
			or shield_timer > 0.01
			or move_low.contains("safeguard")
			or move_low.contains("lee_w")
			or btag_low.contains("safeguard")
		)

	if _q_mark_aura != null:
		_q_mark_aura.visible = q_mark > 0.01

	if delta > 0.0:
		_tick_ambient_vfx(delta)


func _tick_ambient_vfx(delta: float) -> void:
	_aura_spin_time += maxf(delta, 0.0)
	if _lee_flurry_aura_r != null and _lee_flurry_aura_r.visible:
		_lee_flurry_aura_r.rotation.y = _aura_spin_time * 9.5
		_lee_flurry_aura_r.rotation.z = _aura_spin_time * 6.2
	if _lee_flurry_aura_l != null and _lee_flurry_aura_l.visible:
		_lee_flurry_aura_l.rotation.y = -_aura_spin_time * 9.5
		_lee_flurry_aura_l.rotation.z = -_aura_spin_time * 6.2
	if _q_mark_aura != null and _q_mark_aura.visible:
		_q_mark_aura.rotation.y = _aura_spin_time * 5.4
	if _lee_shield_aura != null and _lee_shield_aura.visible:
		_lee_shield_aura.rotation.y = -_aura_spin_time * 3.8

	var parent_node := get_parent()
	if parent_node != null:
		var pf_flurry: Variant = parent_node.get("flurry_stacks")
		if pf_flurry is int or pf_flurry is float:
			var fs := int(pf_flurry) > 0
			if _lee_flurry_aura_r != null:
				_lee_flurry_aura_r.visible = fs
			if _lee_flurry_aura_l != null:
				_lee_flurry_aura_l.visible = fs
		var pf_qmark: Variant = parent_node.get("q_mark_timer")
		if pf_qmark is float or pf_qmark is int:
			if _q_mark_aura != null:
				_q_mark_aura.visible = float(pf_qmark) > 0.01


# ---------------------------------------------------------------------------
# Internal: Helpers
# ---------------------------------------------------------------------------

func _align_visual_facing(facing_dir: Vector3) -> void:
	var flat := Vector3(facing_dir.x, 0.0, facing_dir.z)
	if flat.length_squared() < 1e-6:
		return
	var fwd := flat.normalized()
	var target_basis := Basis.looking_at(-fwd, Vector3.UP)
	if _visual_root.is_inside_tree():
		var cur_scale := _visual_root.scale
		_visual_root.global_basis = target_basis
		_visual_root.scale = cur_scale
	else:
		_visual_root.basis = target_basis


func _read_hint_or_parent_float(pose_hint: Dictionary, key: String, fallback: float) -> float:
	if pose_hint.has(key):
		var v: Variant = pose_hint[key]
		if v is float or v is int:
			return float(v)
	var parent_node := get_parent()
	if parent_node != null:
		var pv: Variant = parent_node.get(key)
		if pv is float or pv is int:
			return float(pv)
	return fallback


func _make_solid_mat(col: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = 0.68
	return mat


func _make_emissive_mat(col: Color, energy: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = col
	mat.emission_enabled = true
	mat.emission = col
	mat.emission_energy_multiplier = energy
	return mat


func _make_box_marker(node_name: String, box_size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var bm := BoxMesh.new()
	bm.size = box_size
	mi.mesh = bm
	mi.material_override = mat
	_mesh_instances.append(mi)
	return mi


func _add_socket_marker(parent_node: Node3D, sock_name: String, local_pos: Vector3) -> Marker3D:
	var m := Marker3D.new()
	m.name = sock_name
	m.position = local_pos
	parent_node.add_child(m)
	return m


func _tick_hit_flash(delta: float) -> void:
	_hit_flash_timer = maxf(0.0, _hit_flash_timer - delta)
	if _hit_flash_timer <= 0.0:
		_set_hit_flash_active(false)


func _set_hit_flash_active(active: bool) -> void:
	var overlay: Material = _hit_flash_material if active else null
	for mi in _mesh_instances:
		if mi != null and is_instance_valid(mi) and not bool(mi.get_meta("skip_cel_shader", false)):
			mi.material_overlay = overlay


func _collect_meshes_recursive(node: Node) -> void:
	if node is MeshInstance3D:
		_mesh_instances.append(node as MeshInstance3D)
	for ch in node.get_children():
		_collect_meshes_recursive(ch)


func _collect_shader_uniform_names(shader: Shader) -> Dictionary:
	var out := {}
	if shader == null:
		return out
	for u_info in shader.get_shader_uniform_list():
		if u_info is Dictionary and (u_info as Dictionary).has("name"):
			out[String((u_info as Dictionary)["name"])] = true
	return out


func _fallback_socket_offset(socket_name: String) -> Vector3:
	match socket_name:
		"Hand_R_Weapon":
			return Vector3(-0.24, 0.96, 0.16)
		"Hand_L_Weapon":
			if current_roster_id == "shanks":
				return Vector3(-0.24, 0.96, 0.16)
			return Vector3(0.24, 0.96, 0.16)
		"Back_Weapon":
			return Vector3(0.0, 1.26, -0.14)
		"Foot_R_VFX":
			return Vector3(-0.12, 0.02, 0.06)
		"Foot_L_VFX":
			return Vector3(0.12, 0.02, 0.06)
		"Chest_VFX":
			return Vector3(0.0, 1.22, 0.12)
		"Head_Top":
			return Vector3(0.0, 1.75, 0.0)
	return Vector3(0.0, 1.0, 0.0)
