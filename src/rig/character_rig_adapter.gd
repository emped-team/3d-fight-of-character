class_name CharacterRigAdapter
extends Node3D

const MODE_REAL_GLB := "real_glb"
const MODE_GRAYBOX_PROXY := "dev_graybox_proxy"
const SHARED_COMBAT_ANIM_PATH := "res://assets/animations/shared_humanoid_combat.glb"
const DEFAULT_CEL_SHADER_PATH := "res://shaders/anime_character_cel.gdshader"
const DEFAULT_OUTLINE_SHADER_PATH := "res://shaders/anime_outline.gdshader"
const CROSSFADE_SEC := 0.10
const MAX_SECONDARY_ANGLE_RAD := deg_to_rad(28.0)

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

# Smooth seek-clip crossfade state (0.10s)
var _blend_from_rotations: Dictionary = {}
var _blend_timer: float = 0.0
var _blend_duration: float = CROSSFADE_SEC
var _last_phase: String = "none"
var _last_action_key: String = ""

# Active procedural post-animation override cache (prevents render-frame advance flicker)
var _post_override_kind: String = ""
var _post_override_state: String = ""
var _post_sword_sheathed: bool = false
var _shanks_rest_fingers_precurled: bool = true

# Real-time SpringBone secondary physics (HairJoint / Cloak / Braid / HeadTail)
var _secondary_bones: Array[Dictionary] = []
var _phys_time: float = 0.0
var _phys_prev_pos: Vector3 = Vector3.ZERO
var _phys_prev_yaw: float = 0.0
var _phys_initialized: bool = false
var _phys_pending_impulse: Vector3 = Vector3.ZERO

# Real-time VRoid facial blendshape state
var _facial_targets: Array[Dictionary] = []
var _face_angry: float = 0.0
var _face_angry_brow: float = 0.0
var _face_sorrow: float = 0.0
var _face_surprised: float = 0.0
var _face_blink: float = 0.0
var _blink_cooldown: float = 2.8
var _blink_elapsed: float = -1.0
var _blink_rng_state: int = 1337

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
var _hit_flash_duration: float = 0.08
var _hit_flash_material: StandardMaterial3D = null


func _process(delta: float) -> void:
	if _hit_flash_timer > 0.0:
		_tick_hit_flash(delta)
	if not _synced_this_frame and mode == MODE_REAL_GLB:
		if _anim_player != null and _anim_player.speed_scale > 0.0:
			_anim_player.advance(delta)
		_reapply_cached_pose_overrides()
		_enforce_shanks_one_arm_glb_guard()
		_tick_secondary_bone_physics({}, delta)
		_sync_facial_expressions({}, delta)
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
		_tick_secondary_bone_physics(pose_hint, delta)
		_sync_facial_expressions(pose_hint, delta)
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
	_hit_flash_duration = maxf(duration, 0.01)
	_hit_flash_timer = _hit_flash_duration
	_phys_pending_impulse += Vector3(2.8, 1.4, -2.2)
	if _hit_flash_material == null:
		_hit_flash_material = StandardMaterial3D.new()
		_hit_flash_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_hit_flash_material.albedo_color = Color(1.0, 0.96, 0.90, 1.0)
	_set_hit_flash_active(true, 1.0)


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

			var base_col := Color(1.0, 1.0, 1.0, 1.0)
			var base_tex: Texture2D = null
			var orig_has_alpha := false
			var orig_metallic := 0.0
			var surf_type := surf_type_meta if surf_type_meta >= 0 else 1
			var face_bias := 0.0
			var alpha_scissor := 0.0
			var outline_w := 0.0022
			var outline_col := Color(0.055, 0.042, 0.078, 1.0)
			var skip_outline := false
			var em_col := Color(0.0, 0.0, 0.0, 1.0)
			var em_strength := 0.0

			if orig_mat is BaseMaterial3D:
				var bm := orig_mat as BaseMaterial3D
				base_col = bm.albedo_color
				base_tex = bm.albedo_texture
				orig_has_alpha = bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
				orig_metallic = bm.metallic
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
				orig_has_alpha = bool(sm.get_meta("orig_has_alpha", false))
				orig_metallic = float(sm.get_meta("orig_metallic", 0.0))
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
			if mat_name_low.is_empty() or mat_name_low == "celmat":
				mat_name_low = mi.mesh.surface_get_name(s_idx).to_lower()
			if mat_name_low.is_empty():
				mat_name_low = mi.name.to_lower()

			# VRoid & stylized anime material classification (strict priority order)
			var is_blindfold := "blindfold" in mat_name_low
			var is_anime_eye := (
				not is_blindfold
				and (
					"eyeiris" in mat_name_low
					or "eyewhite" in mat_name_low
					or "eyehighlight" in mat_name_low
					or "eyeextra" in mat_name_low
					or "eyelash" in mat_name_low
					or "eyeline" in mat_name_low
					or "facebrow" in mat_name_low
					or "facemouth" in mat_name_low
					or "iris" in mat_name_low
					or "sclera" in mat_name_low
					or "eyeball" in mat_name_low
					or "lash" in mat_name_low
					or "brow" in mat_name_low
				)
			)

			if is_anime_eye:
				# 4 = ANIME_EYE: NEVER attach outline next_pass; enable alpha scissor for lashes/brows/eyeline
				surf_type = 4 if surf_type_meta < 0 else surf_type_meta
				skip_outline = true
				face_bias = 0.0
				var is_eye_cutout := (
					"eyelash" in mat_name_low
					or "eyeline" in mat_name_low
					or "facebrow" in mat_name_low
					or "eyehighlight" in mat_name_low
					or "eyeextra" in mat_name_low
					or "lash" in mat_name_low
					or "brow" in mat_name_low
					or orig_has_alpha
				)
				alpha_scissor = 0.35 if is_eye_cutout else 0.0
			elif "face_00_skin" in mat_name_low or "faceskin" in mat_name_low or (not is_blindfold and "face" in mat_name_low):
				# 0 = ANIME_SKIN (Face): smooth normal bias + ultra-fine warm ink outline
				surf_type = 0 if surf_type_meta < 0 else surf_type_meta
				face_bias = 0.85
				outline_w = 0.0007
				outline_col = Color(0.22, 0.12, 0.11, 1.0)
				alpha_scissor = 0.0
			elif "hair" in mat_name_low or "braid" in mat_name_low or "ponytail" in mat_name_low or "bangs" in mat_name_low:
				# 2 = ANIME_HAIR: Kajiya-Kay angel ring + alpha-cutout card support + clean outline
				surf_type = 2 if surf_type_meta < 0 else surf_type_meta
				face_bias = 0.0
				alpha_scissor = 0.25
				outline_w = 0.0014
			elif (
				"blade" in mat_name_low
				or "metal" in mat_name_low
				or "gold" in mat_name_low
				or "brass" in mat_name_low
				or "hilt" in mat_name_low
				or "buckle" in mat_name_low
				or "steel" in mat_name_low
				or orig_metallic >= 0.45
			):
				# 3 = METAL: Gryphon blade, Lee Sin gold buckles/bracers
				surf_type = 3 if surf_type_meta < 0 else surf_type_meta
				face_bias = 0.0
				outline_w = 0.0016
				alpha_scissor = 0.35 if orig_has_alpha else 0.0
			elif "body_00_skin" in mat_name_low or "skin" in mat_name_low:
				# 0 = ANIME_SKIN (Body): warm peach/terracotta shadow ramp + crisp fine ink outline (clean 5-finger hands)
				surf_type = 0 if surf_type_meta < 0 else surf_type_meta
				face_bias = 0.16
				outline_w = 0.0011
				outline_col = Color(0.24, 0.13, 0.12, 1.0)
				alpha_scissor = 0.0
			elif (
				"cloak" in mat_name_low
				or "cloth" in mat_name_low
				or "tops" in mat_name_low
				or "bottoms" in mat_name_low
				or "sash" in mat_name_low
				or is_blindfold
				or "wrap" in mat_name_low
				or "shoes" in mat_name_low
				or "tabi" in mat_name_low
				or "shirt" in mat_name_low
				or "trousers" in mat_name_low
				or "sandals" in mat_name_low
				or "boot" in mat_name_low
				or "coat" in mat_name_low
				or "cape" in mat_name_low
			):
				# 1 = CLOTH: clean 2-band anime cel shading
				surf_type = 1 if surf_type_meta < 0 else surf_type_meta
				face_bias = 0.0
				outline_w = 0.0022
				alpha_scissor = 0.35 if orig_has_alpha else 0.0
			else:
				# Default safe cloth fallback
				surf_type = 1 if surf_type_meta < 0 else surf_type_meta
				outline_w = 0.0022
				if "alpha" in mat_name_low or orig_has_alpha:
					alpha_scissor = 0.35
					skip_outline = true

			var cel_mat := ShaderMaterial.new()
			cel_mat.resource_name = orig_mat.resource_name if orig_mat != null else "CelMat"
			cel_mat.set_meta("orig_has_alpha", orig_has_alpha)
			cel_mat.set_meta("orig_metallic", orig_metallic)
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
			if cel_uniforms.has("alpha_scissor_threshold"):
				cel_mat.set_shader_parameter("alpha_scissor_threshold", alpha_scissor)
			if em_strength > 0.001:
				if cel_uniforms.has("emission_color"):
					cel_mat.set_shader_parameter("emission_color", em_col)
				if cel_uniforms.has("emission_strength"):
					cel_mat.set_shader_parameter("emission_strength", em_strength)

			if outline_shader != null and not skip_outline and surf_type != 4:
				var out_mat := ShaderMaterial.new()
				out_mat.shader = outline_shader
				for oc_name in ["outline_color", "line_color", "color"]:
					if outline_uniforms.has(oc_name):
						out_mat.set_shader_parameter(oc_name, outline_col)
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

	_blend_from_rotations.clear()
	_blend_timer = 0.0
	_blend_duration = CROSSFADE_SEC
	_last_phase = "none"
	_last_action_key = ""
	_post_override_kind = ""
	_post_override_state = ""
	_post_sword_sheathed = false
	_shanks_rest_fingers_precurled = true

	_secondary_bones.clear()
	_phys_time = 0.0
	_phys_prev_pos = Vector3.ZERO
	_phys_prev_yaw = 0.0
	_phys_initialized = false
	_phys_pending_impulse = Vector3.ZERO

	_facial_targets.clear()
	_face_angry = 0.0
	_face_angry_brow = 0.0
	_face_sorrow = 0.0
	_face_surprised = 0.0
	_face_blink = 0.0
	_blink_cooldown = 2.8
	_blink_elapsed = -1.0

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
	_discover_secondary_physics_bones()
	_discover_facial_blend_shapes()
	_attach_shared_status_auras_for_real_glb()


