"""Rebuild tests/parity/roblox-api.json from the Roblox engine API reference.

For every class in tests/parity/classes.json this reads the creator docs page
(https://create.roblox.com/docs/reference/engine/classes/<Class>.md) and keeps
the members the class defines itself that a game Script can use:

- read or call security None;
- not gated by the PluginOrOpenCloud or InternalTest capability;
- not listed in tests/parity/excluded.json (documented as Studio-only in prose).

Deprecated members, which old games still call, are kept apart under "deprecated".

For every datatype in tests/parity/datatypes.json it reads datatypes/<Name>.md
and keeps the members that are not deprecated: constants, constructors and
functions on the datatype's global table, and properties and methods of its
values. From globals/RobloxGlobals.md it keeps the globals that are not
deprecated or excluded.

Usage: python3 tests/parity/refresh.py [--docs DIR] [--rules-only | --optional-only]
It also writes src/members.json, the thread safety and simulation access of each
member, which the simulator embeds; --rules-only writes only that file.
src/optional.txt lists the method parameters a script can leave out that
src/reflection.txt gives no default; --optional-only writes only that file.
With --docs, pages are read from DIR/<Class>.md, DIR/datatypes/<Name>.md and
DIR/RobloxGlobals.md instead of being downloaded.
Then run tests/parity/check_studio.luau in Studio to confirm every member exists
there, and UPDATE_PARITY=1 cargo test --release --test parity to refresh docs/parity.md.
"""

import argparse
import concurrent.futures
import datetime
import json
import pathlib
import re
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent
URL = "https://create.roblox.com/docs/reference/engine/classes/{}.md"
DATATYPE_URL = "https://create.roblox.com/docs/reference/engine/datatypes/{}.md"
GLOBALS_URL = "https://create.roblox.com/docs/reference/engine/globals/RobloxGlobals.md"
HEADING = re.compile(r"^### (Method|Event|Property|Callback): (\w+)[.:](\w+)(.*)$")
KINDS = {"Method": "methods", "Event": "events", "Property": "properties", "Callback": "callbacks"}
SECTIONS = {
    "Constants": "constructors",
    "Constructors": "constructors",
    "Functions": "constructors",
    "Properties": "properties",
    "Methods": "methods",
}
MEMBER = re.compile(r"^### (\w+)[.:](\w+)( \*\(deprecated\)\*)?\s*$")
GLOBAL = re.compile(r"^### (\w+)( \*\(deprecated\)\*)?\s*$")


def page(name, docs, url=URL, folder=""):
    if docs:
        return (docs / folder / f"{name}.md").read_text(encoding="utf-8")
    with urllib.request.urlopen(url.format(name), timeout=30) as response:
        return response.read().decode("utf-8")


# Yields (section, heading, body) for each ### heading under a ## section.
def sections(text):
    section = None
    for part in re.split(r"\n(?=##+ )", text):
        lines = part.split("\n")
        if lines[0].startswith("## "):
            section = lines[0][3:].strip()
        elif lines[0].startswith("### "):
            yield section, lines[0], "\n".join(lines[1:])


def datatype_members(name, text):
    found = set()
    for section, heading, body in sections(text):
        match = MEMBER.match(heading)
        kind = SECTIONS.get(section)
        if not kind or not match or match.group(1) != name:
            continue
        if match.group(3) or "> **Deprecated:**" in body:
            continue
        found.add((kind, match.group(2)))
    return found


def global_members(text, excluded):
    found = {"functions": set(), "properties": set()}
    for section, heading, body in sections(text):
        match = GLOBAL.match(heading)
        kind = {"Functions": "functions", "Properties": "properties"}.get(section)
        if not kind or not match or match.group(2) or "> **Deprecated:**" in body:
            continue
        if match.group(1) not in excluded:
            found[kind].add(match.group(1))
    return {kind: sorted(names) for kind, names in found.items()}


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
        if security != "None" or "PluginOrOpenCloud" in capabilities or "InternalTest" in capabilities:
            continue
        found.append((KINDS[kind], member, deprecated))
    return found


# Each member the class defines itself, with its thread safety and simulation access,
# as a code: its kind (m, p, e or c), its thread safety (S Safe, R ReadSafe, U Unsafe)
# and "+" with simulation access. The simulator reads these from src/members.json.
def rules(name, text):
    text = text.split("\n## Inherited Members", 1)[0]
    found = {}
    for section in re.split(r"\n(?=### )", text):
        lines = section.split("\n")
        match = HEADING.match(lines[0])
        if not match or match.group(2) != name:
            continue
        kind, member = match.group(1), match.group(3)
        body = "\n".join(lines[1:])
        if kind == "Property":
            block = re.search(r"```json\n(.*?)\n```", body, re.S)
            info = json.loads(block.group(1)) if block else {}
            thread = info.get("thread_safety", "ReadSafe")
            simulation = info.get("simulationAccess", False) is True
        else:
            line = re.search(r"^\*(?:Yields · )?Security: .*\*$", body, re.M)
            line = line.group(0) if line else ""
            thread = re.search(r"Thread Safety: (\w+)", line)
            thread = thread.group(1) if thread else "Unsafe"
            simulation = "Simulation Access: true" in line
        code = kind[0].lower() + {"Safe": "S", "ReadSafe": "R"}.get(thread, "U")
        found[member] = code + ("+" if simulation else "")
    return found


