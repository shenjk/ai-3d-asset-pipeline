"""Shared helpers for Blender command-line scripts."""
import bpy
import json
import os
import sys
from datetime import datetime

def script_args():
    argv = sys.argv
    return argv[argv.index("--") + 1:] if "--" in argv else []

def resolve_path(path):
    if not path:
        return path
    return bpy.path.abspath(path)

def ensure_parent(path):
    parent = os.path.dirname(os.path.abspath(path))
    if parent:
        os.makedirs(parent, exist_ok=True)

def write_json(path, payload):
    path = resolve_path(path)
    ensure_parent(path)
    payload["generated_at"] = datetime.utcnow().isoformat() + "Z"
    payload["blender_version"] = bpy.app.version_string
    with open(path, "w", encoding="utf-8") as f:
        json.dump(payload, f, ensure_ascii=False, indent=2)

def mesh_objects(selected_only=False):
    source = bpy.context.selected_objects if selected_only else bpy.context.scene.objects
    return [o for o in source if o.type == "MESH"]

def mesh_stats(obj):
    mesh = obj.data
    return {
        "name": obj.name,
        "vertices": len(mesh.vertices),
        "edges": len(mesh.edges),
        "polygons": len(mesh.polygons),
        "materials": [m.name if m else None for m in mesh.materials],
        "dimensions": [round(float(v), 5) for v in obj.dimensions],
        "location": [round(float(v), 5) for v in obj.location],
        "scale": [round(float(v), 5) for v in obj.scale],
        "has_uv": len(mesh.uv_layers) > 0,
        "uv_layers": [uv.name for uv in mesh.uv_layers],
    }
