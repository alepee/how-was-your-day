#!/usr/bin/env python3
"""Checks the Claude Desktop extension written by scripts/make-mcpb.py."""
import importlib.util
import json
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("make_mcpb", Path(__file__).with_name("make-mcpb.py"))
module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)

with tempfile.TemporaryDirectory() as scratch:
    icon = Path(scratch, "icon.png"); icon.write_bytes(b"\x89PNG fixture")
    first, second = Path(scratch, "a.mcpb"), Path(scratch, "b.mcpb")
    module.main(["1.2.3", str(icon), str(first)])
    module.main(["1.2.3", str(icon), str(second)])
    assert first.read_bytes() == second.read_bytes(), "the bundle is reproducible"
    with zipfile.ZipFile(first) as bundle:
        assert sorted(bundle.namelist()) == ["icon.png", "manifest.json"]
        assert bundle.read("icon.png") == icon.read_bytes()
        manifest = json.loads(bundle.read("manifest.json"))

assert manifest["version"] == "1.2.3"
assert (manifest["author"]["name"], manifest["name"]) == ("Antoine Lépée", "hwyd")
assert manifest["author"]["url"] == "https://github.com/alepee"
helper = "/Applications/How Was Your Day.app/Contents/Helpers/hwyd-mcp"
assert manifest["server"] == {"type": "binary", "entry_point": helper, "mcp_config": {"command": helper, "args": [], "env": {}}}
assert manifest["compatibility"]["platforms"] == ["darwin"]
# The tools announced to the user are exactly the read tools the server lists.
tools = json.loads((ROOT / "Sources/HWYDMCP/tools.json").read_text())["tools"]
assert sorted(t["name"] for t in manifest["tools"]) == sorted(name for name in tools if name != "submit_summary")
for version in ("1.2", "v1.2.3", "1.2.3-dev"):
    try: module.main([version, str(icon), str(Path(scratch, "x.mcpb"))]); raise SystemExit(f"accepted {version}")
    except AssertionError: pass
print("Claude Desktop extension: identity, helper path, read tools, version, reproducible: PASS")
