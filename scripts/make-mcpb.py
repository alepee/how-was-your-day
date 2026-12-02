#!/usr/bin/env python3
"""Packs the Claude Desktop extension (MCP Bundle) that points at the installed hwyd-mcp.

The bundle holds only manifest.json and icon.png: the server is the helper of the app in
/Applications, so the extension follows app updates without being installed again.
Usage: make-mcpb.py VERSION ICON_PNG OUTPUT
"""
import json
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TEMPLATE = ROOT / "Resources/MCPB/manifest.json"
# Claude Desktop identifies a local bundle as local.mcpb.<author.name>.<name>: changing either
# makes it a different extension, installed beside the old one.
EXTENSION_ID = ("How Was Your Day", "hwyd")
# A fixed timestamp keeps the bundle identical from one build to the next.
EPOCH = (1980, 1, 1, 0, 0, 0)


def manifest(version):
    data = json.loads(TEMPLATE.read_text())
    assert (data["author"]["name"], data["name"]) == EXTENSION_ID, "the extension identity must not change"
    data["version"] = version
    return data


def main(argv):
    version, icon, output = argv
    parts = version.split(".")
    assert len(parts) == 3 and all(p.isdigit() for p in parts), "VERSION must be x.y.z"
    output = Path(output)
    output.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as bundle:
        for name, content in (("manifest.json", (json.dumps(manifest(version), indent=2, ensure_ascii=False) + "\n").encode()),
                              ("icon.png", Path(icon).read_bytes())):
            info = zipfile.ZipInfo(name, EPOCH)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            bundle.writestr(info, content)


if __name__ == "__main__":
    main(sys.argv[1:])
