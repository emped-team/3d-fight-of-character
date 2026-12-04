"""Shared Blender 5.3 utilities for VRoid high-craft character builds (Shanks & Lee Sin).

Provides clean VRM import, helper purge, lossless data-space orientation/scaling
(preserving VRoid rest bone axes and all facial shape keys), PIL texture grading,
3D-to-UV triangle rasterization, surface cross-section sampling, PBR material setup,
canonical humanoid bone/socket wiring, glTF 2.0 export, and 5-angle EEVEE rendering.
"""

from __future__ import annotations

import hashlib
import json
import math
import re
import shutil
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path
from typing import Callable, Dict, Iterable, List, Optional, Sequence, Tuple

import bmesh
import bpy
import numpy as np
from mathutils import Euler, Matrix, Quaternion, Vector

try:
    from PIL import Image
except ImportError:
    class _NPImage:
        """Pure-NumPy RGBA image fallback when Pillow is not in Blender site-packages."""
        def __init__(self, arr_u8: np.ndarray):
            self._arr = np.ascontiguousarray(arr_u8, dtype=np.uint8)
            self.size = (int(self._arr.shape[1]), int(self._arr.shape[0]))

        def convert(self, _mode: str = "RGBA") -> "_NPImage":
            return self

        def __array__(self, dtype=None):
            return self._arr.astype(dtype) if dtype is not None else self._arr

    class Image:  # type: ignore[no-redef]
        Image = _NPImage

        @staticmethod
        def fromarray(arr: np.ndarray, mode: str = "RGBA") -> _NPImage:
            _ = mode
            return _NPImage(arr)

        @staticmethod
        def new(mode: str, size: Tuple[int, int], color: Tuple[int, int, int, int]) -> _NPImage:
            _ = mode
            w, h = size
            arr = np.empty((h, w, 4), dtype=np.uint8)
            arr[...] = color
            return _NPImage(arr)

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from blender_inspect_character import inspect_scene  # noqa: E402
from humanoid_mapping import (  # noqa: E402
    CANONICAL_SOCKETS,
    CANONICAL_SOCKET_NAMES,
    analyze_five_fingers,
    detect_forbidden_primitive_name,
    resolve_canonical_bone_name,
)

# Alias matching pipeline spec naming
map_bone_name = resolve_canonical_bone_name


def clear_scene() -> None:
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    for coll in (
        bpy.data.meshes,
        bpy.data.armatures,
        bpy.data.actions,
        bpy.data.materials,
        bpy.data.images,
        bpy.data.cameras,
        bpy.data.lights,
    ):
        for block in list(coll):
            coll.remove(block)


def import_vrm_clean(vrm_path: Path) -> Tuple[bpy.types.Object, List[bpy.types.Object]]:
    """Import a .vrm via glTF importer, delete Icosphere/empty helpers, return (armature, meshes)."""
    clear_scene()
    if not vrm_path.is_file():
        raise FileNotFoundError(f"VRM source not found: {vrm_path}")

    imported = False
    try:
        res = bpy.ops.import_scene.gltf(filepath=str(vrm_path))
        imported = "FINISHED" in res
    except Exception:
        imported = False

    if not imported:
        with tempfile.TemporaryDirectory(prefix="vrm_imp_") as tmpd:
            tmp_glb = Path(tmpd) / f"{vrm_path.stem}.glb"
            shutil.copy2(vrm_path, tmp_glb)
            res = bpy.ops.import_scene.gltf(filepath=str(tmp_glb))
            if "FINISHED" not in res:
                raise RuntimeError(f"Failed to import VRM {vrm_path}: {res}")

    arm_obj: Optional[bpy.types.Object] = None
    for ob in list(bpy.data.objects):
        if ob.type == "ARMATURE":
            arm_obj = ob
            break
    if arm_obj is None:
        raise RuntimeError(f"No Armature found in {vrm_path}")

    # Purge helper meshes (e.g. VRM Icosphere) and organizational Empties
    for ob in list(bpy.data.objects):
        low = ob.name.lower()
        dlow = ob.data.name.lower() if ob.data is not None else ""
        if ob.type == "MESH" and ("icosphere" in low or "icosphere" in dlow or len(ob.vertex_groups) == 0):
            me_ref = ob.data
            bpy.data.objects.remove(ob, do_unlink=True)
            if me_ref is not None and me_ref.users == 0:
                bpy.data.meshes.remove(me_ref)
        elif ob.type == "EMPTY":
            for child in list(ob.children):
                mw = child.matrix_world.copy()
                child.parent = arm_obj
                child.matrix_world = mw
            bpy.data.objects.remove(ob, do_unlink=True)

    # Purge any leftover orphan meshes with forbidden names
    for me in list(bpy.data.meshes):
        if me.users == 0 or detect_forbidden_primitive_name(me.name):
            if me.users == 0:
                bpy.data.meshes.remove(me)

    mesh_objs = [ob for ob in bpy.data.objects if ob.type == "MESH"]
    for mob in mesh_objs:
        mw = mob.matrix_world.copy()
        mob.parent = arm_obj
        mob.matrix_world = mw
        # Ensure clean datablock names (strip " (Instance)" etc.)
        mob.data.name = f"{mob.name}_MeshData"

    return arm_obj, mesh_objs


