"""Shared Godot 4.7 SkeletonProfileHumanoid mapping, sockets, and art-audit checks."""

from __future__ import annotations

import re
from typing import Dict, List, Optional, Tuple

GODOT_HUMANOID_BONES: Tuple[str, ...] = (
    "Root",
    "Hips",
    "Spine",
    "Chest",
    "UpperChest",
    "Neck",
    "Head",
    "LeftEye",
    "RightEye",
    "Jaw",
    "LeftShoulder",
    "LeftUpperArm",
    "LeftLowerArm",
    "LeftHand",
    "LeftThumbMetacarpal",
    "LeftThumbProximal",
    "LeftThumbDistal",
    "LeftIndexProximal",
    "LeftIndexIntermediate",
    "LeftIndexDistal",
    "LeftMiddleProximal",
    "LeftMiddleIntermediate",
    "LeftMiddleDistal",
    "LeftRingProximal",
    "LeftRingIntermediate",
    "LeftRingDistal",
    "LeftLittleProximal",
    "LeftLittleIntermediate",
    "LeftLittleDistal",
    "RightShoulder",
    "RightUpperArm",
    "RightLowerArm",
    "RightHand",
    "RightThumbMetacarpal",
    "RightThumbProximal",
    "RightThumbDistal",
    "RightIndexProximal",
    "RightIndexIntermediate",
    "RightIndexDistal",
    "RightMiddleProximal",
    "RightMiddleIntermediate",
    "RightMiddleDistal",
    "RightRingProximal",
    "RightRingIntermediate",
    "RightRingDistal",
    "RightLittleProximal",
    "RightLittleIntermediate",
    "RightLittleDistal",
    "LeftUpperLeg",
    "LeftLowerLeg",
    "LeftFoot",
    "LeftToes",
    "RightUpperLeg",
    "RightLowerLeg",
    "RightFoot",
    "RightToes",
)

CORE_HUMANOID_BONES: Tuple[str, ...] = (
    "Hips",
    "Spine",
    "Chest",
    "Neck",
    "Head",
    "LeftUpperArm",
    "LeftLowerArm",
    "LeftHand",
    "RightUpperArm",
    "RightLowerArm",
    "RightHand",
    "LeftUpperLeg",
    "LeftLowerLeg",
    "LeftFoot",
    "RightUpperLeg",
    "RightLowerLeg",
    "RightFoot",
)

FINGER_FAMILIES: Tuple[str, ...] = ("Thumb", "Index", "Middle", "Ring", "Little")

# Canonical sockets: (socket_name, preferred_parent_bones, blender_local_offset_xyz)
# Note: In Blender Z-up/-Y-forward, export_yup=True maps (x, y, z)_bl -> (x, z, -y)_gltf.
CANONICAL_SOCKETS: Tuple[Tuple[str, Tuple[str, ...], Tuple[float, float, float]], ...] = (
    ("Hand_R_Weapon", ("RightHand",), (0.0, -0.06, 0.0)),
    ("Hand_L_Weapon", ("LeftHand",), (0.0, -0.06, 0.0)),
    ("Back_Weapon", ("UpperChest", "Chest", "Spine"), (0.0, 0.14, 0.05)),
    ("Foot_R_VFX", ("RightFoot",), (0.0, -0.04, 0.0)),
    ("Foot_L_VFX", ("LeftFoot",), (0.0, -0.04, 0.0)),
    ("Chest_VFX", ("Chest", "UpperChest", "Spine"), (0.0, -0.08, 0.04)),
    ("Head_Top", ("Head", "Neck"), (0.0, 0.0, 0.18)),
)

CANONICAL_SOCKET_NAMES: Tuple[str, ...] = tuple(s[0] for s in CANONICAL_SOCKETS)

_CANONICAL_LOWER: Dict[str, str] = {b.lower(): b for b in GODOT_HUMANOID_BONES}

_PREFIX_RE = re.compile(
    r"^(?:mixamorig\d*[:_]|armature\||valvebiped\.bip01_|bip001[\s_]|bip01[\s_]|def[-_]|org[-_])+",
    re.IGNORECASE,
)

