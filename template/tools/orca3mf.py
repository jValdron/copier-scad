#!/usr/bin/env python3
"""Create or refresh OrcaSlicer .3mf projects from exported STLs.

  create  NEW.3mf --template EXISTING.3mf part.stl [part.stl ...]
      One plate per part. Printer / filament / process settings are copied from
      the template project. Parts go in as exported (print orientation is the
      .scad's job).

  update  PROJECT.3mf [--dir DIR]
      Replace each part's mesh with the STL of the same name (source_file) found
      in DIR (default: next to the project). Placement, rotations, modifiers,
      support enforcers, plates and settings are kept. Stale slice thumbnails are
      left alone; OrcaSlicer redraws them on the next slice.

Stdlib only. Run with: python3 -I tools/orca3mf.py ...
"""
import argparse
import math
import os
import re
import struct
import sys
import uuid
import zipfile
from xml.sax.saxutils import escape

NS_HEAD = ('<model unit="millimeter" xml:lang="en-US" '
           'xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02" '
           'xmlns:BambuStudio="http://schemas.bambulab.com/package/2021" '
           'xmlns:p="http://schemas.microsoft.com/3dmanufacturing/production/2015/06" '
           'requiredextensions="p">')
MODEL_REL = "http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"


# --- STL ---------------------------------------------------------------

def read_stl(path):
    data = open(path, "rb").read()
    tris = []
    if data[:5] == b"solid" and b"facet" in data[:512]:
        verts = [tuple(float(x) for x in line.split()[1:4])
                 for line in data.decode(errors="replace").splitlines()
                 if line.strip().startswith("vertex")]
        tris = [verts[i:i + 3] for i in range(0, len(verts), 3)]
    else:
        n = struct.unpack("<I", data[80:84])[0]
        for i in range(n):
            f = struct.unpack("<12f", data[84 + i * 50:84 + i * 50 + 48])
            tris.append([f[3:6], f[6:9], f[9:12]])
    return tris


def index_mesh(tris):
    """Dedup vertices; return (verts, faces, bbox_min, bbox_max)."""
    lookup, verts, faces = {}, [], []
    for tri in tris:
        idx = []
        for v in tri:
            key = (round(v[0], 5), round(v[1], 5), round(v[2], 5))
            if key not in lookup:
                lookup[key] = len(verts)
                verts.append(key)
            idx.append(lookup[key])
        if len(set(idx)) == 3:
            faces.append(idx)
    lo = [min(v[i] for v in verts) for i in range(3)]
    hi = [max(v[i] for v in verts) for i in range(3)]
    return verts, faces, lo, hi


def mesh_xml(verts, faces, center, indent="    "):
    cx, cy, cz = center
    out = [f"{indent}<mesh>", f"{indent} <vertices>"]
    out += [f'{indent}  <vertex x="{x - cx:.7g}" y="{y - cy:.7g}" z="{z - cz:.7g}"/>' for x, y, z in verts]
    out += [f"{indent} </vertices>", f"{indent} <triangles>"]
    out += [f'{indent}  <triangle v1="{a}" v2="{b}" v3="{c}"/>' for a, b, c in faces]
    out += [f"{indent} </triangles>", f"{indent}</mesh>"]
    return "\n".join(out)


def load_part(path):
    verts, faces, lo, hi = index_mesh(read_stl(path))
    center = [(lo[i] + hi[i]) / 2 for i in range(3)]
    return verts, faces, lo, hi, center


# --- create ------------------------------------------------------------

def bed_size(settings_text):
    m = re.search(r'"printable_area":\s*\[(.*?)\]', settings_text, re.S)
    pts = re.findall(r'"([\d.]+)x([\d.]+)"', m.group(1)) if m else []
    if not pts:
        return 220.0, 220.0
    return max(float(x) for x, _ in pts), max(float(y) for _, y in pts)


