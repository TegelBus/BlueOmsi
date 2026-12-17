"""BlueOmsi's release notes from CHANGES.md.

  changes.py notes VERSION   the notes of VERSION: its own section, else `## Unreleased`
  changes.py stamp VERSION   `## Unreleased` becomes `## VERSION`, with a new empty one above
"""
import re
import sys

PATH = "CHANGES.md"


def sections(text):
    """(heading, body) of each `## ` section, in order."""
    parts = re.split(r"(?m)^## (.+)$", text)
    return [(parts[i].strip(), parts[i + 1]) for i in range(1, len(parts), 2)]


def notes(version):
    found = dict(sections(open(PATH, encoding="utf-8").read()))
    body = found.get(version) or found.get("Unreleased") or ""
    return body.strip()


def stamp(version):
    text = open(PATH, encoding="utf-8").read()
    found = dict(sections(text))
    if version in found or not found.get("Unreleased", "").strip():
        return False
    text = re.sub(r"(?m)^## Unreleased$", f"## Unreleased\n\n## {version}", text, count=1)
    open(PATH, "w", encoding="utf-8").write(text)
    return True


if __name__ == "__main__":
    what, version = sys.argv[1], sys.argv[2]
    if what == "notes":
        print(notes(version))
    elif what == "stamp":
        print("stamped" if stamp(version) else "unchanged")
