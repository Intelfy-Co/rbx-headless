//! Reads of instance members without the instance library's slower path. It looks a
//! member up by walking the class tree and finds an instance's one userdata by its
//! printed name, each time. Here both are remembered. Whatever is unusual is left to
//! the library, which also writes its error messages.
use crate::frames;
use glam::{Mat4, Vec3};
use lune_roblox::datatypes::types::{CFrame, Color3, UDim, UDim2, Vector2, Vector3};
use lune_roblox::instance::{Instance, instance_to_lua, registry::InstanceRegistry};
use mlua::{
    AnyUserData, Error, FromLua, Function, LightUserData, Lua, LuaString, Table, UserDataRef, Value,
};
use rbx_dom_weak::{
    Ustr,
    types::{Ref, Variant, VariantType},
    ustr,
};
use rbx_reflection::{DataType, PropertyKind, PropertySerialization};
use std::{
    cell::{Cell, RefCell},
    collections::{HashMap, VecDeque},
    hash::{BuildHasherDefault, Hash, Hasher},
    rc::Rc,
    sync::Arc,
};

// Class names, property names and enums are few and are not chosen by an attacker.
#[derive(Default)]
struct Fast(u64);
impl Hasher for Fast {
    fn finish(&self) -> u64 {
        self.0 ^ (self.0 >> 29)
    }
    fn write(&mut self, bytes: &[u8]) {
        for part in bytes.chunks(8) {
            let mut word = [0; 8];
            word[..part.len()].copy_from_slice(part);
            self.write_u64(u64::from_le_bytes(word));
        }
    }
    fn write_u8(&mut self, n: u8) {
        self.write_u64(n.into());
    }
    fn write_u64(&mut self, n: u64) {
        self.0 = (self.0.rotate_left(5) ^ n).wrapping_mul(0x517c_c1b7_2722_0a95);
    }
    fn write_usize(&mut self, n: usize) {
        self.write_u64(n as u64);
    }
    fn write_u128(&mut self, n: u128) {
        self.write_u64(n as u64);
    }
}
type Map<K, V> = HashMap<K, V, BuildHasherDefault<Fast>>;

#[derive(Clone, Copy)]
struct Stored(Ustr, Option<&'static Variant>, Option<&'static str>, bool);

enum Member {
    // A property the library stores, with its default, its enum and whether it is an
    // instance, which is nil until it is set.
    Stored(Stored),
    Getter(Function),
    Method(Function),
    Other,
}

struct Reads {
    // By class, then by name.
    members: RefCell<Map<usize, Map<Box<[u8]>, Rc<Member>>>>,
    enums: RefCell<Map<(usize, u32), Value>>,
    // Instances' userdata by a number made of their references. Weak values.
    seen: Table,
    // What each class is, by the class and the name asked for.
    kinds: RefCell<Map<usize, Map<Box<[u8]>, bool>>>,
    // The place's own tree, which lives as long as the state.
    tree: Cell<u64>,
}

fn slow() -> Value {
    Value::LightUserData(LightUserData(std::ptr::dangling_mut::<std::ffi::c_void>()))
}

fn number(o: Ref) -> f64 {
    let mut h = Fast::default();
    o.hash(&mut h);
    (h.finish() >> 11) as f64
}

