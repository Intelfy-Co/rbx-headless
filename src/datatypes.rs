// Roblox datatypes that lune-roblox lacks, with their behavior written in Luau.
// Each kind is its own userdata type, so typeof() reports the Roblox name and ==
// uses the kind's own comparison. Values are read-only unless the Luau side
// replaces __newindex, as it does for the mutable query parameters.
use lune_roblox::datatypes::types::{CFrame, Font, Vector2, Vector3};
use lune_roblox::instance::{Instance, instance_to_lua};
use lune_roblox::reflection::Database;
use mlua::{
    AnyUserData, Function, IntoLua, Lua, MetaMethod, Result, Table, UserData, UserDataFields,
    UserDataMethods, Value, ffi,
};
use rbx_types::Variant;
use std::{ffi::CString, marker::PhantomData};

trait Kind: 'static {
    const NAME: &'static str;
}

struct Datatype<K: Kind> {
    state: Table,
    index: Function,
    eq: Function,
    show: Function,
    kind: PhantomData<K>,
}

impl<K: Kind> UserData for Datatype<K> {
    fn add_fields<F: UserDataFields<Self>>(fields: &mut F) {
        fields.add_meta_field(MetaMethod::Type, K::NAME);
    }

    fn add_methods<M: UserDataMethods<Self>>(methods: &mut M) {
        methods.add_meta_method(MetaMethod::Index, |_, this, key: Value| {
            this.index.call::<Value>((this.state.clone(), key))
        });
        methods.add_meta_method(
            MetaMethod::NewIndex,
            |_, _, (key, _): (Value, Value)| -> Result<()> {
                Err(mlua::Error::runtime(format!(
                    "{} member of {} is read-only and cannot be assigned to",
                    key.to_string()?,
                    K::NAME
                )))
            },
        );
        methods.add_meta_method(MetaMethod::Eq, |_, this, other: Value| {
            let Value::UserData(other) = other else {
                return Ok(false);
            };
            let Ok(other) = other.borrow::<Self>() else {
                return Ok(false);
            };
            this.eq
                .call::<bool>((this.state.clone(), other.state.clone()))
        });
        methods.add_meta_method(MetaMethod::ToString, |_, this, ()| {
            this.show.call::<String>(this.state.clone())
        });
    }
}

// Returns make(state) and get(value), which gives the state of a value of this kind or nil.
fn register<K: Kind>(lua: &Lua, hooks: Table) -> Result<(Function, Function)> {
    let index: Function = hooks.get("index")?;
    let eq: Function = hooks.get("eq")?;
    let show: Function = hooks.get("tostring")?;
    let make = lua.create_function(move |lua, state: Table| {
        lua.create_userdata(Datatype::<K> {
            state,
            index: index.clone(),
            eq: eq.clone(),
            show: show.clone(),
            kind: PhantomData,
        })
    })?;
    let get = lua.create_function(|_, value: Value| {
        Ok(match value {
            Value::UserData(ud) => ud.borrow::<Datatype<K>>().ok().map(|d| d.state.clone()),
            _ => None,
        })
    })?;
    Ok((make, get))
}

macro_rules! kinds {
    ($($name:ident),*) => {
        $(
            struct $name;
            impl Kind for $name {
                const NAME: &'static str = stringify!($name);
            }
        )*
        fn define(lua: &Lua, name: &str, hooks: Table) -> Result<(Function, Function)> {
            match name {
                $(stringify!($name) => register::<$name>(lua, hooks),)*
                _ => Err(mlua::Error::runtime(format!("Unknown datatype {name}"))),
            }
        }
    };
}

kinds!(
    DateTime,
    PathWaypoint,
    RaycastParams,
    OverlapParams,
    TweenInfo,
    Secret,
    FloatCurveKey,
    RotationCurveKey,
    ValueCurveKey,
    Path2DControlPoint,
    SecurityCapabilities,
    CatalogSearchParams,
    SharedTable,
    User,
    CollectionHandle,
    AdReward,
    InstanceHandle
);

// A Vector3 or CFrame as stored in the instance model, unrounded.
fn exact(value: &AnyUserData) -> Option<Variant> {
    if let Ok(v) = value.borrow::<Vector3>() {
        return Some(Variant::Vector3(v.0.to_array().into_dom()));
    }
    let m = value.borrow::<CFrame>().ok()?.0;
    let row = |i: usize| [m.x_axis[i], m.y_axis[i], m.z_axis[i]].into_dom();
    Some(Variant::CFrame(rbx_types::CFrame::new(
        [m.w_axis.x, m.w_axis.y, m.w_axis.z].into_dom(),
        rbx_types::Matrix3::new(row(0), row(1), row(2)),
    )))
}

