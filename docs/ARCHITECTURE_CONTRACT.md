# Architecture Contract — Wave 1 Vertical Slice (`Lee Sin` vs `Shanks`)

- **Engine:** Godot `4.7.2-stable` — **PC Native `Forward+` 전용** (WebGL2 호환성 폐기)
- **Combat Identity:** **Lost Saga-First 3D Arena Brawler** (방향키 이동/더블탭 대시, `A` 점프, `S` 방어/저스트 가드 반격, `D` 공격/디꾹 가드브레이크 차지, 4스킬 쿨타임 게이지 `SD/Q`·`ASD/W`·`AD/E`·`AS/R`, 바운드/무릎꿇기/공중콤보/땅긁 OTG 1회/낙법/벽꽝/용병 교체 `1`·`2`)
- **Vertical Slice Roster:** `lee_sin` (맨손 체술·기동) vs `shanks` (한손검 `그리폰` + 패왕색 패기)
- **3D Art Constitution:** 원시 도형 코드 조립 캐릭터/2D 그림판 얼굴/로봇 포즈 영구 금지. 실제 외부 `.glb` 모델이 `assets/characters/<id>/model.glb`에 투입되기 전에는 명시적으로 라벨링된 **`DEV_GRAYBOX_PROXY`**만 사용하며, 모델 투입 시 코드 수정 0줄로 교체됩니다.

---

## 1. Strict Disjoint File Ownership (Wave 1)

| Worker | Model | Exclusive Write Paths |
| :--- | :--- | :--- |
| **Worker A (`#1 전투·프레임 코어`)** | `gemini-4-carbon-high` | `src/combat/**`, `src/characters/**`, `tests/test_combat_core.gd` |
| **Worker B (`#3/#4 그래픽스·셰이더·스테이지·타격감·UI`)** | `gemini-4-neon-xhigh` | `shaders/**`, `src/arena/**`, `src/vfx/**`, `src/camera/**`, `src/ui/**`, `scenes/**`, `tests/test_scene_and_shaders.gd` |
| **Worker C (`#2/#5 외부 3D 모델·모션 파이프라인`)** | `gemini-4-carbon-high` | `tools/**`, `src/rig/**`, `assets/characters/**`, `assets/animations/**`, `docs/ASSET_PIPELINE_GUIDE.md` |

---

## 2. Module Interface Contracts (Zero-Friction Integration)

### A. Data Resources (`src/combat/`)
- **`MoveData`** (`res://src/combat/move_data.gd`, `class_name MoveData extends Resource`):
  - `move_id: String`, `display_name: String`, `anim_clip: String`
  - `startup_sec: float`, `active_sec: float`, `recovery_sec: float`
  - `damage: float`, `hitstop_sec: float`, `knockback: Vector3`
  - `hit_reaction: String` (`"light_stun"`, `"knee_drop"`, `"launch"`, `"bounce"`, `"knockdown"`, `"wall_launch"`)
  - `breaks_guard: bool`, `hits_downed_otg: bool`, `lunge_speed: float`
  - `hitbox_offset: Vector3`, `hitbox_radius: float`, `vfx_tag: String`, `vfx_socket: String`
- **`SkillData`** (`res://src/combat/skill_data.gd`, `class_name SkillData extends Resource`):
  - `slot_index: int` (`0=Weapon/SD/Q`, `1=Armor/ASD/W`, `2=Helm/AD/E`, `3=Cloak/AS/R`)
  - `skill_id: String`, `display_name: String`, `cooldown_sec: float`
  - `move: MoveData`, `behavior_tag: String` (e.g. `"lee_q_sonic_wave"`, `"lee_w_safeguard"`, `"lee_e_tempest"`, `"lee_r_dragons_rage"`, `"shanks_q_kamusari"`, `"shanks_w_observation"`, `"shanks_e_conqueror"`, `"shanks_r_red_hair_rush"`)
- **`FighterProfile`** (`res://src/combat/fighter_profile.gd`, `class_name FighterProfile extends Resource`):
  - `roster_id: String`, `display_name: String`, `title: String`, `weapon_kind: String` (`"unarmed"` | `"sword"`)
  - `accent_color: Color`, `secondary_color: Color`
  - `max_hp: float`, `walk_speed: float`, `dash_speed: float`, `jump_velocity: float`
  - `ground_combo: Array[MoveData]`, `dash_attack: MoveData`, `air_attack: MoveData`, `charge_attack: MoveData`, `counter_attack: MoveData`
  - `skills: Array[SkillData]` (exact length `4`)

### B. Roster Factory (`src/characters/roster_catalog.gd`)
- `class_name RosterCatalog`
- `static func get_available_ids() -> PackedStringArray` → `["lee_sin", "shanks"]`
- `static func build_profile(roster_id: String) -> FighterProfile`