func _discover_character_gear_nodes(model_root: Node3D) -> void:
	for n in model_root.find_children("*", "Node3D", true, false):
		var nl := n.name.to_lower()
		if "gryphon_saber" in nl:
			_shanks_gryphon_drawn = n as Node3D
		elif "gryphon_sheathed_hilt" in nl:
			_shanks_gryphon_sheathed = n as Node3D
			_shanks_gryphon_sheathed.visible = false
	if _shanks_gryphon_drawn == null or _shanks_gryphon_sheathed == null:
		for n in model_root.find_children("*", "Node3D", true, false):
			var nl := n.name.to_lower()
			if _shanks_gryphon_sheathed == null and "gryphon" in nl and ("sheath" in nl or "scabbard" in nl):
				_shanks_gryphon_sheathed = n as Node3D
				_shanks_gryphon_sheathed.visible = false
			elif _shanks_gryphon_drawn == null and "gryphon" in nl and not ("sheath" in nl or "scabbard" in nl or "haki" in nl or "aura" in nl):
				_shanks_gryphon_drawn = n as Node3D

	if current_roster_id == "shanks":
		_shanks_rest_fingers_precurled = _detect_shanks_rest_finger_geometry(model_root)

	# Only attach legacy box Haki aura if no real Gryphon_Saber mesh exists;
	# otherwise real curved Gryphon blade gets direct obsidian+crimson Haki shader coating!
	if current_roster_id == "shanks" and _skeleton != null and _shanks_gryphon_drawn == null:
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
			# Head local basis is diag(-1, +1, -1) and Head_Top is at (0, +0.18, 0):
			# (-0.036, -0.148, -0.118) places the glint directly on Shanks's scarred Left Eye (+X, front +Z)!
			_shanks_eye_glint.position = Vector3(-0.036, -0.148, -0.118)
			_shanks_eye_glint.scale = Vector3.ONE * 0.55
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
	"combat_idle_monk",
	"combat_idle_yonko",
	"combat_guard_monk",
	"combat_guard_yonko",
	"locomotion_walk_proud",
	"locomotion_walk_combat",
	"locomotion_dash_combat",
	"locomotion_run_angry",
	"locomotion_run_combat",
	"locomotion_sprint",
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
	if dst_lib == null:
		dst_lib = AnimationLibrary.new()
		_anim_player.add_animation_library(&"", dst_lib)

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
			var clip_str := String(clip_name)
			if clip_str == "RESET":
				continue
			var cl_low := clip_str.to_lower()
			var is_priority_mocap := cl_low.begins_with("combat_") or cl_low.begins_with("locomotion_")
			if dst_lib.has_animation(clip_name) and not is_priority_mocap:
				continue
			var retargeted := _retarget_clip_to_skeleton(s_lib.get_animation(clip_name), skel_rel_path)
			if retargeted != null and retargeted.get_track_count() > 0:
				_configure_clip_loop_mode(clip_str, retargeted)
				if dst_lib.has_animation(clip_name):
					dst_lib.remove_animation(clip_name)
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
			or "RightThumb" in bone_name
			or "RightIndex" in bone_name
			or "RightMiddle" in bone_name
			or "RightRing" in bone_name
			or "RightLittle" in bone_name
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
		elif _clip_lookup.has(cl + "_loop"):
			return _clip_lookup[cl + "_loop"]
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
# Internal: Mocap + UAL1 Combat Pose & Skill Synchronization (Real GLB)
# ---------------------------------------------------------------------------