def write_rules(classes, docs, pages):
    out = {}
    for entry in classes:
        name = entry["class"]
        out[name] = rules(name, pages.get(name) or page(name, docs))
    path = HERE.parent.parent / "src" / "members.json"
    path.write_text(json.dumps(out, indent=1, sort_keys=True) + "\n")
    print(f"wrote {path} with {sum(len(v) for v in out.values())} member rules")


# The parameters a script can leave out although ReflectionService lists no default for
# them, from the "name?: type" and "name: type?" marks in the reference's signatures. "*" stands for all of
# them, for a method the reference does not describe.
def optional_parameters(text, name, parameters):
    signatures = re.findall(r"`" + re.escape(name) + r"\((.*?)\)(?:: .*?)?`", text)
    if not signatures:
        return ["*"]
    found = []
    for index, (parameter, default) in enumerate(parameters, 1):
        marks = [re.search(rf"\b{re.escape(parameter)}(\??): [^,]*?(\??)(?:,|$)", s) for s in signatures]
        if not default and any(not m or m.group(1) or m.group(2) for m in marks):
            found.append(str(index))
    return found


# Parameters neither source marks that Studio let a script leave out on 2026-12-22.
MEASURED = {
    "AudioEmitter.SetAngleAttenuation": ["1"],
    "AudioListener.SetAngleAttenuation": ["1"],
    "Instance.WaitForChild": ["2"],
    "SocialService.PromptFeedbackSubmissionAsync": ["1"],
}


def write_optional(docs):
    root = HERE.parent.parent / "src"
    methods, current = {}, None
    # Capabilities a game script does not have.
    closed = {"11", "23", "25", "26", "27", "29", "-"}
    for line in (root / "reflection.txt").read_text().splitlines():
        fields = line.split("\t")
        if fields[0] == "C":
            current = fields[1]
        elif fields[0] == "M" and not closed & set(fields[4].split(",")):
            parameters = [(p.split(":")[0], "=" in p) for p in fields[8:]]
            if any(not default for _, default in parameters):
                methods.setdefault(current, []).append((fields[1], parameters))

    def read(name):
        try:
            return name, page(name, docs)
        except OSError:
            return name, ""

    with concurrent.futures.ThreadPoolExecutor(16) as pool:
        pages = dict(pool.map(read, methods))
    lines = []
    for name in sorted(methods):
        for method, parameters in sorted(methods[name]):
            optional = optional_parameters(pages[name], f"{name}:{method}", parameters)
            optional = MEASURED.get(f"{name}.{method}", optional)
            if optional:
                lines.append(f"{name}.{method}\t{','.join(optional)}\n")
    path = root / "optional.txt"
    path.write_text("".join(lines))
    print(f"wrote {path} with {len(lines)} methods")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--docs", type=pathlib.Path)
    parser.add_argument("--rules-only", action="store_true", help="only rewrite src/members.json")
    parser.add_argument("--optional-only", action="store_true", help="only rewrite src/optional.txt")
    args = parser.parse_args()
    if args.optional_only:
        write_optional(args.docs)
        return
    classes = json.loads((HERE / "classes.json").read_text())["classes"]
    if args.rules_only:
        write_rules(classes, args.docs, {})
        return
    pages = {}
    exclusions = json.loads((HERE / "excluded.json").read_text())
    excluded = exclusions["members"]
    api, old = {}, {}
    for entry in classes:
        name = entry["class"]
        groups = {group: set() for group in KINDS.values()}
        retired = {group: set() for group in KINDS.values()}
        pages[name] = page(name, args.docs)
        for group, member, deprecated in members(name, pages[name]):
            if member not in excluded.get(name, []):
                (retired if deprecated else groups)[group].add(member)
        api[name] = {group: sorted(items) for group, items in groups.items()}
        if any(retired.values()):
            old[name] = {group: sorted(items) for group, items in retired.items()}
    datatypes = {}
    for entry in json.loads((HERE / "datatypes.json").read_text())["datatypes"]:
        name = entry["datatype"]
        groups = {group: set() for group in ("constructors", "methods", "properties")}
        for group, member in datatype_members(name, page(name, args.docs, DATATYPE_URL, "datatypes")):
            if member not in exclusions["datatypes"].get(name, []):
                groups[group].add(member)
        datatypes[name] = {group: sorted(items) for group, items in groups.items()}
    globals_page = page("RobloxGlobals", args.docs, GLOBALS_URL)
    roblox_globals = global_members(globals_page, exclusions["globals"])
    out = {
        "_about": "Members of each tracked class that a game Script can use, from the Roblox engine API reference. Rebuild with tests/parity/refresh.py.",
        "source": "https://create.roblox.com/docs/reference/engine",
        "fetched": datetime.date.today().isoformat(),
        "classes": api,
        "deprecated": old,
        "datatypes": datatypes,
        "globals": roblox_globals,
    }
    path = HERE / "roblox-api.json"
    path.write_text(json.dumps(out, indent=1, sort_keys=True) + "\n")
    write_rules(classes, args.docs, pages)
    write_optional(args.docs)
    total = sum(len(v) for c in api.values() for v in c.values())
    typed = sum(len(v) for c in datatypes.values() for v in c.values())
    print(
        f"wrote {path} with {total} members across {len(api)} classes, "
        f"{typed} across {len(datatypes)} datatypes and "
        f"{sum(len(v) for v in roblox_globals.values())} globals"
    )


if __name__ == "__main__":
    main()
