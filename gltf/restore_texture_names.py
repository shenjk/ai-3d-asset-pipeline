#!/usr/bin/env python3
"""Restore lost texture names in a GLB after gltf-transform passes.

gltf-transform (prune/dedup/reorder/simplify/jpeg/resize/ktx) rebuilds the
textures array and drops ``textures[].name``; Cocos Creator then names the
sub-assets ``UnnamedTexture-N``. This tool copies names back from a source GLB
by matching the referenced image bytes (sha256), which survives prune/dedup
(removed or merged entries simply find no match).

Usage:
  python gltf/restore_texture_names.py source.glb target.glb [-o out.glb]

target.glb is modified in place unless -o is given. Only fills textures whose
name is missing; existing names in target are kept. Byte layout of the BIN
chunk is not touched (JSON chunk is re-serialized and re-padded).
"""
import hashlib
import json
import os
import struct
import sys

JSON_CHUNK = 0x4E4F534A
BIN_CHUNK = 0x004E4942


def _read_glb(path):
    data = open(path, "rb").read()
    if len(data) < 20 or data[:4] != b"glTF":
        raise ValueError("not a GLB: %s" % path)
    off = 12
    doc = None
    chunks = []
    while off + 8 <= len(data):
        clen, ctype = struct.unpack_from("<II", data, off)
        off += 8
        chunk = data[off:off + clen]
        off += clen
        chunks.append((ctype, chunk))
        if ctype == JSON_CHUNK:
            doc = json.loads(chunk.decode("utf-8"))
    if doc is None:
        raise ValueError("GLB has no JSON chunk: %s" % path)
    return doc, chunks


def _write_glb(path, doc, chunks):
    new_json = json.dumps(doc, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    new_json += b" " * ((4 - len(new_json) % 4) % 4)
    body = b""
    body += struct.pack("<II", len(new_json), JSON_CHUNK) + new_json
    for ctype, chunk in chunks:
        if ctype == JSON_CHUNK:
            continue
        pad = b"\x00" * ((4 - len(chunk) % 4) % 4)
        chunk = chunk + pad
        body += struct.pack("<II", len(chunk), ctype) + chunk
    with open(path, "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, 12 + len(body)) + body)


def _bin_chunk(chunks):
    for ctype, chunk in chunks:
        if ctype == BIN_CHUNK:
            return chunk
    return b""


def _image_bytes(doc, bin_chunk, index):
    images = doc.get("images") or []
    views = doc.get("bufferViews") or []
    if index is None or not (0 <= index < len(images)):
        return None
    image = images[index]
    if "bufferView" not in image or not (0 <= image["bufferView"] < len(views)):
        return None
    view = views[image["bufferView"]]
    start = view.get("byteOffset", 0)
    return bin_chunk[start:start + view.get("byteLength", 0)]


def _texture_source(tex):
    if isinstance(tex.get("source"), int):
        return tex["source"]
    for ext in (tex.get("extensions") or {}).values():
        if isinstance(ext, dict) and isinstance(ext.get("source"), int):
            return ext["source"]
    return None


def name_map(doc, chunks):
    """Return (by_hash, by_image_name) maps to recover texture names.

    by_image_name: images[].name -> texture name (survives re-encoding, e.g.
    PNG -> JPEG, because gltf-transform keeps images[].name).
    by_hash: sha256(image bytes) -> texture name (fallback when image names
    are absent).
    """
    bin_chunk = _bin_chunk(chunks)
    images = doc.get("images") or []
    by_hash = {}
    by_image_name = {}
    for tex in doc.get("textures") or []:
        name = tex.get("name")
        if not name:
            continue
        src = _texture_source(tex)
        if src is not None and 0 <= src < len(images):
            iname = images[src].get("name")
            if iname:
                by_image_name.setdefault(iname, name)
        raw = _image_bytes(doc, bin_chunk, src)
        if raw:
            by_hash.setdefault(hashlib.sha256(raw).hexdigest(), name)
    return by_hash, by_image_name


def restore(source, target, output=None):
    src_doc, src_chunks = _read_glb(source)
    by_hash, by_image_name = name_map(src_doc, src_chunks)
    doc, chunks = _read_glb(target)
    bin_chunk = _bin_chunk(chunks)
    images = doc.get("images") or []
    restored = 0
    for tex in doc.get("textures") or []:
        if tex.get("name"):
            continue
        src = _texture_source(tex)
        name = None
        if src is not None and 0 <= src < len(images):
            iname = images[src].get("name")
            if iname:
                name = by_image_name.get(iname)
        if not name:
            raw = _image_bytes(doc, bin_chunk, src)
            if raw:
                name = by_hash.get(hashlib.sha256(raw).hexdigest())
        if name:
            tex["name"] = name
            restored += 1
    if restored:
        tmp = (output or target) + ".names.tmp"
        _write_glb(tmp, doc, chunks)
        os.replace(tmp, output or target)
    elif output and os.path.abspath(output) != os.path.abspath(target):
        # nothing to restore: still emit the requested output copy
        _write_glb(output, doc, chunks)
    return restored


def main(argv=None):
    args = list(sys.argv[1:] if argv is None else argv)
    output = None
    if "-o" in args:
        i = args.index("-o")
        if i + 1 >= len(args):
            print("ERROR: -o requires a path", file=sys.stderr)
            return 2
        output = args[i + 1]
        del args[i:i + 2]
    if len(args) != 2:
        print(__doc__.strip().splitlines()[0], file=sys.stderr)
        print("Usage: restore_texture_names.py source.glb target.glb [-o out.glb]", file=sys.stderr)
        return 2
    try:
        restored = restore(args[0], args[1], output)
    except (OSError, ValueError) as exc:
        print("ERROR: %s" % exc, file=sys.stderr)
        return 1
    print("restore_texture_names: restored %d texture name(s)" % restored)
    return 0


if __name__ == "__main__":
    sys.exit(main())
