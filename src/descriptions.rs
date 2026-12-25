//! Older files keep a HumanoidDescription's body parts and accessories as properties.
//! As in Studio, they become children when the file opens, before those it has already.
use lune_roblox::instance::Instance;
use rbx_types::{Color3, Enum, Variant};
use std::collections::HashSet;

const WORN: [(&str, u32); 8] = [
    ("BackAccessory", 7),
    ("FaceAccessory", 3),
    ("FrontAccessory", 6),
    ("HairAccessory", 2),
    ("HatAccessory", 1),
    ("NeckAccessory", 4),
    ("ShouldersAccessory", 5),
    ("WaistAccessory", 8),
];
// The BodyPart values, by the order of the properties' names.
const BODY: [(&str, u32); 6] = [
    ("Head", 0),
    ("LeftArm", 2),
    ("LeftLeg", 4),
    ("RightArm", 3),
    ("RightLeg", 5),
    ("Torso", 1),
];

pub fn unpack(root: &Instance) {
    if root.get_class_name() == "HumanoidDescription" {
        open(root);
    }
    for o in root.get_descendants() {
        if o.get_class_name() == "HumanoidDescription" {
            open(&o);
        }
    }
}

fn take(desc: &Instance, key: &str) -> Option<Variant> {
    let value = desc.get_property(key)?;
    desc.remove_property(key);
    Some(value)
}

fn item(class: &str, kind: (&str, u32), id: i64) -> Instance {
    let o = Instance::new_orphaned(class);
    o.set_property(kind.0, Variant::Enum(Enum::from_u32(kind.1)));
    o.set_property("AssetId", Variant::Int64(id));
    o
}

// The number that starts each item between commas, unless it is 0 or less.
fn ids(text: &str) -> Vec<i64> {
    let mut seen = HashSet::new();
    text.split(',')
        .filter_map(|part| {
            let part = part.trim_start();
            let part = part.strip_prefix('+').unwrap_or(part);
            let end = part.find(|c: char| !c.is_ascii_digit());
            let digits = &part[..end.unwrap_or(part.len())];
            (!digits.is_empty()).then(|| digits.parse().unwrap_or(i64::MAX))
        })
        .filter(|id| *id > 0 && seen.insert(*id))
        .collect()
}

// The layered accessories, which AccessoryBlob keeps as JSON.
fn layered(text: &str) -> Vec<Instance> {
    let Ok(serde_json::Value::Array(entries)) = serde_json::from_str(text) else {
        return vec![];
    };
    let mut out = vec![];
    for entry in entries {
        let (Some(id), Some(kind)) = (entry["AssetId"].as_i64(), entry["AccessoryType"].as_str())
        else {
            continue;
        };
        let db = rbx_reflection_database::get().ok();
        let Some(kind) = db
            .and_then(|db| db.enums.get("AccessoryType"))
            .and_then(|e| e.items.get(kind))
        else {
            continue;
        };
        let o = item("AccessoryDescription", ("AccessoryType", *kind), id);
        o.set_property("IsLayered", Variant::Bool(true));
        if let Some(order) = entry["Order"].as_i64() {
            o.set_property("Order", Variant::Int32(order as i32));
        }
        if let Some(puffiness) = entry["Puffiness"].as_f64() {
            o.set_property("Puffiness", Variant::Float32(puffiness as f32));
        }
        out.push(o);
    }
    out
}

fn open(desc: &Instance) {
    let mut made = vec![];
    if let Some(Variant::String(text)) = take(desc, "AccessoryBlob") {
        made.extend(layered(&text));
    }
    for (key, kind) in WORN {
        if let Some(Variant::String(text)) = take(desc, key) {
            for id in ids(&text).into_iter().rev() {
                made.push(item("AccessoryDescription", ("AccessoryType", kind), id));
            }
        }
    }
    for (key, part) in BODY {
        let id = match take(desc, key) {
            Some(Variant::Int64(id)) => Some(id),
            Some(Variant::Int32(id)) => Some(id.into()),
            _ => None,
        };
        let color = match take(desc, &format!("{key}Color")) {
            Some(Variant::Color3(color)) => Some(color),
            Some(Variant::Color3uint8(c)) => {
                let part = |n: u8| f32::from(n) / 255.0;
                Some(Color3::new(part(c.r), part(c.g), part(c.b)))
            }
            _ => None,
        };
        if id.is_none() && color.is_none() {
            continue;
        }
        let o = item("BodyPartDescription", ("BodyPart", part), id.unwrap_or(0));
        if let Some(color) = color {
            o.set_property("Color", Variant::Color3(color));
        }
        made.push(o);
    }
    if made.is_empty() {
        return;
    }
    let kept = desc.get_children();
    for child in &kept {
        child.set_parent(None);
    }
    for child in made.iter().chain(&kept) {
        child.set_parent(Some(desc.clone()));
    }
}
