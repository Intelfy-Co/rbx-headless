"""Rebuild tests/parity/roblox-api.json from the Roblox engine API reference.

The classes and members come from the API dump of the current Studio release,
which lists every class Roblox has, so nothing can be left out by not being on a
list. A member counts when a game Script can use it:

- its read or call security is None;
- it is not NotScriptable, and not gated by a capability in CLOSED;
- its class is not gated by a capability in CLOSED, by src/reflection.txt;
- it is not listed in tests/parity/excluded.json (documented as Studio-only).

The classes left out, and why, are kept under "closed" and shown in docs/parity.md.
tests/parity/classes.json says how to make an object of each class to probe. A
class it does not list still counts, with every member missing.

Deprecated members, which old games still call, are kept apart under "deprecated".
Enum items come from the dump too.

For every datatype the reference documents it reads datatypes/<Name>.md
and keeps the members that are not deprecated: constants, constructors and
functions on the datatype's global table, and properties and methods of its
values. From globals/RobloxGlobals.md and globals/LuaGlobals.md it keeps the
globals that are not deprecated or excluded, and from libraries/<name>.md the
members of each Luau library.

Usage: python3 tests/parity/refresh.py [--docs DIR] [--rules-only | --optional-only]
It also writes src/members.json, the thread safety and simulation access of each
member, which the simulator embeds; --rules-only writes only that file.
src/optional.txt lists the method parameters a script can leave out that
src/reflection.txt gives no default; --optional-only writes only that file.
With --docs, pages are read from DIR/<Class>.md, DIR/datatypes/<Name>.md,
DIR/libraries/<name>.md, DIR/RobloxGlobals.md and DIR/LuaGlobals.md instead of
being downloaded, and the dump from DIR/API-Dump.json.
Then run tests/parity/check_studio.luau in Studio to confirm every member exists
there, and UPDATE_PARITY=1 cargo test --release --test parity to refresh docs/parity.md.
"""

import argparse
import concurrent.futures
import datetime
import json
import pathlib
import re
import time
import urllib.error
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent
URL = "https://create.roblox.com/docs/reference/engine/classes/{}.md"
DATATYPE_URL = "https://create.roblox.com/docs/reference/engine/datatypes/{}.md"
LIBRARY_URL = "https://create.roblox.com/docs/reference/engine/libraries/{}.md"
GLOBALS_URL = "https://create.roblox.com/docs/reference/engine/globals/{}.md"
INDEX_URL = "https://api.github.com/repos/Roblox/creator-docs/contents/content/en-us/reference/engine/{}"
VERSION_URL = "https://clientsettingscdn.roblox.com/v2/client-version/WindowsStudio64"
DUMP_URL = "https://setup.rbxcdn.com/{}-API-Dump.json"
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


# Downloads a page, trying again after a network error. A page that does not exist
# raises FileNotFoundError; any other failure stops the run, so nothing goes missing
# without a word.
def fetch(url):
    for attempt in range(5):
        try:
            with urllib.request.urlopen(url, timeout=60) as response:
                return response.read().decode("utf-8")
        except urllib.error.HTTPError as error:
            if error.code == 404:
                raise FileNotFoundError(url) from error
            failure = error
        except OSError as error:
            failure = error
        time.sleep(2**attempt)
    raise RuntimeError(f"could not download {url}: {failure}")


def page(name, docs, url=URL, folder=""):
    if docs:
        return (docs / folder / f"{name}.md").read_text(encoding="utf-8")
    return fetch(url.format(name))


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


def fetch_json(url):
    return json.loads(fetch(url))


# The API dump of the Studio release Roblox ships today, and its version.
def api_dump(docs):
    if docs:
        return json.loads((docs / "API-Dump.json").read_text(encoding="utf-8")), "local copy"
    release = fetch_json(VERSION_URL)
    return fetch_json(DUMP_URL.format(release["clientVersionUpload"])), release["version"]


# The names of every datatype or library page in the reference.
def index(folder, docs):
    if docs:
        return sorted(p.stem for p in (docs / folder).glob("*.md"))
    return sorted(entry["name"].removesuffix(".yaml") for entry in fetch_json(INDEX_URL.format(folder)))


# Capabilities a game script never has: they belong to plugins, Studio's debugger and
# assistant, and Roblox's own scripts. ReflectionService numbers them.
CLOSED = {
    "23": "Plugin",
    "24": "LocalUser",
    "26": "RobloxScript",
    "27": "RobloxEngine",
    "29": "InternalTest",
    "30": "PluginOrOpenCloud",
    "31": "Assistant",
}


# The capability that closes each class to game scripts, by src/reflection.txt.
def closed_classes():
    found = {}
    for line in (HERE.parent.parent / "src" / "reflection.txt").read_text().splitlines():
        fields = line.split("\t")
        if fields[0] == "C":
            shut = [CLOSED[c] for c in fields[6].split(",") if c in CLOSED]
            if shut:
                found[fields[1]] = shut[0]
    return found


def members(entry):
    kinds = {"Function": "methods", "Event": "events", "Property": "properties", "Callback": "callbacks"}
    found = []
    for member in entry["Members"]:
        security, capabilities = member["Security"], member.get("Capabilities") or []
        if isinstance(security, dict):
            security = security["Read"]
        if isinstance(capabilities, dict):
            capabilities = capabilities.get("Read", [])
        tags = [tag for tag in member.get("Tags", []) if isinstance(tag, str)]
        if security != "None" or "NotScriptable" in tags or set(CLOSED.values()) & set(capabilities):
            continue
        found.append((kinds[member["MemberType"]], member["Name"], "Deprecated" in tags))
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


