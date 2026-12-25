//! Measures how much of the Roblox API that game scripts can use is available
//! in the simulator, and keeps the generated part of docs/parity.md current.
//!
//! The baseline is tests/parity/roblox-api.json (rebuild it with
//! tests/parity/refresh.py): every class, member, enum item, datatype, library
//! and global Roblox gives game scripts. Whatever has no probe counts as missing,
//! so the figures cannot leave anything out. Each member is probed on a live object of its
//! class, each datatype member on the datatype's global table or a value of
//! it, and each Roblox global from inside a ModuleScript. When the report
//! changes, run:
//!     UPDATE_PARITY=1 cargo test --release --test parity
use serde_json::Value;
use std::{collections::BTreeMap, fmt::Write, fs, path::Path, process::Command};

const KINDS: [&str; 4] = ["methods", "events", "callbacks", "properties"];
const DATATYPE_KINDS: [&str; 3] = ["constructors", "methods", "properties"];
const BEGIN: &str = "<!-- parity:begin -->";
const END: &str = "<!-- parity:end -->";

fn read(path: &Path) -> Value {
    serde_json::from_str(&fs::read_to_string(path).unwrap()).unwrap()
}

// One Luau test that probes every member and prints one bit string per kind.
fn probe_source(classes: &[Value], datatypes: &[Value], baseline: &Value) -> String {
    let mut src = String::from("local http = game:GetService(\"HttpService\")\n");
    src += "local api = http:JSONDecode([==[";
    src += &serde_json::to_string(&baseline["classes"]).unwrap();
    src += "]==])\nlocal old = http:JSONDecode([==[";
    src += &serde_json::to_string(&baseline["deprecated"]).unwrap();
    src += "]==])\nlocal typed = http:JSONDecode([==[";
    src += &serde_json::to_string(&baseline["datatypes"]).unwrap();
    src += "]==])\nlocal globals = http:JSONDecode([==[";
    src += &serde_json::to_string(&baseline["globals"]).unwrap();
    src += "]==])\nlocal libraries = http:JSONDecode([==[";
    src += &serde_json::to_string(&baseline["libraries"]).unwrap();
    src += "]==])\nlocal luaGlobals = http:JSONDecode([==[";
    src += &serde_json::to_string(&baseline["luaGlobals"]).unwrap();
    src += "]==])\nlocal enums = http:JSONDecode([==[";
    src += &serde_json::to_string(&baseline["enums"]).unwrap();
    src += "]==])\nlocal datatypes = {\n";
    for entry in datatypes {
        let name = entry["datatype"].as_str().unwrap();
        let make = match entry["probe"].as_str() {
            Some(probe) => format!("function() return {probe} end"),
            None => "nil".into(),
        };
        let _ = writeln!(
            src,
            "\t{{ name = {name:?}, global = function() return {name} end, make = {make} }},"
        );
    }
    src += "}\nlocal probes = {\n";
    for entry in classes {
        let make = match entry["probe"].as_str() {
            Some(probe) => format!("function() return {probe} end"),
            None => "nil".into(),
        };
        let class = entry["class"].as_str().unwrap();
        let _ = writeln!(src, "\t{{ class = {class:?}, make = {make} }},");
    }
    src += "}\nlocal raises = {\n";
    for entry in classes {
        for (member, error) in entry["raises"].as_object().into_iter().flatten() {
            let class = entry["class"].as_str().unwrap();
            let _ = writeln!(src, "\t[\"{class}.{member}\"] = {error},");
        }
    }
    src += "}\nlocal refusals = {\n";
    for entry in classes {
        if let Some(way) = entry["refused"].as_str() {
            let class = entry["class"].as_str().unwrap();
            let _ = writeln!(src, "\t[{class:?}] = function() return {way} end,");
        }
    }
    src += r#"}
local function available(obj, kind, name, class)
	local error = raises[`{class}.{name}`]
	if error then
		return select(2, pcall(function()
			return obj[name]
		end)) == error
	end
	if kind == "callbacks" then
		return (pcall(function()
			-- Some callbacks can be set but not read, as in Roblox.
			obj[name] = function() end
		end))
	end
	local ok, value = pcall(function()
		return obj[name]
	end)
	if not ok then
		return false
	elseif kind == "methods" then
		return type(value) == "function"
	elseif kind == "events" then
		return value ~= nil
	end
	return typeof(obj) == "Instance" or value ~= nil
end
local out, oldOut, failed = {}, {}, {}
for _, probe in probes do
	local ok, obj = true, nil
	if probe.make then
		ok, obj = pcall(probe.make)
	end
	local function measure(members)
		-- One string per class, "methods|events|callbacks|properties", since a log
		-- holds 48 KB.
		local row = {}
		for _, kind in { "methods", "events", "callbacks", "properties" } do
			local bits = {}
			for _, name in members[kind] do
				table.insert(bits, if ok and obj ~= nil and available(obj, kind, name, probe.class) then "1" else "0")
			end
			table.insert(row, table.concat(bits))
		end
		return table.concat(row, "|")
	end
	if api[probe.class] then
		out[probe.class] = measure(api[probe.class])
	end
	if old[probe.class] then
		oldOut[probe.class] = measure(old[probe.class])
	end
	if probe.make and (not ok or obj == nil) then
		failed[probe.class] = tostring(obj):sub(1, 300)
	end
end
-- A datatype member counts when indexing it succeeds: a function for a method, a
-- value on a table, and anything a datatype value returns without raising.
local function has(target, kind, name)
	local ok, value = pcall(function()
		return target[name]
	end)
	if not ok or target == nil then
		return false
	elseif kind == "methods" then
		return type(value) == "function"
	end
	return value ~= nil or (kind == "properties" and type(target) ~= "table")
end
local typedOut = {}
for _, d in datatypes do
	local _, global = pcall(d.global)
	local made, value = false, nil
	if d.make then
		made, value = pcall(d.make)
	end
	local row = {}
	for _, kind in { "constructors", "methods", "properties" } do
		local bits = {}
		for _, name in typed[d.name][kind] do
			local target = if kind == "constructors" then global else (if made then value else nil)
			table.insert(bits, if has(target, kind, name) then "1" else "0")
		end
		row[kind] = table.concat(bits)
	end
	typedOut[d.name] = row
end
-- Globals are looked up where a game script sees them: inside a ModuleScript.
local module = Instance.new("ModuleScript")
module.Source = "local env = getfenv() return function(name, member) local v = env[name] if member then return type(v) == \"table\" and v[member] ~= nil end return v ~= nil end"
local defined = require(module)
local globalOut = {}
for _, kind in { "functions", "properties" } do
	local bits = {}
	for _, name in globals[kind] do
		table.insert(bits, if defined(name) then "1" else "0")
	end
	globalOut[kind] = table.concat(bits)
end
local function bitsOf(names, test)
	local bits = {}
	for _, name in names do
		table.insert(bits, if test(name) then "1" else "0")
	end
	return table.concat(bits)
end
local libraryOut, enumOut = {}, {}
for library, names in libraries do
	libraryOut[library] = bitsOf(names, function(name)
		return defined(library, name)
	end)
end
for enum, names in enums do
	enumOut[enum] = bitsOf(names, function(name)
		return (pcall(function()
			return Enum[enum][name].Value
		end))
	end)
end
-- What each way to a class Roblox gives no script raises.
local refused = {}
for class, way in refusals do
	local ok, err = pcall(way)
	refused[class] = if ok then "no error" elseif type(err) == "table" then err.Message else tostring(err)
end
print("PARITY " .. http:JSONEncode({ refused = refused, failed = failed, classes = out, deprecated = oldOut, datatypes = typedOut, globals = globalOut, libraries = libraryOut, luaGlobals = bitsOf(luaGlobals, defined), enums = enumOut }))
"#;
    src
}