impl Reads {
    pub fn instance(&self, lua: &Lua, o: Instance) -> mlua::Result<Value> {
        let key = number(o.dom_ref);
        if let Value::UserData(known) = self.seen.raw_get(key)?
            && known
                .borrow::<Instance>()
                .is_ok_and(|k| k.dom_ref == o.dom_ref && k.dom_id == o.dom_id)
        {
            return Ok(Value::UserData(known));
        }
        let made = instance_to_lua(lua, o)?;
        self.seen.raw_set(key, &made)?;
        Ok(made)
    }
    fn maybe(&self, lua: &Lua, o: Option<Instance>) -> mlua::Result<Value> {
        o.map_or(Ok(Value::Nil), |o| self.instance(lua, o))
    }
    fn alive(&self, o: &Instance) -> bool {
        // A tree goes with its last instance, and reading one that is gone panics.
        (o.dom_id == self.tree.get() && o.with_dom(|d| d.get_by_ref(o.dom_ref).is_some()))
            || Instance::new_opt(o.dom_id, o.dom_ref).is_some()
    }
    fn is_a(&self, class: Ustr, wanted: &[u8]) -> bool {
        let at = class.as_str().as_ptr() as usize;
        if let Some(is) = self.kinds.borrow().get(&at).and_then(|c| c.get(wanted)) {
            return *is;
        }
        let name = String::from_utf8_lossy(wanted);
        let mut is = name == "Instance" || class.as_str() == name;
        if let Ok(db) = rbx_reflection_database::get()
            && !is
        {
            let mut at = db.classes.get(class.as_str());
            while let Some(c) = at {
                is |= c.name == name;
                at = c.superclass.as_ref().and_then(|s| db.classes.get(&**s));
            }
        }
        self.kinds
            .borrow_mut()
            .entry(at)
            .or_default()
            .insert(wanted.into(), is);
        is
    }
    // The reference of the first child, or descendant in the library's order, that fits.
    fn find(
        &self,
        lua: &Lua,
        o: &Instance,
        deep: bool,
        fits: impl Fn(&rbx_dom_weak::Instance) -> bool,
    ) -> mlua::Result<Value> {
        self.check(o)?;
        let found = o.with_dom(|d| {
            let mut next: VecDeque<Ref> = d
                .get_by_ref(o.dom_ref)?
                .children()
                .iter()
                .copied()
                .collect();
            while let Some(at) = next.pop_front() {
                if let Some(i) = d.get_by_ref(at) {
                    if fits(i) {
                        return Some(at);
                    }
                    if deep {
                        next.extend(i.children());
                    }
                }
            }
            None
        });
        self.at(lua, o, found)
    }
    fn above(
        &self,
        lua: &Lua,
        o: &Instance,
        fits: impl Fn(&rbx_dom_weak::Instance) -> bool,
    ) -> mlua::Result<Value> {
        self.check(o)?;
        let found = o.with_dom(|d| {
            let mut at = d.get_by_ref(o.dom_ref)?.parent();
            while let Some(i) = d.get_by_ref(at) {
                if fits(i) {
                    return Some((at, at == d.root_ref()));
                }
                at = i.parent();
            }
            None
        });
        // The library makes an instance of a tree's root only in its own search.
        match found {
            Some((at, true)) => self.maybe(lua, o.find_ancestor(|i| i.referent() == at)),
            found => self.at(lua, o, found.map(|f| f.0)),
        }
    }
    fn at(&self, lua: &Lua, o: &Instance, found: Option<Ref>) -> mlua::Result<Value> {
        self.maybe(lua, found.and_then(|at| Instance::new_opt(o.dom_id, at)))
    }
    fn check(&self, o: &Instance) -> mlua::Result<()> {
        if self.alive(o) {
            Ok(())
        } else {
            Err(mlua::Error::runtime("Instance has been destroyed"))
        }
    }
    // The boxes of the parts below an instance. `solid` gives the one of a part that may
    // hold a solid.
    fn boxes(&self, lua: &Lua, o: &Instance, solid: &Function) -> mlua::Result<Vec<(Mat4, Vec3)>> {
        self.check(o)?;
        let mut parts = Vec::new();
        o.with_dom(|d| {
            let below = |at| {
                let children = d.get_by_ref(at).map_or(&[][..], |i| i.children());
                children.iter().rev().copied().collect::<Vec<_>>()
            };
            let mut next = below(o.dom_ref);
            let [frame, size, shape] = ["CFrame", "Size", "Shape"].map(ustr);
            while let Some(at) = next.pop() {
                let Some(i) = d.get_by_ref(at) else { continue };
                next.extend(below(at));
                if !self.is_a(i.class, b"BasePart") {
                    continue;
                }
                let has = |name: &Ustr| {
                    let usual = || default(i.class.as_str(), name.as_str());
                    i.properties.get(name).or_else(usual)
                };
                let known = match (has(&frame), has(&size)) {
                    (Some(Variant::CFrame(cf)), Some(Variant::Vector3(s)))
                        if !self.is_a(i.class, b"PartOperation") && i.class != "MeshPart" =>
                    {
                        let mut s = Vector3::from(*s).0;
                        let kind = match i.properties.get(&shape) {
                            Some(Variant::Enum(e)) => e.to_u32(),
                            Some(Variant::EnumItem(e)) => e.value,
                            _ => 1,
                        };
                        if i.class == "Part" && kind == 0 {
                            s = Vec3::splat(s.x.min(s.y).min(s.z));
                        } else if i.class == "Part" && kind == 2 {
                            s = Vec3::new(s.x, s.y.min(s.z), s.y.min(s.z));
                        }
                        Some((CFrame::from(*cf).0, s))
                    }
                    _ => None,
                };
                parts.push((at, known));
            }
        });
        let mut out = Vec::with_capacity(parts.len());
        for (at, known) in parts {
            out.push(match known {
                Some(known) => known,
                None => {
                    let part = self.at(lua, o, Some(at))?;
                    let (cf, size) =
                        solid.call::<(UserDataRef<CFrame>, UserDataRef<Vector3>)>(part)?;
                    (cf.0, size.0)
                }
            });
        }
        Ok(out)
    }
    fn list(&self, lua: &Lua, list: Vec<Instance>) -> mlua::Result<Value> {
        let out = lua.create_table_with_capacity(list.len(), 0)?;
        for o in list {
            out.raw_push(self.instance(lua, o)?)?;
        }
        Ok(Value::Table(out))
    }
    fn parent(&self, lua: &Lua, o: &Instance) -> mlua::Result<Value> {
        if self.alive(o) {
            self.maybe(lua, o.get_parent())
        } else {
            Ok(slow())
        }
    }
    fn name(&self, lua: &Lua, o: &Instance) -> mlua::Result<Value> {
        if !self.alive(o) {
            return Ok(slow());
        }
        let name = o.with_dom(|d| d.get_by_ref(o.dom_ref).map(|i| lua.create_string(&i.name)));
        name.map_or_else(|| Ok(slow()), |n| Ok(Value::String(n?)))
    }
    // What an instance in a tree has for a property, or the number of an enum's item
    // that has not been seen yet.
    fn stored(
        &self,
        lua: &Lua,
        o: &Instance,
        Stored(name, default, kind, empty): &Stored,
    ) -> mlua::Result<Result<Value, u32>> {
        let v = o.with_dom(|d| {
            d.get_by_ref(o.dom_ref).map_or(Held::Gone, |i| {
                i.properties.get(name).or(*default).map_or(
                    if *empty {
                        Held::Plain(Value::Nil)
                    } else {
                        Held::Other
                    },
                    held,
                )
            })
        });
        Ok(Ok(match v {
            Held::Plain(v) => v,
            Held::Text(s) => Value::String(lua.create_string(s)?),
            Held::Instance(at) => self.maybe(lua, Instance::new_opt(o.dom_id, at))?,
            Held::Vector(v) => Value::UserData(lua.create_userdata(v)?),
            Held::Frame(v) => Value::UserData(lua.create_userdata(v)?),
            Held::Color(v) => Value::UserData(lua.create_userdata(v)?),
            Held::Flat(v) => Value::UserData(lua.create_userdata(v)?),
            Held::Side(v) => Value::UserData(lua.create_userdata(v)?),
            Held::Sides(v) => Value::UserData(lua.create_userdata(v)?),
            Held::Enum(n) => {
                let at = (kind.map_or(0, |k| k.as_ptr() as usize), n);
                match self.enums.borrow().get(&at) {
                    Some(v) => v.clone(),
                    None => return Ok(Err(n)),
                }
            }
            Held::Gone | Held::Other => slow(),
        }))
    }
    fn member(&self, lua: &Lua, o: &Instance, key: &LuaString) -> Rc<Member> {
        let class = o.get_class_name();
        // The library keeps one copy of each class name for good.
        let at = class.as_ptr() as usize;
        let bytes = key.as_bytes();
        if let Some(m) = self.members.borrow().get(&at).and_then(|c| c.get(&*bytes)) {
            return m.clone();
        }
        let made = Rc::new(find(lua, o, class, &bytes));
        // Children are found by any name: those are not kept.
        if !matches!(*made, Member::Other) {
            self.members
                .borrow_mut()
                .entry(at)
                .or_default()
                .insert((*bytes).into(), made.clone());
        }
        made
    }
}

