#!/usr/bin/env python3
"""Checks the appcast written by scripts/make-appcast.py."""
import importlib.util
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

spec = importlib.util.spec_from_file_location("make_appcast", Path(__file__).with_name("make-appcast.py"))
module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"

with tempfile.TemporaryDirectory() as scratch:
    archive = Path(scratch, "HowWasYourDay.zip"); archive.write_bytes(b"x" * 42)
    output = Path(scratch, "appcast.xml")
    notes = Path(scratch, "notes.md")
    notes.write_text("# How Was Your Day v1.2.3: Title\n\n[![Downloads](https://img.shields.io/x.svg)](https://x)\n\nIntro & <b>more</b>.\n\n## Fixed\n\n- `a]]>b`\n\n"
                     "## 📦 Installation\n\nUse **Check for Updates…**\n\n## 🐛 Bug Reports\n\nOpen an issue.\n\n---\n\n**Full Changelog:** x\n")
    releases = Path(scratch, "releases"); releases.mkdir()
    for name, text in {"0.19.0": "# How Was Your Day v0.19.0: before\n\nOld.\n",
                       "1.0.0": "# How Was Your Day v1.0.0: agents\n\n## ⚠️ Upgrade note\n\nDrop --read-only.\n\n---\n\n**Full Changelog:** y\n",
                       "1.10.0": "# How Was Your Day v1.10.0: ten\n\nTen.\n", "1.2.3": "ignored: the current notes come from --notes\n",
                       "1.9.0": "# How Was Your Day v1.9.0\n\nNine.\n", "2.0.0": "# How Was Your Day v2.0.0: later\n\nLater.\n"}.items():
        Path(releases, name + ".md").write_text(text)
    module.main(["1.2.3", "456", str(archive), 'sparkle:edSignature="c2lnbmF0dXJl==" length="42"', str(output), "--notes", str(notes), "--history", str(releases)])
    item = ET.parse(output).getroot().find("channel/item")
    assert item.find(SPARKLE + "version").text == "456"
    assert item.find(SPARKLE + "shortVersionString").text == "1.2.3"
    assert item.find(SPARKLE + "minimumSystemVersion").text == "26.0"
    # Notes are embedded, never linked: Sparkle would show the whole GitHub page.
    assert item.find(SPARKLE + "releaseNotesLink") is None
    assert item.find("link").text.endswith("/releases/tag/v1.2.3")
    description = item.find("description")
    assert description.get(SPARKLE + "format") == "markdown"
    text = description.text
    assert text.startswith("# v1.2.3: Title\n\nIntro & <b>more</b>.")
    assert "img.shields.io" not in text and "# How Was Your Day" not in text
    assert "- `a]]>b`" in text
    # Installation, Bug Reports and the changelog link do not concern a user already updating.
    assert "Installation" not in text and "Bug Reports" not in text and "Full Changelog" not in text
    assert "[Full release notes on GitHub](https://github.com/alepee/how-was-your-day/releases/tag/v1.2.3)" in text
    # Earlier releases since 1.0.0 follow, newest first; older and later ones are left out.
    headings = [line for line in text.splitlines() if line.startswith("# ")]
    assert headings == ["# v1.2.3: Title", "# v1.0.0: agents"], headings
    assert "Drop --read-only." in text and text.rstrip().endswith("(https://github.com/alepee/how-was-your-day/releases/tag/v1.0.0)")
    earlier = [name for name, _ in module.history(releases, "2.0.0")]
    assert earlier == ["1.10.0", "1.9.0", "1.2.3", "1.0.0"], earlier
    assert module.release_section("# How Was Your Day v1.9.0\n\nNine.\n", "1.9.0").startswith("# v1.9.0\n\nNine.")
    # A rule or a fenced block inside the body does not cut the notes.
    section = module.release_section("# How Was Your Day v1.9.0: x\n\nA.\n\n---\n\n```yaml\n---\nkey: 1\n```\n\n## ⚠️ Upgrade note\n\nAct.\n\n---\n\n**Full Changelog:** z\n", "1.9.0")
    assert "key: 1" in section and "Act." in section and "Full Changelog" not in section, section
    assert not section.split("[Full release notes")[0].rstrip().endswith("---"), section

    enclosure = item.find("enclosure")
    assert enclosure.get("url") == "https://github.com/alepee/how-was-your-day/releases/download/v1.2.3/HowWasYourDay.zip"
    assert enclosure.get(SPARKLE + "edSignature") == "c2lnbmF0dXJl==" and enclosure.get("length") == "42"
    # A signature for another file must not end up in the appcast.
    try:
        module.main(["1.2.3", "456", str(archive), 'sparkle:edSignature="c2ln" length="41"', str(output), "--notes", str(notes)])
        raise AssertionError("length mismatch accepted")
    except SystemExit as error:
        assert "differs" in str(error)
    for bad in ["no signature here", 'length="42"']:
        try:
            module.parse_signature(bad); raise AssertionError("bad signature accepted")
        except ValueError:
            pass
# Every published release since 1.0.0 must produce a usable section: they feed every later appcast.
for name, text in module.history(module.ROOT / "docs/releases", "999.0.0"):
    section = module.release_section(text, name)
    assert section.startswith(f"# v{name}: "), (name, section[:80])
    for removed in ("## 📦 Installation", "## 🐛 Bug Reports", "Full Changelog", "img.shields.io"):
        assert removed not in section, (name, removed)
    assert len(section.splitlines()) > 4, name
print("Appcast: PASS")