enum Math {
    F(glam::Vec2),
    V(glam::Vec3),
    C(CFrame),
}
fn vector(v: &Value) -> Option<glam::Vec3> {
    Some(v.as_userdata()?.borrow::<Vector3>().ok()?.0)
}
fn flat(v: &Value) -> Option<glam::Vec2> {
    Some(v.as_userdata()?.borrow::<Vector2>().ok()?.0)
}
fn number(v: &Value) -> Option<f32> {
    match v {
        Value::Number(n) => Some(*n as f32),
        Value::Integer(n) => Some(*n as f32),
        _ => None,
    }
}
fn frame(v: &Value) -> Option<CFrame> {
    v.as_userdata()?.borrow::<CFrame>().ok().map(|c| *c)
}
fn factor(v: &Value) -> Option<glam::Vec3> {
    match v {
        Value::Number(n) => Some(glam::Vec3::splat(*n as f32)),
        Value::Integer(n) => Some(glam::Vec3::splat(*n as f32)),
        _ => vector(v),
    }
}

trait IntoDom {
    fn into_dom(self) -> rbx_types::Vector3;
}
impl IntoDom for [f32; 3] {
    fn into_dom(self) -> rbx_types::Vector3 {
        rbx_types::Vector3::new(self[0], self[1], self[2])
    }
}