func _sync_real_glb_pose(pose_hint: Dictionary, delta: float) -> void:
	if _anim_player == null or _clip_lookup.is_empty():
		return

	var is_shanks := current_roster_id == "shanks"
	var is_lee := current_roster_id == "lee_sin"
	var is_instant := bool(pose_hint.get("instant", false)) or delta <= 0.0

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

	if is_instant:
		_blend_timer = 0.0
		_blend_from_rotations.clear()

	# Landing recovery window for Jump_Land
	if not _was_grounded and is_grounded:
		_land_recover_timer = 0.14
		_phys_pending_impulse += Vector3(2.4, 0.0, 0.0)
	elif _land_recover_timer > 0.0:
		_land_recover_timer = maxf(0.0, _land_recover_timer - delta)
	_was_grounded = is_grounded

	var state_changed := state_low != _active_state_key
	if state_changed:
		_active_state_key = state_low
		_reaction_elapsed = 0.0
		if state_low.contains("dash") or state_low.contains("hit") or state_low.contains("launch") or state_low.contains("wall") or state_low.contains("bounce"):
			_phys_pending_impulse += Vector3(-3.2, 1.2, 1.6)
	else:
		_reaction_elapsed += maxf(delta, 0.0)

	# Inject secondary-bone whip impulse right as an attack/skill snaps into active phase
	if phase == "active" and (_last_phase != "active" or action_key != _last_action_key):
		var is_heavy_imp := (
			action_key.contains("skill")
			or action_key.contains("kamusari")
			or action_key.contains("dragons_rage")
			or action_key.contains("charge")
			or action_key.contains("d4")
			or action_key.contains("combo_4")
		)
		var imp_scale := 1.45 if is_heavy_imp else 0.90
		_phys_pending_impulse += Vector3(-3.4, 1.6, 2.2) * imp_scale
	_last_phase = phase
	_last_action_key = action_key

	# Reset per-frame auxiliary visual spin on _model_root unless UAL1 fallback 360 kick is active
	if _model_root != null:
		_model_root.rotation = Vector3.ZERO

	var sword_sheathed := false
	var blade_haki_on := false
	var shanks_glint_on := false
	_post_override_kind = ""
	_post_override_state = state_low

	# -----------------------------------------------------------------------
	# 1. Hit Reactions (Hit_Chest, Fixing_Kneeling, Death01, Roll — NEVER Jump_Loop on Air Hit!)
	# -----------------------------------------------------------------------
	if state_low.contains("down") or state_low == "ko":
		var death_clip := _find_clip(["Combat_Knockdown", "Death01", "Hit_Chest"])
		if _is_mocap_clip(death_clip):
			_seek_clip(death_clip, _reaction_elapsed, delta, is_instant)
		else:
			var seek_t := clampf(0.44 + _reaction_elapsed * 3.4, 0.44, 1.65)
			_seek_clip(death_clip, seek_t, delta, is_instant)
	elif state_low.contains("knee"):
		# Genuine double-knee collapse clip (Fixing_Kneeling: knees rest on stone floor at t=0.625s!)
		var knee_clip := _find_clip(["Combat_Knee_Drop", "Fixing_Kneeling", "Crouch_Idle_Loop"])
		if _is_mocap_clip(knee_clip):
			_seek_clip(knee_clip, _reaction_elapsed * 1.4, delta, is_instant)
		else:
			var seek_t := clampf(0.36 + _reaction_elapsed * 3.8, 0.36, 0.625)
			_seek_clip(knee_clip, seek_t, delta, is_instant)
	elif state_low.contains("ukemi"):
		var roll_clip := _find_clip(["Combat_Ukemi_Roll", "Roll", "Jump_Land"])
		if _is_mocap_clip(roll_clip):
			_seek_clip(roll_clip, _reaction_elapsed * 2.2, delta, is_instant)
		else:
			var seek_t := clampf(0.08 + _reaction_elapsed * 4.8, 0.08, 1.32)
			_seek_clip(roll_clip, seek_t, delta, is_instant)
	elif state_low.contains("wall") or state_low.contains("bounce") or state_low.contains("launch"):
		# Jump_Loop fallback permanently forbidden: seek genuine chest-impact / knockdown recoil slice + full-body airborne blowback/wall-splat pose
		var air_hit_clip := _find_clip(["Combat_Air_Hit", "Hit_Chest", "Death01", "Hit_Head"])
		if _is_mocap_clip(air_hit_clip):
			_play_loop_or_advance(air_hit_clip, delta, 1.10, is_instant)
		elif String(air_hit_clip).to_lower().contains("death"):
			var seek_d := clampf(0.28 + _reaction_elapsed * 0.65, 0.28, 0.58)
			_seek_clip(air_hit_clip, seek_d, delta, is_instant)
		else:
			var clen := _get_clip_length(air_hit_clip)
			var seek_h := clampf(0.22 + _reaction_elapsed * 0.28, 0.22, minf(0.34, clen - 0.004))
			_seek_clip(air_hit_clip, seek_h, delta, is_instant)
		if not _is_mocap_clip(air_hit_clip):
			_post_override_kind = "air_hit"
			_apply_air_hit_torso_tilt(state_low)
	elif state_low.contains("hit") or state_low.contains("stun"):
		var stun_clip := _find_clip(["Combat_Hit_Stun", "Hit_Chest", "Hit_Head"])
		if _is_mocap_clip(stun_clip):
			_seek_clip(stun_clip, _reaction_elapsed * 1.15, delta, is_instant)
		else:
			var seek_t := clampf(0.04 + _reaction_elapsed * 1.15, 0.04, 0.31)
			_seek_clip(stun_clip, seek_t, delta, is_instant)

	# -----------------------------------------------------------------------
	# 2. Shanks W Observation Future Sight Standby (LORE §1.3.2: Sheathed hilt hand readiness!)
	# -----------------------------------------------------------------------
	elif is_shanks and obs_timer > 0.01 and not (
		state_low.contains("counter")
		or action_key.contains("counter")
		or action_key.contains("riposte")
		or action_key.contains("kamusari")
	):
		sword_sheathed = true
		shanks_glint_on = true
		var w_clip := _find_clip(["Combat_Idle_Yonko", "Idle", "Idle_Loop", "Sword_Idle"])
		_play_loop_or_advance(w_clip, delta, 0.55, is_instant)
		_post_override_kind = "shanks_w_standby"
		_apply_shanks_w_sheathed_standby_pose()

	# -----------------------------------------------------------------------
	# 3. Guard / Block (Combat_Guard_Yonko / Combat_Guard_Monk priority)
	# -----------------------------------------------------------------------
	elif state_low.contains("guard") or state_low.contains("block"):
		if is_shanks:
			blade_haki_on = true
			var guard_sh := _find_clip(["Combat_Guard_Yonko", "Sword_Attack", "Sword_Idle"])
			if _is_mocap_clip(guard_sh):
				_play_loop_or_advance(guard_sh, delta, 0.90, is_instant)
			else:
				_seek_clip(guard_sh, 0.90, delta, is_instant)
		else:
			var guard_lee := _find_clip(["Combat_Guard_Monk", "Punch_Enter", "Idle_Loop"])
			if _is_mocap_clip(guard_lee):
				_play_loop_or_advance(guard_lee, delta, 0.90, is_instant)
			else:
				_seek_clip(guard_lee, 0.42, delta, is_instant)

	# -----------------------------------------------------------------------
	# 4. Hold-D Guard-Break Charge Windup
	# -----------------------------------------------------------------------
	elif charge_ratio > 0.01 or state_low.contains("charge"):
		if is_shanks:
			blade_haki_on = true
			shanks_glint_on = charge_ratio > 0.45
			var ch_sh := _find_clip(["Combat_Slash_Heavy", "Combat_Slash_Kamusari", "Sword_Attack", "Sword_Idle"])
			if _is_mocap_clip(ch_sh):
				var clen := _get_clip_length(ch_sh)
				_seek_clip(ch_sh, lerpf(0.04 * clen, 0.30 * clen, charge_ratio), delta, is_instant)
			else:
				_seek_clip(ch_sh, lerpf(0.05, 0.30, charge_ratio), delta, is_instant)
		else:
			var ch_lee := _find_clip(["Combat_Punch_Cross", "Spell_Simple_Enter", "Punch_Enter"])
			if _is_mocap_clip(ch_lee):
				var clen := _get_clip_length(ch_lee)
				_seek_clip(ch_lee, lerpf(0.04 * clen, 0.30 * clen, charge_ratio), delta, is_instant)
			else:
				_seek_clip(ch_lee, lerpf(0.08, 0.46, charge_ratio), delta, is_instant)

	# -----------------------------------------------------------------------
	# 5. Attacks & Signature Skills (Bandai Namco/CMU Mocap priority + UAL1 fallback)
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
			var is_w_counter := action_key.contains("counter") or action_key.contains("riposte")
			var is_w_obs := (
				(action_key.contains("observation") or action_key.contains("foresight") or action_key.contains("skill_w"))
				and not is_w_counter
			)
			var is_q_kamusari := action_key.contains("kamusari") or action_key.contains("shanks_q") or action_key.contains("skill_q")
			var is_r_rush := action_key.contains("red_hair") or action_key.contains("shanks_r") or action_key.contains("skill_r")

			if is_e_haki:
				# LORE §1.3.3 ABSOLUTE RULE: NEVER DRAW OR SWING SWORD ON E!
				sword_sheathed = true
				shanks_glint_on = true
				var glare_clip := _find_clip(["Combat_Haki_Glare", "Idle_Talking_Loop", "Spell_Simple_Enter", "Idle_Loop"])
				_seek_phased_clip(glare_clip, phase, phase_t, 0.05, 0.24, 0.62, 1.05, delta, is_instant)
			elif is_w_obs:
				sword_sheathed = true
				shanks_glint_on = true
				var sw_idle := _find_clip(["Combat_Idle_Yonko", "Idle", "Idle_Loop", "Sword_Idle"])
				_play_loop_or_advance(sw_idle, delta, 0.55, is_instant)
				_post_override_kind = "shanks_w_standby"
				_apply_shanks_w_sheathed_standby_pose()
			elif is_w_counter:
				sword_sheathed = false
				blade_haki_on = true
				shanks_glint_on = true
				var rip_clip := _find_clip(["Combat_Sword_Riposte", "Combat_Slash_Heavy", "Sword_Attack"])
				_seek_phased_clip(rip_clip, phase, phase_t, 0.54, 0.74, 0.98, 1.36, delta, is_instant)
			elif is_q_kamusari:
				blade_haki_on = true
				shanks_glint_on = true
				var kam_clip := _find_clip(["Combat_Slash_Kamusari", "Combat_Slash_Heavy", "Sword_Attack"])
				_seek_phased_clip(kam_clip, phase, phase_t, 0.12, 0.35, 0.68, 1.18, delta, is_instant)
			elif is_r_rush:
				blade_haki_on = true
				shanks_glint_on = phase != "recovery"
				var rush_clip := _find_clip(["Combat_Slash_Rush", "Combat_Slash_Heavy", "Sword_Attack"])
				_seek_phased_clip(rush_clip, phase, phase_t, 0.16, 0.36, 1.02, 1.42, delta, is_instant)
			else:
				# Shanks D1..D4, Hold D, Dash D, Air D
				var is_heavy_slash := (
					action_key.contains("d3")
					or action_key.contains("combo_3")
					or action_key.contains("d4")
					or action_key.contains("combo_4")
					or action_key.contains("charge")
					or action_key.contains("air")
				)
				blade_haki_on = is_heavy_slash
				var seg_b := (
					action_key.contains("d2")
					or action_key.contains("combo_2")
					or action_key.contains("d4")
					or action_key.contains("combo_4")
				)
				var slash_cands: Array[String] = ["Combat_Slash_Light", "Combat_Slash_Heavy", "Sword_Attack"]
				if is_heavy_slash:
					slash_cands = ["Combat_Slash_Heavy", "Combat_Slash_Light", "Sword_Attack"]
				var sw_atk := _find_clip(slash_cands)
				if seg_b:
					_seek_phased_clip(sw_atk, phase, phase_t, 0.54, 0.74, 0.98, 1.36, delta, is_instant)
				else:
					_seek_phased_clip(sw_atk, phase, phase_t, 0.10, 0.34, 0.62, 0.88, delta, is_instant)
		elif is_lee:
			var is_r_dragon := action_key.contains("dragons_rage") or action_key.contains("lee_r") or action_key.contains("skill_r")
			var is_q2_fly := state_low == "skill_q2" or action_key.contains("q2") or action_key.contains("resonating")
			var is_q1_sonic := not is_q2_fly and (action_key.contains("sonic") or action_key.contains("lee_q") or action_key.contains("skill_q"))
			var is_w_ward := state_low == "skill_w" or action_key.contains("safeguard") or action_key.contains("lee_w") or action_key.contains("skill_w")
			var is_e2_cripple := action_key.contains("cripple") or action_key.contains("e2")
			var is_e1_tempest := not is_e2_cripple and (action_key.contains("tempest") or action_key.contains("lee_e") or action_key.contains("skill_e"))

			if is_r_dragon:
				var r_clip := _find_clip(["Combat_Kick_Spin360", "Combat_Kick_High", "Sword_Attack", "Jump_Start"])
				_seek_phased_clip(r_clip, phase, phase_t, 0.08, 0.32, 0.66, 1.15, delta, is_instant)
				if not _is_mocap_clip(r_clip):
					_apply_leesin_kick_pose_override("roundhouse_360", phase, phase_t, false)
			elif is_q2_fly:
				var q2_clip := _find_clip(["Combat_Kick_Flying", "Jump_Start", "Jump_Loop"])
				if _is_mocap_clip(q2_clip):
					var qlen := _get_clip_length(q2_clip)
					_seek_clip(q2_clip, clampf(0.42 * qlen + _reaction_elapsed * 0.45, 0.35 * qlen, 0.72 * qlen), delta, is_instant)
				else:
					_seek_clip(q2_clip, 0.45, delta, is_instant)
					_apply_leesin_kick_pose_override("flying", "active", 0.5, false)
			elif is_q1_sonic:
				var q1_clip := _find_clip(["Combat_Punch_Cross", "Spell_Simple_Shoot", "Punch_Cross"])
				_seek_phased_clip(q1_clip, phase, phase_t, 0.00, 0.06, 0.26, 0.50, delta, is_instant)
			elif is_w_ward:
				var w_clip := _find_clip(["Locomotion_Dash_Combat", "Jump_Land", "Sprint_Loop"])
				if _is_mocap_clip(w_clip):
					_play_loop_or_advance(w_clip, delta, 1.35, is_instant)
				else:
					_seek_clip(w_clip, clampf(0.10 + _reaction_elapsed * 2.5, 0.10, 0.55), delta, is_instant)
			elif is_e1_tempest:
				# E1 Tempest deep crouch ground slam!
				var e1_clip := _find_clip(["Combat_Ground_Slam", "Crouch_Idle_Loop", "Jump_Land"])
				_seek_phased_clip(e1_clip, phase, phase_t, 0.02, 0.22, 0.58, 1.05, delta, is_instant)
				if not _is_mocap_clip(e1_clip):
					_apply_leesin_ground_slam_arm(phase, phase_t)
			elif is_e2_cripple:
				var e2_clip := _find_clip(["Combat_Ground_Slam", "Spell_Simple_Shoot", "Spell_Simple_Enter"])
				_seek_phased_clip(e2_clip, phase, phase_t, 0.00, 0.08, 0.28, 0.48, delta, is_instant)
			elif action_key.contains("d1") or action_key.contains("combo_1"):
				var jab_clip := _find_clip(["Combat_Punch_Jab", "Punch_Jab"])
				_seek_phased_clip(jab_clip, phase, phase_t, 0.04, 0.16, 0.34, 0.78, delta, is_instant)
			elif action_key.contains("d2") or action_key.contains("combo_2"):
				var cross_clip := _find_clip(["Combat_Punch_Cross", "Punch_Cross"])
				_seek_phased_clip(cross_clip, phase, phase_t, 0.12, 0.24, 0.48, 0.94, delta, is_instant)
			elif action_key.contains("charge") or action_key.contains("counter"):
				var palm_clip := _find_clip(["Combat_Punch_Cross", "Push_Loop", "Punch_Cross"])
				_seek_phased_clip(palm_clip, phase, phase_t, 0.02, 0.16, 0.46, 0.80, delta, is_instant)
			else:
				# D3 (roundhouse spin kick), D4 (high/rising kick), Dash D (slide kick), Air D (axe drop kick)
				var is_high_kick := vfx_socket == "Foot_L_VFX" or action_key.contains("d4") or action_key.contains("combo_4") or not is_grounded
				var kick_cands: Array[String] = ["Combat_Kick_Roundhouse", "Combat_Kick_High", "Sword_Attack", "Jump_Start"]
				if is_high_kick:
					kick_cands = ["Combat_Kick_High", "Combat_Kick_Roundhouse", "Jump_Start"]
				var base_kick_clip := _find_clip(kick_cands)
				_seek_phased_clip(base_kick_clip, phase, phase_t, 0.08, 0.28, 0.58, 0.96, delta, is_instant)
				if not _is_mocap_clip(base_kick_clip):
					var use_left_leg := vfx_socket == "Foot_L_VFX" or action_key.contains("d4") or action_key.contains("combo_4")
					var kick_style := "axe" if not is_grounded else ("rising" if use_left_leg else "roundhouse")
					_apply_leesin_kick_pose_override(kick_style, phase, phase_t, use_left_leg)
		else:
			var gen_atk := _find_clip(["Combat_Punch_Jab", "Punch_Jab", "Sword_Attack"])
			_seek_phased_clip(gen_atk, phase, phase_t, 0.04, 0.20, 0.45, 0.80, delta, is_instant)

	# -----------------------------------------------------------------------
	# 6. Airborne Jump / Fall (Jump_Start / Jump_Loop)
	# -----------------------------------------------------------------------
	elif not is_grounded:
		if vel.y > 2.2:
			var js_clip := _find_clip(["Jump_Start", "Jump_Loop"])
			_seek_clip(js_clip, clampf(0.12 + _reaction_elapsed * 1.4, 0.12, 0.55), delta, is_instant)
		else:
			var jl_clip := _find_clip(["Jump_Loop"])
			_play_loop_or_advance(jl_clip, delta, 1.0, is_instant)

	# -----------------------------------------------------------------------
	# 7. Locomotion (Locomotion_Dash_Combat / Run_Angry / Walk_Proud priority)
	# -----------------------------------------------------------------------
	elif horiz_speed > 0.35:
		if horiz_speed > 7.5 or state_low.contains("dash"):
			var dash_clip := _find_clip(["Locomotion_Dash_Combat", "Locomotion_Run_Angry", "Sprint_Loop", "Jog_Fwd_Loop"])
			_play_loop_or_advance(dash_clip, delta, 1.25 if _is_mocap_clip(dash_clip) else 1.32, is_instant)
		elif is_shanks:
			# Composed Yonko stride!
			var walk_sh := _find_clip(["Locomotion_Walk_Proud", "Walk_Formal_Loop", "Walk_Loop"])
			_play_loop_or_advance(walk_sh, delta, 1.05, is_instant)
		else:
			var walk_lee := _find_clip(["Locomotion_Run_Combat", "Locomotion_Walk_Combat", "Jog_Fwd_Loop", "Walk_Loop"])
			_play_loop_or_advance(walk_lee, delta, 1.08, is_instant)

	# -----------------------------------------------------------------------
	# 8. Landing Settle & Neutral Idle (Combat_Idle_Yonko / Combat_Idle_Monk priority)
	# -----------------------------------------------------------------------
	elif _land_recover_timer > 0.01:
		var land_clip := _find_clip(["Jump_Land", "Combat_Idle_Monk" if is_lee else "Combat_Idle_Yonko", "Idle_Loop"])
		_seek_clip(land_clip, lerpf(0.42, 0.12, _land_recover_timer / 0.14), delta, is_instant)
	else:
		if is_shanks:
			# Composed tall Yonko idle stance (1.86m silhouette, Gryphon calmly held)
			var sh_idle := _find_clip(["Combat_Idle_Yonko", "Idle", "Idle_Loop", "Sword_Idle"])
			_play_loop_or_advance(sh_idle, delta, 0.90 if _is_mocap_clip(sh_idle) else 0.85, is_instant)
			if not _is_mocap_clip(sh_idle):
				_apply_shanks_calm_lowered_sword_pose(0.45)
		else:
			# Grounded Ionian Monk martial focus stance (asymmetric open-palm mudra + low waist guard, zero boxer stance!)
			var lee_idle := _find_clip(["Combat_Idle_Monk", "Spell_Simple_Idle", "Idle", "Idle_Loop"])
			_play_loop_or_advance(lee_idle, delta, 0.92 if _is_mocap_clip(lee_idle) else 0.85, is_instant)
			if is_lee:
				_post_override_kind = "leesin_monk_idle"
				_apply_leesin_monk_idle_mudra_override()

	# Smoothly finish any seek-clip crossfade blend over 0.10s
	if not is_instant and _blend_timer > 0.0:
		_apply_crossfade_blend(delta)

	_post_sword_sheathed = sword_sheathed
	if is_shanks:
		if not sword_sheathed:
			_apply_shanks_saber_grip_override()
		else:
			_apply_shanks_sheathed_hand_pose()

	# Toggle Shanks's drawn Gryphon vs sheathed waist hilt + Haki blade coating
	if is_shanks:
		if _shanks_gryphon_drawn != null:
			_shanks_gryphon_drawn.visible = not sword_sheathed
			_apply_shanks_blade_haki_coating(blade_haki_on and not sword_sheathed)
		if _shanks_gryphon_sheathed != null:
			_shanks_gryphon_sheathed.visible = sword_sheathed
		if _shanks_blade_haki_aura != null:
			_shanks_blade_haki_aura.visible = blade_haki_on and not sword_sheathed
		if _shanks_eye_glint != null:
			_shanks_eye_glint.visible = shanks_glint_on or obs_timer > 0.01


