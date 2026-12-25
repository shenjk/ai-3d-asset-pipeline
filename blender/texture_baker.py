"""Bake high-poly meshes to low-poly targets using naming convention.

Pairing convention: low-poly target `Asset_LP`; high-poly source `Asset_HP` or
`Asset_HP_*`. For each target, source meshes are selected and target is active.
Target needs UVs and at least one material slot. Work on a copy of the .blend.
"""
import argparse
import os
import bpy
from common import script_args, write_json, resolve_path

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--resolution", type=int, default=2048)
    p.add_argument("--output-dir", default="//baked")
    p.add_argument("--map", choices=["DIFFUSE", "NORMAL", "AO"], default="NORMAL")
    p.add_argument("--cage-extrusion", type=float, default=0.03)
    p.add_argument("--margin", type=int, default=16)
    args = p.parse_args(script_args())
    outdir = resolve_path(args.output_dir)
    os.makedirs(outdir, exist_ok=True)
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.bake_type = args.map
    scene.render.bake.use_selected_to_active = True
    scene.render.bake.cage_extrusion = args.cage_extrusion
    scene.render.bake.margin = args.margin
    scene.render.bake.use_clear = True
    targets = [o for o in scene.objects if o.type == "MESH" and o.name.endswith("_LP")]
    completed, skipped = [], []
    for target in targets:
        if not target.data.uv_layers:
            skipped.append({"target": target.name, "reason": "Missing UV map"})
            continue
        stem = target.name[:-3]
        sources = [o for o in scene.objects if o.type == "MESH" and
                   (o.name == stem + "_HP" or o.name.startswith(stem + "_HP_"))]
        if not sources:
            skipped.append({"target": target.name, "reason": f"No matching {stem}_HP source"})
            continue
        if not target.data.materials:
            mat = bpy.data.materials.new(target.name + "_BakeMaterial")
            mat.use_nodes = True
            target.data.materials.append(mat)
        image = bpy.data.images.new(f"{stem}_{args.map}", width=args.resolution,
                                    height=args.resolution, alpha=True, float_buffer=False)
        image.file_format = "PNG"
        for mat in target.data.materials:
            if not mat:
                continue
            mat.use_nodes = True
            nodes = mat.node_tree.nodes
            tex = nodes.new("ShaderNodeTexImage")
            tex.image = image
            nodes.active = tex
            for node in nodes:
                node.select = (node == tex)
        bpy.ops.object.select_all(action="DESELECT")
        for src in sources:
            src.select_set(True)
        target.select_set(True)
        bpy.context.view_layer.objects.active = target
        try:
            bpy.ops.object.bake(type=args.map)
            image.filepath_raw = os.path.join(outdir, f"{stem}_{args.map}.png")
            image.save()
            completed.append({"target": target.name, "sources": [s.name for s in sources],
                              "image": image.filepath_raw})
        except Exception as exc:
            skipped.append({"target": target.name, "reason": str(exc)})
    write_json("//reports/bake_report.json", {
        "map": args.map, "resolution": args.resolution, "completed": completed,
        "skipped": skipped,
        "note": "For normal maps, verify tangent-space convention and target engine import settings."
    })
    print("Bake report written: //reports/bake_report.json")

if __name__ == "__main__":
    main()
