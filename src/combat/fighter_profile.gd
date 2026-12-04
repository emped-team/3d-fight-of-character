class_name FighterProfile
extends Resource

@export var roster_id: String = ""
@export var display_name: String = ""
@export var title: String = ""
@export var weapon_kind: String = "unarmed"

@export var accent_color: Color = Color(0.95, 0.42, 0.12, 1.0)
@export var secondary_color: Color = Color(0.18, 0.72, 0.85, 1.0)

@export var max_hp: float = 1000.0
@export var walk_speed: float = 6.4
@export var dash_speed: float = 12.0
@export var jump_velocity: float = 11.6

@export var ground_combo: Array[MoveData] = []
@export var dash_attack: MoveData
@export var air_attack: MoveData
@export var charge_attack: MoveData
@export var counter_attack: MoveData
@export var skills: Array[SkillData] = []
