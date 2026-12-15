#!/usr/bin/env python3
"""Check repository-owned documentation links and static SVG assets."""
from pathlib import Path
import re
from urllib.parse import unquote, urlsplit
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
GUIDES = (
    "INSTALLATION.md", "CONFIGURATION.md", "CLOUDFLARE.md",
    "SSH-ONBOARDING.md", "OPERATIONS.md", "TROUBLESHOOTING.md",
)
for name in GUIDES:
    for folder in ("docs", "docs/ru"):
        assert (ROOT / folder / name).is_file(), f"Missing {folder}/{name}"

paths = [*ROOT.glob("*.md"), *(ROOT / "docs").rglob("*.md")]
errors = []
links = 0

def anchors(path):
    result = set()
    seen = {}
    in_code = False
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith("~~~") or line.startswith(chr(96) * 3):
            in_code = not in_code
        if in_code:
            continue
        heading = re.match(r"^#{1,6}\s+(.+?)\s*$", line)
        if heading:
            slug = re.sub(r"[^\w\s-]", "", heading[1].lower()).replace(" ", "-")
            occurrence = seen.get(slug, 0)
            seen[slug] = occurrence + 1
            result.add(f"{slug}-{occurrence}" if occurrence else slug)
    return result

for path in paths:
    content = path.read_text(encoding="utf-8")
    targets = re.findall(r"\]\(([^)\s]+)\)", content)
    targets += re.findall(r'\b(?:href|src)="([^"]+)"', content)
    for target in targets:
        url = urlsplit(target)
        if url.scheme or url.netloc:
            continue
        dest = (path.parent / unquote(url.path)).resolve() if url.path else path
        links += 1
        if not dest.is_relative_to(ROOT) or not dest.exists():
            errors.append(f"{path.relative_to(ROOT)}: missing {target}")
        elif url.fragment and dest.suffix == ".md" and unquote(url.fragment) not in anchors(dest):
            errors.append(f"{path.relative_to(ROOT)}: missing heading {target}")

for name in ("logo.svg", "logo.ru.svg", "icon.svg"):
    svg = ROOT / "assets" / name
    tree = ET.parse(svg)
    assert tree.getroot().tag == "{http://www.w3.org/2000/svg}svg"
    for element in tree.iter():
        assert element.tag.rsplit("}", 1)[-1] not in {"script", "foreignObject", "image"}
        assert not any(key.lower().startswith("on") for key in element.attrib)
        for key, value in element.attrib.items():
            if key.rsplit("}", 1)[-1] == "href":
                assert value.startswith("#"), f"External reference in {svg}"

if errors:
    raise SystemExit("\n".join(errors))
print(f"PASS: {len(paths)} Markdown files, {links} local links, all three static SVG assets")

assert 'src="assets/logo.ru.svg"' in (ROOT / "README.md").read_text(encoding="utf-8")
assert 'src="assets/logo.svg"' in (ROOT / "README.en.md").read_text(encoding="utf-8")
print("PASS: Russian default homepage and language-specific banners")