// What instances of a class have for a property until it is set.
fn default(class: &str, name: &str) -> Option<&'static Variant> {
    let db = rbx_reflection_database::get().ok()?;
    let mut at = db.classes.get(class);
    while let Some(c) = at {
        if let Some(v) = c.default_properties.get(name) {
            return Some(v);
        }
        at = c.superclass.as_ref().and_then(|s| db.classes.get(&**s));
    }
    None
}

fn find(lua: &Lua, o: &Instance, class: &str, key: &[u8]) -> Member {
    let Ok(name) = std::str::from_utf8(key) else {
        return Member::Other;
    };
    if matches!(
        name,
        "Attributes" | "Tags" | "Workspace" | "Terrain" | "CurrentCamera"
    ) {
        return Member::Other;
    }
    let Ok(db) = rbx_reflection_database::get() else {
        return Member::Other;
    };
    let Some(first) = db.classes.get(class) else {
        return Member::Other;
    };
    let chain = || {
        std::iter::successors(Some(first), |c| {
            c.superclass.as_ref().and_then(|s| db.classes.get(&**s))
        })
    };
    let Some(property) = chain().find_map(|c| c.properties.get(name)) else {
        if let Some(f) = InstanceRegistry::find_property_getter(lua, o, name) {
            return Member::Getter(f);
        }
        return InstanceRegistry::find_method(lua, o, name).map_or(Member::Other, Member::Method);
    };
    if let PropertyKind::Canonical {
        serialization: PropertySerialization::Migrate(_),
    } = property.kind
    {
        return Member::Other;
    }
    let default = default(class, name);
    match &property.data_type {
        DataType::Enum(e) => Member::Stored(Stored(ustr(name), default, Some(e), false)),
        DataType::Value(t) => {
            Member::Stored(Stored(ustr(name), default, None, *t == VariantType::Ref))
        }
        _ => Member::Other,
    }
}

