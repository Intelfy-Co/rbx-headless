// Rigid-body dynamics on Rapier. Luau keeps the assemblies: anchored and grounded
// parts become fixed colliders, loose assemblies dynamic bodies with one collider
// per part, and characters capsules that the character controller places each frame.
// A capsule is a dynamic body that only loose bodies touch, so the two exchange
// momentum by their masses.
use crate::drives::{self, AXES, Aim, Drive};
use crate::physics::Body;
use lune_roblox::datatypes::types::{CFrame, Vector3};
use mlua::{Lua, Result, Table, UserDataRef as Ref};
use rapier3d::prelude::*;
use std::{
    cell::RefCell,
    collections::{BTreeMap, BTreeSet, HashSet},
    rc::Rc,
};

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
    // The part's id, which no-collision pairs name.
    let id = part.get::<Option<u32>>("id")?.unwrap_or(0);
    // A union's mass comes from its own volume, even when it collides as a box.
    let density = part.get::<Option<f32>>("density")?.unwrap_or(0.).max(0.);
    let fill =
        match crate::solid::volume(&kind, parry3d::math::Vector::from_array(size.0.to_array())) {
            Some(v) => v / shape.shape.mass_properties(1.).mass().max(1e-9),
            None => 1.,
        };
    Ok(ColliderBuilder::new(shape.shape)
        .position(at)
        .user_data(tagged(
            id,
            part.get::<Option<f32>>("frictionWeight")?.unwrap_or(1.),
            part.get::<Option<f32>>("elasticityWeight")?.unwrap_or(1.),
        ))
        .active_hooks(ActiveHooks::FILTER_CONTACT_PAIRS | ActiveHooks::MODIFY_SOLVER_CONTACTS)
        .density(density * fill)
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
    // Whether a motor was set since the last step.
    driven: bool,
    world: PhysicsWorld,
    statics: BTreeMap<u32, ColliderHandle>,
    bodies: BTreeMap<u32, RigidBodyHandle>,
    joints: BTreeMap<u32, ImpulseJointHandle>,
    drives: BTreeMap<u32, Drive>,
    // Joints whose limits bounce, and their Restitution.
    bouncy: BTreeMap<u32, f32>,
    // A fixed body at the origin that holds the grounded end of a constraint.
    ground: Option<RigidBodyHandle>,
    // Pairs of part ids that never collide, lower id first.
    apart: BTreeSet<(u32, u32)>,
    // Character capsules' bodies.
    capsules: HashSet<RigidBodyHandle>,
    // Fixed parts with a velocity, as conveyor belts have: bodies that move by it for
    // contacts and stay at their places.
    belts: BTreeMap<u32, (RigidBodyHandle, Pose)>,
    // Fixed parts that moved since the last step.
    shifted: BTreeSet<u32>,
}
// A collider carries its part's id and the weights its friction and elasticity have
// against another part's.
fn tagged(id: u32, friction: f32, elasticity: f32) -> u128 {
    let bits = |w: f32| u128::from(w.max(0.).to_bits());
    u128::from(id) | bits(friction) << 32 | bits(elasticity) << 64
}
// Two values averaged by weight, and 0 when neither has any.
fn weighted(a: f32, wa: f32, b: f32, wb: f32) -> f32 {
    if wa + wb > 0. {
        (a * wa + b * wb) / (wa + wb)
    } else {
        0.
    }
}
// Contacts between the parts of a no-collision pair are dropped, and a capsule
// touches only loose bodies: the character controller handles the rest.
struct Apart<'a>(&'a BTreeSet<(u32, u32)>, &'a HashSet<RigidBodyHandle>);
impl PhysicsHooks for Apart<'_> {
    fn filter_contact_pair(&self, c: &PairFilterContext) -> Option<SolverFlags> {
        let a = c.colliders[c.collider1].user_data as u32;
        let b = c.colliders[c.collider2].user_data as u32;
        let capsule = |h: Option<RigidBodyHandle>| h.is_some_and(|h| self.1.contains(&h));
        let loose = |h: Option<RigidBodyHandle>| {
            h.is_some_and(|h| !self.1.contains(&h) && c.bodies[h].is_dynamic())
        };
        let (ca, cb) = (capsule(c.rigid_body1), capsule(c.rigid_body2));
        if self.0.contains(&(a.min(b), a.max(b)))
            || (ca && !loose(c.rigid_body2))
            || (cb && !loose(c.rigid_body1))
        {
            None
        } else {
            Some(SolverFlags::COMPUTE_RIGID_IMPULSES)
        }
    }
    fn modify_solver_contacts(&self, c: &mut ContactModificationContext) {
        let (a, b) = (&c.colliders[c.collider1], &c.colliders[c.collider2]);
        let weight = |data: u128, at: u32| f32::from_bits((data >> at) as u32);
        let mix = |x: f32, y: f32, at: u32| {
            weighted(x, weight(a.user_data, at), y, weight(b.user_data, at))
        };
        let friction = mix(a.friction(), b.friction(), 32);
        let bounce = mix(a.restitution(), b.restitution(), 64);
        let motion = |h: Option<RigidBodyHandle>| {
            h.map_or((Vector::ZERO, Vector::ZERO), |h| {
                (c.bodies[h].linvel(), c.bodies[h].angvel())
            })
        };
        let ((v1, w1), (v2, w2)) = (motion(c.rigid_body1), motion(c.rigid_body2));
        if let Some(m) = c.rigid_mut() {
            (*m.friction, *m.restitution) = (friction, bounce);
            // The solver bounces a face's points one after another, which would spin a
            // body that lands flat. Such a hit acts at the middle of the face instead.
            let points = &mut *m.solver_contacts;
            let n = points.len();
            if n > 1 && bounce > 0. && (v1 - v2).dot(*m.normal) > 5. && (w1 - w2).length() < 0.1 {
                let (low, high) = points.iter().fold((f32::MAX, f32::MIN), |(l, h), p| {
                    (l.min(p.dist), h.max(p.dist))
                });
                if high - low < 0.02 {
                    let mean = |f: fn(&SolverContact) -> Vector| {
                        points.iter().map(f).sum::<Vector>() / n as f32
                    };
                    let (a, b) = (mean(|p| p.anchor1), mean(|p| p.anchor2));
                    let dist = points.iter().map(|p| p.dist).sum::<f32>() / n as f32;
                    points.truncate(1);
                    (points[0].anchor1, points[0].anchor2, points[0].dist) = (a, b, dist);
                }
            }
        }
    }
}
// The degree of freedom a constraint's actuator drives.
fn axis_of(name: &str) -> JointAxis {
    match name {
        "linear" => JointAxis::LinX,
        _ => JointAxis::AngX,
    }
}
// A constraint between two attachment frames, each in its body's frame.
fn joint_of(kind: &str, a: Pose, b: Pose, spec: &Table) -> Result<GenericJoint> {
    let length = spec.get::<Option<f32>>("length")?.unwrap_or(0.).max(0.);
    let mut joint = match kind {
        "hinge" => GenericJointBuilder::new(JointAxesMask::LOCKED_REVOLUTE_AXES),
        "prismatic" => GenericJointBuilder::new(JointAxesMask::LOCKED_PRISMATIC_AXES),
        "ball" => GenericJointBuilder::new(JointAxesMask::LIN_AXES),
        // A mover: the axes it locks by mask, and motors on the axes it drives.
        "generic" => GenericJointBuilder::new(JointAxesMask::from_bits_truncate(
            spec.get::<Option<u8>>("locked")?.unwrap_or(0),
        )),
        "rope" | "rod" | "spring" => GenericJointBuilder::new(JointAxesMask::empty())
            .coupled_axes(JointAxesMask::LIN_AXES)
            .limits(
                JointAxis::LinX,
                match kind {
                    "rope" => [0., length],
                    "rod" => [length, length],
                    _ => [0., f32::MAX],
                },
            ),
        _ => return Err(mlua::Error::runtime("unknown constraint")),
    }
    .local_frame1(a)
    .local_frame2(b)
    .contacts_enabled(true)
    .build();
    if let Some([lo, hi]) = spec.get::<Option<[f32; 2]>>("limits")? {
        let axis = axis_of(&spec.get::<String>("axis")?);
        joint.set_limits(axis, [lo.min(hi), hi.max(lo)]);
    }
    // bounds = {{axis, lo, hi}} limits axes by index, as motors do.
    if let Some(bounds) = spec.get::<Option<Table>>("bounds")? {
        for b in bounds.sequence_values::<[f32; 3]>() {
            let [axis, lo, hi] = b?;
            joint.set_limits(AXES[(axis as usize).min(5)], [lo.min(hi), hi.max(lo)]);
        }
    }
    if let Some(motors) = spec.get::<Option<Table>>("motors")? {
        // Motors drive accelerations unless the spec asks for forces, as springs do.
        let model = if spec.get::<Option<bool>>("forces")?.unwrap_or(false) {
            MotorModel::ForceBased
        } else {
            MotorModel::AccelerationBased
        };
        for m in motors.sequence_values::<Table>() {
            let m = m?;
            let axis = AXES[m.get::<usize>("axis")?.min(5)];
            joint.set_motor_model(axis, model);
            joint.set_motor(
                axis,
                m.get::<Option<f32>>("pos")?.unwrap_or(0.),
                m.get::<Option<f32>>("vel")?.unwrap_or(0.),
                m.get::<Option<f32>>("stiffness")?.unwrap_or(0.).max(0.),
                m.get::<Option<f32>>("damping")?.unwrap_or(0.).max(0.),
            );
            joint.set_motor_max_force(
                axis,
                m.get::<Option<f32>>("max")?.unwrap_or(f32::MAX).max(0.),
            );
        }
    }
    if kind == "spring" {
        let stiffness = spec.get::<Option<f32>>("stiffness")?.unwrap_or(0.).max(0.);
        let damping = spec.get::<Option<f32>>("damping")?.unwrap_or(0.).max(0.);
        joint.set_motor_model(JointAxis::LinX, MotorModel::ForceBased);
        joint.set_motor_position(JointAxis::LinX, length, stiffness, damping);
        if let Some(f) = spec.get::<Option<f32>>("maxForce")? {
            joint.set_motor_max_force(JointAxis::LinX, f.max(0.));
        }
    }
    Ok(joint)
}
impl Dynamics {
    fn drop_static(&mut self, key: u32) {
        if let Some((h, _)) = self.belts.remove(&key) {
            self.world.remove_body(h);
        }
        if let Some(h) = self.statics.remove(&key) {
            self.world.remove_collider(h);
        }
    }
    fn drop_body(&mut self, key: u32) {
        if let Some(h) = self.bodies.remove(&key) {
            self.capsules.remove(&h);
            self.world.remove_body(h);
        }
    }
    fn fixed(&self, key: u32) -> Option<&Collider> {
        let h = match self.belts.get(&key) {
            Some((body, _)) => *self.world.bodies.get(*body)?.colliders().first()?,
            None => *self.statics.get(&key)?,
        };
        self.world.colliders.get(h)
    }
    // Roblox pushes a loose body out of a fixed part that moved into it within the
    // frame, all but a twentieth of a stud and without giving it speed.
    fn push_out(&mut self) {
        const REST: f32 = 0.05;
        let mut keys = std::mem::take(&mut self.shifted);
        keys.extend(self.belts.keys());
        if keys.is_empty() {
            return;
        }
        let mut boxes: Vec<_> = (self.bodies.values())
            .filter(|h| self.world.bodies[**h].is_dynamic() && !self.capsules.contains(h))
            .flat_map(|h| self.world.bodies[*h].colliders().iter().map(|c| (*h, *c)))
            .map(|(h, c)| (h, c, self.world.colliders[c].compute_aabb()))
            .collect();
        for key in keys {
            let Some(part) = self.fixed(key) else {
                continue;
            };
            let bounds = part.compute_aabb();
            let mut deepest: Vec<(RigidBodyHandle, f32, Vector)> = vec![];
            for (h, c, aabb) in &boxes {
                let other = &self.world.colliders[*c];
                let ids = (part.user_data as u32, other.user_data as u32);
                if !bounds.intersects(aabb)
                    || !part.collision_groups().test(other.collision_groups())
                    || self.apart.contains(&(ids.0.min(ids.1), ids.0.max(ids.1)))
                {
                    continue;
                }
                let hit = parry3d::query::contact(
                    part.position(),
                    part.shape(),
                    other.position(),
                    other.shape(),
                    0.,
                );
                let Ok(Some(hit)) = hit else {
                    continue;
                };
                let depth = -hit.dist - REST;
                if depth > 1e-3 && hit.normal1.is_finite() {
                    match deepest.last_mut() {
                        Some(last) if last.0 == *h => {
                            if depth > last.1 {
                                (last.1, last.2) = (depth, hit.normal1);
                            }
                        }
                        _ => deepest.push((*h, depth, hit.normal1)),
                    }
                }
            }
            for (h, depth, normal) in deepest {
                let by = normal * depth;
                let to = self.world.bodies[h].translation() + by;
                self.world.bodies[h].set_translation(to, true);
                for (_, c, aabb) in boxes.iter_mut().filter(|(o, ..)| *o == h) {
                    if let Some(parent) = self.world.colliders[*c].position_wrt_parent().copied() {
                        let at = *self.world.bodies[h].position() * parent;
                        self.world.colliders[*c].set_position(at);
                    }
                    aabb.mins += by;
                    aabb.maxs += by;
                }
            }
        }
    }
    fn touching(&self, b: &RigidBody) -> bool {
        b.colliders().iter().any(|c| {
            self.world
                .narrow_phase
                .contact_pairs_with(*c)
                .any(ContactPair::has_any_active_contact)
        })
    }
    // Moving bodies that touch nothing, hang on no joint and carry no force, with
    // their velocities.
    fn unattached(&self) -> Vec<(RigidBodyHandle, Vector)> {
        let joints = &self.world.impulse_joints;
        self.bodies
            .values()
            .filter_map(|h| {
                let b = &self.world.bodies[*h];
                let free = b.is_dynamic()
                    && !b.is_sleeping()
                    && !self.capsules.contains(h)
                    && b.user_force() == Vector::ZERO
                    && !self.touching(b)
                    && joints.attached_enabled_joints(*h).next().is_none();
                free.then(|| (*h, b.linvel()))
            })
            .collect()
    }
    // Roblox steps such bodies once a frame, moving them by their new velocity, where
    // substeps move them by the average. This adds the difference.
    fn fall(&mut self, free: Vec<(RigidBodyHandle, Vector)>, dt: f32, substeps: u32) {
        let pieces = substeps * self.world.integration_parameters.num_solver_iterations as u32;
        let share = (pieces - 1) as f32 / (2 * pieces) as f32;
        for (h, before) in free {
            let b = &self.world.bodies[h];
            if !self.touching(b) {
                let to = b.translation() + (b.linvel() - before) * dt * share;
                self.world.bodies[h].set_translation(to, true);
            }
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

// The server's world, and newDynamics() for one of a client's own.
pub fn bind(lua: &Lua, host: &Table) -> Result<()> {
    host.set("dynamics", world(lua)?)?;
    host.set("newDynamics", lua.create_function(|lua, ()| world(lua))?)
}

fn world(lua: &Lua) -> Result<Table> {
    let d = Rc::new(RefCell::new(Dynamics::default()));
    let api = lua.create_table()?;
    // static(key, part) adds or replaces a fixed collider; static(key) removes it.
    let s = d.clone();
    api.set(
        "static",
        lua.create_function(move |_, (key, part): (u32, Option<Table>)| {
            let mut d = s.borrow_mut();
            let was = d.fixed(key).map(|c| *c.position());
            d.drop_static(key);
            if let Some(part) = part {
                if let Some(v) = part.get::<Option<Ref<Vector3>>>("velocity")? {
                    let spin: Ref<Vector3> = part.get("spin")?;
                    let center: Ref<Vector3> = part.get("center")?;
                    let pose = Pose::from_translation(vec(&center));
                    let body = RigidBodyBuilder::kinematic_velocity_based()
                        .pose(pose)
                        .linvel(vec(&v))
                        .angvel(vec(&spin))
                        .build();
                    let h = d.world.insert_body(body);
                    let c = collider(&part, Some(&pose))?;
                    d.world.insert_collider(c, Some(h));
                    d.belts.insert(key, (h, pose));
                } else {
                    let c = collider(&part, None)?;
                    let h = d.world.insert_collider(c, None);
                    d.statics.insert(key, h);
                }
                if was.is_some() && was != d.fixed(key).map(|c| *c.position()) {
                    d.shifted.insert(key);
                }
            }
            Ok(())
        })?,
    )?;
    // body(key, cf, kind, parts, linvel, angvel, mass) adds or replaces a body at cf,
    // with a collider per part, and returns its mass. kind is "dynamic", "kinematic",
    // or "character": a capsule of the given mass that neither turns nor falls.
    let s = d.clone();
    api.set(
        "body",
        lua.create_function(
            move |_,
                  (key, cf, kind, parts, linvel, angvel, mass): (
                u32,
                Ref<CFrame>,
                String,
                Table,
                Option<Ref<Vector3>>,
                Option<Ref<Vector3>>,
                Option<f32>,
            )| {
                let mut d = s.borrow_mut();
                d.drop_body(key);
                let pose = pose_of(&cf);
                if !pose.is_finite() {
                    return Err(mlua::Error::runtime("nonfinite body pose"));
                }
                let character = kind == "character";
                let builder = if character {
                    RigidBodyBuilder::dynamic()
                        .lock_rotations()
                        .gravity_scale(0.)
                        .additional_mass(mass.unwrap_or(1.).max(1e-3))
                } else if kind == "kinematic" {
                    RigidBodyBuilder::kinematic_position_based()
                } else {
                    RigidBodyBuilder::dynamic().ccd_enabled(true)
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
                if character {
                    d.capsules.insert(h);
                }
                let b = &d.world.bodies[h];
                Ok((b.mass(), lua_vec(b.center_of_mass())))
            },
        )?,
    )?;
    // joint(key, a, frameA, b, frameB, kind, spec) joins two bodies by keys, 0 for
    // the ground, at attachment frames in each body's frame; joint(key) removes it.
    let s = d.clone();
    api.set(
        "joint",
        lua.create_function(
            move |_,
                  (key, a, fa, b, fb, kind, spec): (
                u32,
                Option<u32>,
                Option<Ref<CFrame>>,
                Option<u32>,
                Option<Ref<CFrame>>,
                Option<String>,
                Option<Table>,
            )| {
                let mut d = s.borrow_mut();
                d.drives.remove(&key);
                d.bouncy.remove(&key);
                if let Some(h) = d.joints.remove(&key) {
                    d.world.impulse_joints.remove(h, true);
                }
                let (Some(a), Some(fa), Some(b), Some(fb), Some(kind), Some(spec)) =
                    (a, fa, b, fb, kind, spec)
                else {
                    return Ok(());
                };
                let ground = match d.ground {
                    Some(g) => g,
                    None => {
                        let g = d.world.insert_body(RigidBodyBuilder::fixed().build());
                        d.ground = Some(g);
                        g
                    }
                };
                let handle = |k: u32| -> Result<RigidBodyHandle> {
                    if k == 0 {
                        Ok(ground)
                    } else {
                        d.bodies
                            .get(&k)
                            .copied()
                            .ok_or_else(|| mlua::Error::runtime("no such body"))
                    }
                };
                let (ha, hb) = (handle(a)?, handle(b)?);
                let (pa, pb) = (pose_of(&fa), pose_of(&fb));
                if !pa.is_finite() || !pb.is_finite() {
                    return Err(mlua::Error::runtime("nonfinite constraint frame"));
                }
                let joint = joint_of(&kind, pa, pb, &spec)?;
                let bounce = spec.get::<Option<f32>>("restitution")?.unwrap_or(0.);
                if bounce > 0. {
                    d.bouncy.insert(key, bounce.min(1.));
                }
                let h = d.world.impulse_joints.insert(ha, hb, joint, true);
                d.joints.insert(key, h);
                Ok(())
            },
        )?,
    )?;
    // apart(pairs) replaces the no-collision pairs, a list of {idA, idB}.
    let s = d.clone();
    api.set(
        "apart",
        lua.create_function(move |_, pairs: Table| {
            let mut d = s.borrow_mut();
            d.apart.clear();
            for pair in pairs.sequence_values::<[u32; 2]>() {
                let [a, b] = pair?;
                d.apart.insert((a.min(b), a.max(b)));
            }
            Ok(())
        })?,
    )?;
    // limits(key, axis, lo, hi) changes a joint's limits on an axis, by index.
    let s = d.clone();
    api.set(
        "limits",
        lua.create_function(move |_, (key, axis, lo, hi): (u32, usize, f32, f32)| {
            let mut d = s.borrow_mut();
            if let Some(h) = d.joints.get(&key).copied()
                && let Some(j) = d.world.impulse_joints.get_mut(h, true)
            {
                j.data
                    .set_limits(AXES[axis.min(5)], [lo.min(hi), hi.max(lo)]);
            }
            Ok(())
        })?,
    )?;
    // frame(key, cf, second) moves the first frame of a joint, for a mover's moving
    // target, or with second the other one.
    let s = d.clone();
    api.set(
        "frame",
        lua.create_function(
            move |_, (key, cf, second): (u32, Ref<CFrame>, Option<bool>)| {
                let mut d = s.borrow_mut();
                let pose = pose_of(&cf);
                if let Some(h) = d.joints.get(&key).copied()
                    && pose.is_finite()
                    && let Some(j) = d.world.impulse_joints.get_mut(h, true)
                {
                    if second.unwrap_or(false) {
                        j.data.set_local_frame2(pose);
                    } else {
                        j.data.set_local_frame1(pose);
                    }
                }
                Ok(())
            },
        )?,
    )?;
    // force(key, force, torque, at, quiet) pushes a body through the next step, at a
    // world point or its center of mass. With quiet it leaves a sleeping body asleep.
    let s = d.clone();
    api.set(
        "force",
        lua.create_function(
            move |_,
                  (key, force, torque, at, quiet): (
                u32,
                Ref<Vector3>,
                Ref<Vector3>,
                Option<Ref<Vector3>>,
                Option<bool>,
            )| {
                let mut d = s.borrow_mut();
                let b = d.body(key)?;
                let wake = !quiet.unwrap_or(false);
                match at {
                    Some(at) => b.add_force_at_point(vec(&force), vec(&at), wake),
                    None => b.add_force(vec(&force), wake),
                }
                b.add_torque(vec(&torque), wake);
                Ok(())
            },
        )?,
    )?;
    // motor(key, axis, velocity, maxForce) drives a joint's axis, 0 to 2 linear and 3
    // to 5 angular in its first frame, toward a velocity with at most maxForce (a
    // torque for an angular axis).
    let s = d.clone();
    api.set(
        "motor",
        lua.create_function(
            move |_, (key, axis, velocity, max): (u32, usize, f32, f32)| {
                let mut d = s.borrow_mut();
                d.driven = true;
                d.drives.remove(&key);
                let Some(h) = d.joints.get(&key).copied() else {
                    return Ok(());
                };
                if let Some(j) = d.world.impulse_joints.get_mut(h, true) {
                    let axis = AXES[axis.min(5)];
                    j.data.set_motor_model(axis, MotorModel::ForceBased);
                    j.data.set_motor(axis, 0., velocity, 0., 1e9);
                    j.data.set_motor_max_force(axis, max.max(0.));
                }
                Ok(())
            },
        )?,
    )?;
    // drive(key, first, count, aim, target, max, total, cap, rate) drives a joint's
    // axes from the first, as motor names them. aim is "velocity", "spring" or "creep";
    // max is each axis's most force and total the most for all, nil for no such limit.
    let s = d.clone();
    api.set(
        "drive",
        lua.create_function(
            move |_,
                  (key, first, count, aim, target, max, total, cap, rate): (
                u32,
                usize,
                usize,
                String,
                Ref<Vector3>,
                Ref<Vector3>,
                Option<f32>,
                Option<f32>,
                Option<f32>,
            )| {
                let mut d = s.borrow_mut();
                d.driven = true;
                let first = first.min(5);
                let drive = Drive {
                    aim: match aim.as_str() {
                        "velocity" => Aim::Velocity,
                        "creep" => Aim::Creep,
                        _ => Aim::Spring(rate.unwrap_or(0.).clamp(0., 1e4)),
                    },
                    first,
                    count: count.clamp(1, 3 - first % 3),
                    target: target.0.to_array(),
                    cap: cap.unwrap_or(f32::MAX).max(0.),
                    max: max.0.to_array().map(|m| m.max(0.)),
                    total: total.map(|t| t.max(0.)),
                };
                if drive.target.iter().all(|t| t.is_finite()) {
                    d.drives.insert(key, drive);
                }
                Ok(())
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
    // kinematic(key, cf) moves a kinematic body there by the next step.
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
    // place(key, cf, linvel) moves a capsule to its character, at its velocity.
    let s = d.clone();
    api.set(
        "place",
        lua.create_function(
            move |_, (key, cf, linvel): (u32, Ref<CFrame>, Ref<Vector3>)| {
                let mut d = s.borrow_mut();
                let pose = pose_of(&cf);
                if pose.is_finite() {
                    let b = d.body(key)?;
                    b.set_position(pose, true);
                    b.set_linvel(vec(&linvel), true);
                }
                Ok(())
            },
        )?,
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
        lua.create_function(
            move |lua, (dt, gravity, substeps, coarse): (f32, f32, u32, bool)| {
                let mut d = s.borrow_mut();
                let n = substeps.clamp(1, 16);
                d.world.gravity = Vector::new(0., -gravity, 0.);
                d.world.integration_parameters.dt = dt / n as f32;
                d.push_out();
                // A motor holds its speed under load only once its rows have converged.
                d.world.integration_parameters.num_internal_pgs_iterations =
                    if std::mem::take(&mut d.driven) || !d.drives.is_empty() {
                        8
                    } else {
                        1
                    };
                let free = if coarse { d.unattached() } else { vec![] };
                let hung = if coarse {
                    let mut hung = drives::swinging(&d.world, d.joints.values().copied());
                    hung.retain(|s| {
                        [s.body, s.post]
                            .iter()
                            .all(|h| !d.capsules.contains(h) && !d.touching(&d.world.bodies[*h]))
                    });
                    hung
                } else {
                    vec![]
                };
                // Bodies that a drive or a bouncing limit moves.
                let steered: Vec<_> = (d.drives.iter())
                    .filter_map(|(k, drive)| Some((*d.joints.get(k)?, drive.clone())))
                    .collect();
                let bouncy: Vec<_> = (d.bouncy.iter())
                    .filter_map(|(k, e)| Some((*d.joints.get(k)?, *e)))
                    .collect();
                let step = dt / n as f32;
                let Dynamics {
                    world,
                    apart,
                    capsules,
                    belts,
                    ..
                } = &mut *d;
                // Roblox slows every loose body's spin by a twentieth a second, before
                // motors and torques bring it to theirs.
                for (_, b) in world.bodies.iter_mut() {
                    let spin = b.angvel();
                    if b.is_dynamic() && !b.is_sleeping() && spin != Vector::ZERO {
                        b.set_angvel(spin / (1. + 0.05 * dt), false);
                    }
                }
                for _ in 0..n {
                    for (joint, drive) in &steered {
                        drive.steer(world, *joint, step);
                    }
                    let hits = drives::closing(world, bouncy.iter().copied(), step);
                    world.step_with_events(&Apart(apart, capsules), &());
                    for (h, pose) in belts.values() {
                        if let Some(b) = world.bodies.get_mut(*h) {
                            b.set_position(*pose, false);
                        }
                    }
                    drives::rebound(world, hits);
                }
                d.fall(free, dt, n);
                let pieces = n * d.world.integration_parameters.num_solver_iterations as u32;
                drives::settle(&mut d.world, hung, pieces);
                // Forces last one frame.
                let handles: Vec<_> = d.bodies.values().copied().collect();
                for h in handles {
                    if let Some(b) = d.world.bodies.get_mut(h) {
                        b.reset_forces(false);
                        b.reset_torques(false);
                    }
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
            },
        )?,
    )?;
    Ok(api)
}
