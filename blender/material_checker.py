"""Audit Principled BSDF materials and image texture sizes. Read-only."""
import argparse
import bpy
from common import script_args, write_json

def socket_value(node, name):
    s = node.inputs.get(name)
    if not s:
        return None
    try:
        v = s.default_value
        return list(v) if hasattr(v, "__len__") and not isinstance(v, str) else float(v)
    except Exception:
        return None

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--output", default="//reports/material_report.json")
    args = p.parse_args(script_args())
    rows = []
    for mat in bpy.data.materials:
        row = {"name": mat.name, "use_nodes": mat.use_nodes, "principled": [], "images": [], "warnings": []}
        if not mat.use_nodes or not mat.node_tree:
            row["warnings"].append("Material has no node tree")
        else:
            for node in mat.node_tree.nodes:
                if node.type == "BSPrincipled":
                    row["principled"].append({
                        "base_color": socket_value(node, "Base Color"),
                        "metallic": socket_value(node, "Metallic"),
                        "roughness": socket_value(node, "Roughness"),
                        "alpha": socket_value(node, "Alpha"),
                    })
                elif node.type == "TEX_IMAGE" and node.image:
                    img = node.image
                    row["images"].append({
                        "name": img.name, "filepath": img.filepath,
                        "width": int(img.size[0]), "height": int(img.size[1]),
                        "channels": int(img.channels), "packed": bool(img.packed_file)
                    })
            if not row["principled"]:
                row["warnings"].append("No Principled BSDF node found; verify glTF compatibility")
        rows.append(row)
    write_json(args.output, {"materials": rows, "material_count": len(rows)})
    print("Material report written:", args.output)

if __name__ == "__main__":
    main()
