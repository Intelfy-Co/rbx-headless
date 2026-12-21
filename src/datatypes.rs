// Roblox datatypes that lune-roblox lacks, with their behavior written in Luau.
// Each kind is its own userdata type, so typeof() reports the Roblox name and ==
// uses the kind's own comparison. Values are read-only unless the Luau side
// replaces __newindex, as it does for the mutable query parameters.
use lune_roblox::instance::{Instance, instance_to_lua};
use lune_roblox::reflection::Database;
use mlua::{
    AnyUserData, Function, Lua, MetaMethod, Result, Table, UserData, UserDataFields,
    UserDataMethods, Value, ffi,
};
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
    Collection,
    AdReward
);

pub fn install(lua: &Lua, host: &Table) -> Result<()> {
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
                Some(rbx_types::Variant::Ref(target)) => Instance::new_opt(inst.dom_id, target)
                    .map_or(Ok(Value::Nil), |found| instance_to_lua(lua, found)),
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