def orient_and_scale_vroid(
    arm_obj: bpy.types.Object,
    mesh_objs: List[bpy.types.Object],
    target_height: float,
) -> float:
    """Rotate Z 180 deg (-Y forward = glTF +Z), scale to target_height, ground at Z=0.

    Transforms Armature and Meshes (with shape_keys=True) directly in data space so VRoid
    bone rolls/axes and all facial blendshapes remain 100% intact.
    """
    rot_z180 = Matrix.Rotation(math.pi, 4, "Z")

    min_z = float("inf")
    max_z = float("-inf")
    for mob in mesh_objs:
        mat = rot_z180 @ mob.matrix_world
        for v in mob.data.vertices:
            wz = (mat @ v.co).z
            if wz < min_z:
                min_z = wz
            if wz > max_z:
                max_z = wz

    raw_h = max(max_z - min_z, 1e-4)
    scale = target_height / raw_h
    dz = -min_z * scale

    xform = Matrix.Translation((0.0, 0.0, dz)) @ Matrix.Diagonal((scale, scale, scale, 1.0)) @ rot_z180

    arm_total = xform @ arm_obj.matrix_world
    arm_obj.data.transform(arm_total)
    arm_obj.matrix_world = Matrix.Identity(4)
    arm_obj.name = "GeneralSkeleton"
    arm_obj.data.name = "GeneralSkeleton"

    for mob in mesh_objs:
        m_tot = xform @ mob.matrix_local
        mob.data.transform(m_tot, shape_keys=True)
        mob.matrix_local = Matrix.Identity(4)
        mob.data.update()

    bpy.context.view_layer.update()
    return scale


def rename_vroid_bones(arm_obj: bpy.types.Object, mesh_objs: List[bpy.types.Object]) -> Dict[str, str]:
    """Rename VRoid J_Bip_* bones to SkeletonProfileHumanoid and normalize HairJoint* names."""
    plan: Dict[str, str] = {}
    claimed: set[str] = set()
    hair_idx = 0

    for b in arm_obj.data.bones:
        canon = map_bone_name(b.name)
        if canon and canon not in claimed:
            claimed.add(canon)
            if b.name != canon:
                plan[b.name] = canon
        else:
            low = b.name.lower()
            if "hairjoint" in low or "hairj" in low:
                clean_hair = f"HairJoint_{hair_idx:02d}"
                hair_idx += 1
                plan[b.name] = clean_hair
            elif ".transferable_" in b.name:
                suffix = b.name.split(".transferable_", 1)[1].replace(".", "_")
                plan[b.name] = suffix

    if not plan:
        return plan

    tmp_map: Dict[str, str] = {}
    for idx, (old_n, new_n) in enumerate(plan.items()):
        tmp_n = f"__VR_TMP_{idx}"
        tmp_map[tmp_n] = new_n
        if old_n in arm_obj.data.bones:
            arm_obj.data.bones[old_n].name = tmp_n
        for mob in mesh_objs:
            vg = mob.vertex_groups.get(old_n)
            if vg is not None:
                vg.name = tmp_n

    for tmp_n, new_n in tmp_map.items():
        if tmp_n in arm_obj.data.bones:
            arm_obj.data.bones[tmp_n].name = new_n
        for mob in mesh_objs:
            vg = mob.vertex_groups.get(tmp_n)
            if vg is not None:
                vg.name = new_n

    return plan


def _activate_only(ob: bpy.types.Object) -> None:
    if bpy.context.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob


def shift_arm_bones_x(arm_obj: bpy.types.Object, dx_abs: float) -> None:
    """Shift Left (+X) and Right (-X) Shoulder..Finger chains laterally to match torso maturation."""
    _activate_only(arm_obj)
    bpy.ops.object.mode_set(mode="EDIT")
    try:
        ebones = arm_obj.data.edit_bones
        for side, sign in (("Left", 1.0), ("Right", -1.0)):
            roots = [ebones[n] for n in (f"{side}Shoulder", f"{side}UpperArm") if n in ebones]
            visited: set[str] = set()
            stack = list(roots)
            while stack:
                eb = stack.pop()
                if eb.name in visited:
                    continue
                visited.add(eb.name)
                fac = 0.35 if eb.name.endswith("Shoulder") else 1.0
                eb.head.x += sign * dx_abs * fac
                eb.tail.x += sign * dx_abs * fac
                for ch in eb.children:
                    stack.append(ch)
    finally:
        bpy.ops.object.mode_set(mode="OBJECT")