def write_rules(classes, docs):
    def read(name):
        try:
            return name, page(name, docs)
        except FileNotFoundError:
            return name, None

    out = {}
    with concurrent.futures.ThreadPoolExecutor(16) as pool:
        for name, text in pool.map(read, [entry["class"] for entry in classes]):
            if text is None:
                print(f"no reference page for {name}")
            else:
                out[name] = rules(name, text)
    path = HERE.parent.parent / "src" / "members.json"
    path.write_text(json.dumps(out, indent=1, sort_keys=True) + "\n")
    print(f"wrote {path} with {sum(len(v) for v in out.values())} member rules")


# The parameters a script can leave out although ReflectionService lists no default for
# them, from the "name?: type" and "name: type?" marks in the reference's signatures. 
def optional_parameters(text, name, parameters):
    signatures = re.findall(r"`" + re.escape(name) + r"\((.*?)\)(?:: .*?)?`", text)
    if not signatures:
        # Studio asks for every parameter of the methods the reference leaves out.
        return []
    found = []
    for index, (parameter, default) in enumerate(parameters, 1):
        marks = [re.search(rf"\b{re.escape(parameter)}(\??): [^,]*?(\??)(?:,|$)", s) for s in signatures]
        if not default and any(not m or m.group(1) or m.group(2) for m in marks):
            found.append(str(index))
    return found


# Parameters neither source marks that Studio let a script leave out on 2026-12-22.
MEASURED = {
    "AudioEmitter.SetAngleAttenuation": ["1"],
    "AudioEmitter.SetDistanceAttenuation": ["1"],
    "AudioListener.SetAngleAttenuation": ["1"],
    "AudioListener.SetDistanceAttenuation": ["1"],
    "HttpService.JSONEncode": ["1"],
    "Instance.SetAttribute": ["2"],
    "Instance.WaitForChild": ["2"],
    "SocialService.PromptFeedbackSubmissionAsync": ["1"],
    "StarterGui.SetCore": ["2"],
    "StyleQuery.SetCondition": ["2"],
    "StyleRule.SetDefaultPropertyTransition": ["1"],
    "StyleRule.SetProperty": ["2"],
    "StyleRule.SetPropertyTransition": ["2"],
    "TestService.Check": ["3"],
    "TestService.Checkpoint": ["2"],
    "TestService.Error": ["2"],
    "TestService.Fail": ["2"],
    "TestService.Message": ["2"],
    "TestService.Require": ["3"],
    "TestService.Warn": ["3"],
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
        except FileNotFoundError:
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
        write_rules(classes, args.docs)
        return
    exclusions = json.loads((HERE / "excluded.json").read_text())
    excluded = exclusions["members"]
    dump, version = api_dump(args.docs)
    shut = closed_classes()
    api, old, closed, empty = {}, {}, {}, []
    for entry in dump["Classes"]:
        name = entry["Name"]
        found = [m for m in members(entry) if m[1] not in excluded.get(name, [])]
        if name in shut:
            if found:
                closed[name] = {"capability": shut[name], "members": len(found)}
            continue
        groups = {group: set() for group in KINDS.values()}
        retired = {group: set() for group in KINDS.values()}
        for group, member, deprecated in found:
            (retired if deprecated else groups)[group].add(member)
        if any(groups.values()):
            api[name] = {group: sorted(items) for group, items in groups.items()}
        if any(retired.values()):
            old[name] = {group: sorted(items) for group, items in retired.items()}
        if not found:
            empty.append(name)
    enums = {
        entry["Name"]: sorted(i["Name"] for i in entry["Items"] if "Deprecated" not in i.get("Tags", []))
        for entry in dump["Enums"]
        if "Deprecated" not in entry.get("Tags", [])
    }
    with concurrent.futures.ThreadPoolExecutor(16) as pool:
        names = [n for n in index("datatypes", args.docs) if n not in exclusions["datatypes"]]
        pages = pool.map(lambda n: page(n, args.docs, DATATYPE_URL, "datatypes"), names)
        datatypes = {}
        for name, text in zip(names, pages):
            groups = {group: set() for group in ("constructors", "methods", "properties")}
            for group, member in datatype_members(name, text):
                groups[group].add(member)
            datatypes[name] = {group: sorted(items) for group, items in groups.items()}
        names = index("libraries", args.docs)
        pages = pool.map(lambda n: page(n, args.docs, LIBRARY_URL, "libraries"), names)
        libraries = {n: sorted({m for _, m in datatype_members(n, text)}) for n, text in zip(names, pages)}
    roblox_globals = global_members(page("RobloxGlobals", args.docs, GLOBALS_URL), exclusions["globals"])
    lua_globals = global_members(page("LuaGlobals", args.docs, GLOBALS_URL), exclusions["globals"])
    out = {
        "_about": "Every member of the Roblox API that a game Script can use, from Studio's API dump and the engine API reference. Rebuild with tests/parity/refresh.py.",
        "source": "https://create.roblox.com/docs/reference/engine",
        "studio": version,
        "fetched": datetime.date.today().isoformat(),
        "classes": api,
        "deprecated": old,
        "closed": closed,
        "empty": sorted(empty),
        "enums": enums,
        "datatypes": datatypes,
        "libraries": libraries,
        "globals": roblox_globals,
        "luaGlobals": sorted(lua_globals["functions"] + lua_globals["properties"]),
    }
    path = HERE / "roblox-api.json"
    path.write_text(json.dumps(out, indent=1, sort_keys=True) + "\n")
    write_rules(classes, args.docs)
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
