// Rigid-body dynamics on Rapier. Luau keeps the assemblies: anchored and grounded
// parts become fixed colliders, loose assemblies dynamic bodies with one collider
// per part, and characters kinematic capsules that the character controller moves.
use crate::physics::Body;
use lune_roblox::datatypes::types::{CFrame, Vector3};
use mlua::{Lua, Result, Table, UserDataRef as Ref};
use rapier3d::prelude::*;
use std::{cell::RefCell, collections::BTreeMap, rc::Rc};

fn vec(v: &Vector3) -> Vector {
    Vector::from_array(v.0.to_array())
}
fn lua_vec(v: Vector) -> Vector3 {
    Vector3(glam::Vec3::from_array(v.to_array()))
}
fn pose_of(cf: &CFrame) -> Pose {
    let rot = glam::Quat::from_mat4(&cf.0).normalize();
    Pose::from_parts(
        Vector::from_array(cf.0.w_axis.truncate().to_array()),
        Rot3::from_array(rot.to_array()),
    )
}
fn lua_cf(p: &Pose) -> CFrame {
    CFrame(glam::Mat4::from_rotation_translation(
        glam::Quat::from_array(p.rotation.to_array()),
        glam::Vec3::from_array(p.translation.to_array()),
    ))
}
// A collision group's bit and the bits of the groups it collides with.
fn groups(member: u32, filter: u32) -> InteractionGroups {
    InteractionGroups::new(
        Group::from_bits_truncate(member),
        Group::from_bits_truncate(filter),
        InteractionTestMode::And,
    )
}
// One part's collider: the part's shape, at its place in the body's frame.
fn collider(part: &Table, body: Option<&Pose>) -> Result<Collider> {
    let cf: Ref<CFrame> = part.get("cf")?;
    let size: Ref<Vector3> = part.get("size")?;
    let kind: String = part.get("kind")?;
    let shape = Body::new(&cf, &size, &kind, true)?;
    let at = match body {
        Some(b) => b.inverse() * shape.pose,
        None => shape.pose,
    };
    let collide: bool = part.get("collide")?;
    let member: u32 = part.get("group")?;
    let filter: u32 = part.get("mask")?;
    Ok(ColliderBuilder::new(shape.shape)
        .position(at)
        .density(part.get::<Option<f32>>("density")?.unwrap_or(0.).max(0.))
        .friction(part.get::<Option<f32>>("friction")?.unwrap_or(0.3).max(0.))
        .restitution(
            part.get::<Option<f32>>("elasticity")?
                .unwrap_or(0.5)
                .max(0.),
        )
        .friction_combine_rule(CoefficientCombineRule::Average)
        .restitution_combine_rule(CoefficientCombineRule::Average)
        .collision_groups(if collide {
            groups(member, filter)
        } else {
            InteractionGroups::none()
        })
        .build())
}

#[derive(Default)]
struct Dynamics {
    world: PhysicsWorld,
    statics: BTreeMap<u32, ColliderHandle>,
    bodies: BTreeMap<u32, RigidBodyHandle>,
}
impl Dynamics {
    fn drop_static(&mut self, key: u32) {
        if let Some(h) = self.statics.remove(&key) {
            self.world.remove_collider(h);
        }
    }
    fn drop_body(&mut self, key: u32) {
        if let Some(h) = self.bodies.remove(&key) {
            self.world.remove_body(h);
        }
    }
    fn body(&mut self, key: u32) -> Result<&mut RigidBody> {
        let h = self
            .bodies
            .get(&key)
            .ok_or_else(|| mlua::Error::runtime("no such body"))?;
        self.world
            .bodies
            .get_mut(*h)
            .ok_or_else(|| mlua::Error::runtime("no such body"))
    }
}

