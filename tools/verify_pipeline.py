"""End-to-end automated verification for Blender 5.3 character & motion pipeline.

Generates synthetic Mixamo-rigged test GLBs inside a temporary directory, runs
blender_inspect_character.py, blender_normalize_character.py, and import_character.py,
verifies every metric & contract, and cleans up TEMP with 0% repository pollution.
"""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from humanoid_mapping import CANONICAL_SOCKET_NAMES  # noqa: E402
from import_character import find_blender_executable  # noqa: E402


SYNTHETIC_BUILDER_BLENDER_PY = r'''
import sys
from pathlib import Path
import bmesh
import bpy
from bpy_extras import anim_utils
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:]
out_valid_glb = Path(argv[0])
out_forbidden_glb = Path(argv[1])

def reset_all():
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    for coll in (bpy.data.meshes, bpy.data.armatures, bpy.data.actions, bpy.data.materials, bpy.data.images):
        for b in list(coll):
            coll.remove(b)

# 1) Build unnormalized Mixamo-named full humanoid + 5-finger rig facing +Y in Blender (== -Z backwards in glTF),
#    floating +0.20m above ground, height ~2.16m, and up to 6 bone weights per vertex.
reset_all()
arm_data = bpy.data.armatures.new("MixamoRigData")
arm_ob = bpy.data.objects.new("MixamoRig", arm_data)
bpy.context.scene.collection.objects.link(arm_ob)
bpy.context.view_layer.objects.active = arm_ob

z_off = 0.20
scale_h = 1.234  # ~2.16m raw height

with bpy.context.temp_override(object=arm_ob, active_object=arm_ob, selected_objects=[arm_ob], selected_editable_objects=[arm_ob]):
    bpy.ops.object.mode_set(mode="EDIT")
    eb = arm_data.edit_bones

    def add_b(name, head, tail, parent=None):
        b = eb.new(name)
        b.head = Vector((head[0], head[1], head[2] * scale_h + z_off))
        b.tail = Vector((tail[0], tail[1], tail[2] * scale_h + z_off))
        if parent is not None:
            b.parent = parent
        return b

    # Note: Facing +Y in Blender (backwards -Z in glTF), so anatomical Left is -X and Right is +X!
    hips = add_b("mixamorig:Hips", (0.0, 0.0, 0.92), (0.0, 0.0, 1.05))
    spine = add_b("mixamorig:Spine", (0.0, 0.0, 1.05), (0.0, 0.0, 1.20), hips)
    spine1 = add_b("mixamorig:Spine1", (0.0, 0.0, 1.20), (0.0, 0.0, 1.35), spine)
    spine2 = add_b("mixamorig:Spine2", (0.0, 0.0, 1.35), (0.0, 0.0, 1.48), spine1)
    neck = add_b("mixamorig:Neck", (0.0, 0.0, 1.48), (0.0, 0.0, 1.56), spine2)
    head = add_b("mixamorig:Head", (0.0, 0.0, 1.56), (0.0, 0.0, 1.75), neck)

    for side, sx in (("Left", -1.0), ("Right", 1.0)):
        sh = add_b(f"mixamorig:{side}Shoulder", (0.05 * sx, 0.0, 1.44), (0.16 * sx, 0.0, 1.44), spine2)
        ua = add_b(f"mixamorig:{side}Arm", (0.16 * sx, 0.0, 1.44), (0.42 * sx, 0.0, 1.44), sh)
        la = add_b(f"mixamorig:{side}ForeArm", (0.42 * sx, 0.0, 1.44), (0.66 * sx, 0.0, 1.44), ua)
        hd = add_b(f"mixamorig:{side}Hand", (0.66 * sx, 0.0, 1.44), (0.74 * sx, 0.0, 1.44), la)
        for fi, fname in enumerate(("Thumb", "Index", "Middle", "Ring", "Pinky")):
            fy = (fi - 2) * 0.015
            p_prev = hd
            for seg in (1, 2, 3):
                x0 = (0.74 + (seg - 1) * 0.025) * sx
                x1 = (0.74 + seg * 0.025) * sx
                p_prev = add_b(f"mixamorig:{side}Hand{fname}{seg}", (x0, fy, 1.44), (x1, fy, 1.44), p_prev)

        ul = add_b(f"mixamorig:{side}UpLeg", (0.10 * sx, 0.0, 0.92), (0.10 * sx, 0.0, 0.50), hips)
        ll = add_b(f"mixamorig:{side}Leg", (0.10 * sx, 0.0, 0.50), (0.10 * sx, 0.0, 0.08), ul)
        ft = add_b(f"mixamorig:{side}Foot", (0.10 * sx, 0.0, 0.08), (0.10 * sx, 0.12, 0.02), ll)
        add_b(f"mixamorig:{side}ToeBase", (0.10 * sx, 0.12, 0.02), (0.10 * sx, 0.20, 0.01), ft)

    bpy.ops.object.mode_set(mode="OBJECT")

# Build clean UV-mapped test body mesh via bmesh (strictly NO forbidden primitive names)
me = bpy.data.meshes.new("TestFighterBodyData")
mesh_ob = bpy.data.objects.new("TestFighterBody", me)
bpy.context.scene.collection.objects.link(mesh_ob)

bm = bmesh.new()
bmesh.ops.create_cube(bm, size=1.0)
z_min = z_off
z_max = 1.75 * scale_h + z_off
for v in bm.verts:
    v.co.x *= 0.45
    v.co.y *= 0.26
    v.co.z = z_min + (v.co.z + 0.5) * (z_max - z_min)

uv_layer = bm.loops.layers.uv.new("UVMap")
for f in bm.faces:
    for loop in f.loops:
        loop[uv_layer].uv = ((loop.vert.co.x + 0.5), (loop.vert.co.z - z_min) / max(z_max - z_min, 1e-4))
bm.to_mesh(me)
bm.free()

mat_skin = bpy.data.materials.new("FighterSkinMat")
mat_cloth = bpy.data.materials.new("FighterClothMat")
me.materials.append(mat_skin)
me.materials.append(mat_cloth)
if len(me.polygons) > 1:
    me.polygons[1].material_index = 1

mesh_ob.parent = arm_ob
mod = mesh_ob.modifiers.new(name="Armature", type="ARMATURE")
mod.object = arm_ob

# Assign 6 bone influences per vertex to prove the 4-bone cap & normalization works
six_bones = [
    "mixamorig:Hips",
    "mixamorig:Spine",
    "mixamorig:Spine1",
    "mixamorig:Spine2",
    "mixamorig:LeftUpLeg",
    "mixamorig:RightUpLeg",
]
vgs = [mesh_ob.vertex_groups.new(name=bn) for bn in six_bones]
all_v_idx = [v.index for v in me.vertices]
for idx, vg in enumerate(vgs):
    vg.add(all_v_idx, 0.5 - idx * 0.06, "REPLACE")

# Author 2 slotted animation actions on the armature
arm_ob.animation_data_create()
for act_name, hip_dz, arm_rot in (("idle", 0.02, 0.12), ("slash_combo_1", -0.04, 0.65)):
    act = bpy.data.actions.new(name=act_name)
    slot = act.slots.new(id_type="OBJECT", name=arm_ob.name)
    cb = anim_utils.action_ensure_channelbag_for_slot(act, slot)
    fc_loc = cb.fcurves.new('pose.bones["mixamorig:Hips"].location', index=1)
    fc_loc.keyframe_points.insert(1.0, 0.0)
    fc_loc.keyframe_points.insert(12.0, hip_dz)
    fc_loc.keyframe_points.insert(24.0, 0.0)
    fc_rot = cb.fcurves.new('pose.bones["mixamorig:RightArm"].rotation_quaternion', index=1)
    fc_rot.keyframe_points.insert(1.0, 0.0)
    fc_rot.keyframe_points.insert(12.0, arm_rot)
    fc_rot.keyframe_points.insert(24.0, 0.0)
    tr = arm_ob.animation_data.nla_tracks.new()
    tr.name = act_name
    st = tr.strips.new(act_name, 1, act)
    if hasattr(st, "action_slot"):
        st.action_slot = slot

out_valid_glb.parent.mkdir(parents=True, exist_ok=True)
bpy.ops.export_scene.gltf(
    filepath=str(out_valid_glb),
    check_existing=False,
    export_format="GLB",
    export_yup=True,
    export_skins=True,
    export_all_influences=True,
    export_animations=True,
    export_animation_mode="NLA_TRACKS",
)

# 2) Build forbidden primitive trap GLB (must be rejected by Art Constitution gate)
reset_all()
bad_me = bpy.data.meshes.new("Sphere")
bad_ob = bpy.data.objects.new("Head_Sphere", bad_me)
bpy.context.scene.collection.objects.link(bad_ob)
bm2 = bmesh.new()
bmesh.ops.create_cube(bm2, size=0.5)
bm2.to_mesh(bad_me)
bm2.free()
bad_mat = bpy.data.materials.new("pil_face_mat")
bad_me.materials.append(bad_mat)
bpy.ops.export_scene.gltf(filepath=str(out_forbidden_glb), check_existing=False, export_format="GLB")
'''


