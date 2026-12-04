class_name MoveData
extends Resource

@export var move_id: String = ""
@export var display_name: String = ""
@export var anim_clip: String = ""

@export var startup_sec: float = 0.08
@export var active_sec: float = 0.10
@export var recovery_sec: float = 0.18

@export var damage: float = 50.0
@export var hitstop_sec: float = 0.06
@export var knockback: Vector3 = Vector3(2.5, 0.0, 0.0)
@export var hit_reaction: String = "light_stun"

@export var breaks_guard: bool = false
@export var hits_downed_otg: bool = false
@export var lunge_speed: float = 0.0

@export var hitbox_offset: Vector3 = Vector3(1.2, 1.0, 0.0)
@export var hitbox_radius: float = 1.1
@export var vfx_tag: String = ""
@export var vfx_socket: String = "Hand_R_Weapon"


func get_total_duration() -> float:
	return startup_sec + active_sec + recovery_sec
