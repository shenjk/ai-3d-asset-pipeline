#!/usr/bin/env python3
"""Inspect an existing GLB without Blender (pure Python stdlib).

Reports structure, geometry/draw-call estimates, texture slots and memory
estimates, instancing candidates and compatibility warnings. Read-only: never
modifies the input file.

Usage:
  python gltf/inspect_glb.py tank.glb [--output reports/tank_glb_report.json]
"""
import argparse
import base64
import hashlib
import json
import os
import struct
import sys
from collections import Counter, defaultdict

COMPONENT_SIZE = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
TYPE_COMPONENTS = {
    "SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT2": 4, "MAT3": 9, "MAT4": 16,
}
BASIC_TEXTURE_SLOTS = (
    "baseColorTexture", "metallicRoughnessTexture", "normalTexture",
    "occlusionTexture", "emissiveTexture",
)

# Profile rules (verified against the target runtime; see cocos/INTEGRATION.md).
COCOS_3_8_8_PROFILE = "cocos-3.8.8"
# Extensions the Cocos Creator 3.8.8 glTF importer accepts in extensionsUsed.
COCOS_3_8_8_USED_WHITELIST = (
    "KHR_lights_punctual",
    "KHR_materials_pbrSpecularGlossiness",
    "KHR_materials_unlit",
    "KHR_texture_transform",
    "CESIUM_RTC",
    "WEB3D_quantized_attributes",
)
COCOS_3_8_8_IMAGE_FORMATS = ("png", "jpeg")
PROFILE_NAMES = (COCOS_3_8_8_PROFILE,)


class GlbError(Exception):
    pass


def _align4(n):
    return (n + 3) & ~3


def read_glb(path):
    """Return (gltf_json, bin_chunk_or_None, file_size, version)."""
    with open(path, "rb") as f:
        data = f.read()
    if len(data) < 20 or data[:4] != b"glTF":
        raise GlbError("not a binary glTF (.glb) file")
    version, declared_len = struct.unpack_from("<II", data, 4)
    if version != 2:
        raise GlbError("unsupported GLB container version %s (only glTF 2.0 binary is supported)" % version)
    if declared_len and declared_len > len(data):
        raise GlbError("truncated GLB: header declares %d bytes, file has %d" % (declared_len, len(data)))
    off = 12
    doc = None
    bin_chunk = None
    while off + 8 <= len(data):
        chunk_len, chunk_type = struct.unpack_from("<II", data, off)
        off += 8
        chunk = data[off:off + chunk_len]
        off += chunk_len
        if chunk_type == 0x4E4F534A:  # JSON
            doc = json.loads(chunk.decode("utf-8"))
        elif chunk_type == 0x004E4942:  # BIN
            bin_chunk = chunk
    if doc is None:
        raise GlbError("GLB has no JSON chunk")
    return doc, bin_chunk, len(data), version


def _buffer_view_bytes(doc, bin_chunk, index):
    views = doc.get("bufferViews") or []
    if index is None or index >= len(views):
        return None
    view = views[index]
    buf = view.get("buffer", 0)
    buffers = doc.get("buffers") or []
    if buf >= len(buffers) or buffers[buf].get("uri") or bin_chunk is None:
        return None
    start = view.get("byteOffset", 0)
    length = view.get("byteLength", 0)
    return bin_chunk[start:start + length]


def _png_info(b):
    if len(b) < 24 or b[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    w, h = struct.unpack_from(">II", b, 16)
    return {"format": "png", "width": w, "height": h}


def _jpeg_info(b):
    if len(b) < 4 or b[:2] != b"\xff\xd8":
        return None
    i = 2
    while i + 9 < len(b):
        if b[i] != 0xFF:
            i += 1
            continue
        marker = b[i + 1]
        if marker in (0xD8, 0xD9):
            i += 2
            continue
        seg_len = struct.unpack_from(">H", b, i + 2)[0]
        if marker in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF):
            h, w = struct.unpack_from(">HH", b, i + 5)
            return {"format": "jpeg", "width": w, "height": h}
        i += 2 + seg_len
    return {"format": "jpeg", "width": None, "height": None}