pub fn install(lua: &Lua, host: &Table) -> Result<()> {
    // lune-roblox rounds vectors to 1/65536 as it stores them. These write the value
    // just set again as the 32-bit numbers it holds, as Roblox keeps it.
    host.set(
        "exactProperty",
        lua.create_function(
            |_, (inst, name, value): (AnyUserData, String, AnyUserData)| {
                let inst = *inst.borrow::<Instance>()?;
                if let Some(value) = exact(&value) {
                    match (inst.get_property(&name), value) {
                        (Some(Variant::Vector3(_)), v @ Variant::Vector3(_))
                        | (Some(Variant::CFrame(_)), v @ Variant::CFrame(_)) => {
                            inst.set_property(&name, v);
                        }
                        (Some(Variant::OptionalCFrame(_)), Variant::CFrame(v)) => {
                            inst.set_property(&name, Variant::OptionalCFrame(Some(v)));
                        }
                        _ => {}
                    }
                }
                Ok(())
            },
        )?,
    )?;
    // An operator of Vector2, Vector3 or CFrame that computes what it takes itself and hands any
    // other operands to a Luau function, or nil for the operators it does not cover.
    host.set(
        "operator",
        lua.create_function(|lua, (kind, op, other): (String, String, Function)| {
            let run: fn(&Value, &Value) -> Option<Math> = match (kind.as_str(), op.as_str()) {
                ("Vector3", "add") => |a, b| Some(Math::V(vector(a)? + vector(b)?)),
                ("Vector3", "sub") => |a, b| Some(Math::V(vector(a)? - vector(b)?)),
                ("Vector3", "mul") => |a, b| Some(Math::V(factor(a)? * factor(b)?)),
                ("Vector3", "div") => |a, b| Some(Math::V(factor(a)? / factor(b)?)),
                ("Vector2", "add") => |a, b| Some(Math::F(flat(a)? + flat(b)?)),
                ("Vector2", "sub") => |a, b| Some(Math::F(flat(a)? - flat(b)?)),
                // By a number is by its inverse, which rounds differently.
                ("Vector2", "div") => |a, b| {
                    Some(Math::F(match number(b) {
                        Some(n) => flat(a)? * (1.0 / n),
                        None => flat(a)? / flat(b)?,
                    }))
                },
                ("CFrame", "mul") => |a, b| {
                    let a = frame(a)?;
                    Some(match frame(b) {
                        Some(b) => Math::C(crate::frames::multiply(&a.0, &b.0)),
                        None => Math::V(crate::frames::point(&a.0, vector(b)?)),
                    })
                },
                _ => return Ok(None),
            };
            lua.create_function(move |lua, (a, b): (Value, Value)| match run(&a, &b) {
                Some(Math::F(v)) => Vector2(v).into_lua(lua),
                Some(Math::V(v)) => Vector3(v).into_lua(lua),
                Some(Math::C(c)) => c.into_lua(lua),
                None => other.call((a, b)),
            })
            .map(Some)
        })?,
    )?;
    // Makes one Font hold what another does. Its family has no setter in the library.
    host.set(
        "copyFont",
        lua.create_function(|_, (to, from): (AnyUserData, AnyUserData)| {
            let font = from.borrow::<Font>()?.clone();
            *to.borrow_mut::<Font>()? = font;
            Ok(())
        })?,
    )?;
    host.set(
        "exactAttribute",
        lua.create_function(
            |_, (inst, name, value): (AnyUserData, String, AnyUserData)| {
                if let Some(value) = exact(&value) {
                    inst.borrow::<Instance>()?.set_attribute(name, value);
                }
                Ok(())
            },
        )?,
    )?;
    host.set(
        "datatype",
        lua.create_function(|lua, (name, hooks): (String, Table)| define(lua, &name, hooks))?,
    )?;
    // A copy of one instance: its class, name and stored properties, attributes and
    // tags included, without children and without touching the original, so
    // references keep pointing where the original's do.
    host.set(
        "copyInstance",
        lua.create_function(|lua, value: AnyUserData| {
            let original = *value.borrow::<Instance>()?;
            let properties = original.with_dom(|dom| {
                dom.get_by_ref(original.dom_ref)
                    .map(|inst| inst.properties.clone())
            });
            let copy = Instance::new_orphaned(original.get_class_name());
            copy.set_name(original.get_name());
            for (name, value) in properties.into_iter().flatten() {
                copy.set_property(name.as_str(), value);
            }
            instance_to_lua(lua, copy)
        })?,
    )?;
    // The instance a stored Ref property points at, or nil. lune-roblox answers
    // CurrentCamera only on a Workspace, so this reads other classes' own.
    host.set(
        "refValue",
        lua.create_function(|lua, (value, name): (AnyUserData, String)| {
            let inst = *value.borrow::<Instance>()?;
            match inst.get_property(name) {
                Some(Variant::Ref(target)) => Instance::new_opt(inst.dom_id, target)
                    .map_or(Ok(Value::Nil), |found| instance_to_lua(lua, found)),
                _ => Ok(Value::Nil),
            }
        })?,
    )?;
    // A number or text a place saved in a property scripts cannot read, or nil.
    host.set(
        "savedValue",
        lua.create_function(|lua, (value, name): (AnyUserData, String)| {
            match value.borrow::<Instance>()?.get_property(name) {
                Some(Variant::Int32(n)) => n.into_lua(lua),
                Some(Variant::Int64(n)) => (n as f64).into_lua(lua),
                Some(Variant::String(text)) => text.into_lua(lua),
                Some(Variant::ContentId(id)) => id.as_str().into_lua(lua),
                Some(Variant::Content(content)) => content.as_uri().into_lua(lua),
                _ => Ok(Value::Nil),
            }
        })?,
    )?;
    // Whether a class exists and whether the reflection data tags it as a service.
    host.set(
        "classInfo",
        lua.create_function(|_, name: String| {
            Ok(match Database::new().get_class(&name) {
                Some(class) => (true, class.get_tags_str().contains(&"Service")),
                None => (false, false),
            })
        })?,
    )?;
    // Replaces the metamethod `field` (default __index) of every userdata sharing
    // this one's metatable with wrap(old). lune-roblox's own Instance methods, such
    // as GetService, are found before the instance registry, so only this can extend
    // them to other classes.
    host.set(
        "wrapIndex",
        lua.create_function(
            |lua, (sample, wrap, field): (AnyUserData, Function, Option<String>)| {
                let field = field.unwrap_or_else(|| "__index".into());
                let old: Value = sample.metatable()?.get(field.as_str())?;
                let new: Function = wrap.call(old)?;
                let name = CString::new(field).map_err(mlua::Error::external)?;
                // SAFETY: the closure only reads the metatable of the userdata at stack
                // index 1 and sets its field `name` to the function at index 2.
                unsafe {
                    lua.exec_raw::<()>((sample, new), move |state| {
                        ffi::lua_getmetatable(state, 1);
                        ffi::lua_pushvalue(state, 2);
                        ffi::lua_setfield(state, -2, name.as_ptr());
                    })
                }
            },
        )?,
    )
}
