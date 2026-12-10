#!/usr/bin/env python3
"""Write the Sparkle appcast for one release.

  scripts/make-appcast.py VERSION BUILD ARCHIVE SIGNATURE OUTPUT --notes NOTES.md [--history DIR] [--url URL]

SIGNATURE is the `sparkle:edSignature="…" length="…"` fragment printed by Sparkle's
`sign_update`. The appcast holds the latest release only: Sparkle compares it with the
installed build number, so older items are not needed, and an installed copy several releases
behind updates straight to the latest one. It is uploaded as a release asset and read through
releases/latest/download/appcast.xml.

The release notes are embedded as Markdown (Sparkle 2.9+, macOS 12+) rather than linked: a
`releaseNotesLink` to the GitHub release page shows the whole site, with its header and menus,
in the small notes pane of the update prompt. They hold this release and every earlier one since
HISTORY_START (read from `docs/releases/X.Y.Z.md`), newest first, each under a `# vX.Y.Z: theme`
heading: the app keeps the releases newer than the installed one (`ReleaseNotesHistory`).
"""
import argparse
import plistlib
import re
import sys
from email.utils import formatdate
from pathlib import Path
from xml.sax.saxutils import escape, quoteattr

REPO = "alepee/how-was-your-day"
ROOT = Path(__file__).resolve().parent.parent
# The first release that brought a change every user must read before updating (MCP flags).
HISTORY_START = (1, 0, 0)


def parse_signature(fragment):
    signature = re.search(r'sparkle:edSignature="([A-Za-z0-9+/=]+)"', fragment)
    length = re.search(r'length="(\d+)"', fragment)
    if not signature or not length:
        raise ValueError("Unexpected sign_update output: " + fragment.strip())
    return signature.group(1), int(length.group(1))


def version_key(version):
    return tuple(int(part) for part in version.split("."))


def release_page(version):
    return f"https://github.com/{REPO}/releases/tag/v{version}"


def release_section(markdown, version):
    """One release as shown in the update prompt: a `# vX.Y.Z: theme` heading the app can find,
    the notes without the badges (remote images) and without Installation and Bug Reports, which
    do not concern a user already updating, then a link to the full release page."""
    lines = markdown.strip().splitlines()
    theme = ""
    if lines and lines[0].startswith("# "):
        title = lines.pop(0)[2:]
        theme = title.split(": ", 1)[1].strip() if ": " in title else ""
    while lines and (lines[0].startswith("[![") or not lines[0].strip()):
        lines.pop(0)
    fenced = False
    for index, line in enumerate(lines):
        stripped = line.strip()
        if stripped.startswith("```"):
            fenced = not fenced
        elif not fenced and (stripped in ("## 📦 Installation", "## 🐛 Bug Reports") or stripped.startswith("**Full Changelog:**")):
            lines = lines[:index]
            break
    while lines and lines[-1].strip() in ("", "---"):
        lines.pop()
    body = "\n".join(lines).strip()
    if not body:
        raise ValueError(f"Release notes of {version} are empty")
    heading = f"# v{version}: {theme}" if theme else f"# v{version}"
    return f"{heading}\n\n{body}\n\n[Full release notes on GitHub]({release_page(version)})\n"


def history(directory, version):
    """Notes of the releases since HISTORY_START older than `version`, newest first."""
    current = version_key(version)
    found = []
    for path in Path(directory).glob("*.md"):
        if re.fullmatch(r"\d+\.\d+\.\d+", path.stem) and HISTORY_START <= version_key(path.stem) < current:
            found.append((version_key(path.stem), path.stem, path.read_text()))
    return [(name, text) for _, name, text in sorted(found, reverse=True)]


def update_notes(markdown, version, earlier=()):
    body = "\n".join(release_section(text, name) for name, text in [(version, markdown), *earlier])
    # The notes sit in a CDATA section, which cannot contain its own terminator.
    return body.replace("]]>", "]]]]><![CDATA[>")


def appcast(version, build, url, signature, length, minimum_system, notes, earlier=(), date=None):
    page = release_page(version)
    return f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>How Was Your Day</title>
    <link>https://github.com/{REPO}</link>
    <item>
      <title>{escape(version)}</title>
      <pubDate>{date or formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{escape(build)}</sparkle:version>
      <sparkle:shortVersionString>{escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{escape(minimum_system)}</sparkle:minimumSystemVersion>
      <link>{escape(page)}</link>
      <description sparkle:format="markdown"><![CDATA[{update_notes(notes, version, earlier)}]]></description>
      <enclosure url={quoteattr(url)} type="application/octet-stream" sparkle:edSignature={quoteattr(signature)} length="{length}"/>
    </item>
  </channel>
</rss>
"""


def main(argv):
    parser = argparse.ArgumentParser()
    parser.add_argument("version"); parser.add_argument("build"); parser.add_argument("archive")
    parser.add_argument("signature"); parser.add_argument("output")
    parser.add_argument("--notes", required=True, help="Release notes in Markdown")
    parser.add_argument("--history", default=str(ROOT / "docs/releases"), help="Directory of earlier release notes (X.Y.Z.md)")
    parser.add_argument("--url", help="Archive URL (defaults to the GitHub release asset)")
    args = parser.parse_args(argv)
    if not re.fullmatch(r"\d+\.\d+\.\d+", args.version) or not args.build.isdigit():
        raise SystemExit("Expected VERSION x.y.z and a numeric BUILD")
    signature, length = parse_signature(args.signature)
    archive = Path(args.archive)
    if archive.stat().st_size != length:
        raise SystemExit(f"Signed length {length} differs from {archive} ({archive.stat().st_size} bytes)")
    with open(ROOT / "Resources/Info.plist", "rb") as plist:
        minimum_system = plistlib.load(plist)["LSMinimumSystemVersion"]
    url = args.url or f"https://github.com/{REPO}/releases/download/v{args.version}/{archive.name}"
    Path(args.output).write_text(appcast(args.version, args.build, url, signature, length, minimum_system,
                                              Path(args.notes).read_text(), history(args.history, args.version)))
    print("Appcast: " + args.output)


if __name__ == "__main__":
    main(sys.argv[1:])