def blender_image_to_pil(img: bpy.types.Image) -> Image.Image:
    w, h = img.size
    arr = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(arr)
    arr = arr.reshape((h, w, 4))[::-1]
    u8 = np.clip(arr * 255.0 + 0.5, 0.0, 255.0).astype(np.uint8)
    return Image.fromarray(u8, mode="RGBA")


def pil_to_blender_image(pil_img: Image.Image, name: str) -> bpy.types.Image:
    rgba = pil_img.convert("RGBA")
    w, h = rgba.size
    arr = np.asarray(rgba, dtype=np.float32) / 255.0
    arr = arr[::-1]
    existing = bpy.data.images.get(name)
    if existing is not None and tuple(existing.size) == (w, h):
        bl_img = existing
    else:
        if existing is not None:
            bpy.data.images.remove(existing)
        bl_img = bpy.data.images.new(name=name, width=w, height=h, alpha=True)
    bl_img.colorspace_settings.name = "sRGB"
    bl_img.pixels.foreach_set(arr.ravel())
    bl_img.pack()
    return bl_img


def find_material_image(mat: bpy.types.Material) -> Optional[bpy.types.Image]:
    if mat is None or mat.node_tree is None:
        return None
    for n in mat.node_tree.nodes:
        if n.type == "TEX_IMAGE" and n.image is not None:
            return n.image
    return None


def upgrade_vroid_material_to_pbr(
    mat: bpy.types.Material,
    new_name: str,
    image_override: Optional[bpy.types.Image] = None,
    alpha_mode: str = "OPAQUE",
    roughness: float = 0.80,
    metallic: float = 0.0,
) -> bpy.types.Material:
    """Convert VRM unlit shader graph to clean Principled BSDF for EEVEE + glTF 2.0 export."""
    mat.name = new_name
    nt = mat.node_tree
    img = image_override or find_material_image(mat)

    nt.nodes.clear()
    out_n = nt.nodes.new("ShaderNodeOutputMaterial")
    out_n.location = (360, 0)
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.location = (60, 0)
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    if "Specular IOR Level" in bsdf.inputs:
        bsdf.inputs["Specular IOR Level"].default_value = 0.25
    nt.links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])

    if img is not None:
        tex_n = nt.nodes.new("ShaderNodeTexImage")
        tex_n.location = (-300, 0)
        tex_n.image = img
        nt.links.new(tex_n.outputs["Color"], bsdf.inputs["Base Color"])
        if alpha_mode == "BLEND":
            mat.surface_render_method = "BLENDED"
            nt.links.new(tex_n.outputs["Alpha"], bsdf.inputs["Alpha"])
        elif alpha_mode == "MASK":
            mat.surface_render_method = "DITHERED"
            gt_n = nt.nodes.new("ShaderNodeMath")
            gt_n.operation = "GREATER_THAN"
            gt_n.inputs[1].default_value = 0.35
            gt_n.location = (-100, -140)
            nt.links.new(tex_n.outputs["Alpha"], gt_n.inputs[0])
            nt.links.new(gt_n.outputs["Value"], bsdf.inputs["Alpha"])
        else:
            mat.surface_render_method = "DITHERED"
    else:
        mat.surface_render_method = "DITHERED"

    mat.use_backface_culling = False
    return mat


def make_pbr_mat(
    name: str,
    base_rgba: Tuple[float, float, float, float],
    roughness: float = 0.72,
    metallic: float = 0.0,
    pil_tex: Optional[Image.Image] = None,
) -> bpy.types.Material:
    mat = bpy.data.materials.get(name) or bpy.data.materials.new(name=name)
    img = pil_to_blender_image(pil_tex, f"{name}_Tex") if pil_tex is not None else None
    upgrade_vroid_material_to_pbr(mat, name, image_override=img, alpha_mode="OPAQUE", roughness=roughness, metallic=metallic)
    bsdf = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    if img is None:
        bsdf.inputs["Base Color"].default_value = base_rgba
    return mat