def _webp_info(b):
    if len(b) < 30 or b[:4] != b"RIFF" or b[8:12] != b"WEBP":
        return None
    chunk = b[12:16]
    w = h = None
    if chunk == b"VP8X":
        w = 1 + int.from_bytes(b[24:27], "little")
        h = 1 + int.from_bytes(b[27:30], "little")
    elif chunk == b"VP8 ":
        w = struct.unpack_from("<H", b, 26)[0] & 0x3FFF
        h = struct.unpack_from("<H", b, 28)[0] & 0x3FFF
    elif chunk == b"VP8L":
        bits = struct.unpack_from("<I", b, 21)[0]
        w = (bits & 0x3FFF) + 1
        h = ((bits >> 14) & 0x3FFF) + 1
    return {"format": "webp", "width": w, "height": h}


def _ktx2_info(b):
    if len(b) < 48 or b[:12] != b"\xabKTX 20\xbb\r\n\x1a\n":
        return None
    (vk_format, type_size, w, h, depth, layers, faces, levels, scheme) = struct.unpack_from("<9I", b, 12)
    return {
        "format": "ktx2",
        "vkFormat": vk_format,
        "typeSize": type_size,
        "width": w or None,
        "height": h or None,
        "depth": depth or 0,
        "layers": layers or 0,
        "faces": faces,
        "levels": levels,
        "supercompressionScheme": scheme,
    }


def detect_image(b):
    if b is None:
        return {"format": None, "width": None, "height": None}
    for fn in (_png_info, _jpeg_info, _webp_info, _ktx2_info):
        info = fn(b)
        if info:
            return info
    return {"format": "unknown", "width": None, "height": None}


def _image_bytes(doc, bin_chunk, image):
    if "bufferView" in image:
        b = _buffer_view_bytes(doc, bin_chunk, image["bufferView"])
        if b is not None:
            return b, "embedded"
    uri = image.get("uri") or ""
    if uri.startswith("data:"):
        try:
            return base64.b64decode(uri.split(",", 1)[1]), "data-uri"
        except Exception:
            return None, "data-uri-invalid"
    if uri:
        return None, "external"
    return None, "missing"


def _texture_image_index(texture):
    if "source" in texture:
        return texture["source"]
    for ext in (texture.get("extensions") or {}).values():
        if isinstance(ext, dict) and isinstance(ext.get("source"), int):
            return ext["source"]
    return None


def _walk_texture_refs(obj, out, prefix=""):
    """Collect (slot_name, texture_index) pairs from a material JSON."""
    if isinstance(obj, dict):
        for key, val in obj.items():
            name = key if not prefix else prefix + "." + key
            if key.endswith("Texture") and isinstance(val, dict) and isinstance(val.get("index"), int):
                out.append((key, val["index"]))
            else:
                _walk_texture_refs(val, out, name)
    elif isinstance(obj, list):
        for item in obj:
            _walk_texture_refs(item, out, prefix)


def _material_slots(doc):
    """Return list per material: [(slot, texture_index)]; and image->slots map."""
    materials = doc.get("materials") or []
    textures = doc.get("textures") or []
    per_material = []
    slots_by_texture = defaultdict(list)
    for mat in materials:
        refs = []
        _walk_texture_refs(mat, refs)
        per_material.append(refs)
        for slot, tex_index in refs:
            if 0 <= tex_index < len(textures):
                slots_by_texture[tex_index].append(slot)
    slots_by_image = defaultdict(list)
    for tex_index, slots in slots_by_texture.items():
        img = _texture_image_index(textures[tex_index])
        if img is not None:
            for slot in slots:
                if slot not in slots_by_image[img]:
                    slots_by_image[img].append(slot)
    return per_material, slots_by_texture, slots_by_image