def assert_true(cond: bool, msg: str) -> None:
    if not cond:
        raise AssertionError(msg)


def main() -> int:
    blender_bin = find_blender_executable()
    inspect_script = SCRIPT_DIR / "blender_inspect_character.py"
    import_script = SCRIPT_DIR / "import_character.py"

    print(f"[VERIFY] Using Blender: {blender_bin}")

    temp_dir_obj = tempfile.TemporaryDirectory(prefix="verify_3d_pipeline_")
    tmp_path = Path(temp_dir_obj.name)
    try:
        builder_py = tmp_path / "build_synthetic_assets.py"
        raw_glb = tmp_path / "raw_mixamo_test.glb"
        bad_glb = tmp_path / "forbidden_primitive_trap.glb"
        builder_py.write_text(SYNTHETIC_BUILDER_BLENDER_PY, encoding="utf-8")

        # Step 1: Generate test GLBs with Blender 5.3 headless
        gen_cmd = [
            str(blender_bin),
            "-b",
            "--factory-startup",
            "--python-exit-code",
            "1",
            "-P",
            str(builder_py),
            "--",
            str(raw_glb),
            str(bad_glb),
        ]
        gen_proc = subprocess.run(gen_cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
        if gen_proc.returncode != 0:
            sys.stderr.write(gen_proc.stdout + "\n" + gen_proc.stderr)
            raise RuntimeError("Failed to build synthetic test GLBs in Blender 5.3.")

        assert_true(raw_glb.is_file() and raw_glb.stat().st_size > 512, "raw_mixamo_test.glb not created.")

        # Step 2: Verify Art Constitution gate blocks forbidden primitive/pil_face GLB
        bad_report_json = tmp_path / "bad_report.json"
        bad_proc = subprocess.run(
            [
                str(blender_bin),
                "-b",
                "--factory-startup",
                "--python-exit-code",
                "1",
                "-P",
                str(inspect_script),
                "--",
                str(bad_glb),
                "--out",
                str(bad_report_json),
                "--fail-on-blocking",
            ],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
        assert_true(bad_proc.returncode == 2, f"Expected exit code 2 on forbidden primitive GLB, got {bad_proc.returncode}")
        bad_report = json.loads(bad_report_json.read_text(encoding="utf-8"))
        assert_true(
            bad_report["art_compliance"]["has_forbidden_primitives"] is True,
            "Forbidden primitive names were not flagged in report.",
        )
        print("[VERIFY] Art Constitution primitive/pil_face blocker verified (exit=2 as expected).")

        # Step 3: Inspect raw unnormalized Mixamo GLB
        raw_report_json = tmp_path / "raw_report.json"
        raw_proc = subprocess.run(
            [
                str(blender_bin),
                "-b",
                "--factory-startup",
                "--python-exit-code",
                "1",
                "-P",
                str(inspect_script),
                "--",
                str(raw_glb),
                "--out",
                str(raw_report_json),
            ],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
        if raw_proc.returncode != 0:
            sys.stderr.write(raw_proc.stdout + "\n" + raw_proc.stderr)
            raise RuntimeError("Raw character inspection failed.")
        print(raw_proc.stdout.strip())

        raw_rep = json.loads(raw_report_json.read_text(encoding="utf-8"))
        assert_true(raw_rep["metrics"]["height_m"] > 2.0, f"Expected raw height > 2.0m, got {raw_rep['metrics']['height_m']}")
        assert_true(raw_rep["metrics"]["ground_offset_y_m"] > 0.15, "Expected floating raw ground_offset_y_m > 0.15m")
        assert_true(raw_rep["orientation"]["facing_label"] == "-Z", f"Expected raw facing -Z, got {raw_rep['orientation']['facing_label']}")
        assert_true(raw_rep["geometry"]["max_influences_per_vertex"] >= 5, "Expected >=5 raw influences per vertex")
        assert_true(raw_rep["skeleton"]["five_finger_check"]["has_5_fingers_both"] is True, "Expected 5 fingers on both hands")
        assert_true(raw_rep["animations"]["clip_count"] >= 2, "Expected >= 2 animation clips in raw GLB")
        print("[VERIFY] Raw inspection diagnostics verified.")

        # Step 4: Run 1-line import_character.py wrapper into TEMP output directory
        out_chars_dir = tmp_path / "out_characters"
        imp_proc = subprocess.run(
            [
                sys.executable,
                str(import_script),
                "--roster",
                "shanks",
                "--input",
                str(raw_glb),
                "--out-dir",
                str(out_chars_dir),
            ],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
        print(imp_proc.stdout.strip())
        if imp_proc.returncode != 0:
            sys.stderr.write(imp_proc.stderr)
            raise RuntimeError(f"import_character.py failed with code {imp_proc.returncode}")

        norm_glb = out_chars_dir / "shanks" / "model.glb"
        norm_manifest_path = out_chars_dir / "shanks" / "manifest.json"
        assert_true(norm_glb.is_file(), "Normalized model.glb missing.")
        assert_true(norm_manifest_path.is_file(), "Normalized manifest.json missing.")

        manifest = json.loads(norm_manifest_path.read_text(encoding="utf-8"))
        metrics = manifest["metrics"]
        assert_true(abs(metrics["height_m"] - 1.75) <= 0.015, f"Height mismatch: {metrics['height_m']}")
        assert_true(abs(metrics["ground_offset_y_m"]) <= 0.005, f"Ground offset mismatch: {metrics['ground_offset_y_m']}")
        assert_true(metrics["facing"] == "+Z", f"Facing mismatch: {metrics['facing']}")
        assert_true(metrics["max_influences_per_vertex"] <= 4, f"Influence cap failed: {metrics['max_influences_per_vertex']}")
        assert_true(metrics["has_negative_scale"] is False, "Negative scale detected.")
        assert_true(metrics["has_uv"] is True, "UVs lost during normalization.")
        assert_true(manifest["skeleton"]["five_finger_rig"] is True, "5-finger rig lost during normalization.")
        assert_true(
            set(CANONICAL_SOCKET_NAMES).issubset(set(manifest["skeleton"]["sockets"])),
            f"Missing canonical sockets: {manifest['skeleton']['sockets']}",
        )
        assert_true(
            manifest["art_audit"]["status"] == "AWAITING_ART_AUDIT",
            "Manifest status must be AWAITING_ART_AUDIT.",
        )
        assert_true(len(manifest["animations"]) >= 2, f"Animations lost: {manifest['animations']}")

        # Step 5: Verify shared animation library packing in TEMP
        raw_anims_dir = tmp_path / "raw_anims"
        raw_anims_dir.mkdir(parents=True, exist_ok=True)
        (raw_anims_dir / "mixamo_combat_combo.glb").write_bytes(raw_glb.read_bytes())
        shared_anim_glb = tmp_path / "shared_humanoid_combat.glb"

        pack_proc = subprocess.run(
            [
                sys.executable,
                str(import_script),
                "--pack-animations",
                str(raw_anims_dir),
                "--out-anim-glb",
                str(shared_anim_glb),
            ],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
        print(pack_proc.stdout.strip())
        if pack_proc.returncode != 0:
            sys.stderr.write(pack_proc.stderr)
            raise RuntimeError("Shared animation library packing failed.")
        assert_true(shared_anim_glb.is_file() and shared_anim_glb.stat().st_size > 256, "shared_humanoid_combat.glb missing.")
    finally:
        temp_dir_obj.cleanup()

    assert_true(not tmp_path.exists(), f"Temporary directory was not cleaned up: {tmp_path}")
    print("[VERIFY-OK] Full Blender 5.3 E2E character + animation pipeline verified cleanly (TEMP cleaned, EXIT=0).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