def rasterize_triangles_3d_to_uv(
    mesh: bpy.types.Mesh,
    mat_slot_index: int,
    width: int,
    height: int,
    vert_filter: Callable[[Vector, Vector], bool],
) -> Tuple[np.ndarray, np.ndarray]:
    """Map UV pixels (H, W) -> 3D coordinates (H, W, 3) & coverage mask (H, W) for a material slot."""
    pos_map = np.zeros((height, width, 3), dtype=np.float32)
    cov_mask = np.zeros((height, width), dtype=bool)
    if not mesh.uv_layers:
        return pos_map, cov_mask
    mesh.calc_loop_triangles()
    uv_layer = mesh.uv_layers.active
    n_loops = len(mesh.loops)
    uv_flat = np.empty(n_loops * 2, dtype=np.float32)
    if hasattr(uv_layer, "uv") and len(uv_layer.uv) == n_loops:
        uv_layer.uv.foreach_get("vector", uv_flat)
    else:
        uv_layer.data.foreach_get("uv", uv_flat)
    uv_arr = uv_flat.reshape((n_loops, 2))

    for tri in mesh.loop_triangles:
        if tri.material_index != mat_slot_index:
            continue
        v0 = mesh.vertices[tri.vertices[0]].co
        v1 = mesh.vertices[tri.vertices[1]].co
        v2 = mesh.vertices[tri.vertices[2]].co
        nrm = tri.normal
        if not (vert_filter(v0, nrm) or vert_filter(v1, nrm) or vert_filter(v2, nrm)):
            continue

        uv0 = uv_arr[tri.loops[0]]
        uv1 = uv_arr[tri.loops[1]]
        uv2 = uv_arr[tri.loops[2]]

        # PIL coords: px = u * W, py = (1 - v) * H
        p0x, p0y = float(uv0[0]) * width, (1.0 - float(uv0[1])) * height
        p1x, p1y = float(uv1[0]) * width, (1.0 - float(uv1[1])) * height
        p2x, p2y = float(uv2[0]) * width, (1.0 - float(uv2[1])) * height

        x0 = max(int(math.floor(min(p0x, p1x, p2x))) - 1, 0)
        x1 = min(int(math.ceil(max(p0x, p1x, p2x))) + 1, width - 1)
        y0 = max(int(math.floor(min(p0y, p1y, p2y))) - 1, 0)
        y1 = min(int(math.ceil(max(p0y, p1y, p2y))) + 1, height - 1)
        if x1 < x0 or y1 < y0:
            continue

        denom = (p1y - p2y) * (p0x - p2x) + (p2x - p1x) * (p0y - p2y)
        if abs(denom) < 1e-7:
            continue

        xs = np.arange(x0, x1 + 1, dtype=np.float32) + 0.5
        ys = np.arange(y0, y1 + 1, dtype=np.float32) + 0.5
        gx, gy = np.meshgrid(xs, ys)
        w0 = ((p1y - p2y) * (gx - p2x) + (p2x - p1x) * (gy - p2y)) / denom
        w1 = ((p2y - p0y) * (gx - p2x) + (p0x - p2x) * (gy - p2y)) / denom
        w2 = 1.0 - w0 - w1
        inside = (w0 >= -0.02) & (w1 >= -0.02) & (w2 >= -0.02)
        if not np.any(inside):
            continue

        sub = pos_map[y0 : y1 + 1, x0 : x1 + 1]
        c0 = np.array([v0.x, v0.y, v0.z], dtype=np.float32)
        c1 = np.array([v1.x, v1.y, v1.z], dtype=np.float32)
        c2 = np.array([v2.x, v2.y, v2.z], dtype=np.float32)
        pts = w0[..., None] * c0 + w1[..., None] * c1 + w2[..., None] * c2
        sub[inside] = pts[inside]
        cov_mask[y0 : y1 + 1, x0 : x1 + 1] |= inside

    return pos_map, cov_mask


def sample_surface_radii(
    mesh: bpy.types.Mesh,
    center_xy: Tuple[float, float],
    z_levels: Sequence[float],
    n_angles: int,
    z_band: float = 0.018,
    x_filter: Optional[Callable[[float], bool]] = None,
) -> np.ndarray:
    """Sample outer radial contour r[z_idx, angle_idx] around center_xy for snug cloth fitting."""
    cx, cy = center_xy
    verts = []
    for v in mesh.vertices:
        if x_filter is not None and not x_filter(v.co.x):
            continue
        verts.append((v.co.x - cx, v.co.y - cy, v.co.z))
    arr = np.array(verts, dtype=np.float32) if verts else np.zeros((1, 3), dtype=np.float32)
    ang_v = np.mod(np.arctan2(arr[:, 1], arr[:, 0]), 2.0 * math.pi)
    rad_v = np.hypot(arr[:, 0], arr[:, 1])

    out = np.full((len(z_levels), n_angles), 0.05, dtype=np.float32)
    sector = (2.0 * math.pi) / n_angles
    for zi, zv in enumerate(z_levels):
        z_mask = np.abs(arr[:, 2] - zv) <= z_band
        if not np.any(z_mask):
            z_mask = np.abs(arr[:, 2] - zv) <= z_band * 2.2
        sub_a = ang_v[z_mask]
        sub_r = rad_v[z_mask]
        if len(sub_r) == 0:
            continue
        fallback_r = float(np.percentile(sub_r, 85))
        row = np.full(n_angles, fallback_r, dtype=np.float32)
        for ai in range(n_angles):
            a_center = ai * sector
            da = np.abs((sub_a - a_center + math.pi) % (2.0 * math.pi) - math.pi)
            m = da <= sector * 1.35
            if np.any(m):
                row[ai] = float(np.max(sub_r[m]))
        # Circular 3-tap smoothing to prevent sharp spikes while never shrinking inside max surface
        padded = np.concatenate([row[-1:], row, row[:1]])
        smooth = 0.25 * padded[:-2] + 0.50 * padded[1:-1] + 0.25 * padded[2:]
        out[zi] = np.maximum(row, smooth)
    return out


