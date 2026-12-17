"""Rebuild tests/parity/roblox-api.json from the Roblox engine API reference.

For every class in tests/parity/classes.json this reads the creator docs page
(https://create.roblox.com/docs/reference/engine/classes/<Class>.md) and keeps
the members the class defines itself that a game Script can use:

- not deprecated;
- read or call security None;
- not gated by the PluginOrOpenCloud capability;
- not listed in tests/parity/excluded.json (documented as Studio-only in prose).

Usage: python3 tests/parity/refresh.py [--docs DIR]
With --docs, pages are read from DIR/<Class>.md instead of being downloaded.
Then run tests/parity/check_studio.luau in Studio to confirm every member exists
there, and UPDATE_PARITY=1 cargo test --release --test parity to refresh docs/parity.md.
"""

import argparse
import datetime
import json
import pathlib
import re
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent
URL = "https://create.roblox.com/docs/reference/engine/classes/{}.md"
HEADING = re.compile(r"^### (Method|Event|Property|Callback): (\w+)[.:](\w+)(.*)$")
KINDS = {"Method": "methods", "Event": "events", "Property": "properties", "Callback": "callbacks"}


def page(name, docs):
    if docs:
        return (docs / f"{name}.md").read_text(encoding="utf-8")
    with urllib.request.urlopen(URL.format(name), timeout=30) as response:
        return response.read().decode("utf-8")


def members(name, text):
    text = text.split("\n## Inherited Members", 1)[0]
    found = []
    sections = re.split(r"\n(?=### )", text)
    for section in sections:
        lines = section.split("\n")
        match = HEADING.match(lines[0])
        if not match or match.group(2) != name:
            continue
        kind, member = match.group(1), match.group(3)
        body = "\n".join(lines[1:])
        deprecated = "> **Deprecated:**" in body
        security, capabilities = "None", ""
        if kind == "Property":
            block = re.search(r"```json\n(.*?)\n```", body, re.S)
            info = json.loads(block.group(1)) if block else {}
            deprecated = deprecated or info.get("deprecated", False)
            security = info.get("security", {}).get("read", "None")
            capabilities = json.dumps(info.get("capabilities", ""))
        else:
            line = re.search(r"^\*(?:Yields · )?Security: (\w+)(.*)\*$", body, re.M)
            if line:
                security, capabilities = line.group(1), line.group(2)
        if deprecated or security != "None" or "PluginOrOpenCloud" in capabilities:
            continue
        found.append((KINDS[kind], member))
    return found


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--docs", type=pathlib.Path)
    args = parser.parse_args()
    classes = json.loads((HERE / "classes.json").read_text())["classes"]
    excluded = json.loads((HERE / "excluded.json").read_text())["members"]
    api = {}
    for entry in classes:
        name = entry["class"]
        groups = {group: set() for group in KINDS.values()}
        for group, member in members(name, page(name, args.docs)):
            if member not in excluded.get(name, []):
                groups[group].add(member)
        api[name] = {group: sorted(items) for group, items in groups.items()}
    out = {
        "_about": "Members of each tracked class that a game Script can use, from the Roblox engine API reference. Rebuild with tests/parity/refresh.py.",
        "source": "https://create.roblox.com/docs/reference/engine",
        "fetched": datetime.date.today().isoformat(),
        "classes": api,
    }
    path = HERE / "roblox-api.json"
    path.write_text(json.dumps(out, indent=1, sort_keys=True) + "\n")
    total = sum(len(v) for c in api.values() for v in c.values())
    print(f"wrote {path} with {total} members across {len(api)} classes")


if __name__ == "__main__":
    main()