func _apply_shanks_blade_haki_coating(active: bool) -> void:
	if _shanks_gryphon_drawn == null or not is_instance_valid(_shanks_gryphon_drawn):
		return
	var targets: Array[MeshInstance3D] = []
	if _shanks_gryphon_drawn is MeshInstance3D:
		targets.append(_shanks_gryphon_drawn as MeshInstance3D)
	for child in _shanks_gryphon_drawn.find_children("*", "MeshInstance3D", true, false):
		targets.append(child as MeshInstance3D)
	for mi in targets:
		if mi.mesh == null:
			continue
		for s_idx in range(mi.mesh.get_surface_count()):
			var sm := mi.get_surface_override_material(s_idx) as ShaderMaterial
			if sm == null:
				continue
			var mlow := sm.resource_name.to_lower()
			if "gold" in mlow or "brass" in mlow or "guard" in mlow or "grip" in mlow or "hilt" in mlow:
				continue
			if not sm.has_meta("base_albedo_col"):
				sm.set_meta("base_albedo_col", sm.get_shader_parameter("albedo_color"))
			var orig_col: Variant = sm.get_meta("base_albedo_col")
			var out_mat := sm.next_pass as ShaderMaterial
			if active:
				sm.set_shader_parameter("albedo_color", Color(0.06, 0.03, 0.06, 1.0))
				sm.set_shader_parameter("emission_color", Color(0.98, 0.08, 0.16, 1.0))
				sm.set_shader_parameter("emission_strength", 2.8)
				if out_mat != null:
					out_mat.set_shader_parameter("outline_color", Color(1.0, 0.12, 0.18, 1.0))
					out_mat.set_shader_parameter("outline_width", 0.0042)
			else:
				if orig_col is Color:
					sm.set_shader_parameter("albedo_color", orig_col)
				sm.set_shader_parameter("emission_strength", 0.0)
				if out_mat != null:
					out_mat.set_shader_parameter("outline_color", Color(0.055, 0.042, 0.078, 1.0))
					out_mat.set_shader_parameter("outline_width", 0.0016)


func _is_mocap_clip(clip_name: StringName) -> bool:
	var low := String(clip_name).to_lower()
	return low.begins_with("combat_") or low.begins_with("locomotion_")


func _get_clip_length(clip_name: StringName) -> float:
	if clip_name != &"" and _anim_player != null and _anim_player.has_animation(clip_name):
		return maxf(_anim_player.get_animation(clip_name).length, 0.05)
	return 1.0


func _seek_phased_clip(
	clip_name: StringName,
	phase: String,
	phase_t: float,
	ual_start: float,
	ual_act_start: float,
	ual_act_end: float,
	ual_end: float,
	delta: float,
	instant: bool,
	mc_start_ratio: float = 0.04,
	mc_act_start_ratio: float = 0.30,
	mc_act_end_ratio: float = 0.68,
	mc_end_ratio: float = 0.96
) -> void:
	if _is_mocap_clip(clip_name):
		var clen := _get_clip_length(clip_name)
		var mt := _eval_phased_time(
			phase,
			phase_t,
			mc_start_ratio * clen,
			mc_act_start_ratio * clen,
			mc_act_end_ratio * clen,
			mc_end_ratio * clen
		)
		_seek_clip(clip_name, mt, delta, instant)
	else:
		var ut := _eval_phased_time(phase, phase_t, ual_start, ual_act_start, ual_act_end, ual_end)
		_seek_clip(clip_name, ut, delta, instant)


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


func _snapshot_blend_from_pose() -> void:
	_blend_from_rotations.clear()
	if _skeleton == null:
		return
	var sec_set := {}
	for sb in _secondary_bones:
		sec_set[int(sb["bone_idx"])] = true
	for b_idx in range(_skeleton.get_bone_count()):
		if sec_set.has(b_idx):
			continue
		_blend_from_rotations[b_idx] = _skeleton.get_bone_pose_rotation(b_idx)
	_blend_duration = CROSSFADE_SEC
	_blend_timer = CROSSFADE_SEC


func _apply_crossfade_blend(delta: float) -> void:
	if _skeleton == null or _blend_from_rotations.is_empty():
		_blend_timer = 0.0
		return
	_blend_timer = maxf(0.0, _blend_timer - maxf(delta, 0.0))
	if _blend_timer <= 0.0001:
		_blend_from_rotations.clear()
		return
	var rem_ratio := clampf(_blend_timer / maxf(_blend_duration, 0.001), 0.0, 1.0)
	# Ease-out curve keeps snappy combat silhouette while eliminating abrupt pose pops
	var target_w := 1.0 - (rem_ratio * rem_ratio)
	for b_key in _blend_from_rotations.keys():
		var b_idx := int(b_key)
		var prev_q: Quaternion = _blend_from_rotations[b_key]
		var target_q := _skeleton.get_bone_pose_rotation(b_idx)
		_skeleton.set_bone_pose_rotation(b_idx, prev_q.slerp(target_q, target_w))


func _seek_clip(clip_name: StringName, time_sec: float, delta: float = 0.0, instant: bool = false) -> void:
	if clip_name == &"" or _anim_player == null or not _anim_player.has_animation(clip_name):
		return
	var anim := _anim_player.get_animation(clip_name)
	var clamped_t := clampf(time_sec, 0.0, maxf(anim.length - 0.001, 0.0))
	if _active_clip != clip_name or _anim_player.current_animation != String(clip_name):
		if _active_clip != &"" and not instant and delta > 0.0:
			_snapshot_blend_from_pose()
		_anim_player.play(clip_name, 0.0, 1.0)
		_active_clip = clip_name
	_anim_player.speed_scale = 0.0
	_anim_player.seek(clamped_t, true)
	_anim_player.advance(0.0)


func _play_loop_or_advance(clip_name: StringName, delta: float, speed_scale: float, instant: bool = false) -> void:
	if clip_name == &"" or _anim_player == null or not _anim_player.has_animation(clip_name):
		return
	if _active_clip != clip_name or _anim_player.current_animation != String(clip_name) or not _anim_player.is_playing():
		var is_first_clip := _active_clip == &""
		var blend_sec := 0.0 if (is_first_clip or instant or delta <= 0.0) else CROSSFADE_SEC
		_blend_timer = 0.0
		_blend_from_rotations.clear()
		_anim_player.speed_scale = speed_scale
		_anim_player.play(clip_name, blend_sec, 1.0)
		_active_clip = clip_name
		if is_first_clip:
			_anim_player.seek(0.15, true)
		_anim_player.advance(0.0)
	else:
		_anim_player.speed_scale = speed_scale
	if delta > 0.0:
		_anim_player.advance(delta)


