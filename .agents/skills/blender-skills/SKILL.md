---
name: blender-skills
description: >-
  Blender 5.3 production 3D character, weapon, rigging, animation, and glTF 2.0
  export rulebook for PC-native high-craft 3D fighting games. Covers Blender
  5.0-5.3 Python API migration, external model normalization, humanoid skeleton
  standardization, garment weight transfer, tapered hair cards, stylized cel
  normals, hard-surface weighted normals, and pre-export asset QA.
---

# Blender 5.3 Production 3D Pipeline Rulebook (PC Native)

Use this skill for every **Blender 5.3** external model normalization, rigging, retargeting, retopology, hair-card cleanup, weapon hard-surface pass, animation polish, and **PC-native glTF 2.0 (`.glb`) export** task.

> **High-Craft Art Constitution (Mandatory):**
> - **Zero Primitive Human Anatomy:** Never build human heads, faces, hair, 5-finger hands, or musculature from `bpy.ops.mesh.primitive_*` spheres/cylinders/cones. Start strictly from real artist-crafted or verified high-quality 3D character assets.
> - **Zero 2D Paint Faces:** Never draw flat 2D faces via `PIL.ImageDraw`.
> - **Zero Self-PASS:** Producer sessions stop at `AWAITING_ART_AUDIT`. Independent `[ART-AUDITOR]` (`gemini-4-carbon-high`) grants `APPROVE` after real GPU 5-angle inspection.

---

## 1. Blender 5.3 Headless & Data API Rules
1. **Reproducible Headless CLI:**
   - `blender -b <in.blend> --factory-startup --python-exit-code 1 -P <script.py> -- <args>`
   - Prefer `bpy.data`, `bmesh`, `mesh.attributes`, and NumPy `foreach_get` / `foreach_set` over UI-coupled `bpy.ops.*` operators.
   - When an operator is unavoidable, wrap in `with bpy.context.temp_override(object=ob, active_object=ob, selected_objects=[ob], selected_editable_objects=[ob]):` and assert `{'FINISHED'}`.
2. **Edit Mode, Depsgraph & Freed-Data Safety:**
   - Inside Edit Mode use `bmesh.from_edit_mesh()` + `bmesh.update_edit_mesh()`, or switch to `OBJECT` mode before reading mesh buffers.
   - Read evaluated geometry via `eval_ob = ob.evaluated_get(depsgraph); me = eval_ob.to_mesh()` and always call `eval_ob.to_mesh_clear()`. Call `bpy.context.view_layer.update()` before reading `matrix_world`.
   - Collect object/modifier names before applying/removing them (references invalidate immediately).
3. **Locale-Safe Nodes, Units & Transforms:**
   - Match shader nodes by `n.type == "BSDF_PRINCIPLED"`, never by localized display names.
   - Enforce `1 unit = 1 meter`, feet grounded at `Y = 0` (glTF Y-up), facing `+Z` (or project canonical forward axis). Apply rotation & scale (`transform_apply(rotation=True, scale=True)`) **before** bevels, Solidify, rigging, weight transfer, cloth setup, or export.

---

## 2. Blender 5.0–5.3 Breaking API Migration Guard

| Legacy / Broken API | Blender 5.2 / 5.3 Correct API |
| :--- | :--- |
| `mesh.use_auto_smooth`, `auto_smooth_angle` | Removed (`4.1+`). Use `bpy.ops.object.shade_smooth_by_angle(angle=...)` or custom normals (`mesh.normals_split_custom_set(...)`, `mesh.corner_normals`). |
| `BLENDER_EEVEE_NEXT` | `BLENDER_EEVEE` (`5.0+`). |
| `material.use_nodes = True` | Deprecated (`5.0+`); new materials already have nodes. |
| `scene.node_tree` / `scene.use_nodes` | `scene.compositing_node_group` or `scene.compositor_effects` stack (`5.3`). |
| `action.fcurves` / `action.groups` | Slotted actions: `cb = anim_utils.action_ensure_channelbag_for_slot(action, slot)` → `cb.fcurves.new(path, index=0, group_name="")`. |
| `armature.layers` / `bone.layers` | Bone collections: `arm.collections.new("DEF")` → `bcoll.assign(bone)`. |
| `bone.select` | Removed (`5.0+`). Use `pose_bone.select` or `edit_bone.select`. |
| Boolean solver `FAST` | `FLOAT` (`5.0+`). Prefer `EXACT` or `MANIFOLD`. |
| `mod["Socket_2"] = val` | `mod.properties.inputs.Socket_2.value = val` (`5.2+`). |
| `BMLoopUV.select` | Shared `.uv_select_*` attributes + `bm.uv_select_flush()` (`5.0+`). |
| LoopTools external add-on | Built into `5.3`: `mesh.relax_edge_loops`, `mesh.space_edge_loops_evenly`, `mesh.curve_edge_loops_between_selected`. |
| Weight Paint defaults | `5.3` default ON: `use_auto_normalize`, `use_multipaint`, `use_mirror_vertex_groups`. |
| `bgl` / background GPU | `bgl` removed. Call `gpu.init()` before using `gpu` in `--background`. |
| `shape_key_add()` default | Creates keys at `value = 1.0` — explicitly set `.value = 0.0`. |

