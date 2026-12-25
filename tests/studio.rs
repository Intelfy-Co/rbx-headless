//! Replays scripts that were run in Roblox Studio and compares each answer with
//! the one Studio gave. See tests/studio/README.md.
use std::{
    collections::BTreeMap,
    fs,
    process::Command,
    sync::atomic::{AtomicUsize, Ordering::Relaxed},
    thread,
};

// How a recording ran: as a server script, one with deferred signals, a LocalScript, or
// a server script with a player in the game, which may have a LocalScript of its own.
// `Streamed` has one, in a place with StreamingEnabled: whose client script it uses, the
// place's StreamingTargetRadius, StreamingMinRadius, StreamOutBehavior and
// ModelStreamingBehavior, and what SEED stands for. `Touch` is paired as well, on a
// touch screen given as it is held across and upright.
#[derive(Clone, Copy, PartialEq)]
enum Ran {
    Server,
    Deferred,
    Client,
    Joined,
    JoinedDeferred,
    // A LocalScript, with its client part in ReplicatedFirst and in StarterGui.
    First,
    Paired,
    PairedDeferred,
    Touch(&'static str, &'static str),
    Streamed(&'static str, [u32; 4], u32),
}
use Ran::{
    Client, Deferred, First, Joined, JoinedDeferred, Paired, PairedDeferred, Server, Streamed,
    Touch,
};

// An iPhone 13: the screen's size, and the insets at its left, top, right and bottom,
// held across and then upright.
const PHONE: Ran = Touch(
    "Vector2.new(843, 388) { Left = 47, Right = 47 }",
    "Vector2.new(388, 843) { Top = 47, Bottom = 34 }",
);
// A tenth generation iPad.
const TABLET: Ran = Touch("Vector2.new(1179, 819) {}", "Vector2.new(819, 1179) {}");
const FILES: [(&str, &str, Ran); 214] = [
    // The longest one goes first.
    ("chats", "chats", Paired),
    ("trees", "trees", Server),
    ("trees", "trees-deferred", Deferred),
    ("signals", "signals", Server),
    ("signals", "signals-deferred", Deferred),
    ("values", "values", Server),
    ("joints", "joints", Server),
    ("welds", "welds", Server),
    ("paths", "paths", Server),
    ("maps", "maps", Server),
    ("leaps", "leaps", Server),
    ("costs", "costs", Server),
    ("slopes", "slopes", Server),
    ("grounds", "grounds", Server),
    ("links", "links", Server),
    ("climbs", "climbs", Server),
    ("hills", "hills", Server),
    ("terrain", "terrain", Server),
    ("waters", "waters", Server),
    ("operators", "operators", Server),
    ("arguments", "arguments", Server),
    ("rotations", "rotations", Server),
    ("oddframes", "oddframes", Server),
    ("tolerances", "tolerances", Server),
    ("defaults", "defaults", Server),
    ("methods", "methods", Server),
    ("states", "states", Server),
    ("libraries", "libraries", Server),
    ("members", "members", Server),
    ("crossings", "crossings", Server),
    ("queries", "queries", Server),
    ("bodies", "bodies", Server),
    ("rigs", "rigs", Server),
    ("hinges", "hinges", Server),
    ("crates", "crates", Server),
    ("vehicles", "vehicles", Server),
    ("tweens", "tweens", Server),
    ("tracks", "tracks", Server),
    ("poses", "poses", Server),
    ("bends", "bends", Server),
    ("clips", "clips", Server),
    ("blasts", "blasts", Server),
    ("births", "births", Server),
    ("writes", "writes", Server),
    ("reports", "reports", Server),
    ("spawns", "spawns", Joined),
    ("stands", "stands", Joined),
    ("bumps", "bumps", Joined),
    ("bumps2", "bumps2", Joined),
    ("bumps3", "bumps3", Joined),
    ("bumps4", "bumps4", Joined),
    ("scales", "scales", Joined),
    ("scales2", "scales2", Joined),
    ("screenscales", "screenscales", Joined),
    ("scales3", "scales3", Joined),
    ("tagging", "tagging", Joined),
    ("masses", "masses", Joined),
    ("groups", "groups", Joined),
    ("tweens3", "tweens3", Joined),
    ("groups2", "groups2", Joined),
    ("castgroups", "castgroups", Joined),
    ("regions4", "regions4", Joined),
    ("lands", "lands", Joined),
    ("pivots", "pivots", Joined),
    ("gorder", "gorder", Paired),
    ("grays", "grays", Paired),
    ("glabels", "glabels", Paired),
    ("gwide", "gwide", Paired),
    ("gscale", "gscale", Client),
    ("gwrap", "gwrap", Client),
    ("gscripts", "gscripts", Client),
    ("gchars", "gchars", Client),
    ("gfresh", "gfresh", Server),
    ("sides", "sides", Joined),
    ("sounds", "sounds", Paired),
    ("soundsb", "soundsb", Paired),
    ("soundsf", "soundsf", Paired),
    ("sounds", "sounds-client", Client),
    ("soundsb", "soundsb-client", Client),
    ("soundsf", "soundsf-client", Client),
    ("turns", "turns", Paired),
    ("slips", "slips", Paired),
    ("libs", "libs", Paired),
    ("later", "later", Paired),
    ("shown", "shown", Paired),
    ("chores", "chores", Paired),
    ("extras", "extras", Paired),
    ("aliases", "aliases", Paired),
    ("oddments", "oddments", Paired),
    ("views", "views", Client),
    ("screens", "screens", Client),
    ("skates", "skates", Paired),
    ("odds", "odds", Paired),
    ("fronts", "fronts", Joined),
    ("fronts2", "fronts2", Joined),
    ("fronts4", "fronts4", Joined),
    ("fronts3", "fronts3", Client),
    ("archives", "archives", Paired),
    ("reseat", "reseat", Paired),
    ("simstates", "simstates", Paired),
    ("charsounds", "charsounds", Paired),
    ("clickc", "clickc", Client),
    ("acts", "acts", Client),
    ("binds", "binds", Client),
    ("seatk", "seatk", Client),
    ("ctrls", "ctrls", Client),
    ("desckids", "desckids", Joined),
    ("desckids2", "desckids2", Joined),
    ("desckids3", "desckids3", Joined),
    ("desckids4", "desckids4", Joined),
    ("desckids5", "desckids5", Joined),
    ("avat1", "avat1", Joined),
    ("avat2", "avat2", Joined),
    ("avat3", "avat3", Joined),
    ("avat4", "avat4", Joined),
    ("avat5", "avat5", Joined),
    ("avat6", "avat6", Joined),
    ("avat7", "avat7", Joined),
    ("avat8", "avat8", Joined),
    ("avat9", "avat9", Joined),
    ("gedge", "gedge", Server),
    ("nooks", "nooks", Joined),
    ("errands", "errands", Joined),
    ("starts", "starts", First),
    ("qorder", "qorder", Server),
    ("regions5", "regions5", Joined),
    ("spawns", "spawns-deferred", JoinedDeferred),
    ("starters", "starters", Joined),
    ("gear", "gear", Joined),
    ("gear", "gear-deferred", JoinedDeferred),
    ("leavings", "leavings", Joined),
    ("leavings", "leavings-deferred", JoinedDeferred),
    ("quits", "quits", Joined),
    ("quits", "quits-deferred", JoinedDeferred),
    ("ousts", "ousts", Joined),
    ("looks", "looks", Joined),
    ("remotes", "remotes", Paired),
    ("remotes", "remotes-deferred", PairedDeferred),
    (
        "arrivals",
        "arrivals",
        Streamed("streams", [200, 64, 2, 0], 0),
    ),
    (
        "arrivals",
        "arrivals-improved",
        Streamed("streams", [200, 64, 0, 2], 0),
    ),
    (
        "returns",
        "returns",
        Streamed("returns", [200, 64, 2, 0], 0),
    ),
    (
        "returns",
        "returns-improved",
        Streamed("returns", [200, 64, 2, 2], 0),
    ),
    ("hops", "hops", Streamed("hops", [200, 64, 2, 0], 0)),
    (
        "tethers",
        "tethers",
        Streamed("streams", [200, 64, 2, 0], 0),
    ),
    ("bounds", "bounds", Streamed("streams", [200, 64, 2, 0], 0)),
    (
        "strolls",
        "strolls",
        Streamed("streams", [200, 64, 2, 2], 311),
    ),
    (
        "strolls",
        "strolls-wide",
        Streamed("streams", [330, 128, 2, 0], 312),
    ),
    (
        "strolls",
        "strolls-kept",
        Streamed("streams", [140, 64, 0, 2], 203),
    ),
    ("soils", "soils", Paired),
    ("edits", "edits", Paired),
    ("tenants", "tenants", Paired),
    ("craters", "craters", Joined),
    ("treads", "treads", Streamed("treads", [200, 64, 2, 0], 0)),
    (
        "treads",
        "treads-near",
        Streamed("treads", [130, 64, 2, 0], 0),
    ),
    ("treks", "treks", Streamed("treks", [100, 64, 2, 0], 0)),
    ("treks", "treks-far", Streamed("treks", [260, 64, 2, 0], 0)),
    ("layouts", "layouts", Client),
    ("interfaces", "interfaces", Client),
    ("measures", "measures", Client),
    ("texts", "texts", Client),
    ("labels", "labels", Client),
    ("trees", "trees-client", Client),
    ("signals", "signals-client", Client),
    ("values", "values-client", Client),
    ("joints", "joints-client", Client),
    ("welds", "welds-client", Client),
    ("reports", "reports-client", Client),
    ("methods", "methods-client", Client),
    ("writes", "writes-client", Client),
    ("defaults", "defaults-client", Client),
    ("styles", "styles", Client),
    ("relayouts", "relayouts", Client),
    ("sheets", "sheets", Client),
    ("brushes", "brushes", Client),
    ("vertices", "vertices", Client),
    ("seams", "seams", Client),
    ("hits", "hits", Client),
    ("clicks", "clicks", Client),
    ("inputs", "inputs", Client),
    ("gestures", "gestures", Client),
    ("scrolls", "scrolls", Client),
    ("drags", "drags", Client),
    ("carets", "carets", Client),
    ("mice", "mice", Client),
    ("detectors", "detectors", Paired),
    ("orbits", "orbits", Paired),
    ("occluders", "occluders", Paired),
    ("fades", "fades", Paired),
    ("stares", "stares", Paired),
    ("settings", "settings", Paired),
    ("steering", "steering", Paired),
    ("renders", "renders", Client),
    ("bindings", "bindings", Client),
    ("contexts", "contexts", Client),
    ("fingers", "fingers", Client),
    ("keycodes", "keycodes", Client),
    ("padkeys", "padkeys", Client),
    ("aboard", "aboard", Paired),
    ("seats", "seats", Paired),
    ("sitters", "sitters", Server),
    ("covers", "covers", Paired),
    ("actions", "actions", Paired),
    ("glasses", "glasses", Paired),
    ("taps", "taps", PHONE),
    ("hears", "hears", PHONE),
    ("buttons", "buttons", PHONE),
    ("buttons", "buttons-tablet", TABLET),
    ("touches", "touches", PHONE),
    ("touches", "touches-tablet", TABLET),
    ("translations", "translations", Server),
    ("dialects", "dialects", Server),
    ("templates", "templates", Server),
    ("localized", "localized", Client),
    ("localized2", "localized2", Client),
];

// These were recorded in a place with a floor around the origin, the new text chat and
// some ModuleScripts in ReplicatedFirst: plaza.xml.
const PLAZA: [&str; 14] = [
    "sounds", "soundsb", "soundsf", "turns", "slips", "libs", "later", "shown", "chores", "extras",
    "aliases", "oddments", "views", "screens",
];

// A place whose only script is the recorded one, as it was in Studio. The test holds
// Studio's answers, so it can print the cases that are not the same to the letter.
fn place(
    source: &str,
    client: &str,
    answers: &str,
    ran: Ran,
    chat: bool,
    plaza: Option<&str>,
) -> String {
    let version = u8::from(chat);
    let behavior = if matches!(ran, Deferred | JoinedDeferred | PairedDeferred) {
        "<token name=\"SignalBehavior\">2</token>"
    } else {
        ""
    };
    let streaming = if let Streamed(_, [target, least, out, model], _) = ran {
        format!(
            r#"<bool name="StreamingEnabled">true</bool><int name="StreamingTargetRadius">{target}</int><int name="StreamingMinRadius">{least}</int><token name="StreamOutBehavior">{out}</token><token name="ModelStreamingBehavior">{model}</token>"#
        )
    } else {
        String::new()
    };
    let (service, class, open, close) = if matches!(ran, Client | First) {
        let open = r#"<Item class="StarterPlayerScripts" referent="6"><Properties><string name="Name">StarterPlayerScripts</string></Properties>"#;
        ("StarterPlayer", "LocalScript", open, "</Item>")
    } else {
        ("ServerScriptService", "Script", "", "")
    };
    let paired = if matches!(ran, Paired | PairedDeferred | Streamed(..) | Touch(..)) {
        format!(
            r#"<Item class="StarterPlayer" referent="7"><Properties><string name="Name">StarterPlayer</string></Properties>
<Item class="StarterPlayerScripts" referent="8"><Properties><string name="Name">StarterPlayerScripts</string></Properties>
<Item class="LocalScript" referent="9"><Properties><string name="Name">probeclient</string><ProtectedString name="Source"><![CDATA[{client}]]></ProtectedString></Properties></Item></Item></Item>"#
        )
    } else if ran == First {
        ["ReplicatedFirst", "StarterGui"]
            .map(|at| {
                format!(
                    r#"<Item class="{at}" referent="{at}"><Properties><string name="Name">{at}</string></Properties>
<Item class="LocalScript" referent="{at}1"><Properties><string name="Name">part</string><ProtectedString name="Source"><![CDATA[{client}]]></ProtectedString></Properties></Item></Item>"#
                )
            })
            .concat()
    } else if ran == Client && !client.is_empty() {
        format!(
            r#"<Item class="ServerScriptService" referent="7"><Properties><string name="Name">ServerScriptService</string></Properties>
<Item class="Script" referent="8"><Properties><string name="Name">helper</string><ProtectedString name="Source"><![CDATA[{client}]]></ProtectedString></Properties></Item></Item>"#
        )
    } else {
        String::new()
    };
    // A script that says so ran on a wide floor at the origin, without a SpawnLocation.
    let ground = if source.contains("-- On a floor.") {
        r#"<Item class="Part" referent="1"><Properties><string name="Name">Baseplate</string><bool name="Anchored">true</bool><Vector3 name="size"><X>200</X><Y>4</Y><Z>200</Z></Vector3><CoordinateFrame name="CFrame"><X>0</X><Y>-2</Y><Z>0</Z><R00>1</R00><R01>0</R01><R02>0</R02><R10>0</R10><R11>1</R11><R12>0</R12><R20>0</R20><R21>0</R21><R22>1</R22></CoordinateFrame></Properties></Item>"#
    } else {
        r#"<Item class="SpawnLocation" referent="1"><Properties><string name="Name">Baseplate</string><bool name="Anchored">true</bool><Vector3 name="size"><X>60</X><Y>4</Y><Z>60</Z></Vector3><CoordinateFrame name="CFrame"><X>-600</X><Y>20</Y><Z>0</Z><R00>1</R00><R01>0</R01><R02>0</R02><R10>0</R10><R11>1</R11><R12>0</R12><R20>0</R20><R21>0</R21><R22>1</R22></CoordinateFrame></Properties></Item>"#
    };
    let world = plaza.map_or_else(
        || {
            format!(
                r#"<Item class="Workspace" referent="0"><Properties><string name="Name">Workspace</string><float name="FallenPartsDestroyHeight">-500</float>{behavior}{streaming}</Properties>
{ground}</Item>
<Item class="TextChatService" referent="10"><Properties><string name="Name">TextChatService</string><token name="ChatVersion">{version}</token></Properties></Item>
<Item class="Chat" referent="11"><Properties><string name="Name">Chat</string><bool name="LoadDefaultChat">{chat}</bool></Properties></Item>"#
            )
        },
        str::to_owned,
    );
    format!(
        r#"<roblox version="4">
{world}
<Item class="ServerStorage" referent="4"><Properties><string name="Name">ServerStorage</string></Properties>
<Item class="StringValue" referent="5"><Properties><string name="Name">Studio</string><string name="Value"><![CDATA[{answers}]]></string></Properties></Item></Item>
<Item class="{service}" referent="2"><Properties><string name="Name">{service}</string></Properties>
{open}<Item class="{class}" referent="3"><Properties><string name="Name">probe</string><ProtectedString name="Source"><![CDATA[{source}]]></ProtectedString></Properties></Item>{close}</Item>
{paired}
</roblox>"#
    )
}

// Each case's answers, in order: a name can come up more than once.
fn answers(text: &str) -> BTreeMap<String, Vec<String>> {
    let mut out: BTreeMap<String, Vec<String>> = BTreeMap::new();
    for line in text.lines() {
        if let Some((name, answer)) = line.split_once(" = ") {
            out.entry(name.into()).or_default().push(answer.into());
        }
    }
    out
}

// What Studio answered. A "-client" recording holds only the cases that a LocalScript
// answers another way than the server script, with "(not run)" for those it leaves out.
fn recorded(script: &str, recording: &str) -> String {
    let read = |name: &str| fs::read_to_string(format!("tests/studio/{name}.txt")).unwrap();
    let text = read(recording);
    if !recording.ends_with("-client") {
        return text;
    }
    let mut all = answers(&read(script));
    all.extend(answers(&text));
    all.retain(|_, list| list[0] != "(not run)");
    all.iter()
        .flat_map(|(name, list)| list.iter().map(move |a| format!("{name} = {a}\n")))
        .collect()
}

// The text with each number replaced by #, and the numbers. An address counts as
// no number, since no two runs share one.
fn numbers(text: &str) -> (String, Vec<f64>) {
    let (mut shape, mut found) = (String::new(), Vec::new());
    let chars: Vec<char> = text.chars().collect();
    let mut i = 0;
    while i < chars.len() {
        let inside = i > 0 && (chars[i - 1].is_alphanumeric() || chars[i - 1] == '_');
        let negative = chars[i] == '-' && chars.get(i + 1).is_some_and(char::is_ascii_digit);
        if inside || !(chars[i].is_ascii_digit() || negative) {
            shape.push(chars[i]);
            i += 1;
        } else if chars[i] == '0' && chars.get(i + 1) == Some(&'x') {
            i += 2;
            while chars.get(i).is_some_and(char::is_ascii_hexdigit) {
                i += 1;
            }
            shape += "0x";
        } else {
            let start = i;
            i += 1;
            while chars.get(i).is_some_and(|c| {
                c.is_ascii_digit()
                    || *c == '.'
                    || *c == 'e'
                    || (matches!(c, '-' | '+') && chars[i - 1] == 'e')
            }) {
                i += 1;
            }
            let word: String = chars[start..i].iter().collect();
            match word.parse() {
                Ok(n) => {
                    shape.push('#');
                    found.push(n);
                }
                Err(_) => shape += &word,
            }
        }
    }
    (shape, found)
}

// The recordings come from Studio on an Apple silicon Mac. Other processors and C
// libraries round some last digits another way, which can turn an angle of pi into
// minus pi, and some print a NaN's sign.
const RECORDED_HERE: bool = cfg!(all(target_os = "macos", target_arch = "aarch64"));

// Cases that use a number past the largest whole one, such as string.rep("x", 1e300), or
// the date of a year that Windows does not know.
const TOO_LARGE: [(&str, &str); 5] = [
    ("libs", "os and others"),
    ("slips", "slip 204"),
    ("libs", "string"),
    ("libs", "string.format"),
    ("libs", "utf8 and buffer"),
];
// What the processor and the C++ compiler decide: what infinity is as a whole number,
// and which of a function's arguments is checked first.
const DECIDED_BY_BUILD: [&str; 24] = [
    "bit32.arshift",
    "bit32.band",
    "bit32.bnot",
    "bit32.bor",
    "bit32.btest",
    "bit32.bxor",
    "bit32.byteswap",
    "bit32.countlz",
    "bit32.countrz",
    "bit32.extract",
    "bit32.lrotate",
    "bit32.lshift",
    "bit32.replace",
    "bit32.rrotate",
    "bit32.rshift",
    "math.atan2",
    "math.fmod",
    "math.frexp",
    "math.ldexp",
    "math.pow",
    "os.difftime",
    "string.char",
    "utf8.char",
    "utf8.codepoint",
];

fn plain(text: &str) -> String {
    text.replace("-nan(ind)", "nan").replace("-nan", "nan")
}

// Studio computes in 32 bits, so the last digits of a number may differ. Places on the
// screen are recorded to five digits.
fn near(x: f64, y: f64, slack: f64) -> bool {
    let close = |x: f64, y: f64| (x - y).abs() <= slack * x.abs().max(1.0);
    let half_turn = |x: f64| close(x.abs(), std::f64::consts::PI);
    x == y || close(x, y) || (!RECORDED_HERE && half_turn(x) && half_turn(y))
}

fn same(a: &str, b: &str, slack: f64) -> bool {
    let ((a, x), (b, y)) = (numbers(&plain(a)), numbers(&plain(b)));
    a == b && x.len() == y.len() && x.iter().zip(&y).all(|(&x, &y)| near(x, y, slack))
}

// Whether moving bodies keep to the places Studio had them at, every 0.15 seconds. The
// two clocks are up to two frames apart, so what moves fast may be further off.
const CLOSE: f64 = 0.2;
fn follows(theirs: &str, mine: &str) -> bool {
    let ((a, x), (b, y)) = (numbers(theirs), numbers(mine));
    let samples = theirs.split(' ').count();
    if a != b || x.len() != y.len() || x.len() % samples != 0 {
        return false;
    }
    let each = x.len() / samples;
    (0..x.len()).all(|i| {
        let before = i.checked_sub(each).map_or(0., |j| (x[i] - x[j]).abs());
        let after = x.get(i + each).map_or(0., |v| (v - x[i]).abs());
        (x[i] - y[i]).abs() <= CLOSE + before.max(after) * (2. / 60. / 0.15)
    })
}

// Whether bodies fall and land alike: pairs of a height and a speed.
fn falls(theirs: &str, mine: &str) -> bool {
    let ((a, x), (b, y)) = (numbers(theirs), numbers(mine));
    a == b
        && x.len() == y.len()
        && (x.iter().zip(&y).enumerate())
            .all(|(i, (x, y))| (x - y).abs() <= if i % 2 == 0 { 0.06 } else { 2.4 })
}

// Whether solid models tumble, stack and roll alike: how far they get goes by chance, so
// tumbles may differ by a sixth and rolls by a twentieth. One stack of ten may tremble.
fn tumbles(name: &str, theirs: &str, mine: &str) -> bool {
    let ((_, x), (_, y)) = (numbers(theirs), numbers(mine));
    let ([x], [y]) = (&x[..], &y[..]) else {
        return false;
    };
    (x - y).abs()
        <= match name {
            // On another processor the same twenty tumble another way.
            _ if name.ends_with("went") => x / if RECORDED_HERE { 6. } else { 4. },
            _ if name.starts_with("rolls") => x / 20.,
            _ if name.ends_with("still") => 1.,
            _ => 0.,
        }
}

// Two answers from shortly before they part, since some are long lists.
fn parting(a: &str, b: &str) -> (String, String) {
    let same = a.chars().zip(b.chars()).take_while(|(x, y)| x == y).count();
    let cut = |t: &str| {
        t.chars()
            .skip(same.saturating_sub(60))
            .take(260)
            .collect::<String>()
    };
    (cut(a), cut(b))
}

#[test]
fn scripts_answer_as_they_did_in_studio() {
    let read = |name: &str| fs::read_to_string(format!("tests/studio/{name}")).unwrap();
    let head = read("head.luau");
    // Cases known to differ, as "file: case: why".
    let text = read("differs.txt");
    let mut differs: BTreeMap<(String, String), bool> = text
        .lines()
        .filter(|l| !l.starts_with('#') && !l.is_empty())
        .map(|l| {
            let mut parts = l.splitn(3, ": ");
            let key = (parts.next().unwrap().into(), parts.next().unwrap().into());
            assert!(parts.next().is_some(), "no reason given: {l}");
            (key, false)
        })
        .collect();
    let dir = std::env::temp_dir().join(format!("rbx-headless-studio-{}", std::process::id()));
    fs::create_dir_all(&dir).unwrap();
    let report = r"VIEWPORT headless.allowScriptErrors = true headless.boot()
                    local read = [[
                        local probe = game.ReplicatedStorage:FindFirstChild('Probe')
                        return probe and probe:GetAttribute('Answers')
                    ]]
                    local answers
                    repeat
                        task.wait()
                        answers = ANSWERS
                    until answers
                    local function cases(text)
                        local out = {}
                        for _, line in text:split('\n') do
                            local name = line:match('^(.-) = ')
                            if name then
                                out[name] = (out[name] or '') .. line .. '\n'
                            end
                        end
                        return out
                    end
                    local ours = cases(answers)
                    -- What the scripts printed is not of interest.
                    print('WHAT IT RECORDED')
                    -- On other processors many last digits differ, and one run prints at
                    -- most 64 KB, so only numbers further apart are compared below.
                    local function rough(lines)
                        if EXACT then
                            return lines
                        end
                        return (lines:gsub('%-?%d+%.%d+e?[+-]?%d*', function(n)
                            return if tonumber(n) then string.format('%.5g', tonumber(n)) else nil
                        end))
                    end
                    local theirs = cases(game.ServerStorage.Studio.Value)
                    for name, lines in ours do
                        if not theirs[name] then
                            print(lines)
                        end
                    end
                    for name, lines in theirs do
                        if ours[name] ~= lines and (not ours[name] or rough(ours[name]) ~= rough(lines)) then
                            print(ours[name] or name .. ' = no answer')
                        end
                    end
                    print('compared')"
    .replace("EXACT", if RECORDED_HERE { "true" } else { "false" });
    // One process per worker slot: with all of them started at once, the last ones could
    // wait for a slot longer than the five minutes the simulator allows.
    let next = AtomicUsize::new(0);
    // RECORDINGS=name,name runs only those, while working on them.
    let only = std::env::var("RECORDINGS").unwrap_or_default();
    let wanted = |name: &str| only.is_empty() || only.split(',').any(|n| n == name);
    let worker = || {
        let mut done = Vec::new();
        while let Some((script, recording, ran)) = FILES.get(next.fetch_add(1, Relaxed)) {
            if !wanted(recording) {
                continue;
            }
            let source = format!(
                "{head}{}\nprobeValue:SetAttribute(\"Answers\", table.concat(out, \"\\n\"))\n",
                read(&format!("{script}.luau"))
            );
            let (source, client) = match ran {
                First | Paired | PairedDeferred | Touch(..) => {
                    (source, read(&format!("{script}.client.luau")))
                }
                Streamed(client, _, seed) => (
                    source.replace("SEED", &seed.to_string()),
                    read(&format!("{client}.client.luau")),
                ),
                // A LocalScript may have a helper on the server.
                Client => (
                    source,
                    fs::read_to_string(format!("tests/studio/{script}.server.luau"))
                        .unwrap_or_default(),
                ),
                _ => (source, String::new()),
            };
            let file = dir.join(format!("{recording}.rbxlx"));
            let answers = recorded(script, recording);
            // The others were taken without a chat window, or where none was in the way.
            let chat = *recording == "chats";
            let plaza = PLAZA.contains(script).then(|| read("plaza.xml"));
            let text = place(&source, &client, &answers, *ran, chat, plaza.as_deref());
            fs::write(&file, text).unwrap();
            let out = Command::new(env!("CARGO_BIN_EXE_rbx-headless"))
                .args(["--timeout", "300"])
                .args(match ran {
                    Server | Deferred => ["--players", "0"].as_slice(),
                    _ => ["--play", "--players", "1"].as_slice(),
                })
                .arg("-p")
                .arg(&file)
                .args([
                    "-e",
                    &(if let Touch(across, upright) = ran {
                        let held = |way: &str| {
                            let (size, insets) = way.split_once(" {").unwrap();
                            format!("headless.viewport, headless.guiInsets = {size}, {{ Device = {{{insets} }}")
                        };
                        report
                            .replace("VIEWPORT", &held(across))
                            .replace(
                                "headless.boot()",
                                &r"headless.boot()
                    local player = game.Players:GetPlayers()[1]
                    headless.client(player, [[
                        local input = game:GetService('UserInputService')
                        input.TouchEnabled, input.KeyboardEnabled, input.MouseEnabled = true, false, false
                    ]])
                    headless.clientGame(player).Players.LocalPlayer:WaitForChild('PlayerGui')
                        :GetPropertyChangedSignal('ScreenOrientation'):Once(function()
                            UPRIGHT
                        end)"
                                .replace("UPRIGHT", &held(upright)),
                            )
                            .replace("ANSWERS", "loadstring(read)()")
                    } else if matches!(ran, Client | First) {
                        report
                            .replace("VIEWPORT", "headless.viewport = Vector2.new(1529, 814)")
                            .replace(
                                "ANSWERS",
                                "headless.client(game.Players:GetPlayers()[1], read)",
                            )
                    } else {
                        report
                            .replace(
                                "VIEWPORT",
                                if *ran == Paired {
                                    "headless.viewport = Vector2.new(1529, 814)"
                                } else {
                                    ""
                                },
                            )
                            .replace("ANSWERS", "loadstring(read)()")
                    }),
                ])
                .output()
                .unwrap();
            done.push((*script, *recording, *ran, out));
        }
        done
    };
    let runs: Vec<_> = thread::scope(|s| {
        // STUDIO_WORKERS lowers how many run at once on a busy computer.
        let count = std::env::var("STUDIO_WORKERS")
            .ok()
            .and_then(|n| n.parse().ok())
            .unwrap_or(8);
        let workers: Vec<_> = (0..count).map(|_| s.spawn(worker)).collect();
        workers
            .into_iter()
            .flat_map(|w| w.join().unwrap())
            .collect()
    });
    let mut wrong = String::new();
    for (script, recording, ran, out) in runs {
        // Windows may end its lines another way.
        let ours = String::from_utf8_lossy(&out.stdout).replace('\r', "");
        assert!(out.status.success(), "{recording}: {ours}");
        // Without this a script that never answers would pass.
        if !ours.contains("compared") {
            wrong += &format!("{recording}: gave no answers\n{ours}\n");
            continue;
        }
        // Between what the script printed and the run's own summary.
        let ours = ours.rsplit("WHAT IT RECORDED").next().unwrap();
        let ours = answers(ours.split("\nSimulation\t").next().unwrap());
        let recorded = answers(&recorded(script, recording));
        // The deferred recordings hold only the cases that deferring signals changes, and
        // `arguments` covers the methods that `operators` calls.
        // Hits are written with three decimals.
        let slack = match (recording, ran) {
            ("queries", _) => 1.5e-3,
            ("poses" | "bends", _) => 1.6e-3,
            ("clips", _) => 1.1e-4,
            // Written to three digits.
            (
                "bodies" | "orbits" | "fades" | "steering" | "fingers" | "contexts" | "tweens3",
                _,
            ) => 2.5e-3,
            // Heights and places written with two decimals.
            ("hills" | "terrain", _) => 1.05e-2,
            // Speeds and turns after a frame, which come close but not to the digit.
            ("waters", _) => 2e-2,
            // Angles after a second, up to two frames apart.
            ("hinges", _) => 5e-2,
            // By how much a wheel's turn grows in a frame.
            ("vehicles", _) => 8.5e-2,
            // Clocks of tracks, up to two frames apart.
            ("tracks", _) => 3.4e-2,
            (_, Client | Touch(..)) => 1e-4,
            _ => 1e-6,
        };
        // `treads-near` was taken without the looks right after each move, and `fronts` tell
        // what Roblox's servers answered in Studio alone.
        let whole = !recording.ends_with("-deferred")
            && !recording.starts_with("fronts")
            && !["operators", "treads-near"].contains(&recording);
        for name in ours
            .keys()
            .filter(|name| whole && !recorded.contains_key(*name))
        {
            wrong += &format!("{recording}: {name} is answered here but was not recorded\n");
        }
        for (name, theirs) in recorded {
            if !RECORDED_HERE
                && (recording == "libraries" && DECIDED_BY_BUILD.contains(&name.as_str())
                    || TOO_LARGE.contains(&(recording, name.as_str())))
            {
                continue;
            }
            // What a server script is known to answer another way, a LocalScript may too.
            if recording.ends_with("-client")
                && differs.contains_key(&(script.into(), name.clone()))
            {
                continue;
            }
            let mine = ours.get(&name).cloned().unwrap_or_else(|| theirs.clone());
            let known = differs.get_mut(&(recording.into(), name.clone()));
            let agree = theirs.len() == mine.len()
                && theirs.iter().zip(&mine).all(|(a, b)| {
                    if recording == "rigs" {
                        follows(a, b)
                    } else if recording == "lands" {
                        falls(a, b)
                    } else if recording == "crates" {
                        tumbles(&name, a, b)
                    } else {
                        same(a, b, slack)
                    }
                });
            match (agree, known) {
                (false, None) => {
                    let all = |t: &[String]| numbers(&plain(&t.join("\n"))).1;
                    let apart = all(&theirs)
                        .into_iter()
                        .zip(all(&mine))
                        .find(|&(x, y)| !near(x, y, slack));
                    let (theirs, mine) = parting(&theirs.join("\n"), &mine.join("\n"));
                    wrong +=
                        &format!("{recording}: {name}\n  Studio {theirs:?}\n  here   {mine:?}\n");
                    if let Some((x, y)) = apart {
                        wrong += &format!("  first apart at {x} and {y}\n");
                    }
                }
                (_, Some(seen)) => {
                    *seen = true;
                    if agree && RECORDED_HERE {
                        wrong += &format!(
                            "{recording}: {name} matches now: take it out of differs.txt\n"
                        );
                    }
                }
                (true, None) => {}
            }
        }
    }
    let _ = fs::remove_dir_all(&dir);
    for ((recording, name), seen) in differs {
        if !seen && wanted(&recording) {
            wrong += &format!("{recording}: {name} is in differs.txt but was not recorded\n");
        }
    }
    assert!(wrong.is_empty(), "{wrong}");
}