# ---------------------------------------------------------------------------
# Internal: Real-Time SpringBone Secondary Physics (Hair / Cloak / Braid / HeadTail)
# ---------------------------------------------------------------------------

func _discover_secondary_physics_bones() -> void:
	_secondary_bones.clear()
	_phys_initialized = false
	if _skeleton == null:
		return

	var matched_indices := {}
	for b_idx in range(_skeleton.get_bone_count()):
		var b_low := _skeleton.get_bone_name(b_idx).to_lower()
		var kind := ""
		if "cloak_" in b_low or "j_sec_coat" in b_low or "j_sec_cape" in b_low:
			kind = "cloak"
		elif "braid_" in b_low or "headtail_" in b_low:
			kind = "braid"
		elif "hairjoint" in b_low or "hairj" in b_low or "j_sec_hair" in b_low:
			kind = "hair"
		if not kind.is_empty():
			matched_indices[b_idx] = kind

	if matched_indices.is_empty():
		return

	for b_idx_var in matched_indices.keys():
		var b_idx := int(b_idx_var)
		var kind := String(matched_indices[b_idx_var])
		var depth := 0
		var p_idx := _skeleton.get_bone_parent(b_idx)
		while p_idx >= 0 and matched_indices.has(p_idx):
			depth += 1
			p_idx = _skeleton.get_bone_parent(p_idx)

		var base_stiff := 56.0
		if kind == "cloak":
			base_stiff = 34.0
		elif kind == "braid":
			base_stiff = 44.0
		var stiff := maxf(base_stiff - float(depth) * 4.5, 18.0)
		var damp := 2.0 * sqrt(stiff) * 0.64
		var rest_q := _skeleton.get_bone_rest(b_idx).basis.get_rotation_quaternion()

		_secondary_bones.append({
			"bone_idx": b_idx,
			"kind": kind,
			"depth": depth,
			"stiffness": stiff,
			"damping": damp,
			"angle": Vector3.ZERO,
			"ang_vel": Vector3.ZERO,
			"last_base_q": rest_q,
			"last_written_q": rest_q,
			"has_written": false,
		})


func _tick_secondary_bone_physics(pose_hint: Dictionary, delta: float) -> void:
	if _skeleton == null or _secondary_bones.is_empty():
		return

	var is_instant := bool(pose_hint.get("instant", false))
	var cur_pos := global_position if is_inside_tree() else position
	var cur_basis := _visual_root.global_basis if (_visual_root != null and _visual_root.is_inside_tree()) else (_visual_root.basis if _visual_root != null else Basis.IDENTITY)
	var cur_yaw := cur_basis.get_euler().y

	if is_instant or not _phys_initialized:
		_phys_prev_pos = cur_pos
		_phys_prev_yaw = cur_yaw
		_phys_initialized = true
		_phys_pending_impulse = Vector3.ZERO
		for sb in _secondary_bones:
			sb["angle"] = Vector3.ZERO
			sb["ang_vel"] = Vector3.ZERO
			sb["has_written"] = false
		return

	var dt := clampf(delta, 0.0, 0.05)
	if dt <= 0.00001:
		return

	_phys_time += dt

	# Character-local linear velocity & turning angular velocity
	var world_vel := Vector3.ZERO
	var raw_vel: Variant = pose_hint.get("velocity", null)
	if raw_vel is Vector3:
		world_vel = raw_vel as Vector3
	else:
		world_vel = (cur_pos - _phys_prev_pos) / dt
	_phys_prev_pos = cur_pos

	var yaw_vel := clampf(angle_difference(_phys_prev_yaw, cur_yaw) / dt, -14.0, 14.0)
	_phys_prev_yaw = cur_yaw

	var local_vel := cur_basis.inverse() * world_vel
	var impulse := _phys_pending_impulse
	_phys_pending_impulse = Vector3.ZERO

	var substeps := 2 if dt > 0.02 else 1
	var sub_dt := dt / float(substeps)

	for sb in _secondary_bones:
		var b_idx := int(sb["bone_idx"])
		var kind := String(sb["kind"])
		var depth := int(sb["depth"])
		var stiff := float(sb["stiffness"])
		var damp := float(sb["damping"])
		var angle: Vector3 = sb["angle"]
		var ang_vel: Vector3 = sb["ang_vel"]

		# Recover un-offset base pose without accumulation drift across animated or static bones
		var cur_pose_q := _skeleton.get_bone_pose_rotation(b_idx)
		var base_q: Quaternion = cur_pose_q
		if bool(sb["has_written"]):
			var last_written: Quaternion = sb["last_written_q"]
			if cur_pose_q.angle_to(last_written) < 0.001:
				base_q = sb["last_base_q"]
		sb["last_base_q"] = base_q

		# Depth-amplified target angle from velocity, turn whip, and soft Colosseum sky breeze
		var depth_gain := 1.0 + minf(float(depth) * 0.24, 0.96)
		var kind_gain := 1.18 if kind == "cloak" else (1.05 if kind == "braid" else 0.88)
		var gain := depth_gain * kind_gain
		var breeze := sin(_phys_time * 2.3 + float(depth) * 0.85 + float(b_idx) * 0.37) * 0.032

		var target_x := clampf(
			(-local_vel.z * 0.042 - local_vel.y * 0.028 + breeze) * gain,
			-MAX_SECONDARY_ANGLE_RAD,
			MAX_SECONDARY_ANGLE_RAD
		)
		var target_y := clampf(
			(-yaw_vel * 0.045) * gain,
			-MAX_SECONDARY_ANGLE_RAD * 0.85,
			MAX_SECONDARY_ANGLE_RAD * 0.85
		)
		var target_z := clampf(
			(-local_vel.x * 0.038 - yaw_vel * 0.036 + breeze * 0.65) * gain,
			-MAX_SECONDARY_ANGLE_RAD,
			MAX_SECONDARY_ANGLE_RAD
		)
		var target_angle := Vector3(target_x, target_y, target_z)

		if impulse.length_squared() > 0.0001:
			ang_vel += impulse * (0.45 * gain)

		for _s in range(substeps):
			var accel := (target_angle - angle) * stiff - ang_vel * damp
			ang_vel += accel * sub_dt
			angle += ang_vel * sub_dt

			if angle.x > MAX_SECONDARY_ANGLE_RAD:
				angle.x = MAX_SECONDARY_ANGLE_RAD
				ang_vel.x = minf(ang_vel.x, 0.0)
			elif angle.x < -MAX_SECONDARY_ANGLE_RAD:
				angle.x = -MAX_SECONDARY_ANGLE_RAD
				ang_vel.x = maxf(ang_vel.x, 0.0)

			if angle.y > MAX_SECONDARY_ANGLE_RAD:
				angle.y = MAX_SECONDARY_ANGLE_RAD
				ang_vel.y = minf(ang_vel.y, 0.0)
			elif angle.y < -MAX_SECONDARY_ANGLE_RAD:
				angle.y = -MAX_SECONDARY_ANGLE_RAD
				ang_vel.y = maxf(ang_vel.y, 0.0)

			if angle.z > MAX_SECONDARY_ANGLE_RAD:
				angle.z = MAX_SECONDARY_ANGLE_RAD
				ang_vel.z = minf(ang_vel.z, 0.0)
			elif angle.z < -MAX_SECONDARY_ANGLE_RAD:
				angle.z = -MAX_SECONDARY_ANGLE_RAD
				ang_vel.z = maxf(ang_vel.z, 0.0)

		sb["angle"] = angle
		sb["ang_vel"] = ang_vel

		var offset_q := Quaternion.from_euler(angle)
		var written_q := (base_q * offset_q).normalized()
		_skeleton.set_bone_pose_rotation(b_idx, written_q)
		sb["last_written_q"] = written_q
		sb["has_written"] = true


# ---------------------------------------------------------------------------
# Internal: Real-Time VRoid Facial BlendShapes (Blink / Combat Glare / Pain)
# ---------------------------------------------------------------------------

func _discover_facial_blend_shapes() -> void:
	_facial_targets.clear()
	_face_angry = 0.0
	_face_angry_brow = 0.0
	_face_sorrow = 0.0
	_face_surprised = 0.0
	_face_blink = 0.0
	_blink_cooldown = 2.6
	_blink_elapsed = -1.0

	for mi in _mesh_instances:
		if mi == null or not is_instance_valid(mi) or mi.mesh == null:
			continue
		var bs_count := mi.get_blend_shape_count()
		if bs_count <= 0:
			continue

		var angry_all: Array[int] = []
		var angry_brow: Array[int] = []
		var sorrow_all: Array[int] = []
		var sorrow_part: Array[int] = []
		var surprised: Array[int] = []
		var blink_full: Array[int] = []
		var blink_side: Array[int] = []

		for bs_idx in range(bs_count):
			var bs_low := String(mi.mesh.get_blend_shape_name(bs_idx)).to_lower()
			if bs_low == "angry" or bs_low == "fcl_all_angry":
				angry_all.append(bs_idx)
			elif bs_low == "fcl_brw_angry":
				angry_brow.append(bs_idx)
			elif bs_low == "sorrow" or bs_low == "fcl_all_sorrow":
				sorrow_all.append(bs_idx)
			elif bs_low == "fcl_brw_sorrow" or bs_low == "fcl_eye_sorrow":
				sorrow_part.append(bs_idx)
			elif bs_low == "surprised" or bs_low == "fcl_all_surprised":
				surprised.append(bs_idx)
			elif bs_low == "blink" or bs_low == "fcl_eye_close":
				blink_full.append(bs_idx)
			elif bs_low == "fcl_eye_close_l" or bs_low == "fcl_eye_close_r":
				blink_side.append(bs_idx)

		var use_blink: Array[int] = blink_full if not blink_full.is_empty() else blink_side
		if (
			not angry_all.is_empty()
			or not angry_brow.is_empty()
			or not sorrow_all.is_empty()
			or not sorrow_part.is_empty()
			or not surprised.is_empty()
			or not use_blink.is_empty()
		):
			_facial_targets.append({
				"mesh": mi,
				"angry_all": angry_all,
				"angry_brow": angry_brow,
				"sorrow_all": sorrow_all,
				"sorrow_part": sorrow_part,
				"surprised": surprised,
				"blink": use_blink,
			})