enum Held {
    Plain(Value),
    Instance(Ref),
    Text(String),
    Enum(u32),
    Vector(Vector3),
    Frame(CFrame),
    Color(Color3),
    Flat(Vector2),
    Side(UDim),
    Sides(UDim2),
    Gone,
    Other,
}
fn held(v: &Variant) -> Held {
    match v {
        Variant::Bool(b) => Held::Plain(Value::Boolean(*b)),
        Variant::Int32(n) => Held::Plain(Value::Number(f64::from(*n))),
        Variant::Int64(n) => Held::Plain(Value::Number(*n as f64)),
        Variant::Float32(n) => Held::Plain(Value::Number(f64::from(*n))),
        Variant::Float64(n) => Held::Plain(Value::Number(*n)),
        Variant::String(s) => Held::Text(s.clone()),
        Variant::Ref(r) => Held::Instance(*r),
        Variant::Enum(e) => Held::Enum(e.to_u32()),
        Variant::EnumItem(e) => Held::Enum(e.value),
        Variant::Vector3(v) => Held::Vector((*v).into()),
        Variant::Vector2(v) => Held::Flat((*v).into()),
        Variant::CFrame(v) => Held::Frame((*v).into()),
        Variant::Color3(v) => Held::Color((*v).into()),
        Variant::Color3uint8(v) => Held::Color((*v).into()),
        Variant::UDim(v) => Held::Side((*v).into()),
        Variant::UDim2(v) => Held::Sides((*v).into()),
        _ => Held::Other,
    }
}

// Errors as the library words them.
fn refused(method: &str, pos: usize, name: Option<&str>, cause: Error) -> Error {
    Error::BadArgument {
        to: Some(format!("Instance.{method}")),
        pos,
        name: name.map(str::to_owned),
        cause: Arc::new(cause),
    }
}
fn own(o: &Value, method: &str) -> mlua::Result<Instance> {
    let found = match o {
        Value::UserData(o) => o.borrow::<Instance>().map(|o| *o),
        other => Err(Error::FromLuaConversionError {
            from: other.type_name(),
            to: "userdata".into(),
            message: None,
        }),
    };
    found.map_err(|e| refused(method, 1, Some("self"), e))
}