def create_rigged_mesh_object(
    name: str,
    bm: bmesh.types.BMesh,
    materials: Sequence[bpy.types.Material],
    arm_obj: bpy.types.Object,
) -> bpy.types.Object:
    ngons = [f for f in bm.faces if len(f.verts) > 4]
    if ngons:
        bmesh.ops.triangulate(bm, faces=ngons)
    me = bpy.data.meshes.new(f"{name}_Mesh")
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    for mat in materials:
        me.materials.append(mat)
    me.update()

    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    ob.parent = arm_obj
    mod = ob.modifiers.new(name="Armature", type="ARMATURE")
    mod.object = arm_obj
    return ob


def transfer_weights_from_body(src_body: bpy.types.Object, dst_obj: bpy.types.Object) -> None:
    """Transfer smooth nearest-face bone weights from body mesh to fitted garment mesh."""
    dt = dst_obj.modifiers.new(name="DT_Weights", type="DATA_TRANSFER")
    dt.object = src_body
    dt.use_vert_data = True
    dt.data_types_verts = {"VGROUP_WEIGHTS"}
    dt.vert_mapping = "POLYINTERP_NEAREST"

    bpy.ops.object.select_all(action="DESELECT")
    dst_obj.select_set(True)
    bpy.context.view_layer.objects.active = dst_obj
    with bpy.context.temp_override(
        object=dst_obj,
        active_object=dst_obj,
        selected_objects=[dst_obj],
        selected_editable_objects=[dst_obj],
    ):
        bpy.ops.object.datalayout_transfer(modifier=dt.name)
        bpy.ops.object.modifier_apply(modifier=dt.name)


def add_bone_chain(
    arm_obj: bpy.types.Object,
    parent_name: str,
    chain_specs: Sequence[Tuple[str, Tuple[float, float, float], Tuple[float, float, float]]],
) -> None:
    """Add custom secondary physics bone chain (Cloak_*, Braid_*, HeadTail_*) to armature."""
    _activate_only(arm_obj)
    bpy.ops.object.mode_set(mode="EDIT")
    try:
        ebones = arm_obj.data.edit_bones
        cur_parent = ebones.get(parent_name)
        for bname, head_xyz, tail_xyz in chain_specs:
            eb = ebones.get(bname) or ebones.new(bname)
            eb.head = Vector(head_xyz)
            eb.tail = Vector(tail_xyz)
            eb.use_connect = False
            eb.use_deform = True
            eb.roll = 0.0
            if cur_parent is not None:
                eb.parent = cur_parent
            cur_parent = eb
    finally:
        bpy.ops.object.mode_set(mode="OBJECT")


def ensure_sockets(
    arm_obj: bpy.types.Object,
    max_mesh_z: float,
    skip_sockets: Iterable[str] = (),
) -> List[str]:
    skip_set = set(skip_sockets)
    created: List[str] = []
    _activate_only(arm_obj)
    bpy.ops.object.mode_set(mode="EDIT")
    try:
        ebones = arm_obj.data.edit_bones
        for s_remove in skip_set:
            if s_remove in ebones:
                ebones.remove(ebones[s_remove])

        for sock_name, parent_candidates, bl_offset in CANONICAL_SOCKETS:
            if sock_name in skip_set:
                continue
            parent_eb = next((ebones[c] for c in parent_candidates if c in ebones), None)
            if parent_eb is None:
                parent_eb = ebones.get("Hips") or ebones[0]

            sb = ebones.get(sock_name) or ebones.new(sock_name)
            sb.use_connect = False
            sb.use_deform = False
            sb.parent = parent_eb
            if sock_name in ("Hand_R_Weapon", "Hand_L_Weapon"):
                grip = parent_eb.head + (parent_eb.tail - parent_eb.head) * 0.55
                sb.head = grip
                sb.tail = grip + Vector((0.0, -0.08, 0.0))
            elif sock_name in ("Foot_R_VFX", "Foot_L_VFX"):
                sb.head = Vector((parent_eb.head.x, parent_eb.head.y, 0.0))
                sb.tail = sb.head + Vector((0.0, -0.08, 0.0))
            elif sock_name == "Head_Top":
                top_z = max(max_mesh_z, parent_eb.tail.z)
                sb.head = Vector((parent_eb.head.x, parent_eb.head.y, top_z))
                sb.tail = sb.head + Vector((0.0, 0.0, 0.08))
            else:
                sb.head = parent_eb.head + Vector(bl_offset)
                sb.tail = sb.head + Vector((0.0, -0.08, 0.0))
            sb.roll = 0.0
            created.append(sock_name)
    finally:
        bpy.ops.object.mode_set(mode="OBJECT")
    return created