# Exact lowercase lookup after prefix strip & separator cleanup
_EXACT_SYNONYMS: Dict[str, str] = {
    "root": "Root",
    "hips": "Hips",
    "pelvis": "Hips",
    "c_hips": "Hips",
    "j_bip_c_hips": "Hips",
    "spine": "Spine",
    "spine01": "Spine",
    "spine_01": "Spine",
    "spine.01": "Spine",
    "spine.001": "Spine",
    "spine_001": "Spine",
    "def-spine.001": "Spine",
    "def_spine.001": "Spine",
    "j_bip_c_spine": "Spine",
    "spine1": "Chest",
    "spine02": "Chest",
    "spine_02": "Chest",
    "spine.02": "Chest",
    "spine.002": "Chest",
    "spine_002": "Chest",
    "def-spine.002": "Chest",
    "def_spine.002": "Chest",
    "chest": "Chest",
    "j_bip_c_chest": "Chest",
    "spine2": "UpperChest",
    "spine03": "UpperChest",
    "spine_03": "UpperChest",
    "spine.03": "UpperChest",
    "spine.003": "UpperChest",
    "spine_003": "UpperChest",
    "def-spine.003": "UpperChest",
    "def_spine.003": "UpperChest",
    "upperchest": "UpperChest",
    "upper_chest": "UpperChest",
    "j_bip_c_upperchest": "UpperChest",
    "neck": "Neck",
    "neck_01": "Neck",
    "neck.001": "Neck",
    "j_bip_c_neck": "Neck",
    "head": "Head",
    "j_bip_c_head": "Head",
    "jaw": "Jaw",
    "j_bip_c_jaw": "Jaw",
}


def _build_sided_synonyms() -> Dict[str, str]:
    table = dict(_EXACT_SYNONYMS)
    sides = (
        ("Left", ("left", "l")),
        ("Right", ("right", "r")),
    )
    limb_stems = {
        "Shoulder": ("shoulder", "clavicle", "collar"),
        "UpperArm": ("upperarm", "upper_arm", "arm", "uparm"),
        "LowerArm": ("lowerarm", "lower_arm", "forearm", "fore_arm"),
        "Hand": ("hand", "wrist"),
        "UpperLeg": ("upperleg", "upper_leg", "upleg", "thigh"),
        "LowerLeg": ("lowerleg", "lower_leg", "leg", "calf", "shin", "knee"),
        "Foot": ("foot", "ankle"),
        "Toes": ("toes", "toebase", "toe_base", "toe", "ball"),
        "Eye": ("eye", "faceeye"),
    }
    finger_stems = {
        "Thumb": (
            ("Metacarpal", ("1", "01", "metacarpal", "meta")),
            ("Proximal", ("2", "02", "proximal", "prox")),
            ("Distal", ("3", "03", "distal", "dist")),
        ),
        "Index": (
            ("Proximal", ("1", "01", "proximal", "prox")),
            ("Intermediate", ("2", "02", "intermediate", "inter", "middle")),
            ("Distal", ("3", "03", "distal", "dist")),
        ),
        "Middle": (
            ("Proximal", ("1", "01", "proximal", "prox")),
            ("Intermediate", ("2", "02", "intermediate", "inter", "middle")),
            ("Distal", ("3", "03", "distal", "dist")),
        ),
        "Ring": (
            ("Proximal", ("1", "01", "proximal", "prox")),
            ("Intermediate", ("2", "02", "intermediate", "inter", "middle")),
            ("Distal", ("3", "03", "distal", "dist")),
        ),
        "Little": (
            ("Proximal", ("1", "01", "proximal", "prox")),
            ("Intermediate", ("2", "02", "intermediate", "inter", "middle")),
            ("Distal", ("3", "03", "distal", "dist")),
        ),
    }
    finger_aliases = {
        "Thumb": ("thumb", "handthumb"),
        "Index": ("index", "handindex", "f_index"),
        "Middle": ("middle", "handmiddle", "mid", "f_middle"),
        "Ring": ("ring", "handring", "f_ring"),
        "Little": ("little", "pinky", "handpinky", "handlittle", "f_pinky"),
    }

    for side_canon, side_tokens in sides:
        vroid_s = "l" if side_canon == "Left" else "r"
        table[f"j_adj_{vroid_s}_faceeye"] = f"{side_canon}Eye"
        table[f"j_bip_{vroid_s}_eye"] = f"{side_canon}Eye"
        table[f"j_bip_{vroid_s}_shoulder"] = f"{side_canon}Shoulder"
        table[f"j_bip_{vroid_s}_upperarm"] = f"{side_canon}UpperArm"
        table[f"j_bip_{vroid_s}_lowerarm"] = f"{side_canon}LowerArm"
        table[f"j_bip_{vroid_s}_hand"] = f"{side_canon}Hand"
        table[f"j_bip_{vroid_s}_upperleg"] = f"{side_canon}UpperLeg"
        table[f"j_bip_{vroid_s}_lowerleg"] = f"{side_canon}LowerLeg"
        table[f"j_bip_{vroid_s}_foot"] = f"{side_canon}Foot"
        table[f"j_bip_{vroid_s}_toebase"] = f"{side_canon}Toes"

        for limb_canon, stems in limb_stems.items():
            target = f"{side_canon}{limb_canon}"
            for st in stems:
                for tok in side_tokens:
                    table[f"{tok}{st}"] = target
                    table[f"{tok}_{st}"] = target
                    table[f"{tok}.{st}"] = target
                    table[f"{st}{tok}" if len(tok) > 1 else f"{st}_{tok}"] = target
                    table[f"{st}_{tok}"] = target
                    table[f"{st}.{tok}"] = target

        for fam_canon, seg_defs in finger_stems.items():
            for seg_canon, seg_tokens in seg_defs:
                target = f"{side_canon}{fam_canon}{seg_canon}"
                # VRoid fingers: J_Bip_L_Thumb1..3
                idx_num = "1" if seg_canon in ("Metacarpal",) or (fam_canon != "Thumb" and seg_canon == "Proximal") else (
                    "2" if (fam_canon == "Thumb" and seg_canon == "Proximal") or seg_canon == "Intermediate" else "3"
                )
                table[f"j_bip_{vroid_s}_{fam_canon.lower()}{idx_num}"] = target
                for falias in finger_aliases[fam_canon]:
                    for st in seg_tokens:
                        for tok in side_tokens:
                            table[f"{tok}{falias}{st}"] = target
                            table[f"{tok}_{falias}{st}"] = target
                            table[f"{tok}_{falias}_{st}"] = target
                            table[f"{falias}{st}.{tok}"] = target
                            table[f"{falias}_{st}.{tok}"] = target
                            table[f"{falias}.{st}.{tok}"] = target
                            table[f"{falias}_{st}_{tok}"] = target
                            table[f"{falias}{st}_{tok}"] = target
    return table