func _sync_facial_expressions(pose_hint: Dictionary, delta: float) -> void:
	if _facial_targets.is_empty():
		return

	var dt := clampf(delta, 0.0, 0.1)
	var is_instant := bool(pose_hint.get("instant", false)) or dt <= 0.0
	var state_low := String(pose_hint.get("state", _active_state_key)).to_lower()
	var move_low := String(pose_hint.get("move_id", "")).to_lower()
	var phase := String(pose_hint.get("phase", "none")).to_lower()
	var charge_ratio := clampf(float(pose_hint.get("charge_ratio", 0.0)), 0.0, 1.0)
	var obs_active := bool(pose_hint.get("observation_active", false))

	var target_angry := 0.10
	var target_angry_brow := 0.18
	var target_sorrow := 0.0
	var target_surprised := 0.0
	var forced_blink := -1.0

	var is_ko_or_down := state_low.contains("down") or state_low == "ko"
	var is_knee := state_low.contains("knee")
	var is_hurt := (
		state_low.contains("hit")
		or state_low.contains("stun")
		or state_low.contains("wall")
		or state_low.contains("bounce")
		or state_low.contains("launch")
	)
	var is_attacking := (
		phase in ["startup", "active", "recovery"]
		or state_low.contains("attack")
		or state_low.contains("skill")
		or state_low.contains("counter")
		or charge_ratio > 0.05
	)

	if is_ko_or_down:
		target_angry = 0.0
		target_angry_brow = 0.0
		target_sorrow = 0.90
		target_surprised = 0.0
		forced_blink = 1.0
	elif is_knee:
		target_angry = 0.0
		target_angry_brow = 0.0
		target_sorrow = 0.92
		target_surprised = 0.18 if _reaction_elapsed < 0.16 else 0.0
		forced_blink = 0.65
	elif is_hurt:
		target_angry = 0.0
		target_angry_brow = 0.0
		if _reaction_elapsed < 0.14:
			target_surprised = 0.78
			target_sorrow = 0.45
		else:
			target_surprised = 0.18
			target_sorrow = 0.82
		forced_blink = 0.20
	elif is_attacking or obs_active:
		var is_intense := (
			phase == "active"
			or state_low.contains("skill")
			or state_low.contains("counter")
			or move_low.contains("kamusari")
			or move_low.contains("conqueror")
			or move_low.contains("dragons_rage")
			or charge_ratio > 0.45
		)
		target_angry = 0.85 if is_intense else 0.52
		target_angry_brow = 0.95 if (is_intense or obs_active) else 0.65
		forced_blink = 0.0
	elif state_low.contains("guard") or state_low.contains("dash"):
		target_angry = 0.34
		target_angry_brow = 0.55

	# Natural periodic blink envelope (fast close 0.06s, brief hold 0.03s, smooth open 0.09s)
	var natural_blink := 0.0
	if forced_blink >= 0.0:
		natural_blink = forced_blink
		_blink_elapsed = -1.0
	else:
		if _blink_elapsed >= 0.0:
			_blink_elapsed += dt
			if _blink_elapsed < 0.06:
				natural_blink = _blink_elapsed / 0.06
			elif _blink_elapsed < 0.09:
				natural_blink = 1.0
			elif _blink_elapsed < 0.18:
				natural_blink = 1.0 - ((_blink_elapsed - 0.09) / 0.09)
			else:
				_blink_elapsed = -1.0
				_blink_rng_state = (_blink_rng_state * 1103515245 + 12345) & 0x7fffffff
				var rand_u := float(_blink_rng_state % 1000) / 1000.0
				_blink_cooldown = lerpf(2.4, 5.1, rand_u)
		else:
			_blink_cooldown -= dt
			if _blink_cooldown <= 0.0:
				_blink_elapsed = 0.0

	var expr_alpha := 1.0 if is_instant else clampf(1.0 - exp(-14.0 * dt), 0.0, 1.0)
	var blink_alpha := 1.0 if is_instant else clampf(1.0 - exp(-26.0 * dt), 0.0, 1.0)
	_face_angry = lerpf(_face_angry, target_angry, expr_alpha)
	_face_angry_brow = lerpf(_face_angry_brow, target_angry_brow, expr_alpha)
	_face_sorrow = lerpf(_face_sorrow, target_sorrow, expr_alpha)
	_face_surprised = lerpf(_face_surprised, target_surprised, expr_alpha)
	_face_blink = lerpf(_face_blink, natural_blink, blink_alpha)

	for entry in _facial_targets:
		var mi: MeshInstance3D = entry["mesh"] as MeshInstance3D
		if mi == null or not is_instance_valid(mi):
			continue
		var angry_all_arr: Array[int] = entry["angry_all"]
		var angry_brow_arr: Array[int] = entry["angry_brow"]
		var sorrow_all_arr: Array[int] = entry["sorrow_all"]
		var sorrow_part_arr: Array[int] = entry["sorrow_part"]
		var surprised_arr: Array[int] = entry["surprised"]
		var blink_arr: Array[int] = entry["blink"]

		for idx in angry_all_arr:
			mi.set_blend_shape_value(idx, clampf(_face_angry, 0.0, 1.0))
		# Avoid over-stacking brow deformation when Fcl_ALL_Angry already drives brows
		var brow_w := _face_angry_brow if angry_all_arr.is_empty() else clampf((_face_angry_brow - _face_angry) * 0.65, 0.0, 0.45)
		for idx in angry_brow_arr:
			mi.set_blend_shape_value(idx, clampf(brow_w, 0.0, 1.0))

		if not sorrow_all_arr.is_empty():
			for idx in sorrow_all_arr:
				mi.set_blend_shape_value(idx, clampf(_face_sorrow, 0.0, 1.0))
		else:
			for idx in sorrow_part_arr:
				mi.set_blend_shape_value(idx, clampf(_face_sorrow, 0.0, 1.0))

		for idx in surprised_arr:
			mi.set_blend_shape_value(idx, clampf(_face_surprised, 0.0, 1.0))
		for idx in blink_arr:
			mi.set_blend_shape_value(idx, clampf(_face_blink, 0.0, 1.0))


func _reapply_cached_pose_overrides() -> void:
	if _skeleton == null:
		return
	match _post_override_kind:
		"air_hit":
			_apply_air_hit_torso_tilt(_post_override_state)
		"shanks_w_standby":
			_apply_shanks_w_sheathed_standby_pose()
		"leesin_monk_idle":
			_apply_leesin_monk_idle_mudra_override()
	if _blend_timer > 0.0 and not _blend_from_rotations.is_empty():
		_apply_crossfade_blend(0.0)
	if current_roster_id == "shanks":
		if not _post_sword_sheathed:
			_apply_shanks_saber_grip_override()
		else:
			_apply_shanks_sheathed_hand_pose()


func _detect_shanks_rest_finger_geometry(model_root: Node3D) -> bool:
	# Detect whether right-hand finger vertices in model.glb are already sculpted into a closed grip in rest pose
	if _skeleton == null or model_root == null:
		return true
	var rh_idx := _skeleton.find_bone("RightHand")
	var id_idx := _skeleton.find_bone("RightIndexDistal")
	if rh_idx < 0 or id_idx < 0:
		return true
	var rh_grest_inv := _skeleton.get_bone_global_rest(rh_idx).affine_inverse()
	for node in model_root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or mi.skin == null or not mi.name.begins_with("Body"):
			continue
		var target_bind := -1
		for b_i in range(mi.skin.get_bind_count()):
			var bn := mi.skin.get_bind_name(b_i)
			var sk_i := _skeleton.find_bone(bn) if not bn.is_empty() else mi.skin.get_bind_bone(b_i)
			if sk_i == id_idx:
				target_bind = b_i
				break
		if target_bind < 0:
			continue
		for s in range(mi.mesh.get_surface_count()):
			var arr := mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var bones_a: PackedInt32Array = arr[Mesh.ARRAY_BONES]
			var weights_a: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
			if bones_a.is_empty():
				continue
			var sum_x := 0.0
			var cnt := 0
			for vi in range(verts.size()):
				for wi in range(4):
					if bones_a[vi * 4 + wi] == target_bind and weights_a[vi * 4 + wi] > 0.35:
						sum_x += (rh_grest_inv * verts[vi]).x
						cnt += 1
						break
			if cnt > 0:
				return (sum_x / float(cnt)) < 0.105
	return true


func _apply_shanks_saber_grip_override() -> void:
	# Guarantees 0% finger penetration through Gryphon's brass D-ring knuckle guard & front crossguard on every frame
	if _skeleton == null:
		return
	var families := ["Index", "Middle", "Ring", "Little"]
	if _shanks_rest_fingers_precurled:
		# shanks/model.glb has right-hand 4 fingers pre-wrapped around Gryphon's grip cylinder in rest pose:
		# keep 4 fingers at exact sculpted rest grip (0/664 D-ring & below-grip verts) and tuck RightThumb
		# via -Y local swing away from the -0.093m front oval crossguard onto the wrapped green hilt.
		for fam in families:
			for seg in ["Proximal", "Intermediate", "Distal"]:
				var bi := _skeleton.find_bone("Right%s%s" % [fam, seg])
				if bi >= 0:
					_skeleton.set_bone_pose_rotation(bi, _skeleton.get_bone_rest(bi).basis.get_rotation_quaternion())
		var tm_idx := _skeleton.find_bone("RightThumbMetacarpal")
		if tm_idx >= 0:
			var rq_tm := _skeleton.get_bone_rest(tm_idx).basis.get_rotation_quaternion()
			_skeleton.set_bone_pose_rotation(tm_idx, (rq_tm * Quaternion.from_euler(Vector3(deg_to_rad(4.0), deg_to_rad(-8.0), deg_to_rad(4.0)))).normalized())
		var tp_idx := _skeleton.find_bone("RightThumbProximal")
		if tp_idx >= 0:
			var rq_tp := _skeleton.get_bone_rest(tp_idx).basis.get_rotation_quaternion()
			_skeleton.set_bone_pose_rotation(tp_idx, (rq_tp * Quaternion.from_euler(Vector3(deg_to_rad(6.0), deg_to_rad(-5.0), deg_to_rad(-8.0)))).normalized())
		var td_idx := _skeleton.find_bone("RightThumbDistal")
		if td_idx >= 0:
			var rq_td := _skeleton.get_bone_rest(td_idx).basis.get_rotation_quaternion()
			_skeleton.set_bone_pose_rotation(td_idx, (rq_td * Quaternion.from_euler(Vector3(deg_to_rad(6.0), deg_to_rad(-3.0), deg_to_rad(-10.0)))).normalized())
	else:
		# Straight T-pose VRoid right hand: -Z local curls fingers inward into palm (-Y) around saber grip
		_apply_vroid_hand_finger_curl("Right", 72.0, 82.0, 55.0, 38.0)


