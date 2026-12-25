"""Create conservative Decimate-based LOD duplicates. Source meshes remain untouched."""
import argparse
import json
import os
import bpy
from common import script_args, mesh_objects, write_json, resolve_path

DEFAULTS = {
    "hero": [0.70, 0.35],
    "building": [0.60, 0.28],
    "environment": [0.55, 0.22],
    "debris": [0.40, 0.15]
}

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--profile", default="")
    p.add_argument("--category", choices=list(DEFAULTS), default="environment")
    p.add_argument("--selected-only", action="store_true")
    p.add_argument("--output", default="//reports/lod_report.json")
    p.add_argument("--apply", action="store_true", help="Apply modifier on duplicates; otherwise keep modifier live")
    args = p.parse_args(script_args())
    ratios = DEFAULTS[args.category]
    if args.profile:
        with open(resolve_path(args.profile), encoding="utf-8") as f:
            ratios = json.load(f).get(args.category, ratios)
    source_objects = mesh_objects(args.selected_only)
    collection_name = "GENERATED_LOD_" + args.category.upper()
    collection = bpy.data.collections.get(collection_name) or bpy.data.collections.new(collection_name)
    if collection.name not in bpy.context.scene.collection.children:
        bpy.context.scene.collection.children.link(collection)
    report = []
    for src in source_objects:
        for idx, ratio in enumerate(ratios, start=1):
            dup = src.copy()
            dup.data = src.data.copy()
            dup.name = f"{src.name}_LOD{idx}"
            collection.objects.link(dup)
            mod = dup.modifiers.new(name=f"LOD{idx}_Decimate", type="DECIMATE")
            mod.ratio = max(0.01, min(1.0, float(ratio)))
            if args.apply:
                bpy.context.view_layer.objects.active = dup
                dup.select_set(True)
                bpy.ops.object.modifier_apply(modifier=mod.name)
                dup.select_set(False)
            # Counts must come from the evaluated mesh: dup.data still holds the
            # un-decimated source mesh while the modifier is kept live (no --apply).
            bpy.context.view_layer.update()
            depsgraph = bpy.context.evaluated_depsgraph_get()
            eval_obj = dup.evaluated_get(depsgraph)
            eval_mesh = eval_obj.to_mesh()
            try:
                vertices = len(eval_mesh.vertices)
                polygons = len(eval_mesh.polygons)
            finally:
                eval_obj.to_mesh_clear()
            report.append({
                "source": src.name, "lod": dup.name, "ratio": float(ratio),
                "vertices": vertices, "polygons": polygons,
                "source_vertices": len(src.data.vertices),
                "source_polygons": len(src.data.polygons),
                "modifier_applied": bool(args.apply)
            })
    write_json(args.output, {"category": args.category, "generated": report,
                             "note": "Inspect silhouettes, shading, thin parts and animation before production use."})
    print("LOD generation report written:", args.output)

if __name__ == "__main__":
    main()