### C. Combat Controller (`src/combat/fighter_controller.gd`)
- `class_name FighterController extends CharacterBody3D`
- **Export/Public State:**
  - `fighter_id: String = "p1"`
  - `team_id: int = 0`
  - `is_player_controlled: bool = true`
  - `ai_mode: String = "dummy"` (`"dummy"` | `"spar"`)
  - `arena_radius: float = 13.5`
  - `profile: FighterProfile`
  - `hp: float`, `max_hp: float`
  - `skill_cooldowns: Array[float]` (length 4)
  - `skill_max_cooldowns: Array[float]` (length 4)
  - `combo_count: int`, `charge_ratio: float` (`0.0..1.0`), `current_state_name: String`
  - `facing_dir: Vector3 = Vector3(1, 0, 0)`
  - `q_mark_timer: float = 0.0` (Lee Sin Q1→Q2 mark window!)
  - `observation_evade_timer: float = 0.0` (Shanks W Observation Haki window!)
- **Signals:**
  - `signal hit_landed(attacker: FighterController, victim: FighterController, hit_info: Dictionary)`
    - `hit_info` keys: `damage`, `reaction`, `guarded`, `guard_broken`, `just_guarded`, `hitstop_sec`, `world_pos`, `vfx_tag`, `move_id`, `combo_count`, `is_heavy`
  - `signal state_changed(fighter: FighterController, old_state: String, new_state: String)`
  - `signal skill_triggered(fighter: FighterController, slot_index: int, skill: SkillData)`
  - `signal projectile_spawned(owner_fighter: FighterController, info: Dictionary)`
  - `signal swap_completed(fighter: FighterController, new_roster_id: String)`
  - `signal ko_triggered(fighter: FighterController)`
- **Public Methods:**
  - `func load_fighter_profile(roster_id: String) -> void`
  - `func set_opponent(opp: FighterController) -> void`
  - `func set_rig_adapter(adapter: Node3D) -> void`
  - `func reset_for_training(spawn_pos: Vector3, initial_facing: Vector3) -> void`
  - `func try_tag_swap(target_roster_id: String) -> bool`
  - `func get_visual_pose_hint() -> Dictionary`
    - Keys: `state`, `move_id`, `anim_clip`, `phase` (`"none"|"startup"|"active"|"recovery"`), `phase_t` (`0..1`), `facing_dir`, `velocity`, `is_grounded`, `charge_ratio`, `weapon_kind`, `vfx_socket`
  - **Deterministic Input Injection (for automated headless QA):**
    - `func step_simulated_input(delta: float, actions: Dictionary) -> void`

### D. Universal 3D Rig & Motion Adapter (`src/rig/character_rig_adapter.gd`)
- `class_name CharacterRigAdapter extends Node3D`
- `func bind_character(roster_id: String, accent_color: Color, secondary_color: Color, weapon_kind: String) -> Dictionary`
  - Checks `res://assets/characters/<roster_id>/model.glb`.
  - If present: loads real normalized GLB, wires `AnimationTree` + `AnimationPlayer` + shared retargeted clips from `res://assets/animations/`, resolves sockets (`Hand_R_Weapon`, `Hand_L_Weapon`, `Foot_R_VFX`, `Foot_L_VFX`, `Chest_VFX`, `Head_Top`), returns `{"mode": "real_glb", "sockets": ...}`.
  - If absent: builds an explicit `DEV_GRAYBOX_PROXY` kinematic rig (minimal clean geometric fighter marker + facing chevron + weapon reach rail — strictly NO fake primitive faces/hands/hair), returns `{"mode": "dev_graybox_proxy", "sockets": ...}`.
- `func sync_pose(pose_hint: Dictionary, delta: float) -> void`
- `func get_socket_global_position(socket_name: String) -> Vector3`
- `func trigger_hit_flash(duration: float = 0.08) -> void`
- `func apply_cel_shader(cel_shader: Shader, outline_shader: Shader) -> void`

---

## 3. Canonical Asset & Tool Directories
- `assets_raw/characters/<roster_id>/` — Raw user downloads (`.fbx`, `.glb`, `.vrm`, `.pmx`) ignored by Git & Godot
- `assets_raw/animations/` — Raw Mixamo / mocap `.fbx` clips ignored by Git & Godot
- `assets/characters/<roster_id>/model.glb` + `manifest.json` — Normalized PC-native runtime GLB ready for Godot 4.7
- `assets/animations/shared_humanoid_combat.glb` — Normalized shared combat animation library
- `tools/` — Blender 5.3 headless inspection, normalization, and QA validation scripts (`.gdignore` protected)