def _primitive_stats(doc, prim):
    accessors = doc.get("accessors") or []
    attrs = prim.get("attributes") or {}
    mode = prim.get("mode", 4)
    vertices = 0
    if "POSITION" in attrs and attrs["POSITION"] < len(accessors):
        vertices = accessors[attrs["POSITION"]].get("count", 0)
    if "indices" in prim and prim["indices"] < len(accessors):
        indices = accessors[prim["indices"]].get("count", 0)
    else:
        indices = vertices
    if mode == 4:
        triangles = indices // 3
    elif mode in (5, 6):
        triangles = max(0, indices - 2)
    else:
        triangles = 0
    return vertices, indices, triangles, mode


def _accessor_bytes(doc, accessor):
    comp = COMPONENT_SIZE.get(accessor.get("componentType"), 0)
    num = TYPE_COMPONENTS.get(accessor.get("type"), 0)
    count = accessor.get("count", 0)
    return comp * num * count


def analyze(path, profile=None):
    """Analyze a GLB and return a JSON-serializable report dict.

    profile: None or one of PROFILE_NAMES ("cocos-3.8.8"). When given, the
    report gains a "compatibility" block: {"profile", "ok", "issues"}.
    """
    if profile is not None and profile not in PROFILE_NAMES:
        raise ValueError("unknown profile: %s (expected one of: %s)" % (profile, ", ".join(PROFILE_NAMES)))
    doc, bin_chunk, file_size, glb_version = read_glb(path)
    asset = doc.get("asset") or {}
    accessors = doc.get("accessors") or []
    meshes = doc.get("meshes") or []
    materials = doc.get("materials") or []
    nodes = doc.get("nodes") or []
    textures = doc.get("textures") or []
    images = doc.get("images") or []
    scenes = doc.get("scenes") or []
    warnings = []

    # --- scenes / nodes -----------------------------------------------------
    def scene_nodes(scene):
        result = []

        def visit(i, depth):
            if not (0 <= i < len(nodes)) or i in seen:
                return
            seen.add(i)
            result.append((i, nodes[i], depth))
            for c in nodes[i].get("children") or []:
                visit(c, depth + 1)

        seen = set()
        for r in scene.get("nodes") or []:
            visit(r, 0)
        return result

    scene_node_ids = []
    node_depth = {}
    for scene in scenes:
        for ni, node, depth in scene_nodes(scene):
            if ni not in node_depth:
                scene_node_ids.append(ni)
                node_depth[ni] = depth

    mesh_instances = defaultdict(list)
    draw_calls = 0
    instanced_triangles = 0
    instanced_vertices = 0
    mesh_stats = []
    primitives_total = 0
    attr_union = set()
    primitives_missing_normal = 0
    primitives_missing_uv = 0

    _, slots_by_texture, slots_by_image = _material_slots(doc)
    material_has_texture = {
        mi: any(True for _ in _material_texture_refs(materials[mi])) for mi in range(len(materials))
    }

    for ni in scene_node_ids:
        node = nodes[ni]
        if "mesh" not in node or not (0 <= node["mesh"] < len(meshes)):
            continue
        mesh_index = node["mesh"]
        mesh = meshes[mesh_index]
        mesh_instances[mesh_index].append(node.get("name") or ("node#%d" % ni))
        prims = mesh.get("primitives") or []
        draw_calls += len(prims)
        for prim in prims:
            vertices, _, triangles, _ = _primitive_stats(doc, prim)
            instanced_triangles += triangles
            instanced_vertices += vertices

    for mi, mesh in enumerate(meshes):
        m_vertices = m_indices = m_triangles = 0
        prims = mesh.get("primitives") or []
        for prim in prims:
            primitives_total += 1
            vertices, indices, triangles, mode = _primitive_stats(doc, prim)
            m_vertices += vertices
            m_indices += indices
            m_triangles += triangles
            attrs = prim.get("attributes") or {}
            attr_union.update(attrs.keys())
            if "NORMAL" not in attrs and mode == 4:
                primitives_missing_normal += 1
            mat_index = prim.get("material")
            if mat_index is not None and 0 <= mat_index < len(materials) and material_has_texture.get(mat_index):
                if "TEXCOORD_0" not in attrs:
                    primitives_missing_uv += 1
        mesh_stats.append({
            "index": mi,
            "name": mesh.get("name"),
            "primitives": len(prims),
            "vertices": m_vertices,
            "indices": m_indices,
            "triangles": m_triangles,
        })

    # --- materials ----------------------------------------------------------
    all_slots = Counter()
    empty_materials = 0
    alpha_modes = Counter()
    double_sided = 0
    for mi, mat in enumerate(materials):
        refs = _material_texture_refs(mat)
        for slot, _ in refs:
            all_slots[slot] += 1
        if not refs:
            empty_materials += 1
        alpha_modes[mat.get("alphaMode", "OPAQUE")] += 1
        if mat.get("doubleSided"):
            double_sided += 1
        for slot, _ in refs:
            if slot not in BASIC_TEXTURE_SLOTS:
                warnings.append("material[%d] uses non-core texture slot '%s' via extension" % (mi, slot))

    # --- textures / images --------------------------------------------------
    image_reports = []
    total_image_bytes = 0
    total_vram = 0
    vram_unknown = 0
    referenced_images = set(slots_by_image.keys())
    for ti, tex in enumerate(textures):
        source = _texture_image_index(tex)
        if source is None and "bufferView" not in tex:
            warnings.append("texture[%d] has no image source" % ti)
    for ii, image in enumerate(images):
        raw, origin = _image_bytes(doc, bin_chunk, image)
        info = detect_image(raw)
        size_bytes = len(raw) if raw is not None else None
        if size_bytes:
            total_image_bytes += size_bytes
        w, h = info.get("width"), info.get("height")
        vram = None
        if info["format"] in ("png", "jpeg", "webp") and w and h:
            vram = w * h * 4  # RGBA8 GPU texture before mipmaps
        elif info["format"] == "ktx2":
            vram = None
        known_slots = slots_by_image.get(ii, [])
        entry = {
            "index": ii,
            "name": image.get("name"),
            "uri": image.get("uri") if origin == "external" else None,
            "storage": origin,
            "mimeType": image.get("mimeType") or (info.get("format") and "image/" + info["format"]),
            "format": info.get("format"),
            "width": w,
            "height": h,
            "bytes": size_bytes,
            "sha256": hashlib.sha256(raw).hexdigest() if raw else None,
            "slots": known_slots,
            "referenced": ii in referenced_images,
            "vramEstimateBytes": vram,
        }
        if info["format"] == "ktx2":
            entry["ktx2"] = {
                "vkFormat": info.get("vkFormat"),
                "levels": info.get("levels"),
                "supercompressionScheme": info.get("supercompressionScheme"),
            }
        if origin == "external":
            warnings.append("image[%d] references external URI; byte size and dimensions are unknown" % ii)
        if info["format"] == "ktx2" and w is not None and (w % 4 or (h or 1) % 4) and (h or 1) > 1:
            warnings.append("image[%d] is KTX2 with dimensions %dx%d not divisible by 4 (violates KHR_texture_basisu)" % (ii, w, h))
        if info["format"] in ("png", "jpeg", "webp") and w and h and (w & (w - 1) or h & (h - 1)):
            warnings.append("image[%d] is non-power-of-two (%dx%d); WebGL1 targets may require POT textures" % (ii, w, h))
        if not entry["referenced"]:
            warnings.append("image[%d] (%s) is not referenced by any material texture slot" % (ii, entry["name"] or entry["format"]))
        if vram is not None:
            total_vram += vram
        else:
            vram_unknown += 1
        image_reports.append(entry)

    # duplicate images by content
    by_hash = defaultdict(list)
    for entry in image_reports:
        if entry["sha256"]:
            by_hash[entry["sha256"]].append(entry["index"])
    duplicate_images = [v for v in by_hash.values() if len(v) > 1]
    if duplicate_images:
        warnings.append("%d group(s) of byte-identical images; dedup can merge them" % len(duplicate_images))

    # --- instancing / hierarchy --------------------------------------------
    instancing_candidates = [
        {"mesh": mi, "mesh_name": meshes[mi].get("name"), "reference_count": len(refs), "nodes": refs}
        for mi, refs in mesh_instances.items() if len(refs) > 1
    ]
    empty_named_nodes = [
        nodes[i].get("name") or ("node#%d" % i)
        for i in scene_node_ids
        if "mesh" not in nodes[i] and not (nodes[i].get("children") or [])
    ]
    unnamed_nodes = sum(1 for i in scene_node_ids if not nodes[i].get("name"))
    unreferenced_nodes = len(nodes) - len(scene_node_ids)
    if unnamed_nodes:
        warnings.append("%d node(s) have no name; named nodes are needed to keep hierarchy with gltfpack -kn" % unnamed_nodes)
    if empty_named_nodes:
        warnings.append("%d named empty node(s) (pivots/mount points): %s. Use prune --keep-leaves true to preserve them." % (len(empty_named_nodes), ", ".join(empty_named_nodes[:8])))

    # --- extensions ---------------------------------------------------------
    used = list(doc.get("extensionsUsed") or [])
    required = list(doc.get("extensionsRequired") or [])
    if required:
        warnings.append("GLB requires extensions: %s. Verify Cocos/runtime support before shipping." % ", ".join(required))
    cocos_blocked = [e for e in required if e in ("KHR_texture_basisu", "EXT_meshopt_compression", "KHR_mesh_quantization")]
    if cocos_blocked:
        warnings.append(
            "Cocos Creator 3.8.8 does NOT support required extension(s): %s (verified 2026-12-25: "
            "embedded KTX2 fails with 'Unknown image type', EXT_meshopt_compression GLB fails to import, "
            "KHR_mesh_quantization is reported unsupported). Deliver an extension-free standard GLB for Cocos 3.8.x."
            % ", ".join(cocos_blocked))

    # --- geometry warnings --------------------------------------------------
    if primitives_missing_normal:
        warnings.append("%d triangle primitive(s) have no NORMAL attribute (flat shading or generated normals in runtime)" % primitives_missing_normal)
    if primitives_missing_uv:
        warnings.append("%d textured primitive(s) have no TEXCOORD_0" % primitives_missing_uv)
    if not scenes:
        warnings.append("file has no scenes")
    if images and required and "KHR_texture_basisu" in required and all(e["format"] != "ktx2" for e in image_reports if e["referenced"]):
        warnings.append("KHR_texture_basisu is required but no referenced KTX2 image was found")

    counts = {
        "scenes": len(scenes),
        "nodes": len(nodes),
        "meshes": len(meshes),
        "primitives": primitives_total,
        "materials": len(materials),
        "textures": len(textures),
        "images": len(images),
        "samplers": len(doc.get("samplers") or []),
        "animations": len(doc.get("animations") or []),
        "skins": len(doc.get("skins") or []),
        "accessors": len(accessors),
        "bufferViews": len(doc.get("bufferViews") or []),
    }
    texture_usage = {
        "byFormat": dict(Counter(e["format"] or "unknown" for e in image_reports)),
        "bySlot": dict(all_slots),
        "ktx2Images": sum(1 for e in image_reports if e["format"] == "ktx2"),
        "encodedImageBytes": total_image_bytes,
    }
    report = {
        "tool": "inspect_glb.py",
        "input": os.path.abspath(path),
        "fileBytes": file_size,
        "sha256": _file_sha256(path),
        "glbVersion": glb_version,
        "asset": {
            "version": asset.get("version"),
            "generator": asset.get("generator"),
            "copyright": asset.get("copyright"),
        },
        "counts": counts,
        "extensions": {"used": used, "required": required},
        "geometry": {
            "uniqueMeshTriangles": sum(m["triangles"] for m in mesh_stats),
            "uniqueMeshVertices": sum(m["vertices"] for m in mesh_stats),
            "instancedTriangles": instanced_triangles,
            "instancedVertices": instanced_vertices,
            "drawCallsEstimate": draw_calls,
            "attributes": sorted(attr_union),
            "meshes": mesh_stats,
        },
        "materials": {
            "count": len(materials),
            "names": [m.get("name") for m in materials],
            "alphaModes": dict(alpha_modes),
            "doubleSided": double_sided,
            "withoutTextures": empty_materials,
        },
        "textures": {
            "count": len(textures),
            "images": image_reports,
            "encodedImageBytes": total_image_bytes,
            "estimatedVramBytes": total_vram,
            "vramUnknownImages": vram_unknown,
            "duplicateImageGroups": duplicate_images,
            "usage": texture_usage,
        },
        "hierarchy": {
            "sceneNodeCount": len(scene_node_ids),
            "maxDepth": max(node_depth.values()) if node_depth else 0,
            "namedEmptyNodes": empty_named_nodes,
            "unnamedNodes": unnamed_nodes,
            "unreferencedNodes": unreferenced_nodes,
            "instancingCandidates": instancing_candidates,
        },
        "warnings": warnings,
    }
    if profile == COCOS_3_8_8_PROFILE:
        report["compatibility"] = _cocos_3_8_8_compatibility(report)
    else:
        report["compatibility"] = None
    return report