pub fn bind(lua: &Lua, host: &Table) -> Result<()> {
    let d = Rc::new(RefCell::new(Dynamics::default()));
    let api = lua.create_table()?;
    // static(key, part) adds or replaces a fixed collider; static(key) removes it.
    let s = d.clone();
    api.set(
        "static",
        lua.create_function(move |_, (key, part): (u32, Option<Table>)| {
            let mut d = s.borrow_mut();
            d.drop_static(key);
            if let Some(part) = part {
                let c = collider(&part, None)?;
                let h = d.world.insert_collider(c, None);
                d.statics.insert(key, h);
            }
            Ok(())
        })?,
    )?;
    // body(key, cf, kind, parts, linvel, angvel) adds or replaces a body at cf, with a
    // collider per part, and returns its mass. kind is "dynamic" or "kinematic".
    let s = d.clone();
    api.set(
        "body",
        lua.create_function(
            move |_,
                  (key, cf, kind, parts, linvel, angvel): (
                u32,
                Ref<CFrame>,
                String,
                Table,
                Option<Ref<Vector3>>,
                Option<Ref<Vector3>>,
            )| {
                let mut d = s.borrow_mut();
                d.drop_body(key);
                let pose = pose_of(&cf);
                if !pose.is_finite() {
                    return Err(mlua::Error::runtime("nonfinite body pose"));
                }
                let builder = match kind.as_str() {
                    "kinematic" => RigidBodyBuilder::kinematic_position_based(),
                    _ => RigidBodyBuilder::dynamic().ccd_enabled(true),
                };
                let body = builder
                    .pose(pose)
                    .linvel(linvel.map_or(Vector::ZERO, |v| vec(&v)))
                    .angvel(angvel.map_or(Vector::ZERO, |v| vec(&v)))
                    .build();
                let h = d.world.insert_body(body);
                for part in parts.sequence_values::<Table>() {
                    let c = collider(&part?, Some(&pose))?;
                    d.world.insert_collider(c, Some(h));
                }
                d.bodies.insert(key, h);
                let b = &d.world.bodies[h];
                Ok((b.mass(), lua_vec(b.center_of_mass())))
            },
        )?,
    )?;
    let s = d.clone();
    api.set(
        "remove",
        lua.create_function(move |_, key: u32| {
            s.borrow_mut().drop_body(key);
            Ok(())
        })?,
    )?;
    // Velocities, an impulse at the center of mass or a point, or a kinematic target.
    let s = d.clone();
    api.set(
        "velocity",
        lua.create_function(
            move |_, (key, linvel, angvel): (u32, Ref<Vector3>, Ref<Vector3>)| {
                let mut d = s.borrow_mut();
                let b = d.body(key)?;
                b.set_linvel(vec(&linvel), true);
                b.set_angvel(vec(&angvel), true);
                Ok(())
            },
        )?,
    )?;
    let s = d.clone();
    api.set(
        "impulse",
        lua.create_function(
            move |_,
                  (key, linear, angular, at): (
                u32,
                Ref<Vector3>,
                Ref<Vector3>,
                Option<Ref<Vector3>>,
            )| {
                let mut d = s.borrow_mut();
                let b = d.body(key)?;
                match at {
                    Some(at) => b.apply_impulse_at_point(vec(&linear), vec(&at), true),
                    None => b.apply_impulse(vec(&linear), true),
                }
                b.apply_torque_impulse(vec(&angular), true);
                Ok((lua_vec(b.linvel()), lua_vec(b.angvel())))
            },
        )?,
    )?;
    let s = d.clone();
    api.set(
        "kinematic",
        lua.create_function(move |_, (key, cf): (u32, Ref<CFrame>)| {
            let mut d = s.borrow_mut();
            let pose = pose_of(&cf);
            if pose.is_finite() {
                d.body(key)?.set_next_kinematic_position(pose);
            }
            Ok(())
        })?,
    )?;
    let s = d.clone();
    api.set(
        "awake",
        lua.create_function(move |_, key: u32| {
            let mut d = s.borrow_mut();
            Ok(d.body(key).is_ok_and(|b| !b.is_sleeping()))
        })?,
    )?;
    // step(dt, gravity, substeps) advances the world and returns, for each dynamic
    // body, key, CFrame, linear and angular velocity and whether it sleeps.
    let s = d.clone();
    api.set(
        "step",
        lua.create_function(move |lua, (dt, gravity, substeps): (f32, f32, u32)| {
            let mut d = s.borrow_mut();
            let n = substeps.clamp(1, 16);
            d.world.gravity = Vector::new(0., -gravity, 0.);
            d.world.integration_parameters.dt = dt / n as f32;
            for _ in 0..n {
                d.world.step();
            }
            let out = lua.create_table()?;
            let mut i = 0;
            for (key, h) in &d.bodies {
                let b = &d.world.bodies[*h];
                if !b.is_dynamic() {
                    continue;
                }
                out.raw_set(i + 1, *key)?;
                out.raw_set(i + 2, lua_cf(b.position()))?;
                out.raw_set(i + 3, lua_vec(b.linvel()))?;
                out.raw_set(i + 4, lua_vec(b.angvel()))?;
                out.raw_set(i + 5, b.is_sleeping())?;
                i += 5;
            }
            Ok(out)
        })?,
    )?;
    host.set("dynamics", api)
}