_SYNONYM_MAP: Dict[str, str] = _build_sided_synonyms()


def resolve_canonical_bone_name(raw_name: str) -> Optional[str]:
    """Resolve Mixamo, VRoid, Rigify, UE, or Godot bone names to SkeletonProfileHumanoid."""
    if not raw_name:
        return None
    stripped = raw_name.strip()
    if stripped in CANONICAL_SOCKET_NAMES:
        return None
    low_raw = stripped.lower()
    if low_raw.endswith(("_end", ".end", "nub", "_nub", "twist", "_twist")):
        return None
    # Skip Mixamo finger tip leaf bones (Thumb4, Index4, etc.)
    if re.search(r"(?:thumb|index|middle|ring|pinky|little)0?4$", low_raw):
        return None

    if low_raw in _CANONICAL_LOWER:
        return _CANONICAL_LOWER[low_raw]
    if low_raw in _SYNONYM_MAP:
        return _SYNONYM_MAP[low_raw]

    de_prefixed = _PREFIX_RE.sub("", stripped).strip()
    low = de_prefixed.lower()
    if low in _CANONICAL_LOWER:
        return _CANONICAL_LOWER[low]
    if low in _SYNONYM_MAP:
        return _SYNONYM_MAP[low]

    compact = re.sub(r"[\s\-]+", "_", low)
    if compact in _SYNONYM_MAP:
        return _SYNONYM_MAP[compact]
    return None


def analyze_five_fingers(mapped_canonical_bones: List[str]) -> Dict[str, object]:
    """Verify whether all 5 finger chains exist on both Left and Right hands."""
    present = set(mapped_canonical_bones)
    left_found: Dict[str, List[str]] = {}
    right_found: Dict[str, List[str]] = {}
    for fam in FINGER_FAMILIES:
        l_matches = sorted(b for b in present if b.startswith(f"Left{fam}"))
        r_matches = sorted(b for b in present if b.startswith(f"Right{fam}"))
        if l_matches:
            left_found[fam.lower()] = l_matches
        if r_matches:
            right_found[fam.lower()] = r_matches

    has_left = len(left_found) == 5
    has_right = len(right_found) == 5
    return {
        "has_5_fingers_left": has_left,
        "has_5_fingers_right": has_right,
        "has_5_fingers_both": has_left and has_right,
        "left_finger_count": len(left_found),
        "right_finger_count": len(right_found),
        "finger_bones_left": left_found,
        "finger_bones_right": right_found,
    }


_FORBIDDEN_WORDS = {"sphere", "uvsphere", "icosphere", "cylinder", "cone", "imagedraw"}
_FORBIDDEN_SUBSTRINGS = ("pil_face", "primitive_face", "primitive_head", "primitive_hair", "primitive_hand")
_CAMEL_TOKEN_RE = re.compile(r"[A-Z]?[a-z]+|[A-Z]+(?=[A-Z]|$)")


def detect_forbidden_primitive_name(name: str) -> Optional[str]:
    """Return matched forbidden token if an object/mesh/material/image uses banned primitive anatomy names."""
    if not name:
        return None
    low = name.lower()
    for sub in _FORBIDDEN_SUBSTRINGS:
        if sub in low:
            return sub
    for part in re.split(r"[^A-Za-z0-9]+", name):
        if not part:
            continue
        if part.lower() in _FORBIDDEN_WORDS:
            return part.lower()
        for sub_tok in _CAMEL_TOKEN_RE.findall(part):
            if sub_tok.lower() in _FORBIDDEN_WORDS:
                return sub_tok.lower()
    return None