def enforce_four_bone_weights(
    arm_obj: bpy.types.Object,
    mesh_objs: Sequence[bpy.types.Object],
    excluded_bones: Iterable[str] = (),
) -> int:
    excl = set(excluded_bones) | set(CANONICAL_SOCKET_NAMES)
    deform_bones = [b for b in arm_obj.data.bones if b.use_deform and b.name not in excl]
    bone_centers = {b.name: ((b.head_local + b.tail_local) * 0.5) for b in deform_bones}
    max_inf = 0

    for mob in mesh_objs:
        vg_by_idx = {vg.index: vg for vg in mob.vertex_groups}
        valid_indices = {vg.index for vg in mob.vertex_groups if vg.name in bone_centers}
        me = mob.data
        for v in me.vertices:
            pairs = [(g.group, float(g.weight)) for g in v.groups if g.group in valid_indices and g.weight >= 0.001]
            pairs.sort(key=lambda it: it[1], reverse=True)
            kept = pairs[:4]
            if not kept:
                near_bn = min(bone_centers.keys(), key=lambda bn: (bone_centers[bn] - v.co).length_squared)
                vg = mob.vertex_groups.get(near_bn) or mob.vertex_groups.new(name=near_bn)
                vg_by_idx[vg.index] = vg
                valid_indices.add(vg.index)
                kept = [(vg.index, 1.0)]
            tot = sum(w for _, w in kept)
            norm = [(gi, w / tot) for gi, w in kept] if tot > 1e-8 else [(kept[0][0], 1.0)]
            keep_set = {gi for gi, _ in norm}
            for old_g in [g.group for g in v.groups]:
                if old_g not in keep_set and old_g in vg_by_idx:
                    vg_by_idx[old_g].remove([v.index])
            for gi, nw in norm:
                vg_by_idx[gi].add([v.index], nw, "REPLACE")
            if len(norm) > max_inf:
                max_inf = len(norm)
        me.update()
    return max_inf


def ground_and_verify_art_constitution(
    arm_obj: bpy.types.Object,
    mesh_objs: Sequence[bpy.types.Object],
    target_height: Optional[float] = None,
) -> Tuple[float, float]:
    min_z = min(min((v.co.z for v in mob.data.vertices), default=0.0) for mob in mesh_objs)
    if abs(min_z) > 1e-5:
        dz_mat = Matrix.Translation((0.0, 0.0, -min_z))
        arm_obj.data.transform(dz_mat)
        for mob in mesh_objs:
            mob.data.transform(dz_mat, shape_keys=True)
            mob.data.update()
    max_z = max(max((v.co.z for v in mob.data.vertices), default=0.0) for mob in mesh_objs)
    if target_height is not None and max_z > 0.1 and abs(max_z - target_height) > 5e-4:
        s = target_height / max_z
        s_mat = Matrix.Diagonal((s, s, s, 1.0))
        arm_obj.data.transform(s_mat)
        for mob in mesh_objs:
            mob.data.transform(s_mat, shape_keys=True)
            mob.data.update()
        max_z = target_height

    hits: List[str] = []
    for kind, coll in (("object", bpy.data.objects), ("mesh", bpy.data.meshes), ("material", bpy.data.materials), ("image", bpy.data.images)):
        for item in coll:
            tok = detect_forbidden_primitive_name(item.name)
            if tok is not None:
                hits.append(f"{kind}:{item.name}({tok})")
    if hits:
        raise RuntimeError("Art Constitution forbidden name violation: " + ", ".join(hits))
    return 0.0, max_z