#[derive(Default, Clone, Copy)]
struct Count {
    have: usize,
    total: usize,
}

impl Count {
    fn add(&mut self, other: Count) {
        self.have += other.have;
        self.total += other.total;
    }
    fn cell(self) -> String {
        if self.total == 0 {
            return "–".into();
        }
        format!("{}/{} ({}%)", self.have, self.total, percent(self))
    }
}

fn percent(c: Count) -> usize {
    // Rounded down, so 100% means nothing is missing.
    c.have * 100 / c.total.max(1)
}

// Counts each kind of a datatype's members and lists the missing ones.
fn tally(names: &Value, bits: &Value, label: &str, absent: &mut Vec<String>) -> Count {
    let names = names.as_array().unwrap();
    let bits = bits.as_str().unwrap();
    assert_eq!(bits.len(), names.len(), "{label}");
    let mut c = Count::default();
    for (name, bit) in names.iter().zip(bits.chars()) {
        c.total += 1;
        if bit == '1' {
            c.have += 1;
        } else {
            absent.push(name.as_str().unwrap().to_string());
        }
    }
    c
}

fn render(classes: &[Value], datatypes: &[Value], baseline: &Value, results: &Value) -> String {
    let api = &baseline["classes"];
    let mut by_kind: BTreeMap<&str, Count> = BTreeMap::new();
    let mut areas: Vec<(&str, [Count; 3])> = Vec::new();
    let mut rows = String::new();
    let mut missing = String::new();
    let mut unread = String::new();
    let mut tracked = 0;
    let mut refused = (0, 0, String::new());
    for entry in classes {
        let class = entry["class"].as_str().unwrap();
        if let Some(error) = entry["error"].as_str() {
            assert_eq!(results["refused"][class], error, "{class} is not refused");
            let count: usize = KINDS
                .iter()
                .map(|kind| api[class][*kind].as_array().map_or(0, Vec::len))
                .sum();
            refused.0 += 1;
            refused.1 += count;
            let way = entry["refused"].as_str().unwrap();
            let _ = writeln!(refused.2, "| {class} | `{way}` | {error} | {count} |");
            continue;
        }
        // Classes with only deprecated members are in that figure alone.
        if api.get(class).is_none() {
            continue;
        }
        tracked += 1;
        let area = entry["area"].as_str().unwrap();
        let mut counts = [Count::default(); 3];
        let mut absent = Vec::new();
        let mut unreadable = Vec::new();
        for kind in KINDS {
            let names = api[class][kind].as_array().unwrap();
            let bits = results["classes"][class][kind].as_str().unwrap();
            assert_eq!(bits.len(), names.len(), "{class} {kind}");
            let mut c = Count::default();
            for (name, bit) in names.iter().zip(bits.chars()) {
                c.total += 1;
                if bit == '1' {
                    c.have += 1;
                } else if kind == "properties" {
                    unreadable.push(name.as_str().unwrap());
                } else {
                    absent.push(name.as_str().unwrap().to_string());
                }
            }
            by_kind.entry(kind).or_default().add(c);
            let column = match kind {
                "methods" => 0,
                "events" | "callbacks" => 1,
                _ => 2,
            };
            counts[column].add(c);
        }
        match areas.iter_mut().find(|(name, _)| *name == area) {
            Some((_, total)) => (0..3).for_each(|i| total[i].add(counts[i])),
            None => areas.push((area, counts)),
        }
        let _ = writeln!(
            rows,
            "| {class} | {area} | {} | {} | {} |",
            counts[0].cell(),
            counts[1].cell(),
            counts[2].cell()
        );
        if !absent.is_empty() {
            absent.sort();
            let _ = writeln!(missing, "- **{class}:** {}", absent.join(", "));
        }
        if !unreadable.is_empty() {
            let _ = writeln!(unread, "- **{class}:** {}", unreadable.join(", "));
        }
    }
    // Deprecated members, all kinds together.
    let mut old = Count::default();
    let mut old_missing = String::new();
    for (class, kinds) in baseline["deprecated"].as_object().unwrap() {
        // No script can get one of these to use its members.
        if results["refused"].get(class).is_some() {
            continue;
        }
        let mut absent = Vec::new();
        for kind in KINDS {
            old.add(tally(
                &kinds[kind],
                &results["deprecated"][class][kind],
                &format!("{class} deprecated {kind}"),
                &mut absent,
            ));
        }
        if !absent.is_empty() {
            absent.sort();
            let _ = writeln!(old_missing, "- **{class}:** {}", absent.join(", "));
        }
    }
    let mut calls = Count::default();
    for kind in ["methods", "events", "callbacks"] {
        calls.add(by_kind[kind]);
    }
    let all: usize = by_kind.values().map(|c| c.total).sum();
    let mut typed_kind: BTreeMap<&str, Count> = BTreeMap::new();
    let mut typed_rows = String::new();
    let mut typed_missing = String::new();
    for entry in datatypes {
        let name = entry["datatype"].as_str().unwrap();
        let mut counts = [Count::default(); 3];
        let mut absent = Vec::new();
        for (i, kind) in DATATYPE_KINDS.into_iter().enumerate() {
            counts[i] = tally(
                &baseline["datatypes"][name][kind],
                &results["datatypes"][name][kind],
                &format!("{name} {kind}"),
                &mut absent,
            );
            typed_kind.entry(kind).or_default().add(counts[i]);
        }
        let _ = writeln!(
            typed_rows,
            "| {name} | {} | {} | {} | {} |",
            entry["area"].as_str().unwrap(),
            counts[0].cell(),
            counts[1].cell(),
            counts[2].cell()
        );
        if !absent.is_empty() {
            absent.sort();
            let _ = writeln!(typed_missing, "- **{name}:** {}", absent.join(", "));
        }
    }
    let mut absent = Vec::new();
    let mut roblox_globals = Count::default();
    for kind in ["functions", "properties"] {
        roblox_globals.add(tally(
            &baseline["globals"][kind],
            &results["globals"][kind],
            &format!("globals {kind}"),
            &mut absent,
        ));
    }
    if !absent.is_empty() {
        absent.sort();
        let _ = writeln!(typed_missing, "- **Roblox globals:** {}", absent.join(", "));
    }
    let mut luau = Count::default();
    let mut absent = Vec::new();
    luau.add(tally(
        &baseline["luaGlobals"],
        &results["luaGlobals"],
        "Luau globals",
        &mut absent,
    ));
    for (library, names) in baseline["libraries"].as_object().unwrap() {
        let mut gone = Vec::new();
        luau.add(tally(
            names,
            &results["libraries"][library],
            library,
            &mut gone,
        ));
        absent.extend(gone.iter().map(|name| format!("{library}.{name}")));
    }
    if !absent.is_empty() {
        let _ = writeln!(
            typed_missing,
            "- **Luau globals and libraries:** {}",
            absent.join(", ")
        );
    }
    let mut enums = Count::default();
    let mut enum_missing = String::new();
    for (name, items) in baseline["enums"].as_object().unwrap() {
        let mut absent = Vec::new();
        enums.add(tally(
            items,
            &results["enums"][name],
            &format!("Enum.{name}"),
            &mut absent,
        ));
        if !absent.is_empty() {
            let _ = writeln!(enum_missing, "- **{name}:** {}", absent.join(", "));
        }
    }
    let mut closed_rows = String::new();
    let closed = baseline["closed"].as_object().unwrap();
    for (class, why) in closed {
        let _ = writeln!(
            closed_rows,
            "| {class} | {} | {} |",
            why["capability"].as_str().unwrap(),
            why["members"]
        );
    }
    let mut typed_calls = roblox_globals;
    typed_calls.add(typed_kind["constructors"]);
    typed_calls.add(typed_kind["methods"]);
    let mut out = format!(
        "{BEGIN}\n<!-- Generated by tests/parity.rs. Refresh with UPDATE_PARITY=1 cargo test --release --test parity -->\n\n"
    );
    let _ = writeln!(
        out,
        "**{}% of the methods, events and callbacks** that Roblox gives game scripts are available ({} of {}), across all {tracked} classes that have any. The baseline is every one of the {all} members in the API dump of Studio {}, fetched {}. Listed below instead of counted: the {} [classes closed to game scripts](#classes-closed-to-game-scripts), and the {} [classes Roblox refuses to hand out](#classes-roblox-refuses-to-hand-out), with {} members, which the simulator refuses with the same errors.\n",
        percent(calls),
        calls.have,
        calls.total,
        baseline["studio"].as_str().unwrap(),
        baseline["fetched"].as_str().unwrap_or("?"),
        closed.len(),
        refused.0,
        refused.1
    );
    let _ = writeln!(
        out,
        "**{}% of the datatype constructors and methods and the Roblox globals** that game scripts can use are available ({} of {}), across all {} datatypes. Datatype properties are counted separately.\n",
        percent(typed_calls),
        typed_calls.have,
        typed_calls.total,
        datatypes.len()
    );
    let _ = writeln!(
        out,
        "**{}% of the deprecated members** of those classes, which older games still use, are available ({} of {}). They are left out of the figures above and below.\n",
        percent(old),
        old.have,
        old.total
    );
    out += "| Member kind | Available |\n| --- | --- |\n";
    for (label, kind) in [
        ("Methods", "methods"),
        ("Events", "events"),
        ("Callbacks", "callbacks"),
        ("Properties (readable)", "properties"),
    ] {
        let _ = writeln!(out, "| {label} | {} |", by_kind[kind].cell());
    }
    for (label, kind) in [
        ("Datatype constructors and functions", "constructors"),
        ("Datatype methods", "methods"),
        ("Datatype properties", "properties"),
    ] {
        let _ = writeln!(out, "| {label} | {} |", typed_kind[kind].cell());
    }
    let _ = writeln!(out, "| Roblox globals | {} |", roblox_globals.cell());
    let _ = writeln!(
        out,
        "| Luau globals and library members | {} |",
        luau.cell()
    );
    let _ = writeln!(out, "| Enum items | {} |", enums.cell());
    out += "\n### By area\n\n| Area | Methods | Events and callbacks | Properties (readable) |\n| --- | --- | --- | --- |\n";
    for (area, c) in &areas {
        let _ = writeln!(
            out,
            "| {area} | {} | {} | {} |",
            c[0].cell(),
            c[1].cell(),
            c[2].cell()
        );
    }
    out += "\n### By class\n\n<details><summary>Every class</summary>\n\n| Class | Area | Methods | Events and callbacks | Properties (readable) |\n| --- | --- | --- | --- | --- |\n";
    out += &rows;
    out += "\n</details>\n\n### By datatype\n\n<details><summary>Every datatype</summary>\n\n| Datatype | Area | Constructors and functions | Methods | Properties |\n| --- | --- | --- | --- | --- |\n";
    out += &typed_rows;
    out += "\n</details>\n\n### Missing methods, events and callbacks\n\n<details><summary>By class</summary>\n\n";
    out += &missing;
    out += "\n</details>\n\n### Missing properties\n\n<details><summary>By class</summary>\n\n";
    out += &unread;
    out += "\n</details>\n\n### Missing enum items\n\n<details><summary>By enum</summary>\n\n";
    out += &enum_missing;
    out += "\n</details>\n\n### Missing datatype members and globals\n\n<details><summary>By datatype</summary>\n\n";
    out += &typed_missing;
    out += "\n</details>\n\n### Missing deprecated members\n\n<details><summary>By class</summary>\n\n";
    out += &old_missing;
    out += "\n</details>\n\n### Classes closed to game scripts\n\nRoblox gives these to plugins (Plugin), Studio's debugger (LocalUser) or its own code (RobloxScript, RobloxEngine) only, by the capability ReflectionService lists.\n\n<details><summary>By class</summary>\n\n| Class | Needs | Members |\n| --- | --- | --- |\n";
    out += &closed_rows;
    out += "\n</details>\n\n### Classes Roblox refuses to hand out\n\nThe API lists these for game scripts, but no script can get one today: Studio answered the only way to each with this error, and this test checks that the simulator raises the same one.\n\n<details><summary>By class</summary>\n\n| Class | The way to one | Roblox's error | Members |\n| --- | --- | --- | --- |\n";
    out += &refused.2;
    out += "\n</details>\n";
    out += END;
    out
}