def _cocos_3_8_8_compatibility(report):
    """Check the report against what Cocos Creator 3.8.8 can import.

    Rules (from the 2026-12-25 import test, see gltf/GLB_OPTIMIZATION.md 2.5):
      - extensionsRequired must be empty (only extension-free standard GLB)
      - extensionsUsed must stay inside the importer's whitelist
      - embedded images must be PNG or JPEG (no KTX2 / WebP / AVIF)
    """
    issues = []
    ext = report["extensions"]
    required = ext.get("required") or []
    if required:
        issues.append("extensionsRequired must be empty for Cocos Creator 3.8.8; found: %s" % ", ".join(required))
    bad_used = [e for e in (ext.get("used") or []) if e not in COCOS_3_8_8_USED_WHITELIST]
    if bad_used:
        issues.append("extensionsUsed has extension(s) not supported by Cocos Creator 3.8.8: %s" % ", ".join(bad_used))
    bad_images = []
    for img in report["textures"]["images"]:
        fmt = img.get("format")
        if fmt not in COCOS_3_8_8_IMAGE_FORMATS:
            label = img.get("name") or ("image#%d" % img["index"])
            bad_images.append("%s (%s)" % (label, fmt or "unknown"))
    if bad_images:
        issues.append("image(s) must be PNG/JPEG for Cocos Creator 3.8.8; found: %s" % ", ".join(bad_images))
    return {"profile": COCOS_3_8_8_PROFILE, "ok": not issues, "issues": issues}