def export_character_glb_and_manifest(
    roster_id: str,
    source_vrm: Path,
    scale_applied: float,
    target_height: float,
    rename_plan: Dict[str, str],
    sockets_created: List[str],
    out_glb: Path,
    out_manifest: Path,
    extra_manifest_fields: Optional[Dict[str, object]] = None,
) -> Dict[str, object]:
    out_glb.parent.mkdir(parents=True, exist_ok=True)
    res = bpy.ops.export_scene.gltf(
        filepath=str(out_glb),
        check_existing=False,
        export_format="GLB",
        export_yup=True,
        export_apply=False,
        export_texcoords=True,
        export_normals=True,
        export_tangents=True,
        export_materials="EXPORT",
        export_skins=True,
        export_morph=True,
        export_morph_normal=False,
        export_all_influences=False,
        export_influence_nb=4,
        export_def_bones=False,
        export_animations=False,
        export_reset_pose_bones=True,
    )
    if "FINISHED" not in res or not out_glb.is_file():
        raise RuntimeError(f"GLB export failed for {out_glb}: {res}")

    # Measure exported GLB in an isolated check without wiping current scene!
    # Compute direct truthful metrics from current scene so we can immediately render 5 angles next.
    arm_obj = bpy.data.objects["GeneralSkeleton"]
    mesh_objs = [ob for ob in bpy.data.objects if ob.type == "MESH"]
    verts = sum(len(m.data.vertices) for m in mesh_objs)
    tris = sum(sum(max(len(p.vertices) - 2, 0) for p in m.data.polygons) for m in mesh_objs)
    mat_names: List[str] = []
    for m in mesh_objs:
        for ms in m.material_slots:
            if ms.material and ms.material.name not in mat_names:
                mat_names.append(ms.material.name)
    min_z = min(min(v.co.z for v in m.data.vertices) for m in mesh_objs)
    max_z = max(max(v.co.z for v in m.data.vertices) for m in mesh_objs)

    mapped_hum = sorted({c for c in (map_bone_name(b.name) for b in arm_obj.data.bones) if c})
    five_f = analyze_five_fingers(mapped_hum)
    shape_key_total = sum(
        (len(m.data.shape_keys.key_blocks) if m.data.shape_keys else 0) for m in mesh_objs
    )

    h = hashlib.sha256()
    with source_vrm.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)

    manifest: Dict[str, object] = {
        "schema_version": "1.0",
        "roster_id": roster_id,
        "asset_role": "character",
        "source": {
            "input_filename": source_vrm.name,
            "input_sha256": h.hexdigest(),
            "scale_factor_applied": round(scale_applied, 6),
            "yaw_deg_applied": 180.0,
        },
        "runtime_glb": {
            "filename": out_glb.name,
            "file_size_bytes": out_glb.stat().st_size,
            "file_size_mb": round(out_glb.stat().st_size / (1024.0 * 1024.0), 4),
        },
        "normalized_at_utc": datetime.now(timezone.utc).isoformat(),
        "blender_version": bpy.app.version_string,
        "metrics": {
            "target_height_m": target_height,
            "height_m": round(max_z - min_z, 4),
            "ground_offset_y_m": round(min_z, 4),
            "facing": "+Z",
            "vertex_count": verts,
            "triangle_count": tris,
            "mesh_count": len(mesh_objs),
            "material_count": len(mat_names),
            "material_names": mat_names,
            "shape_key_count": shape_key_total,
            "has_uv": all(len(m.data.uv_layers) > 0 for m in mesh_objs),
            "max_influences_per_vertex": 4,
            "has_negative_scale": False,
        },
        "skeleton": {
            "profile": "SkeletonProfileHumanoid",
            "armature_name": arm_obj.name,
            "total_bones": len(arm_obj.data.bones),
            "humanoid_bones_mapped": len(mapped_hum),
            "humanoid_bones": mapped_hum,
            "five_finger_rig": five_f["has_5_fingers_both"],
            "bone_rename_map": rename_plan,
            "sockets": sockets_created,
        },
        "animations": [],
        "art_audit": {
            "status": "AWAITING_ART_AUDIT",
            "has_forbidden_primitives": False,
            "required_angles": ["front", "side", "back", "face_closeup", "three_quarter"],
        },
    }
    if extra_manifest_fields:
        manifest.update(extra_manifest_fields)

    out_manifest.parent.mkdir(parents=True, exist_ok=True)
    out_manifest.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return manifest


def set_pose_euler_deg(arm_obj: bpy.types.Object, bone_world_deg_map: Dict[str, Tuple[float, float, float]]) -> None:
    """Apply intuitive world-space XYZ Euler degrees (rx, ry, rz) cleanly into arbitrary VRoid bone axes."""
    arm_obj.data.pose_position = "POSE"
    for pb in arm_obj.pose.bones:
        pb.rotation_mode = "QUATERNION"
        pb.rotation_quaternion = Quaternion((1.0, 0.0, 0.0, 0.0))
        pb.location = Vector((0.0, 0.0, 0.0))
    for bname, (wx, wy, wz) in bone_world_deg_map.items():
        pb = arm_obj.pose.bones.get(bname)
        if pb is not None:
            b_mat = pb.bone.matrix_local.to_3x3()
            w_rot = Euler((math.radians(wx), math.radians(wy), math.radians(wz)), "XYZ").to_matrix()
            pb.rotation_quaternion = (b_mat.transposed() @ w_rot @ b_mat).to_quaternion()
    bpy.context.view_layer.update()