---

## 3. External High-Quality Character Normalization & Rigging Standards

### 3.1 Humanoid Skeleton Standardization (Shared Motion Retargeting)
- Normalize every external fighter asset (`.fbx`, `.glb`, `.vrm`, `.pmx`) into one consistent **Humanoid Skeleton** (`Hips`, `Spine`, `Chest`, `UpperChest`, `Neck`, `Head`, `Left/Right Shoulder → UpperArm → LowerArm → Hand → 5 Fingers`, `UpperLeg → LowerLeg → Foot → Toes`) plus optional secondary physics bones (cloak, scarf, hair strands, weapon sockets).
- Standardize rest pose cleanly (canonical T-Pose or A-Pose matched across all characters and animation clips) so engine retargeting (`SkeletonProfileHumanoid` in Godot 4.7) maps 100% cleanly with zero twisted shoulders or floating feet.
- Keep `<= 4` bone influences per vertex (`vertex_group_limit_total(limit=4)` → `vertex_group_normalize_all()` → prune `< 0.001`), zero unweighted vertices on deforming meshes.

### 3.2 Stylized Anime Face, Hair & Cloth Quality
- **Stylized Anime Face Normals:** Eliminate harsh nose/mouth cel-shadow glitches by transferring smooth face shading from a clean proxy ellipsoid (`Data Transfer` → `CUSTOM_NORMAL`, masked to face vertex group) or baking clean face shadow SDF maps.
- **Tapered Hair Cards/Strands:** Never blunt-slice hair with flat planes. Preserve layered tapered tips and vertical UV orientation (`root V=0 → tip V=1`) for clean anisotropic hair highlights.
- **Garments & Cloaks:** Preserve natural cloth thickness (`Solidify` 2–4mm) and smooth shoulder/axilla weight transfer from the body mesh; test extreme combat poses (`elbow 120°+`, `knee 110°+`, overhead slash/kick) for zero skin poke-through.
- **Hard-Surface Weapons:** Use clean `Bevel` + `Weighted Normal` + UV seams on sharp edges (`> 60°`); align weapon grip origin cleanly to the hand weapon socket (`Hand_R_Weapon` / `Hand_L_Weapon`) so 5 fingers wrap the hilt with 0% clipping.

---

## 4. Pre-Export Asset QA & PC-Native glTF 2.0 Export Checklist
Never declare a 3D asset ready without reporting **exact measured counts**:
- [ ] **Geometry:** Exact `verts`, `tris`, `materials`, real-world height (`m`), and file size (`MB`). Zero non-manifold/degenerate faces, zero inverted normals, zero negative scales.
- [ ] **Textures & Color Spaces (PC Native):** Use clean `1K–2K` textures (no WebGL2 micro-downscaling compromise). `BaseColor` / `Emission` = `sRGB`; `Normal` / `Roughness` / `Metallic` / `AO` = `Non-Color`.
- [ ] **Material Separation:** Clean distinct materials for `Skin`, `Hair`, `Cloth`, `Metal/Weapon`, and `Eyes/Eyelashes` (exclude alpha-cutout eyelashes from inverted-hull outline passes).
- [ ] **glTF 2.0 `.glb` Export:** Y-up meters, `export_materials='EXPORT'`, `export_normals=True`, `export_skins=True`, `export_all_influences=False` (4-bone cap), clean action/NLA naming for animation libraries.
- [ ] **Visual Audit Handoff:** Render real-GPU **5-angle review shots** (`front`, `side`, `back`, `face_closeup`, `in_game_pose`) to external staging folder (never inside repo) and hand off to independent `[ART-AUDITOR]` (`AWAITING_ART_AUDIT`).