/// `host.quickRead(library)` gives a function that reads a member, or returns
/// `host.slowRead` for one that the library has to read.
pub fn install(lua: &Lua, host: &Table) -> mlua::Result<()> {
    let seen = lua.create_table()?;
    let meta = lua.create_table()?;
    meta.set("__mode", "v")?;
    seen.set_metatable(Some(meta))?;
    let game = lua.globals().get::<AnyUserData>("game")?;
    let tree = game.borrow::<Instance>()?.dom_id;
    let reads = Rc::new(Reads {
        members: RefCell::default(),
        enums: RefCell::default(),
        kinds: RefCell::default(),
        seen,
        tree: Cell::new(tree),
    });
    host.set("slowRead", slow())?;
    // Whether a name is that of a property the library stores.
    let r = reads.clone();
    host.set(
        "isStored",
        lua.create_function(move |lua, (o, key): (UserDataRef<Instance>, LuaString)| {
            Ok(matches!(&*r.member(lua, &o, &key), Member::Stored(..)))
        })?,
    )?;
    let r = reads.clone();
    host.set(
        "forgetMembers",
        lua.create_function(move |_, ()| {
            r.members.borrow_mut().clear();
            Ok(())
        })?,
    )?;
    // The library's own methods that look through the tree.
    type Find = fn(&Reads, &Lua, &Instance, &[u8], bool) -> mlua::Result<Value>;
    let all: [(&str, Find); 7] = [
        ("FindFirstChild", |r, lua, o, name, deep| {
            r.find(lua, o, deep, |i| i.name.as_bytes() == name)
        }),
        ("FindFirstChildOfClass", |r, lua, o, name, deep| {
            r.find(lua, o, deep, |i| i.class.as_bytes() == name)
        }),
        ("FindFirstChildWhichIsA", |r, lua, o, name, deep| {
            r.find(lua, o, deep, |i| r.is_a(i.class, name))
        }),
        ("FindFirstAncestor", |r, lua, o, name, _| {
            r.above(lua, o, |i| i.name.as_bytes() == name)
        }),
        ("FindFirstAncestorOfClass", |r, lua, o, name, _| {
            r.above(lua, o, |i| i.class.as_bytes() == name)
        }),
        ("FindFirstAncestorWhichIsA", |r, lua, o, name, _| {
            r.above(lua, o, |i| r.is_a(i.class, name))
        }),
        ("IsA", |r, _, o, name, _| {
            Ok(Value::Boolean(r.is_a(ustr(o.get_class_name()), name)))
        }),
    ];
    let finds = lua.create_table()?;
    for (method, find) in all {
        let r = reads.clone();
        let call = move |lua: &Lua, (o, name, deep): (Value, Value, Option<bool>)| {
            let o = own(&o, method)?;
            let name = LuaString::from_lua(name, lua).map_err(|e| refused(method, 2, None, e))?;
            find(&r, lua, &o, &name.as_bytes(), deep == Some(true))
        };
        finds.set(method, lua.create_function(call)?)?;
    }
    let r = reads.clone();
    finds.set(
        "GetChildren",
        lua.create_function(move |lua, o: Value| {
            let o = own(&o, "GetChildren")?;
            r.check(&o)?;
            r.list(lua, o.get_children())
        })?,
    )?;
    host.set("finds", finds)?;
    // Descendants come depth first, each parent before its children, as in Roblox.
    let r = reads.clone();
    host.set(
        "descendants",
        lua.create_function(move |lua, o: UserDataRef<Instance>| {
            r.list(lua, o.get_descendants_preorder())
        })?,
    )?;
    // The parts among them, which characters move every frame.
    let r = reads.clone();
    host.set(
        "partsIn",
        lua.create_function(move |lua, o: UserDataRef<Instance>| {
            let mut list = o.get_descendants_preorder();
            list.retain(|d| r.is_a(ustr(d.get_class_name()), b"BasePart"));
            r.list(lua, list)
        })?,
    )?;
    // Whether something is in an instance, and whether a class is another or comes from it.
    let r = reads.clone();
    host.set(
        "holdsAny",
        lua.create_function(move |_, o: UserDataRef<Instance>| {
            Ok(r.alive(&o)
                && o.with_dom(|d| {
                    d.get_by_ref(o.dom_ref)
                        .is_some_and(|i| !i.children().is_empty())
                }))
        })?,
    )?;
    let r = reads.clone();
    host.set(
        "classIs",
        lua.create_function(move |_, (class, wanted): (String, LuaString)| {
            Ok(r.is_a(ustr(&class), &wanted.as_bytes()))
        })?,
    )?;
    // The CFrame of the part below an instance whose box covers the most ground, and the
    // corners, as a turned box, of all of them.
    let r = reads.clone();
    host.set(
        "widestBelow",
        lua.create_function(move |lua, (o, solid): (UserDataRef<Instance>, Function)| {
            Ok(frames::widest(&r.boxes(lua, &o, &solid)?))
        })?,
    )?;
    let r = reads.clone();
    host.set(
        "spreadBelow",
        lua.create_function(
            move |lua, (o, solid, turn): (UserDataRef<Instance>, Function, UserDataRef<CFrame>)| {
                let found = frames::spread(&turn.0, &r.boxes(lua, &o, &solid)?);
                Ok(found.map_or((None, None), |(lo, hi)| {
                    (Some(Vector3(lo)), Some(Vector3(hi)))
                }))
            },
        )?,
    )?;
    // What the index of parts holds of one: whether it collides, its place and its size.
    // Nothing for Terrain, a part outside the world, or one no query finds unless `all`.
    let r = reads.clone();
    host.set(
        "solidPart",
        lua.create_function(
            move |_, (o, world, all): (UserDataRef<Instance>, UserDataRef<Instance>, bool)| {
                if o.dom_id != world.dom_id || !r.alive(&o) {
                    return Ok((None, None, None));
                }
                let found = o.with_dom(|d| {
                    let i = d.get_by_ref(o.dom_ref)?;
                    let has = |name| {
                        let usual = || default(i.class.as_str(), name);
                        i.properties.get(&ustr(name)).or_else(usual)
                    };
                    let on = |name| matches!(has(name), Some(Variant::Bool(true)));
                    let solid = on("CanCollide");
                    if i.class == "Terrain" || !(all || solid || on("CanQuery")) {
                        return None;
                    }
                    let mut at = i.parent();
                    loop {
                        let above = d.get_by_ref(at)?;
                        if r.is_a(above.class, b"WorldRoot") {
                            break;
                        }
                        at = above.parent();
                    }
                    match (has("CFrame"), has("Size")) {
                        (Some(Variant::CFrame(cf)), Some(Variant::Vector3(s)))
                            if at == world.dom_ref =>
                        {
                            Some((solid, CFrame::from(*cf), Vector3::from(*s)))
                        }
                        _ => None,
                    }
                });
                Ok(found.map_or((None, None, None), |(solid, cf, size)| {
                    (Some(solid), Some(cf), Some(size))
                }))
            },
        )?,
    )?;
    let r = reads.clone();
    host.set(
        "nearestWorld",
        lua.create_function(move |lua, o: UserDataRef<Instance>| {
            if r.alive(&o) {
                r.above(lua, &o, |i| r.is_a(i.class, b"WorldRoot"))
            } else {
                Ok(slow())
            }
        })?,
    )?;
    // What grouping a world's parts asks of all of them at once: the parts below an
    // instance without Terrain, their parents, whether each is anchored, and what may
    // join parts, in the order of the tree. With `own`, parts of a world in it are left out.
    let r = reads.clone();
    host.set(
        "survey",
        lua.create_function(move |lua, (o, outer): (UserDataRef<Instance>, bool)| {
            r.check(&o)?;
            let (mut parts, mut above, mut joints) = (Vec::new(), Vec::new(), Vec::new());
            let mut fixed = Vec::new();
            o.with_dom(|d| {
                let mut next: Vec<(Ref, bool)> = d
                    .get_by_ref(o.dom_ref)
                    .map(|i| i.children().iter().rev().map(|c| (*c, true)).collect())
                    .unwrap_or_default();
                let anchored = ustr("Anchored");
                while let Some((at, here)) = next.pop() {
                    let Some(i) = d.get_by_ref(at) else { continue };
                    if r.is_a(i.class, b"BasePart") {
                        if here && i.class.as_str() != "Terrain" {
                            parts.push(at);
                            above.push(i.parent());
                            fixed.push(matches!(
                                i.properties.get(&anchored),
                                Some(Variant::Bool(true))
                            ));
                        }
                    } else if matches!(
                        i.class.as_str(),
                        "Weld"
                            | "Snap"
                            | "Glue"
                            | "ManualWeld"
                            | "ManualGlue"
                            | "Motor"
                            | "Motor6D"
                            | "WeldConstraint"
                            | "RigidConstraint"
                            | "AnimationConstraint"
                    ) {
                        joints.push(at);
                    }
                    let here = here && !(outer && r.is_a(i.class, b"WorldRoot"));
                    next.extend(i.children().iter().rev().map(|c| (*c, here)));
                }
            });
            let of = |list: Vec<Ref>| {
                let out = lua.create_table_with_capacity(list.len(), 0)?;
                let mut last = (Ref::none(), Value::Nil);
                for at in list {
                    if at != last.0 {
                        last = (at, r.at(lua, &o, Some(at))?);
                    }
                    out.raw_push(&last.1)?;
                }
                mlua::Result::Ok(out)
            };
            Ok((
                of(parts)?,
                of(above)?,
                lua.create_sequence_from(fixed)?,
                of(joints)?,
            ))
        })?,
    )?;
    // The same by a number instead of a name, which takes half as long: `storedPlace` gives the
    // one of a stored property of an instance's class, and `readSlot` reads it.
    let slots = Rc::new(RefCell::new(Vec::<Stored>::new()));
    let (r, known) = (reads.clone(), slots.clone());
    host.set(
        "storedPlace",
        lua.create_function(move |lua, (o, key): (UserDataRef<Instance>, LuaString)| {
            Ok(match &*key.as_bytes() {
                b"Parent" => Some(0),
                b"Name" => Some(1),
                _ => match &*r.member(lua, &o, &key) {
                    Member::Stored(stored) => {
                        known.borrow_mut().push(*stored);
                        Some(known.borrow().len() + 1)
                    }
                    _ => None,
                },
            })
        })?,
    )?;
    let r = reads.clone();
    host.set(
        "readSlot",
        lua.create_function(move |lua, (o, slot): (UserDataRef<Instance>, usize)| {
            match slot {
                0 => return r.parent(lua, &o),
                1 => return r.name(lua, &o),
                _ => {}
            }
            if o.dom_id != r.tree.get() && !r.alive(&o) {
                return Ok(slow());
            }
            let stored = slots.borrow().get(slot - 2).copied();
            Ok(match stored {
                Some(stored) => r.stored(lua, &o, &stored)?.unwrap_or_else(|_| slow()),
                None => slow(),
            })
        })?,
    )?;
    let r = reads.clone();
    host.set(
        "quickRead",
        lua.create_function(move |lua, library: Function| {
            let r = r.clone();
            lua.create_function(move |lua, (ud, key): (AnyUserData, LuaString)| {
                let o = *ud.borrow::<Instance>()?;
                match &*key.as_bytes() {
                    b"ClassName" => {
                        return Ok(Value::String(lua.create_string(o.get_class_name())?));
                    }
                    b"Parent" => return r.parent(lua, &o),
                    b"Name" => return r.name(lua, &o),
                    _ => {}
                }
                if o.dom_id != r.tree.get() && !r.alive(&o) {
                    return Ok(slow());
                }
                match &*r.member(lua, &o, &key) {
                    Member::Stored(stored) => match r.stored(lua, &o, stored)? {
                        Err(n) => {
                            let Some(kind) = stored.2 else {
                                return Ok(slow());
                            };
                            let Ok(v) = library.call::<Value>((&ud, &key)) else {
                                return Ok(slow());
                            };
                            let at = (kind.as_ptr() as usize, n);
                            r.enums.borrow_mut().insert(at, v.clone());
                            Ok(v)
                        }
                        Ok(v) => Ok(v),
                    },
                    Member::Getter(f) => {
                        if r.alive(&o) {
                            f.call(ud)
                        } else {
                            Ok(slow())
                        }
                    }
                    Member::Method(f) => Ok(if r.alive(&o) {
                        Value::Function(f.clone())
                    } else {
                        slow()
                    }),
                    Member::Other => Ok(slow()),
                }
            })
        })?,
    )
}