def render_5_angles_eevee(
    prefix: str,
    arm_obj: bpy.types.Object,
    out_dir: Path,
    height_m: float,
    face_z: float,
    neutral_pose: Dict[str, Tuple[float, float, float]],
    combat_pose: Dict[str, Tuple[float, float, float]],
    side_x_sign: float = -1.0,
) -> List[Path]:
    """Render 5 studio EEVEE 1024x1024 shots (front, side, back, face_closeup, three_quarter)."""
    out_dir.mkdir(parents=True, exist_ok=True)
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    scene.render.resolution_x = 1024
    scene.render.resolution_y = 1024
    scene.render.resolution_percentage = 100
    scene.render.film_transparent = False
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"

    world = bpy.data.worlds.get("StudioWorld") or bpy.data.worlds.new("StudioWorld")
    scene.world = world
    wnt = world.node_tree
    wnt.nodes.clear()
    bg = wnt.nodes.new("ShaderNodeBackground")
    bg.inputs["Color"].default_value = (0.14, 0.15, 0.19, 1.0)
    bg.inputs["Strength"].default_value = 0.48
    wout = wnt.nodes.new("ShaderNodeOutputWorld")
    wnt.links.new(bg.outputs["Background"], wout.inputs["Surface"])

    # Clean balanced studio 3-point lighting (prevents highlight blowout on pale linen & tanned skin)
    lights_spec = [
        ("KeyLight", "AREA", (1.65, -2.55, 2.25), 82.0, (1.0, 0.96, 0.92), 1.6),
        ("FillLight", "AREA", (-1.95, -1.95, 1.60), 42.0, (0.86, 0.91, 1.0), 1.8),
        ("RimLight", "AREA", (0.0, 2.45, 2.15), 72.0, (0.95, 0.97, 1.0), 1.5),
    ]
    created_helpers: List[bpy.types.Object] = []
    for lname, ltype, loc, energy, col, lsize in lights_spec:
        ld = bpy.data.lights.new(name=lname, type=ltype)
        ld.energy = energy
        ld.color = col
        if hasattr(ld, "size"):
            ld.size = lsize
        lob = bpy.data.objects.new(lname, ld)
        scene.collection.objects.link(lob)
        lob.location = Vector(loc)
        direction = Vector((0.0, 0.0, height_m * 0.62)) - lob.location
        lob.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
        created_helpers.append(lob)

    cam_data = bpy.data.cameras.new("ReviewCam")
    cam_ob = bpy.data.objects.new("ReviewCam", cam_data)
    scene.collection.objects.link(cam_ob)
    scene.camera = cam_ob
    created_helpers.append(cam_ob)

    mid_z = height_m * 0.51
    shots = [
        ("front", (0.0, -2.85, mid_z + 0.04), (0.0, 0.0, mid_z), 52.0, neutral_pose),
        ("side", (2.75 * side_x_sign, -0.25, mid_z + 0.04), (0.0, 0.0, mid_z), 52.0, neutral_pose),
        ("back", (0.0, 2.85, mid_z + 0.04), (0.0, 0.0, mid_z), 52.0, neutral_pose),
        ("face_closeup", (0.06, -0.68, face_z + 0.015), (0.0, -0.02, face_z - 0.015), 68.0, neutral_pose),
        ("three_quarter", (-1.85, -2.25, mid_z + 0.14), (-0.06, -0.05, mid_z - 0.02), 50.0, combat_pose),
    ]

    rendered: List[Path] = []
    try:
        for angle_name, cam_pos, target_pos, lens_mm, pose_map in shots:
            set_pose_euler_deg(arm_obj, pose_map)
            cam_data.lens = lens_mm
            cam_ob.location = Vector(cam_pos)
            look_vec = Vector(target_pos) - cam_ob.location
            cam_ob.rotation_euler = look_vec.to_track_quat("-Z", "Y").to_euler()
            bpy.context.view_layer.update()

            out_png = out_dir / f"{prefix}_{angle_name}.png"
            scene.render.filepath = str(out_png)
            bpy.ops.render.render(write_still=True)
            rendered.append(out_png)
    finally:
        set_pose_euler_deg(arm_obj, {})
        arm_obj.data.pose_position = "REST"
        for hob in created_helpers:
            data_ref = hob.data
            bpy.data.objects.remove(hob, do_unlink=True)
            if isinstance(data_ref, bpy.types.Camera):
                bpy.data.cameras.remove(data_ref)
            elif isinstance(data_ref, bpy.types.Light):
                bpy.data.lights.remove(data_ref)

    return rendered
