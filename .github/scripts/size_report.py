"""what fills the binary: the linker map of YozorWA summed by library, largest first, and the files of the ipa"""
import re
import sys
import zipfile
from collections import defaultdict

map_path, ipa_path = sys.argv[1], sys.argv[2]
files = {}
sizes = defaultdict(int)
section = None
for line in open(map_path, errors="replace"):
    if line.startswith("# Object files:"):
        section = "objects"
        continue
    if line.startswith("# Sections:"):
        section = "sections"
        continue
    if line.startswith("# Symbols:"):
        section = "symbols"
        continue
    if line.startswith("# Dead Stripped Symbols:"):
        break
    if section == "objects":
        match = re.match(r"\[\s*(\d+)\]\s+(.*)", line)
        if match:
            path = match.group(2).strip()
            library = re.sub(r"\(.*\)$", "", path).rsplit("/", 1)[-1]
            files[int(match.group(1))] = library
    elif section == "symbols":
        match = re.match(r"0x[0-9A-Fa-f]+\s+0x([0-9A-Fa-f]+)\s+\[\s*(\d+)\]", line)
        if match:
            sizes[files.get(int(match.group(2)), "?")] += int(match.group(1), 16)
total = sum(sizes.values())
print(f"binary contents by library, {total / 1e6:.1f} MB in all")
for library, size in sorted(sizes.items(), key=lambda item: -item[1])[:30]:
    print(f"{size / 1e6:8.2f} MB  {100 * size / max(total, 1):5.1f}%  {library}")
with zipfile.ZipFile(ipa_path) as ipa:
    print(f"\nthe ipa, {sum(i.compress_size for i in ipa.infolist()) / 1e6:.1f} MB packed")
    for info in sorted(ipa.infolist(), key=lambda i: -i.file_size)[:12]:
        print(f"{info.file_size / 1e6:8.2f} MB  {info.compress_size / 1e6:8.2f} MB packed  {info.filename}")