#[test]
fn parity_report_is_current() {
    let root = Path::new(env!("CARGO_MANIFEST_DIR"));
    let baseline = read(&root.join("tests/parity/roblox-api.json"));
    // Everything in the baseline counts, listed with a probe or not.
    let list = |file: &str, key: &str, name: &str, groups: &[&str]| -> Vec<Value> {
        let mut entries = read(&root.join(file))[key].as_array().unwrap().clone();
        for entry in &entries {
            // Some classes define no member a game script can use.
            let empty = baseline["empty"].as_array().unwrap().contains(&entry[name]);
            assert!(
                empty
                    || groups.iter().any(|group| baseline[*group]
                        .get(entry[name].as_str().unwrap())
                        .is_some()),
                "{} in {file} is not in roblox-api.json",
                entry[name]
            );
        }
        for group in groups {
            for found in baseline[*group].as_object().unwrap().keys() {
                if !entries.iter().any(|e| e[name] == found.as_str()) {
                    entries.push(serde_json::json!({ name: found, "area": "Not sorted yet" }));
                }
            }
        }
        entries
    };
    let classes = list(
        "tests/parity/classes.json",
        "classes",
        "class",
        &["classes", "deprecated"],
    );
    let datatypes = list(
        "tests/parity/datatypes.json",
        "datatypes",
        "datatype",
        &["datatypes"],
    );
    let dir = tempfile::tempdir().unwrap();
    let test = dir.path().join("parity.test.luau");
    fs::write(&test, probe_source(&classes, &datatypes, &baseline)).unwrap();
    let out = Command::new(env!("CARGO_BIN_EXE_rbx-headless"))
        .current_dir(dir.path())
        // A PackageLink only ever comes from a saved place.
        .args(["--json", "--players", "1", "-p"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/fixtures/links.rbxlx"
        ))
        .arg(&test)
        .output()
        .unwrap();
    let report: Value = serde_json::from_slice(&out.stdout).unwrap();
    let log = report["results"][0]["log"].as_str().unwrap_or_default();
    let line = log
        .lines()
        .find_map(|l| l.strip_prefix("PARITY "))
        .unwrap_or_else(|| panic!("probe printed no report: {out:?}"));
    let mut results: Value = serde_json::from_str(line).expect("the probe's report was cut short");
    for group in ["classes", "deprecated"] {
        for row in results[group].as_object_mut().unwrap().values_mut() {
            let bits = row.as_str().unwrap().to_string();
            *row = KINDS
                .into_iter()
                .zip(bits.split('|'))
                .map(|(kind, bits)| (kind.to_string(), Value::from(bits)))
                .collect::<serde_json::Map<_, _>>()
                .into();
        }
    }
    // An empty Luau table encodes as an array.
    if let Some(failed) = results["failed"].as_object() {
        assert!(failed.is_empty(), "probes failed: {failed:#?}");
    }
    let section = render(&classes, &datatypes, &baseline, &results);
    let path = root.join("docs/parity.md");
    // A Windows checkout may convert line endings; compare without them.
    let doc = fs::read_to_string(&path).unwrap().replace("\r\n", "\n");
    let start = doc
        .find(BEGIN)
        .expect("docs/parity.md has no parity:begin marker");
    let end = doc
        .find(END)
        .expect("docs/parity.md has no parity:end marker")
        + END.len();
    let updated = format!("{}{section}{}", &doc[..start], &doc[end..]);
    if std::env::var_os("UPDATE_PARITY").is_some() {
        fs::write(&path, &updated).unwrap();
    } else {
        assert!(
            doc == updated,
            "docs/parity.md is out of date. Run: UPDATE_PARITY=1 cargo test --release --test parity"
        );
    }
}