func _apply_shanks_sheathed_hand_pose() -> void:
	if _skeleton == null:
		return
	if _shanks_rest_fingers_precurled:
		for fam in ["Index", "Middle", "Ring", "Little"]:
			for seg in ["Proximal", "Intermediate", "Distal"]:
				var bi := _skeleton.find_bone("Right%s%s" % [fam, seg])
				if bi >= 0:
					_skeleton.set_bone_pose_rotation(bi, _skeleton.get_bone_rest(bi).basis.get_rotation_quaternion())
		for tseg in ["Metacarpal", "Proximal", "Distal"]:
			var ti := _skeleton.find_bone("RightThumb%s" % tseg)
			if ti >= 0:
				var rq := _skeleton.get_bone_rest(ti).basis.get_rotation_quaternion()
				_skeleton.set_bone_pose_rotation(ti, (rq * Quaternion.from_euler(Vector3(deg_to_rad(4.0), deg_to_rad(-5.0), deg_to_rad(-6.0)))).normalized())
	else:
		_apply_vroid_hand_finger_curl("Right", 48.0, 56.0, 38.0, 28.0)


func _apply_vroid_hand_finger_curl(
	side: String,
	prox_deg: float,
	inter_deg: float,
	dist_deg: float,
	thumb_wrap_deg: float
) -> void:
	# Verified VRoid local axes: +Z curls Left fingers into palm (-Y), -Z curls Right fingers into palm (-Y)
	if _skeleton == null:
		return
	var sgn := 1.0 if side == "Left" else -1.0
	var families := ["Index", "Middle", "Ring", "Little"]
	for fi in range(families.size()):
		var fam: String = families[fi]
		var casc := float(fi) * 2.2
		var p_idx := _skeleton.find_bone("%s%sProximal" % [side, fam])
		var i_idx := _skeleton.find_bone("%s%sIntermediate" % [side, fam])
		var d_idx := _skeleton.find_bone("%s%sDistal" % [side, fam])
		if p_idx >= 0:
			var rqp := _skeleton.get_bone_rest(p_idx).basis.get_rotation_quaternion()
			_skeleton.set_bone_pose_rotation(p_idx, (rqp * Quaternion.from_euler(Vector3(0.0, 0.0, deg_to_rad((prox_deg + casc) * sgn)))).normalized())
		if i_idx >= 0:
			var rqi := _skeleton.get_bone_rest(i_idx).basis.get_rotation_quaternion()
			_skeleton.set_bone_pose_rotation(i_idx, (rqi * Quaternion.from_euler(Vector3(0.0, 0.0, deg_to_rad((inter_deg + casc) * sgn)))).normalized())
		if d_idx >= 0:
			var rqd := _skeleton.get_bone_rest(d_idx).basis.get_rotation_quaternion()
			_skeleton.set_bone_pose_rotation(d_idx, (rqd * Quaternion.from_euler(Vector3(0.0, 0.0, deg_to_rad((dist_deg + casc * 0.5) * sgn)))).normalized())

	var k := clampf(thumb_wrap_deg / 48.0, 0.0, 1.0)
	var tm_idx := _skeleton.find_bone("%sThumbMetacarpal" % side)
	var tp_idx := _skeleton.find_bone("%sThumbProximal" % side)
	var td_idx := _skeleton.find_bone("%sThumbDistal" % side)
	if tm_idx >= 0:
		var rq_m := _skeleton.get_bone_rest(tm_idx).basis.get_rotation_quaternion()
		_skeleton.set_bone_pose_rotation(tm_idx, (rq_m * Quaternion.from_euler(Vector3(deg_to_rad(-14.0 * k), deg_to_rad(-18.0 * k * sgn), deg_to_rad(22.0 * k * sgn)))).normalized())
	if tp_idx >= 0:
		var rq_p := _skeleton.get_bone_rest(tp_idx).basis.get_rotation_quaternion()
		_skeleton.set_bone_pose_rotation(tp_idx, (rq_p * Quaternion.from_euler(Vector3(0.0, deg_to_rad(-22.0 * k * sgn), deg_to_rad(18.0 * k * sgn)))).normalized())
	if td_idx >= 0:
		var rq_d := _skeleton.get_bone_rest(td_idx).basis.get_rotation_quaternion()
		_skeleton.set_bone_pose_rotation(td_idx, (rq_d * Quaternion.from_euler(Vector3(0.0, deg_to_rad(-14.0 * k * sgn), deg_to_rad(12.0 * k * sgn)))).normalized())


func _aim_model_delta(
	rest_primary: Vector3,
	rest_secondary: Vector3,
	tgt_primary: Vector3,
	tgt_secondary: Vector3
) -> Basis:
	var r0 := rest_primary.normalized()
	var r2 := r0.cross(rest_secondary).normalized()
	var r1 := r2.cross(r0).normalized()
	var m_rest := Basis(r0, r1, r2)

	var t0 := tgt_primary.normalized()
	var cross_t := t0.cross(tgt_secondary)
	if cross_t.length_squared() < 1e-6:
		var fb := Vector3.UP if absf(t0.y) < 0.9 else Vector3.RIGHT
		cross_t = t0.cross(fb)
	var t2 := cross_t.normalized()
	var t1 := t2.cross(t0).normalized()
	var m_tgt := Basis(t0, t1, t2)
	return (m_tgt * m_rest.inverse()).orthonormalized()


func _torso_model_delta(pitch_back_deg: float, yaw_deg: float = 0.0, roll_deg: float = 0.0) -> Basis:
	# Model space: +X = Left, -X = Right, +Y = Up, +Z = Forward, -Z = Back.
	# Positive rotation around Vector3.LEFT (-X) tilts +Y toward -Z (arches chest/head BACKWARD!).
	var ry := Basis(Vector3.UP, deg_to_rad(yaw_deg))
	var rx := Basis(Vector3.LEFT, deg_to_rad(pitch_back_deg))
	var rz := Basis(Vector3.BACK, deg_to_rad(roll_deg))
	return (ry * rx * rz).orthonormalized()


func _set_bone_from_model_delta(bone_name: String, d_model: Basis, weight: float = 1.0) -> void:
	if _skeleton == null:
		return
	var b_idx := _skeleton.find_bone(bone_name)
	if b_idx < 0:
		return
	var p_idx := _skeleton.get_bone_parent(b_idx)
	var p_glob := _skeleton.get_bone_global_pose(p_idx).basis if p_idx >= 0 else Basis.IDENTITY
	var r_rest := _skeleton.get_bone_global_rest(b_idx).basis
	var tgt_q := (p_glob.inverse() * d_model * r_rest).get_rotation_quaternion().normalized()
	if weight >= 0.999:
		_skeleton.set_bone_pose_rotation(b_idx, tgt_q)
	else:
		var cur_q := _skeleton.get_bone_pose_rotation(b_idx)
		_skeleton.set_bone_pose_rotation(b_idx, cur_q.slerp(tgt_q, clampf(weight, 0.0, 1.0)))


func _apply_shanks_w_sheathed_standby_pose() -> void:
	# LORE §1.3.2: Calm Emperor Future-Sight poise — Gryphon stays sheathed on left hip (+X),
	# right hand reaches calmly across waist to rest over the sheathed hilt ready for instant iaido riposte!
	if _skeleton == null:
		return
	_set_bone_from_model_delta("Spine", _torso_model_delta(2.0, -14.0, 0.0), 0.75)
	_set_bone_from_model_delta("Chest", _torso_model_delta(1.0, -12.0, 0.0), 0.75)
	_set_bone_from_model_delta("UpperChest", _torso_model_delta(0.0, -10.0, 0.0), 0.75)
	_set_bone_from_model_delta("Neck", _torso_model_delta(-3.0, -4.0, 0.0), 0.80)
	_set_bone_from_model_delta("Head", _torso_model_delta(-5.0, 2.0, 0.0), 0.85)

	var u_arm_r := Vector3(0.06, -0.78, 0.62).normalized()
	var f_arm_r := Vector3(0.77, -0.48, 0.42).normalized()
	var hand_dir_r := Vector3(0.75, -0.52, 0.41).normalized()
	_set_bone_from_model_delta("RightUpperArm", _aim_model_delta(Vector3.LEFT, Vector3.BACK, u_arm_r, Vector3(0.30, 0.25, 0.92)))
	_set_bone_from_model_delta("RightLowerArm", _aim_model_delta(Vector3.LEFT, Vector3.BACK, f_arm_r, Vector3(0.20, 0.45, 0.87)))
	_set_bone_from_model_delta("RightHand", _aim_model_delta(Vector3.LEFT, Vector3.DOWN, hand_dir_r, Vector3(-0.28, -0.52, -0.81)))


