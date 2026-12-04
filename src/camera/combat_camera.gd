class_name CombatCamera
extends Camera3D

## Lost Saga-style quarter-view 2-fighter dynamic framing camera with real-time trauma shake,
## directional impact punch, FOV kick, and instant reset.

@export var base_fov: float = 38.0
@export var base_distance: float = 5.10
@export var min_distance: float = 4.80
@export var max_distance: float = 13.8
@export var min_height: float = 2.60
@export var max_height: float = 6.80
@export var follow_speed: float = 7.2
@export var arena_clamp_radius: float = 11.6

@export var trauma_decay: float = 1.45
@export var max_shake_offset: Vector2 = Vector2(0.42, 0.30)
@export var max_shake_roll: float = 0.045
@export var shake_strength: float = 1.0
@export var punch_decay: float = 14.0
@export var fov_kick_decay: float = 10.5

var target_a: Node3D
var target_b: Node3D

var _current_focus: Vector3 = Vector3(0.0, 0.90, 0.0)
var _current_eye: Vector3 = Vector3(0.0, 2.65, 5.25)
var _trauma: float = 0.0
var _shake_time: float = 0.0
var _punch_offset: Vector3 = Vector3.ZERO
var _fov_kick: float = 0.0
var _initialized: bool = false


func _ready() -> void:
	fov = base_fov
	near = 0.1
	far = 260.0
	current = true
	_snap_to_desired()


func set_targets(a: Node3D, b: Node3D) -> void:
	target_a = a
	target_b = b
	if not _initialized:
		_snap_to_desired()
		_initialized = true


func add_trauma(amount: float) -> void:
	_trauma = clampf(_trauma + maxf(amount, 0.0), 0.0, 1.0)


func add_directional_punch(world_dir: Vector3, strength: float = 0.45) -> void:
	var dir := world_dir
	if dir.length_squared() < 0.0001:
		dir = Vector3(1.0, 0.15, 0.0)
	dir = dir.normalized()
	_punch_offset += dir * (strength * clampf(shake_strength, 0.0, 1.0))
	if _punch_offset.length() > 1.1:
		_punch_offset = _punch_offset.normalized() * 1.1


func add_fov_kick(delta_fov: float) -> void:
	_fov_kick = clampf(_fov_kick + delta_fov, -9.0, 9.0)


func get_trauma() -> float:
	return _trauma


func get_fov_kick() -> float:
	return _fov_kick


func get_punch_offset() -> Vector3:
	return _punch_offset


func reset() -> void:
	_trauma = 0.0
	_shake_time = 0.0
	_punch_offset = Vector3.ZERO
	_fov_kick = 0.0
	h_offset = 0.0
	v_offset = 0.0
	fov = base_fov
	_snap_to_desired()


func _process(delta: float) -> void:
	# Decay shake & FOV kick in real time so hit-stop never freezes the camera off-center
	var real_dt := clampf(delta / maxf(Engine.time_scale, 0.01), 0.0, 0.1)
	step_camera(real_dt)


