//! Measures how much of the Roblox API that game scripts can use is available
//! in the simulator, and keeps the generated part of docs/parity.md current.
//!
//! The baseline is tests/parity/roblox-api.json (rebuild it with
//! tests/parity/refresh.py). Each member is probed on a live object of its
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
        let _ = writeln!(
            src,
            "\t{{ class = {:?}, make = function() return {} end }},",
            entry["class"].as_str().unwrap(),
            entry["probe"].as_str().unwrap()
        );
    }
    src += r#"}
local function available(obj, kind, name)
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
local out, oldOut = {}, {}
for _, probe in probes do
	local ok, obj = pcall(probe.make)
	local function measure(members)
		local row = {}
		for _, kind in { "methods", "events", "callbacks", "properties" } do
			local bits = {}
			for _, name in members[kind] do
				table.insert(bits, if ok and obj ~= nil and available(obj, kind, name) then "1" else "0")
			end
			row[kind] = table.concat(bits)
		end
		return row
	end
	local row = measure(api[probe.class])
	if old[probe.class] then
		oldOut[probe.class] = measure(old[probe.class])
	end
	if not ok or obj == nil then
		row.error = tostring(obj)
	end
	out[probe.class] = row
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
module.Source = "local env = getfenv() return function(name) return env[name] ~= nil end"
local defined = require(module)
local globalOut = {}
for _, kind in { "functions", "properties" } do
	local bits = {}
	for _, name in globals[kind] do
		table.insert(bits, if defined(name) then "1" else "0")
	end
	globalOut[kind] = table.concat(bits)
end
print("PARITY " .. http:JSONEncode({ classes = out, deprecated = oldOut, datatypes = typedOut, globals = globalOut }))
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
    for entry in classes {
        let class = entry["class"].as_str().unwrap();
        let area = entry["area"].as_str().unwrap();
        let mut counts = [Count::default(); 3];
        let mut absent = Vec::new();
        for kind in KINDS {
            let names = api[class][kind].as_array().unwrap();
            let bits = results["classes"][class][kind].as_str().unwrap();
            assert_eq!(bits.len(), names.len(), "{class} {kind}");
            let mut c = Count::default();
            for (name, bit) in names.iter().zip(bits.chars()) {
                c.total += 1;
                if bit == '1' {
                    c.have += 1;
                } else if kind != "properties" {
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
    }
    // Deprecated members, all kinds together.
    let mut old = Count::default();
    let mut old_missing = String::new();
    for (class, kinds) in baseline["deprecated"].as_object().unwrap() {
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
    let mut typed_calls = roblox_globals;
    typed_calls.add(typed_kind["constructors"]);
    typed_calls.add(typed_kind["methods"]);
    let mut out = format!(
        "{BEGIN}\n<!-- Generated by tests/parity.rs. Refresh with UPDATE_PARITY=1 cargo test --release --test parity -->\n\n"
    );
    let _ = writeln!(
        out,
        "**{}% of the methods, events and callbacks** that game scripts can use on the {} tracked classes are available ({} of {}). The baseline has {all} members, from the Roblox engine API reference fetched {}.\n",
        percent(calls),
        classes.len(),
        calls.have,
        calls.total,
        baseline["fetched"].as_str().unwrap_or("?")
    );
    let _ = writeln!(
        out,
        "**{}% of the datatype constructors and methods and the Roblox globals** that game scripts can use are available ({} of {}), across {} tracked datatypes. Datatype properties are counted separately.\n",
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
    out += "\n### By class\n\n<details><summary>Every tracked class</summary>\n\n| Class | Area | Methods | Events and callbacks | Properties (readable) |\n| --- | --- | --- | --- | --- |\n";
    out += &rows;
    out += "\n</details>\n\n### By datatype\n\n<details><summary>Every tracked datatype</summary>\n\n| Datatype | Area | Constructors and functions | Methods | Properties |\n| --- | --- | --- | --- | --- |\n";
    out += &typed_rows;
    out += "\n</details>\n\n### Missing methods, events and callbacks\n\n<details><summary>By class</summary>\n\n";
    out += &missing;
    out += "\n</details>\n\n### Missing datatype members and globals\n\n<details><summary>By datatype</summary>\n\n";
    out += &typed_missing;
    out += "\n</details>\n\n### Missing deprecated members\n\n<details><summary>By class</summary>\n\n";
    out += &old_missing;
    out += "\n</details>\n";
    out += END;
    out
}

#[test]
fn parity_report_is_current() {
    let root = Path::new(env!("CARGO_MANIFEST_DIR"));
    let classes = read(&root.join("tests/parity/classes.json"))["classes"]
        .as_array()
        .unwrap()
        .clone();
    let datatypes = read(&root.join("tests/parity/datatypes.json"))["datatypes"]
        .as_array()
        .unwrap()
        .clone();
    let baseline = read(&root.join("tests/parity/roblox-api.json"));
    let api = &baseline["classes"];
    for entry in &datatypes {
        let name = entry["datatype"].as_str().unwrap();
        assert!(
            baseline["datatypes"].get(name).is_some(),
            "{name} is missing from roblox-api.json; run tests/parity/refresh.py"
        );
    }
    for entry in &classes {
        let class = entry["class"].as_str().unwrap();
        assert!(
            api.get(class).is_some(),
            "{class} is missing from roblox-api.json; run tests/parity/refresh.py"
        );
    }
    let dir = tempfile::tempdir().unwrap();
    let test = dir.path().join("parity.test.luau");
    fs::write(&test, probe_source(&classes, &datatypes, &baseline)).unwrap();
    let out = Command::new(env!("CARGO_BIN_EXE_rbx-headless"))
        .current_dir(dir.path())
        .args(["--json", "--empty", "--players", "1"])
        .arg(&test)
        .output()
        .unwrap();
    let report: Value = serde_json::from_slice(&out.stdout).unwrap();
    let log = report["results"][0]["log"].as_str().unwrap_or_default();
    let line = log
        .lines()
        .find_map(|l| l.strip_prefix("PARITY "))
        .unwrap_or_else(|| panic!("probe printed no report: {out:?}"));
    let results: Value = serde_json::from_str(line).unwrap();
    for entry in &classes {
        let class = entry["class"].as_str().unwrap();
        assert!(
            results["classes"][class].get("error").is_none(),
            "probe for {class} failed: {}",
            results["classes"][class]["error"]
        );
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