func _apply_leesin_monk_idle_mudra_override() -> void:
	# LORE §2.1.2: Blind Ionian Monk asymmetric stance (ZERO symmetrical high boxer guard!):
	# - Lead Left arm extended forward in an upright open-palm Qi mudra (Y ~ 1.26m, Z ~ +0.35m)
	# - Rear Right arm lowered calmly across waist/solar-plexus guard (Y ~ 1.02m, Z ~ +0.14m)
	if _skeleton == null:
		return
	var breath := 0.0
	if _anim_player != null and _anim_player.is_playing():
		var clen := maxf(_get_clip_length(_active_clip), 0.2)
		breath = sin((_anim_player.current_animation_position / clen) * TAU) * 0.028

	var u_arm_l := Vector3(0.28, -0.73 + breath * 0.5, 0.62).normalized()
	var f_arm_l := Vector3(-0.20, 0.45 + breath, 0.87).normalized()
	var hand_dir_l := Vector3(-0.16, 0.76, 0.63).normalized()
	var palm_in_l := Vector3(-0.74, -0.18, 0.65).normalized()
	_set_bone_from_model_delta("LeftUpperArm", _aim_model_delta(Vector3.RIGHT, Vector3.BACK, u_arm_l, Vector3(-0.35, 0.22, 0.91)))
	_set_bone_from_model_delta("LeftLowerArm", _aim_model_delta(Vector3.RIGHT, Vector3.BACK, f_arm_l, Vector3(-0.55, 0.35, 0.76)))
	_set_bone_from_model_delta("LeftHand", _aim_model_delta(Vector3.RIGHT, Vector3.DOWN, hand_dir_l, palm_in_l))
	_apply_vroid_hand_finger_curl("Left", 6.0, 9.0, 5.0, 18.0)

	var u_arm_r := Vector3(-0.48, -0.83, 0.28).normalized()
	var f_arm_r := Vector3(0.24, -0.34 - breath * 0.6, 0.91).normalized()
	var hand_dir_r := Vector3(0.28, -0.26, 0.92).normalized()
	var palm_down_r := Vector3(0.58, -0.73, -0.36).normalized()
	_set_bone_from_model_delta("RightUpperArm", _aim_model_delta(Vector3.LEFT, Vector3.BACK, u_arm_r, Vector3(0.42, 0.26, 0.87)))
	_set_bone_from_model_delta("RightLowerArm", _aim_model_delta(Vector3.LEFT, Vector3.BACK, f_arm_r, Vector3(0.74, 0.55, 0.38)))
	_set_bone_from_model_delta("RightHand", _aim_model_delta(Vector3.LEFT, Vector3.DOWN, hand_dir_r, palm_down_r))
	_apply_vroid_hand_finger_curl("Right", 14.0, 18.0, 11.0, 22.0)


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
	# Full-body airborne blowback & wall-splat recoil (ZERO calm upright Jump silhouette!)
	if _skeleton == null:
		return
	var is_shanks := current_roster_id == "shanks"
	var is_wall_splat := state_low.contains("wall_bounce")
	var is_slam := state_low.contains("slam")

	if is_wall_splat:
		# Wall-Bounce splat & rebound: back plastered/arched hard into Colosseum wall, head snapped back, limbs splayed wide!
		_set_bone_from_model_delta("Hips", _torso_model_delta(28.0, -8.0, 9.0))
		_set_bone_from_model_delta("Spine", _torso_model_delta(40.0, -10.0, 8.0))
		_set_bone_from_model_delta("Chest", _torso_model_delta(50.0, -12.0, 7.0))
		_set_bone_from_model_delta("UpperChest", _torso_model_delta(56.0, -12.0, 6.0))
		_set_bone_from_model_delta("Neck", _torso_model_delta(64.0, -16.0, 6.0))
		_set_bone_from_model_delta("Head", _torso_model_delta(72.0, -20.0, 8.0))

		if is_shanks:
			_set_bone_from_model_delta("LeftUpperArm", _aim_model_delta(Vector3.RIGHT, Vector3.BACK, Vector3(0.58, -0.72, -0.38), Vector3(-0.20, 0.25, 0.95)))
		else:
			var ua_l_w := Vector3(0.80, -0.22, -0.56).normalized()
			var fa_l_w := Vector3(0.68, 0.44, -0.58).normalized()
			_set_bone_from_model_delta("LeftUpperArm", _aim_model_delta(Vector3.RIGHT, Vector3.BACK, ua_l_w, Vector3(-0.25, 0.30, 0.92)))
			_set_bone_from_model_delta("LeftLowerArm", _aim_model_delta(Vector3.RIGHT, Vector3.BACK, fa_l_w, Vector3(-0.35, 0.35, 0.87)))
			_set_bone_from_model_delta("LeftHand", _aim_model_delta(Vector3.RIGHT, Vector3.DOWN, fa_l_w, Vector3(0.0, -0.25, 0.97)))

		# Sweep right arm wide & downward-back against wall so sword/hand never points forward like an attack!
		var ua_r_w := Vector3(-0.76, -0.44, -0.48).normalized()
		var fa_r_w := Vector3(-0.84, -0.50, 0.22).normalized()
		_set_bone_from_model_delta("RightUpperArm", _aim_model_delta(Vector3.LEFT, Vector3.BACK, ua_r_w, Vector3(0.25, 0.30, 0.92)))
		_set_bone_from_model_delta("RightLowerArm", _aim_model_delta(Vector3.LEFT, Vector3.BACK, fa_r_w, Vector3(0.35, 0.35, 0.87)))
		_set_bone_from_model_delta("RightHand", _aim_model_delta(Vector3.LEFT, Vector3.DOWN, fa_r_w, Vector3(0.20, -0.88, 0.43)))

		# Buckled & splayed legs from violent wall impact
		_set_bone_from_model_delta("LeftUpperLeg", _aim_model_delta(Vector3.DOWN, Vector3.BACK, Vector3(0.28, -0.46, 0.84), Vector3(0.18, 0.88, 0.44)))
		_set_bone_from_model_delta("LeftLowerLeg", _aim_model_delta(Vector3.DOWN, Vector3.BACK, Vector3(0.20, -0.94, -0.28), Vector3(0.15, 0.0, 0.99)))
		_set_bone_from_model_delta("LeftFoot", _aim_model_delta(Vector3.BACK, Vector3.UP, Vector3(0.15, -0.42, 0.89), Vector3(0.0, 0.90, 0.44)))
		_set_bone_from_model_delta("RightUpperLeg", _aim_model_delta(Vector3.DOWN, Vector3.BACK, Vector3(-0.30, -0.72, 0.62), Vector3(-0.20, 0.65, 0.73)))
		_set_bone_from_model_delta("RightLowerLeg", _aim_model_delta(Vector3.DOWN, Vector3.BACK, Vector3(-0.22, -0.92, -0.32), Vector3(-0.15, 0.0, 0.99)))
		_set_bone_from_model_delta("RightFoot", _aim_model_delta(Vector3.BACK, Vector3.UP, Vector3(-0.15, -0.38, 0.91), Vector3(0.0, 0.92, 0.39)))
	else:
		# LAUNCH / WALL_LAUNCH / BOUNCE / BOUNCE_SLAM: heavy chest-struck backward airborne blowback arch!
		var extra_arch := 8.0 if is_slam else 0.0
		_set_bone_from_model_delta("Hips", _torso_model_delta(26.0 + extra_arch * 0.5, 6.0, -5.0))
		_set_bone_from_model_delta("Spine", _torso_model_delta(38.0 + extra_arch * 0.7, 8.0, -5.0))
		_set_bone_from_model_delta("Chest", _torso_model_delta(48.0 + extra_arch, 10.0, -4.0))
		_set_bone_from_model_delta("UpperChest", _torso_model_delta(54.0 + extra_arch, 10.0, -4.0))
		_set_bone_from_model_delta("Neck", _torso_model_delta(62.0 + extra_arch, 12.0, -4.0))
		_set_bone_from_model_delta("Head", _torso_model_delta(70.0 + extra_arch, 15.0, -6.0))

		if is_shanks:
			_set_bone_from_model_delta("LeftUpperArm", _aim_model_delta(Vector3.RIGHT, Vector3.BACK, Vector3(0.55, -0.74, -0.38), Vector3(-0.20, 0.25, 0.95)))
		else:
			var ua_l_b := Vector3(0.78, -0.30, -0.55).normalized()
			var fa_l_b := Vector3(0.80, 0.28, 0.53).normalized()
			_set_bone_from_model_delta("LeftUpperArm", _aim_model_delta(Vector3.RIGHT, Vector3.BACK, ua_l_b, Vector3(-0.25, 0.30, 0.92)))
			_set_bone_from_model_delta("LeftLowerArm", _aim_model_delta(Vector3.RIGHT, Vector3.BACK, fa_l_b, Vector3(-0.35, 0.35, 0.87)))
			_set_bone_from_model_delta("LeftHand", _aim_model_delta(Vector3.RIGHT, Vector3.DOWN, fa_l_b, Vector3(-0.25, -0.55, 0.80)))

		var ua_r_b := Vector3(-0.76, -0.36, -0.54).normalized()
		var fa_r_b := Vector3(-0.82, -0.22, 0.53).normalized()
		_set_bone_from_model_delta("RightUpperArm", _aim_model_delta(Vector3.LEFT, Vector3.BACK, ua_r_b, Vector3(0.25, 0.30, 0.92)))
		_set_bone_from_model_delta("RightLowerArm", _aim_model_delta(Vector3.LEFT, Vector3.BACK, fa_r_b, Vector3(0.35, 0.35, 0.87)))
		_set_bone_from_model_delta("RightHand", _aim_model_delta(Vector3.LEFT, Vector3.DOWN, fa_r_b, Vector3(0.25, -0.65, 0.72)))

		# Staggered airborne blowback legs (lead knee driven up, trailing leg swept out — zero standing jump!)
		_set_bone_from_model_delta("LeftUpperLeg", _aim_model_delta(Vector3.DOWN, Vector3.BACK, Vector3(0.20, -0.44, 0.88), Vector3(0.12, 0.88, 0.46)))
		_set_bone_from_model_delta("LeftLowerLeg", _aim_model_delta(Vector3.DOWN, Vector3.BACK, Vector3(0.14, -0.92, -0.36), Vector3(0.10, 0.0, 0.99)))
		_set_bone_from_model_delta("LeftFoot", _aim_model_delta(Vector3.BACK, Vector3.UP, Vector3(0.10, -0.45, 0.89), Vector3(0.0, 0.89, 0.46)))
		_set_bone_from_model_delta("RightUpperLeg", _aim_model_delta(Vector3.DOWN, Vector3.BACK, Vector3(-0.20, -0.78, 0.59), Vector3(-0.12, 0.58, 0.80)))
		_set_bone_from_model_delta("RightLowerLeg", _aim_model_delta(Vector3.DOWN, Vector3.BACK, Vector3(-0.14, -0.95, -0.28), Vector3(-0.10, 0.0, 0.99)))
		_set_bone_from_model_delta("RightFoot", _aim_model_delta(Vector3.BACK, Vector3.UP, Vector3(-0.10, -0.40, 0.91), Vector3(0.0, 0.91, 0.41)))

	if not is_shanks:
		_apply_vroid_hand_finger_curl("Left", 16.0, 22.0, 14.0, 16.0)
		_apply_vroid_hand_finger_curl("Right", 16.0, 22.0, 14.0, 16.0)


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
		_set_hit_flash_active(false, 0.0)
	else:
		var strength := clampf(_hit_flash_timer / maxf(_hit_flash_duration, 0.01), 0.0, 1.0)
		_set_hit_flash_active(true, strength)


func _set_hit_flash_active(active: bool, strength: float = 1.0) -> void:
	var flash_val := strength if active else 0.0
	var overlay: Material = _hit_flash_material if active else null
	for mi in _mesh_instances:
		if mi == null or not is_instance_valid(mi) or bool(mi.get_meta("skip_cel_shader", false)):
			continue
		var used_shader_flash := false
		if mi.mesh != null:
			for s_idx in range(mi.mesh.get_surface_count()):
				var sm := mi.get_surface_override_material(s_idx) as ShaderMaterial
				if sm != null and sm.shader != null:
					sm.set_shader_parameter("hit_flash", flash_val)
					used_shader_flash = true
					var np := sm.next_pass as ShaderMaterial
					if np != null and np.shader != null:
						np.set_shader_parameter("hit_flash", flash_val)
		mi.material_overlay = null if used_shader_flash else overlay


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