def _material_texture_refs(mat):
    refs = []
    _walk_texture_refs(mat, refs)
    return refs


def _file_sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _fmt_bytes(n):
    if n is None:
        return "?"
    value = float(n)
    for unit in ("B", "KB", "MB", "GB"):
        if value < 1024 or unit == "GB":
            return ("%.0f %s" if unit == "B" else "%.1f %s") % (value, unit)
        value /= 1024


def summarize(report):
    """Render a compact human-readable summary."""
    lines = []
    c = report["counts"]
    g = report["geometry"]
    t = report["textures"]
    lines.append("GLB: %s (%s)" % (report["input"], _fmt_bytes(report["fileBytes"])))
    lines.append("  generator: %s | nodes=%d meshes=%d primitives=%d materials=%d textures=%d images=%d animations=%d" % (
        report["asset"].get("generator") or "?", c["nodes"], c["meshes"], c["primitives"],
        c["materials"], c["textures"], c["images"], c["animations"]))
    lines.append("  geometry: drawCalls~%d, triangles(instanced)=%d, triangles(unique)=%d, vertices(unique)=%d" % (
        g["drawCallsEstimate"], g["instancedTriangles"], g["uniqueMeshTriangles"], g["uniqueMeshVertices"]))
    lines.append("  textures: encoded=%s, est. VRAM=%s (%d KTX2, %d unknown)" % (
        _fmt_bytes(t["encodedImageBytes"]), _fmt_bytes(t["estimatedVramBytes"]),
        t["usage"]["ktx2Images"], t["vramUnknownImages"]))
    used = ", ".join(report["extensions"]["used"]) or "-"
    req = ", ".join(report["extensions"]["required"]) or "-"
    lines.append("  extensions: used=[%s] required=[%s]" % (used, req))
    compat = report.get("compatibility")
    if compat:
        if compat["ok"]:
            lines.append("  compatibility[%s]: OK" % compat["profile"])
        else:
            lines.append("  compatibility[%s]: FAILED (%d issue(s))" % (compat["profile"], len(compat["issues"])))
            for issue in compat["issues"]:
                lines.append("    - " + issue)
    h = report["hierarchy"]
    if h["instancingCandidates"]:
        lines.append("  instancing candidates: %s" % ", ".join(
            "%s x%d" % (x["mesh_name"] or ("mesh#%d" % x["mesh"]), x["reference_count"]) for x in h["instancingCandidates"]))
    if h["namedEmptyNodes"]:
        lines.append("  named empty nodes: %s" % ", ".join(h["namedEmptyNodes"][:10]))
    if report["warnings"]:
        lines.append("  warnings (%d):" % len(report["warnings"]))
        for w in report["warnings"]:
            lines.append("    - " + w)
    else:
        lines.append("  warnings: none")
    return "\n".join(lines)