func step_camera(real_dt: float) -> void:
	var dt := maxf(real_dt, 0.0)
	var desired := _compute_desired_framing()
	var desired_focus: Vector3 = desired["focus"]
	var desired_eye: Vector3 = desired["eye"]

	var smooth_t := 1.0 - exp(-follow_speed * dt)
	_current_focus = _current_focus.lerp(desired_focus, smooth_t)
	_current_eye = _current_eye.lerp(desired_eye, smooth_t)

	# Trauma decay & smooth summed-sine shake (never noisy per-frame jitter)
	var roll := 0.0
	if _trauma > 0.0:
		_trauma = maxf(_trauma - trauma_decay * dt, 0.0)
		var shake := _trauma * _trauma * clampf(shake_strength, 0.0, 1.0)
		_shake_time += dt * 34.0
		h_offset = max_shake_offset.x * shake * sin(_shake_time * 1.73)
		v_offset = max_shake_offset.y * shake * sin(_shake_time * 2.37)
		roll = max_shake_roll * shake * sin(_shake_time * 1.19)
		if _trauma <= 0.0:
			h_offset = 0.0
			v_offset = 0.0
			roll = 0.0
	else:
		h_offset = 0.0
		v_offset = 0.0

	# Directional impact punch spring decay
	if _punch_offset.length_squared() > 0.000001:
		_punch_offset = _punch_offset.lerp(Vector3.ZERO, 1.0 - exp(-punch_decay * dt))
		if _punch_offset.length() < 0.002:
			_punch_offset = Vector3.ZERO

	# FOV kick decay back to base_fov
	if absf(_fov_kick) > 0.001:
		_fov_kick = lerpf(_fov_kick, 0.0, 1.0 - exp(-fov_kick_decay * dt))
		if absf(_fov_kick) < 0.02:
			_fov_kick = 0.0
	fov = clampf(base_fov + _fov_kick, 26.0, 56.0)

	_apply_transform(_current_eye + _punch_offset, _current_focus + _punch_offset * 0.35, roll)


func _snap_to_desired() -> void:
	var desired := _compute_desired_framing()
	_current_focus = desired["focus"]
	_current_eye = desired["eye"]
	_apply_transform(_current_eye, _current_focus, 0.0)


func _compute_desired_framing() -> Dictionary:
	var pos_a := Vector3(-3.2, 0.0, 0.0)
	var pos_b := Vector3(3.2, 0.0, 0.0)
	var has_a := is_instance_valid(target_a)
	var has_b := is_instance_valid(target_b)

	if has_a and has_b:
		pos_a = target_a.global_position
		pos_b = target_b.global_position
	elif has_a:
		pos_a = target_a.global_position
		pos_b = pos_a + Vector3(3.0, 0.0, 0.0)
	elif has_b:
		pos_b = target_b.global_position
		pos_a = pos_b - Vector3(3.0, 0.0, 0.0)

	var mid := (pos_a + pos_b) * 0.5
	var flat_mid := Vector2(mid.x, mid.z)
	if flat_mid.length() > arena_clamp_radius:
		flat_mid = flat_mid.normalized() * arena_clamp_radius

	var peak_y := maxf(pos_a.y, pos_b.y)
	var vert_span := absf(pos_a.y - pos_b.y)
	var focus_y := clampf(maxf(mid.y, 0.0) * 0.72 + 0.90 + maxf(peak_y - 2.0, 0.0) * 0.25, 0.82, 4.6)
	var focus := Vector3(flat_mid.x, focus_y, flat_mid.y)

	var sep := pos_a.distance_to(pos_b)
	# Include vertical separation so high launches / wall-bounces never clip fighters behind the top HUD
	var eff_sep := maxf(sep, vert_span * 2.35 + maxf(peak_y - 1.6, 0.0) * 1.45)
	var zoom_t := clampf((eff_sep - 3.2) / 11.5, 0.0, 1.0)
	var dist := clampf(lerpf(base_distance, max_distance, zoom_t), min_distance, max_distance)
	var height := lerpf(min_height, max_height, zoom_t) + maxf(mid.y, 0.0) * 0.42

	# Subtle X lead bias while keeping classic Lost Saga quarter-view (+Z looking toward -Z)
	var eye := Vector3(focus.x * 0.92, height, focus.z + dist)
	return {"focus": focus, "eye": eye}


func _apply_transform(eye: Vector3, focus: Vector3, roll_rad: float) -> void:
	var look_vec := focus - eye
	if look_vec.length_squared() < 0.0001:
		look_vec = Vector3(0.0, -0.45, -1.0)
	var dir := look_vec.normalized()
	var up := Vector3.UP
	if absf(dir.dot(up)) > 0.99:
		up = Vector3.FORWARD
	var look_basis := Basis.looking_at(dir, up)
	if absf(roll_rad) > 0.0001:
		look_basis = look_basis.rotated(look_basis.z, roll_rad)
	global_transform = Transform3D(look_basis, eye)