def create(out, template, stls):
    with zipfile.ZipFile(template) as tz:
        settings = tz.read("Metadata/project_settings.config").decode()
        slice_info = tz.read("Metadata/slice_info.config").decode() if "Metadata/slice_info.config" in tz.namelist() else None
        tmodel = tz.read("3D/3dmodel.model").decode()
    app_meta = re.findall(r' <metadata name="(?:Application|OrcaSlicer|BambuStudio:3mfVersion)">[^<]*</metadata>', tmodel)

    bw, bh = bed_size(settings)
    pitch_x, pitch_y = bw * 1.2, bh * 1.2  # OrcaSlicer plate grid spacing
    cols = math.ceil(math.sqrt(len(stls)))

    files = {}
    resources, build, rels, objects_cfg, plates_cfg, assemble = [], [], [], [], [], []
    for i, path in enumerate(stls):
        name = os.path.basename(path)
        verts, faces, lo, hi, center = load_part(path)
        mesh_id, obj_id = 2 * i + 1, 2 * i + 2
        obj_path = f"/3D/Objects/{name}_{i + 1}.model"
        files[obj_path[1:]] = "\n".join([
            '<?xml version="1.0" encoding="UTF-8"?>', NS_HEAD,
            ' <metadata name="BambuStudio:3mfVersion">1</metadata>',
            " <resources>",
            f'  <object id="{mesh_id}" p:UUID="{uuid.uuid4()}" type="model">',
            mesh_xml(verts, faces, center, "   "),
            "  </object>", " </resources>", " <build/>", "</model>", ""])
        rels.append(f' <Relationship Target="{obj_path}" Id="rel-{i + 1}" Type="{MODEL_REL}"/>')
        resources.append("\n".join([
            f'  <object id="{obj_id}" p:UUID="{uuid.uuid4()}" type="model">',
            "   <components>",
            f'    <component p:path="{obj_path}" objectid="{mesh_id}" p:UUID="{uuid.uuid4()}" transform="1 0 0 0 1 0 0 0 1 0 0 0"/>',
            "   </components>", "  </object>"]))
        col, row = i % cols, i // cols
        x, y, z = bw / 2 + col * pitch_x, bh / 2 - row * pitch_y, (hi[2] - lo[2]) / 2
        tf = f"1 0 0 0 1 0 0 0 1 {x:.6g} {y:.6g} {z:.6g}"
        build.append(f'  <item objectid="{obj_id}" p:UUID="{uuid.uuid4()}" transform="{tf}" printable="1" auto_drop="1"/>')
        n = escape(name, {'"': "&quot;"})
        objects_cfg.append("\n".join([
            f'  <object id="{obj_id}">',
            f'    <metadata key="name" value="{n}"/>',
            '    <metadata key="extruder" value="1"/>',
            f'    <part id="{mesh_id}" subtype="normal_part">',
            f'      <metadata key="name" value="{n}"/>',
            '      <metadata key="matrix" value="1 0 0 0 0 1 0 0 0 0 1 0 0 0 0 1"/>',
            f'      <metadata key="source_file" value="{n}"/>',
            '      <metadata key="source_object_id" value="0"/>',
            '      <metadata key="source_volume_id" value="0"/>',
            f'      <metadata key="source_offset_x" value="{center[0]:.6g}"/>',
            f'      <metadata key="source_offset_y" value="{center[1]:.6g}"/>',
            f'      <metadata key="source_offset_z" value="{center[2]:.6g}"/>',
            "    </part>", "  </object>"]))
        plates_cfg.append("\n".join([
            "  <plate>",
            f'    <metadata key="plater_id" value="{i + 1}"/>',
            f'    <metadata key="plater_name" value="{n.rsplit(".", 1)[0]}"/>',
            '    <metadata key="locked" value="false"/>',
            "    <model_instance>",
            f'      <metadata key="object_id" value="{obj_id}"/>',
            '      <metadata key="instance_id" value="0"/>',
            f'      <metadata key="identify_id" value="{100 + i}"/>',
            "    </model_instance>", "  </plate>"]))
        assemble.append(f'   <assemble_item object_id="{obj_id}" instance_id="0" transform="{tf}" offset="0 0 0" />')

    files["3D/3dmodel.model"] = "\n".join(
        ['<?xml version="1.0" encoding="UTF-8"?>', NS_HEAD] + app_meta +
        [" <resources>"] + resources + [" </resources>",
         f' <build p:UUID="{uuid.uuid4()}">'] + build + [" </build>", "</model>", ""])
    files["3D/_rels/3dmodel.model.rels"] = "\n".join(
        ['<?xml version="1.0" encoding="UTF-8"?>',
         '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'] +
        rels + ["</Relationships>", ""])
    files["Metadata/model_settings.config"] = "\n".join(
        ['<?xml version="1.0" encoding="UTF-8"?>', "<config>"] + objects_cfg + plates_cfg +
        ["  <assemble>"] + assemble + ["  </assemble>", "</config>", ""])
    files["Metadata/project_settings.config"] = settings
    if slice_info:
        files["Metadata/slice_info.config"] = slice_info
    files["_rels/.rels"] = "\n".join([
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">',
        f' <Relationship Target="/3D/3dmodel.model" Id="rel-1" Type="{MODEL_REL}"/>',
        "</Relationships>", ""])
    files["[Content_Types].xml"] = "\n".join([
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">',
        ' <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>',
        ' <Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>',
        ' <Default Extension="png" ContentType="image/png"/>',
        ' <Default Extension="gcode" ContentType="text/x.gcode"/>',
        "</Types>", ""])

    write_zip(out, files)
    print(f"created {out}: {len(stls)} plates ({cols} per row), settings from {os.path.basename(template)}")