def main(argv=None):
    p = argparse.ArgumentParser(description="Inspect an existing GLB without Blender (read-only).")
    p.add_argument("input", help="input .glb")
    p.add_argument("--output", default="", help="write JSON report to this path")
    p.add_argument("--profile", default="none",
                   help="compatibility profile to check: none | cocos-3.8.8 (default: none)")
    p.add_argument("--strict-profile", action="store_true",
                   help="exit with code 3 when the profile check has issues")
    p.add_argument("--json", action="store_true", dest="json_stdout", help="print JSON report to stdout instead of summary")
    p.add_argument("--quiet", action="store_true", help="suppress summary output")
    args = p.parse_args(argv)
    profile = None if args.profile in ("", "none") else args.profile
    try:
        report = analyze(args.input, profile=profile)
    except (GlbError, OSError, ValueError, KeyError) as exc:
        print("ERROR: %s" % exc, file=sys.stderr)
        return 2
    if args.json_stdout:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    elif not args.quiet:
        print(summarize(report))
    if args.output:
        out_dir = os.path.dirname(os.path.abspath(args.output))
        if out_dir:
            os.makedirs(out_dir, exist_ok=True)
        with open(args.output, "w", encoding="utf-8") as f:
            json.dump(report, f, ensure_ascii=False, indent=2)
        print("Report written: %s" % args.output)
    compat = report.get("compatibility")
    if args.strict_profile and compat and not compat["ok"]:
        print("PROFILE CHECK FAILED [%s]: %s" % (compat["profile"], "; ".join(compat["issues"])), file=sys.stderr)
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main())