# --- update ------------------------------------------------------------

def update(project, stl_dir):
    with zipfile.ZipFile(project) as z:
        files = {n: z.read(n) for n in z.namelist()}
    original = dict(files)
    cfg = files["Metadata/model_settings.config"].decode()

    # normal parts: part id (= object id inside its 3D/Objects file) -> source STL
    parts = {}
    for obj in re.finditer(r'<object id="(\d+)">(.*?)</object>', cfg, re.S):
        for part in re.finditer(r'<part id="(\d+)" subtype="normal_part">(.*?)</part>', obj.group(2), re.S):
            src = re.search(r'key="source_file" value="([^"]+)"', part.group(2))
            if src:
                parts[part.group(1)] = src.group(1)

    done, missing = [], []
    for name in list(files):
        if not (name.startswith("3D/Objects/") and name.endswith(".model")):
            continue
        text = files[name].decode()
        for oid, src in parts.items():
            m = re.search(rf'(<object id="{oid}"[^>]*>\s*)<mesh>.*?</mesh>', text, re.S)
            if not m:
                continue
            # Match by file name: older projects store absolute paths from the machine they were made on
            stl = os.path.join(stl_dir, os.path.basename(src))
            if not os.path.exists(stl):
                missing.append(src)
                continue
            verts, faces, lo, hi, center = load_part(stl)
            text = text[:m.end(1)] + mesh_xml(verts, faces, center, "   ").lstrip() + text[m.end():]
            pm = re.search(rf'<part id="{oid}" subtype="normal_part">.*?</part>', cfg, re.S)
            block = pm.group(0)
            for axis, val in zip("xyz", center):
                block = re.sub(rf'(key="source_offset_{axis}" value=")[^"]*', rf"\g<1>{val:.6g}", block)
            cfg = cfg[:pm.start()] + block + cfg[pm.end():]
            done.append(src)
        files[name] = text.encode()
    files["Metadata/model_settings.config"] = cfg.encode()

    # Leave the file alone when no mesh changed: rewriting it would only bump the
    # zip timestamps and show up as a modified file in git.
    if files == original:
        print(f"{project}: up to date")
    else:
        write_zip(project, files)
        print(f"updated {project}: {', '.join(done) or 'nothing'}")
    if missing:
        print(f"  no STL found for: {', '.join(missing)}", file=sys.stderr)


def write_zip(path, files):
    tmp = path + ".tmp"
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data in files.items():
            z.writestr(name, data)
    os.replace(tmp, path)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("create")
    c.add_argument("out")
    c.add_argument("--template", required=True)
    c.add_argument("stls", nargs="+")
    u = sub.add_parser("update")
    u.add_argument("project")
    u.add_argument("--dir")
    a = ap.parse_args()
    if a.cmd == "create":
        create(a.out, a.template, a.stls)
    else:
        update(a.project, a.dir or os.path.dirname(os.path.abspath(a.project)))


if __name__ == "__main__":
    main()
