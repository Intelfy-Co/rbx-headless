// Rigid-body dynamics on Rapier. Luau keeps the assemblies: anchored and grounded
// parts become fixed colliders, loose assemblies dynamic bodies with one collider
// per part, and characters capsules that the character controller places each frame.
// A capsule is a dynamic body that only loose bodies touch, so the two exchange
// momentum by their masses.
use crate::drives::{self, AXES, Aim, Bend, Drive, Winch};
use crate::impact::{self, Impact, Point};
use crate::physics::Body;
use crate::terrain::Surface;
use lune_roblox::datatypes::types::{CFrame, Vector3};
use mlua::{Lua, Result, Table, UserDataRef as Ref, Value, Variadic};
use rapier3d::geometry::NEW_CONTACT_BIT;
use rapier3d::prelude::*;
use std::{
    cell::RefCell,
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    rc::Rc,
    sync::{Arc, Mutex},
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
    let hewn = kind.starts_with("solid:") && shape.shape.as_cuboid().is_none();
    let tag = tagged(
        id,
        part.get::<Option<f32>>("frictionWeight")?.unwrap_or(1.),
        part.get::<Option<f32>>("elasticityWeight")?.unwrap_or(1.),
    );
    Ok(ColliderBuilder::new(shape.shape)
        .position(at)
        .user_data(tag | if hewn { HEWN } else { 0 })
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

// A torque on one body against another through a frame, which lets go while the body
// turns at `cap` radians a second or more. One with a `brake` pushes against the way the
// body turns, in full from that many radians a second on. Which it does is settled once a
// frame, or once a step for a brisk body and while one on the same other turns by more
// than half a turn a frame.
struct Turn {
    keys: (u32, u32),
    torque: Vector,
    cap: f32,
    brake: Option<f32>,
}

#[derive(Default)]
struct Dynamics {
    // Whether a motor was set since the last step.
    driven: bool,
    world: PhysicsWorld,
    statics: BTreeMap<u32, ColliderHandle>,
    bodies: BTreeMap<u32, RigidBodyHandle>,
    // Bodies that take four short steps a frame, where others take one long one or as
    // many as their speed calls for.
    brisk: HashSet<RigidBodyHandle>,
    // Those that a deep landing made brisk, and for how many more frames.
    jolted: HashMap<RigidBodyHandle, u32>,
    // The size of the box around each body, in its own frame, and how many steps those
    // that move took in the last frame.
    boxes: HashMap<RigidBodyHandle, Vector>,
    rates: HashMap<RigidBodyHandle, u32>,
    joints: BTreeMap<u32, ImpulseJointHandle>,
    drives: BTreeMap<u32, Drive>,
    winches: BTreeMap<u32, Winch>,
    turns: Vec<Turn>,
    // Joints with limits of their own on how they bend.
    bends: BTreeMap<u32, Bend>,
    // Springs, which rest while their ends all but meet.
    springs: BTreeSet<u32>,
    // Joints that pull their bodies together at once when far apart, each with the
    // number of steps on end that it did.
    snaps: BTreeMap<u32, [u8; 2]>,
    // Joints whose limits bounce, and their Restitution.
    bouncy: BTreeMap<u32, f32>,
    // A fixed body at the origin that holds the grounded end of a constraint.
    ground: Option<RigidBodyHandle>,
    // Pairs of part ids that never collide, lower id first.
    apart: BTreeSet<(u32, u32)>,
    // Fixed colliders that only the bodies of one player meet, by part id, and the ids of
    // what those of a player go through. A body's user data says whose it is, 0 for the
    // server's.
    only: HashMap<u32, u32>,
    without: HashSet<(u32, u32)>,
    // Terrain's surfaces by their numbers, and the friction and elasticity of each
    // material with their weights.
    grounds: HashMap<u32, Arc<Surface>>,
    earth: Vec<[f32; 4]>,
    // Character capsules' bodies.
    capsules: HashSet<RigidBodyHandle>,
    // Fixed parts with a velocity, as conveyor belts have: bodies that move by it for
    // contacts and stay at their places.
    belts: BTreeMap<u32, (RigidBodyHandle, Pose)>,
    // Fixed parts that moved since the last step.
    shifted: BTreeSet<u32>,
    // Bodies that a humanoid turns upright during the coming step: which way is up for
    // the body, and how hard the turn is pulled and damped.
    righted: BTreeMap<u32, (Vector, f32, f32)>,
    // Speeds that older movers bring bodies to in each of the coming steps, and the most
    // force along each of the world's axes.
    reached: Vec<(u32, Vector, Vector)>,
    // The points at which bodies touched lately, each with the number of the last step
    // that it did, and the number of steps so far.
    held: HashMap<impact::Touch, (u64, impact::Load)>,
    steps: u64,
    // Those of bodies that were taken apart since, by the ids of the parts, which the
    // bodies made of their parts go on with.
    former: Vec<((u32, u32), (u32, u32))>,
    // How long loose bodies have lain still, and those about to sleep.
    still: HashMap<RigidBodyHandle, f32>,
    dozing: HashSet<RigidBodyHandle>,
}
// How many of the four steps of a frame a loose body takes, measured in Studio on
// 2026-12-23. One does while half of its box, a bit wider all around, would still overlap
// itself after a frame, and two while a quarter would after half of one. The box goes by
// the body's own axes and the way it moves by the world's, as if it were not turned.
fn rate(b: &RigidBody, size: Vector, dt: f32) -> u32 {
    const WIDER: f32 = 0.6;
    let stays = |span: f32| {
        let turn = Mat3::from_quat(Rot3::from_scaled_axis(b.angvel() * span));
        let reach = turn.x_axis.abs() * size.x + turn.y_axis.abs() * size.y;
        let size = reach + turn.z_axis.abs() * size.z + Vector::splat(WIDER);
        let left = Vector::ONE - (b.linvel() * span).abs() / size;
        left.max(Vector::ZERO).element_product()
    };
    if stays(dt) >= 0.5 {
        1
    } else if stays(dt / 2.) >= 0.25 {
        2
    } else {
        4
    }
}
fn calm(b: &RigidBody) -> bool {
    b.linvel().length() < 0.05 && b.angvel().length() < 0.05
}
// A collider carries its part's id and the weights its friction and elasticity have
// against another part's.
fn tagged(id: u32, friction: f32, elasticity: f32) -> u128 {
    let bits = |w: f32| u128::from(w.max(0.).to_bits());
    u128::from(id) | bits(friction) << 32 | bits(elasticity) << 64
}
// Marks the collider of a mesh or a union, which has the hulls of its file.
const HEWN: u128 = 1 << 96;
pub fn hewn(data: u128) -> bool {
    data & HEWN != 0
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
struct Apart<'a> {
    apart: &'a BTreeSet<(u32, u32)>,
    only: &'a HashMap<u32, u32>,
    without: &'a HashSet<(u32, u32)>,
    // Terrain's surfaces by their numbers, and what each material is like.
    grounds: &'a HashMap<u32, Arc<Surface>>,
    earth: &'a [[f32; 4]],
    capsules: &'a HashSet<RigidBodyHandle>,
    // How many steps bodies take in this frame, one unless it says more, and in the last.
    // Only the first of those of a long step finds what is hit: `met` is what overlapped
    // then and `struck` what was hit.
    rates: &'a HashMap<RigidBodyHandle, u32>,
    before: &'a HashMap<RigidBodyHandle, u32>,
    // Bodies that a walker touches, or that touch one that it does.
    pressed: &'a HashSet<RigidBodyHandle>,
    // Bodies whose whole frame goes into its first step.
    long: &'a HashSet<RigidBodyHandle>,
    // Bodies that lie still among others that do, or on what is fixed.
    dozing: &'a HashSet<RigidBodyHandle>,
    // Bodies that joints or constraints hold, whose contacts are solved with those.
    bound: &'a HashSet<RigidBodyHandle>,
    // What speed and spin this step added to bodies at its start.
    gained: &'a HashMap<RigidBodyHandle, (Vector, Vector)>,
    // Which of the frame's steps this is, and how many there are.
    at: u32,
    steps: u32,
    met: &'a Mutex<HashSet<impact::Pair>>,
    impacts: &'a Mutex<Vec<Impact>>,
    // Loose bodies deep in jointed ones, and the way out.
    deep: &'a Mutex<Vec<impact::Deep>>,
    struck: &'a HashSet<impact::Pair>,
    // The points that touched in earlier steps, each with the last such step, those that
    // touch in this one, and its number.
    held: &'a HashMap<impact::Touch, (u64, impact::Load)>,
    holds: &'a Mutex<Vec<impact::Touch>>,
    step: u64,
}
impl PhysicsHooks for Apart<'_> {
    fn filter_contact_pair(&self, c: &PairFilterContext) -> Option<SolverFlags> {
        let a = c.colliders[c.collider1].user_data as u32;
        let b = c.colliders[c.collider2].user_data as u32;
        let capsule = |h: Option<RigidBodyHandle>| h.is_some_and(|h| self.capsules.contains(&h));
        let loose = |h: Option<RigidBodyHandle>| {
            h.is_some_and(|h| !self.capsules.contains(&h) && c.bodies[h].is_dynamic())
        };
        let (ca, cb) = (capsule(c.rigid_body1), capsule(c.rigid_body2));
        // Whether what one is of is not there for the player that has the other.
        let absent = |id: u32, other: Option<RigidBodyHandle>| {
            let view = other.map_or(0, |h| c.bodies[h].user_data as u32);
            self.only.get(&id).is_some_and(|v| *v != view) || self.without.contains(&(id, view))
        };
        if (!self.only.is_empty() || !self.without.is_empty())
            && (absent(a, c.rigid_body2) || absent(b, c.rigid_body1))
        {
            return None;
        }
        if self.apart.contains(&(a.min(b), a.max(b)))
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
        let mut friction = mix(a.friction(), b.friction(), 32);
        let mut bounce = mix(a.restitution(), b.restitution(), 64);
        let bodies = c.bodies;
        let velocity = |h: Option<RigidBodyHandle>, at: Vector| {
            h.map_or(Vector::ZERO, |h| {
                let body = &bodies[h];
                let (speed, spin) = self.gained.get(&h).copied().unwrap_or_default();
                let arm = at - body.mass_properties().world_com;
                body.velocity_at_point(at) - speed - spin.cross(arm)
            })
        };
        let (one, two) = (c.rigid_body1, c.rigid_body2);
        let pair = (c.collider1, c.collider2);
        let capsule = |h: Option<RigidBodyHandle>| h.is_some_and(|h| self.capsules.contains(&h));
        let walker = capsule(one) || capsule(two);
        let Some(m) = c.rigid_mut() else {
            return;
        };
        // Terrain is of the material it has where it is touched.
        if let Some(at) = m.solver_contacts.first() {
            let sides = [
                (a, b, m.manifold.subshape1, at.anchor1),
                (b, a, m.manifold.subshape2, at.anchor2),
            ];
            for (ground, part, triangle, at) in sides {
                let Some(s) = self.grounds.get(&(ground.user_data as u32)) else {
                    continue;
                };
                let own = self.earth[usize::from(s.material(triangle, at))];
                friction = weighted(part.friction(), weight(part.user_data, 32), own[0], own[2]);
                bounce = weighted(
                    part.restitution(),
                    weight(part.user_data, 64),
                    own[1],
                    own[3],
                );
            }
        }
        (*m.friction, *m.restitution) = (friction, bounce);
        if walker {
            return;
        }
        // The round side of a cylinder touches straight out from its axis. Points found a
        // little to one side would set it rolling.
        for (c, first) in [(a, true), (b, false)] {
            let shape = c.shape();
            let radius = (shape.as_cylinder().map(|s| s.radius))
                .or_else(|| shape.as_round_cylinder().map(|s| s.inner_shape.radius));
            let Some(radius) = radius else {
                continue;
            };
            let axis = c.rotation() * Vector::Y;
            if axis.dot(*m.normal).abs() > 0.02 {
                continue;
            }
            let across = axis.cross(*m.normal).normalize_or_zero();
            for p in m.solver_contacts.iter_mut() {
                let at = if first { p.anchor1 } else { p.anchor2 };
                let off = (at - c.translation()).dot(across);
                if off.abs() < radius / 10. {
                    p.anchor1 -= across * off;
                    p.anchor2 -= across * off;
                }
            }
        }
        let bound = |h: Option<RigidBodyHandle>| h.is_some_and(|h| self.bound.contains(&h));
        if bound(one) || bound(two) {
            let turns = |h: Option<RigidBodyHandle>| h.map_or(Vector::ZERO, |h| bodies[h].angvel());
            let turn = (turns(one) - turns(two)).length();
            // The solver bounces a face's points one after another, which would spin a
            // body that lands flat. Such a hit acts at the middle of the face instead.
            let points = &mut *m.solver_contacts;
            let n = points.len();
            let normal = *m.normal;
            // A loose body deep in a jointed one comes out at once.
            let deep = points.iter().map(|p| -p.dist).fold(0f32, f32::max) - impact::KEPT;
            if let (Some(a), Some(b)) = (one, two)
                && bound(one) != bound(two)
                && deep + impact::KEPT > impact::DEEP
                && [a, b].iter().all(|h| bodies[*h].is_dynamic())
            {
                let out = if bound(two) {
                    (a, b, -deep * normal)
                } else {
                    (b, a, deep * normal)
                };
                self.deep.lock().expect("no step panics").push(out);
            }
            let closing = |at| (velocity(one, at) - velocity(two, at)).dot(normal);
            if n > 1 && bounce > 0. && turn < 0.1 && closing(points[0].anchor1) > 5. {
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
            return;
        }
        *m.restitution = 0.;
        let rests = |h: Option<RigidBodyHandle>| {
            h.is_none_or(|h| self.dozing.contains(&h) || !bodies[h].is_dynamic())
        };
        if rests(one) && rests(two) {
            m.solver_contacts.clear();
            return;
        }
        // How many steps lie between two at which this contact is looked at.
        let span = |rates: &HashMap<RigidBodyHandle, u32>| {
            let rate = |h: Option<RigidBodyHandle>| h.and_then(|h| rates.get(&h)).copied();
            self.steps / rate(one).max(rate(two)).unwrap_or(1).clamp(1, self.steps)
        };
        let now = span(self.rates);
        let first = self.at.is_multiple_of(now);
        if !first && self.struck.contains(&pair) {
            m.solver_contacts.clear();
            return;
        }
        let normal = *m.normal;
        let span = u64::from(if self.at == 0 { span(self.before) } else { now });
        let manifold = m.manifold;
        let touch = |p: &SolverContact| {
            let at = (p.contact_id[0] & !NEW_CONTACT_BIT) as usize;
            let feature = manifold.points.get(at);
            (pair, feature.map_or((0, 0), |f| (f.fid1.0, f.fid2.0)))
        };
        // A mesh meets things with a corner more only once that is its deepest: until then
        // the corner passes in.
        let corners = hewn(a.user_data) || hewn(b.user_data);
        let low = (m.solver_contacts.iter().map(|p| p.dist)).fold(f32::MAX, f32::min);
        let late = |p: &SolverContact| {
            let known = |(last, _): &(u64, _)| last + span >= self.step;
            corners && p.dist > low + impact::LEVEL && !self.held.get(&touch(p)).is_some_and(known)
        };
        let point = |p: &SolverContact| {
            let at = (p.anchor1 + p.anchor2) / 2.;
            Point {
                at,
                depth: -p.dist,
                speed: velocity(two, at) - velocity(one, at),
                bore: (self.held.get(&touch(p)))
                    .filter(|(last, _)| last + span >= self.step)
                    .map(|(_, load)| *load),
                touch: touch(p),
                late: late(p),
            }
        };
        let met = || self.met.lock().expect("no step panics");
        if first {
            // What touched already does until there is a gap.
            let meets = |p: &&SolverContact| {
                p.dist <= impact::LIFTS || p.dist < impact::STILL && point(p).bore.is_some()
            };
            if !m.solver_contacts.iter().any(|p| meets(&p)) {
                // It passes in until the next step finds it.
                met().remove(&pair);
                m.solver_contacts.clear();
                return;
            }
            met().insert(pair);
            let now = (m.solver_contacts.iter()).filter(|p| meets(p) && !late(p));
            (self.holds.lock().expect("no step panics")).extend(now.map(touch));
        } else if !met().contains(&pair) {
            m.solver_contacts.clear();
            return;
        }
        let closes = |p: &Point| p.depth >= -impact::LIFTS && -p.speed.dot(normal) > impact::LEAST;
        // What a walker presses down is not hit by what it lies on.
        let held = |h: Option<RigidBodyHandle>| h.is_some_and(|h| self.pressed.contains(&h));
        let held = held(one) || held(two);
        let hit = (m.solver_contacts.iter())
            .map(point)
            .any(|p| closes(&p) && !(held && p.bore.is_some()));
        let long = |h: Option<RigidBodyHandle>| h.is_some_and(|h| self.long.contains(&h));
        if first && (hit || long(one) || long(two)) {
            let bounce = if hit { bounce } else { 0. };
            let mut points: Vec<_> = (m.solver_contacts.iter())
                .map(point)
                .filter(|p| p.depth >= -impact::NEAR)
                .collect();
            let mut normal = normal;
            if let Some((way, depth)) = impact::parting(a, b, normal) {
                let at = (a.translation() + b.translation()) / 2.;
                normal = way;
                points = vec![Point {
                    at,
                    depth,
                    speed: velocity(two, at) - velocity(one, at),
                    bore: None,
                    touch: (pair, (0, 0)),
                    late: false,
                }];
            }
            m.solver_contacts.clear();
            let center = |h: Option<RigidBodyHandle>| {
                let at = |h: RigidBodyHandle| bodies[h].mass_properties().world_com;
                (h, h.map_or(Vector::ZERO, at))
            };
            let impact = Impact {
                pair,
                one: center(one),
                two: center(two),
                normal,
                friction,
                bounce,
                points,
            };
            self.impacts.lock().expect("no step panics").push(impact);
        }
        if corners {
            m.solver_contacts.retain(|p| !late(p));
        }
        // The solver pushes out only what is deeper than bodies rest.
        for p in m.solver_contacts.iter_mut().filter(|p| p.dist < 0.) {
            let kept = impact::kept(&point(p), normal, now == self.steps);
            p.dist = (p.dist + kept).min(p.dist.max(-impact::HOLD));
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
                    // No limit. A larger number overflows where the two ends meet.
                    _ => [0., 1e6],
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
    let stiffness = spec.get::<Option<f32>>("stiffness")?.unwrap_or(0.).max(0.);
    let damping = spec.get::<Option<f32>>("damping")?.unwrap_or(0.).max(0.);
    // Rapier takes a spring with neither for a rigid one.
    if kind == "spring" && (stiffness > 0. || damping > 0.) {
        joint.set_motor_model(JointAxis::LinX, MotorModel::ForceBased);
        joint.set_motor_position(JointAxis::LinX, length, stiffness, damping);
        if let Some(f) = spec.get::<Option<f32>>("maxForce")? {
            joint.set_motor_max_force(JointAxis::LinX, f.max(0.));
        }
    }
    Ok(joint)
}
impl Dynamics {
    // Wakes what lies on something that goes, and what lies on that in turn.
    fn wake_on(&mut self, gone: ColliderHandle) {
        self.dozing.clear();
        if !self.held.keys().any(|((a, b), _)| *a == gone || *b == gone) {
            return;
        }
        let mut near: HashMap<ColliderHandle, Vec<ColliderHandle>> = HashMap::new();
        for ((a, b), _) in self.held.keys() {
            near.entry(*a).or_default().push(*b);
            near.entry(*b).or_default().push(*a);
        }
        let mut seen = HashSet::from([gone]);
        let mut queue = vec![gone];
        while let Some(c) = queue.pop() {
            for other in near.get(&c).into_iter().flatten() {
                let body = self.world.colliders.get(*other).and_then(|c| c.parent());
                let Some(b) = body.and_then(|h| self.world.bodies.get_mut(h)) else {
                    continue;
                };
                if b.is_dynamic() && seen.insert(*other) {
                    b.wake_up(true);
                    queue.extend(b.colliders().iter().filter(|c| *c != other));
                    queue.push(*other);
                }
            }
        }
    }
    fn drop_static(&mut self, key: u32) {
        if let Some(h) = self.statics.get(&key).copied() {
            self.wake_on(h);
        }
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
            self.brisk.remove(&h);
            self.jolted.remove(&h);
            self.boxes.remove(&h);
            self.rates.remove(&h);
            let colliders = self.world.bodies.get(h).map(|b| b.colliders().to_vec());
            for c in colliders.into_iter().flatten() {
                self.wake_on(c);
                let id = |c: ColliderHandle| Some(self.world.colliders.get(c)?.user_data as u32);
                let since = self.steps.saturating_sub(4);
                for ((pair, at), (last, _)) in &self.held {
                    if (pair.0 == c || pair.1 == c)
                        && *last >= since
                        && let (Some(a), Some(b)) = (id(pair.0), id(pair.1))
                    {
                        self.former.push(((a, b), *at));
                    }
                }
            }
            self.world.remove_body(h);
        }
    }
    // Hands the points at which taken apart bodies touched to those that have their parts.
    fn hand_on(&mut self) {
        let former = std::mem::take(&mut self.former);
        if former.is_empty() {
            return;
        }
        let ids: HashSet<u32> = former.iter().flat_map(|((a, b), _)| [*a, *b]).collect();
        let now: HashMap<u32, ColliderHandle> = (self.world.colliders.iter())
            .map(|(h, c)| (c.user_data as u32, h))
            .filter(|(id, _)| ids.contains(id))
            .collect();
        for ((a, b), (x, y)) in former {
            if let (Some(a), Some(b)) = (now.get(&a), now.get(&b)) {
                let touch = (self.steps, Default::default());
                self.held.entry(((*a, *b), (x, y))).or_insert(touch);
                self.held.entry(((*b, *a), (y, x))).or_insert(touch);
            }
        }
    }
    // Whether something is there for the player that has a body.
    fn meets(&self, id: u32, body: RigidBodyHandle) -> bool {
        let view = self.world.bodies[body].user_data as u32;
        self.only.get(&id).is_none_or(|v| *v == view) && !self.without.contains(&(id, view))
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
                    || !self.meets(ids.0, *h)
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
    // Terrain has no inside, but Studio pushes a part out of it for as long as any of the
    // part is still through the surface, as measured on 2026-12-23. The solver does so
    // while the part's middle is outside; this is for one whose middle is under it.
    fn surface_out(&mut self) {
        const REST: f32 = 0.05;
        if self.grounds.is_empty() {
            return;
        }
        let world = &self.world;
        let mut out: Vec<(RigidBodyHandle, Vector)> = vec![];
        for h in self.bodies.values() {
            let body = &world.bodies[*h];
            if !body.is_dynamic() || body.is_sleeping() || self.capsules.contains(h) {
                continue;
            }
            let mut way: Option<(f32, Vector)> = None;
            for c in body.colliders() {
                let part = &world.colliders[*c];
                for pair in world.narrow_phase.contact_pairs_with(*c) {
                    let other = if pair.collider1 == *c {
                        pair.collider2
                    } else {
                        pair.collider1
                    };
                    let Some(ground) = world.colliders.get(other) else {
                        continue;
                    };
                    let id = ground.user_data as u32;
                    let Some(s) = self.grounds.get(&id) else {
                        continue;
                    };
                    if !self.meets(id, *h)
                        || !part.collision_groups().test(ground.collision_groups())
                    {
                        continue;
                    }
                    // Terrain's surfaces lie at the origin.
                    for t in s.mesh().bvh().intersect_aabb(&part.compute_aabb()) {
                        let t = s.mesh().triangle(t);
                        let Some(up) = t.normal() else { continue };
                        let above = (part.translation() - t.a).dot(up);
                        let meets = parry3d::query::intersection_test(
                            &Pose::IDENTITY,
                            &t,
                            part.position(),
                            part.shape(),
                        );
                        if !meets.is_ok_and(|m| m.intersecting) {
                            continue;
                        }
                        // One face that it comes through from outside holds it already.
                        if above >= 0. {
                            way = Some((0., Vector::ZERO));
                            break;
                        }
                        let reach = part.shape().compute_aabb(&Pose::from_parts(
                            Vector::ZERO,
                            Rot3::from_rotation_arc(up, Vector::Y) * part.rotation(),
                        ));
                        let by = -reach.mins.y - above - REST;
                        if way.is_none_or(|(least, _)| by < least) {
                            way = Some((by, up));
                        }
                    }
                }
            }
            if let Some((by, up)) = way
                && by > 0.
            {
                out.push((*h, up * by));
            }
        }
        for (h, by) in out {
            let to = self.world.bodies[h].translation() + by;
            self.world.bodies[h].set_translation(to, true);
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
    // Loose bodies that a walker touches, and those that touch them.
    fn pressed(&self) -> HashSet<RigidBodyHandle> {
        let mut queue: Vec<_> = self.capsules.iter().copied().collect();
        let mut found = HashSet::new();
        while let Some(h) = queue.pop() {
            let Some(body) = self.world.bodies.get(h) else {
                continue;
            };
            for c in body.colliders() {
                for pair in self.world.narrow_phase.contact_pairs_with(*c) {
                    let other = if pair.collider1 == *c {
                        pair.collider2
                    } else {
                        pair.collider1
                    };
                    let owner = self.world.colliders.get(other).and_then(|c| c.parent());
                    let near = |m: &ContactManifold| m.points.iter().any(|p| p.dist < 0.02);
                    if let Some(o) = owner
                        && self.world.bodies.get(o).is_some_and(|b| b.is_dynamic())
                        && !self.capsules.contains(&o)
                        && pair.manifolds().iter().any(near)
                        && found.insert(o)
                    {
                        queue.push(o);
                    }
                }
            }
        }
        found
    }
    // Rapier does not see what holds loose bodies up, so they sleep when told to.
    fn rouse(&mut self, free: &[RigidBodyHandle]) {
        let free: HashSet<_> = free.iter().copied().collect();
        let bodies = &self.world.bodies;
        self.dozing.retain(|h| bodies.get(*h).is_some_and(calm));
        for h in self.bodies.values() {
            let until = match (free.contains(h), self.dozing.contains(h)) {
                (true, true) => 0.,
                (true, false) => f32::MAX,
                _ => 0.5,
            };
            let differs = |b: &&RigidBody| b.activation().time_until_sleep != until;
            if self.world.bodies.get(*h).filter(differs).is_some()
                && let Some(b) = self.world.bodies.get_mut(*h)
            {
                b.activation_mut().time_until_sleep = until;
            }
        }
    }
    // Finds the loose bodies that sleep from the next step on: those that lay still for a
    // while, with all that they touch.
    fn doze(&mut self, free: &[RigidBodyHandle], since: u64, dt: f32) {
        let was = std::mem::take(&mut self.still);
        let bodies = &self.world.bodies;
        for h in free {
            if bodies.get(*h).is_some_and(calm) {
                let time = was.get(h).copied().unwrap_or(0.) + dt;
                self.still.insert(*h, time);
            }
        }
        // Each body that touches another points at one of its group, the first at itself.
        let mut lead: HashMap<RigidBodyHandle, RigidBodyHandle> = HashMap::new();
        fn first(
            lead: &mut HashMap<RigidBodyHandle, RigidBodyHandle>,
            mut h: RigidBodyHandle,
        ) -> RigidBodyHandle {
            while let Some(next) = lead.get(&h).copied().filter(|n| *n != h) {
                let far = lead.get(&next).copied().unwrap_or(next);
                lead.insert(h, far);
                h = next;
            }
            h
        }
        for (((a, b), _), (last, _)) in &self.held {
            let owner = |c: &ColliderHandle| {
                let body = self.world.colliders.get(*c).and_then(|c| c.parent());
                body.filter(|h| bodies.get(*h).is_some_and(|b| b.is_dynamic()))
            };
            if *last > since
                && let (Some(a), Some(b)) = (owner(a), owner(b))
            {
                let (a, b) = (first(&mut lead, a), first(&mut lead, b));
                lead.insert(a, b);
            }
        }
        let wakeful = |h: &RigidBodyHandle| {
            let still = self.still.get(h).is_some_and(|t| *t >= 0.5);
            !still && !bodies.get(*h).is_none_or(|b| b.is_sleeping())
        };
        let members: Vec<_> = lead.keys().chain(free).copied().collect();
        let up: HashSet<_> = (members.iter().filter(|h| wakeful(h)))
            .map(|h| first(&mut lead, *h))
            .collect();
        self.dozing = (free.iter().copied())
            .filter(|h| !up.contains(&first(&mut lead, *h)))
            .collect();
        // One that sleeps wakes when what it touches moves off.
        let mut left = vec![];
        for (((a, b), _), (last, _)) in &self.held {
            let owner = |c: &ColliderHandle| self.world.colliders.get(*c).and_then(|c| c.parent());
            if *last > since
                && let (Some(a), Some(b)) = (owner(a), owner(b))
            {
                let moves = |h| bodies.get(h).is_some_and(|b| !b.is_sleeping() && !calm(b));
                let sleeps = |h| bodies.get(h).is_some_and(|b| b.is_sleeping());
                left.extend((moves(a) && sleeps(b)).then_some(b));
                left.extend((moves(b) && sleeps(a)).then_some(a));
            }
        }
        for h in left {
            if let Some(b) = self.world.bodies.get_mut(h) {
                b.wake_up(true);
            }
        }
    }
    // The awake loose bodies that hang on no joint.
    fn free(&self) -> Vec<RigidBodyHandle> {
        let joints = &self.world.impulse_joints;
        (self.bodies.values().copied())
            .filter(|h| {
                let b = &self.world.bodies[*h];
                b.is_dynamic()
                    && !b.is_sleeping()
                    && !self.capsules.contains(h)
                    && joints.attached_enabled_joints(*h).next().is_none()
            })
            .collect()
    }
    // How often the solver goes over the joints when something drives them. A push through
    // a light body between heavy ones, as a wheel's hub is, takes many rounds to arrive.
    fn sweeps(&self) -> usize {
        let mass = |h: RigidBodyHandle| {
            (self.world.bodies.get(h))
                .filter(|b| b.is_dynamic() && !b.is_sleeping())
                .map(|b| b.mass())
        };
        // Each body's joints, and the lightest of the bodies that they hold it to.
        let mut seen: HashMap<RigidBodyHandle, (u32, f32)> = HashMap::new();
        for (_, j) in self.world.impulse_joints.iter() {
            let (one, two) = (j.body1(), j.body2());
            if let (Some(a), Some(b)) = (mass(one), mass(two)) {
                for (h, other) in [(one, b), (two, a)] {
                    let known = seen.entry(h).or_insert((0, f32::MAX));
                    *known = (known.0 + 1, known.1.min(other));
                }
            }
        }
        let light = |(h, (joints, other)): (&RigidBodyHandle, &(u32, f32))| {
            *joints > 1 && mass(*h).is_some_and(|m| m * 4. < *other)
        };
        if seen.iter().any(light) { 64 } else { 8 }
    }
    // Whether nothing but movers that push a body against the world is among these joints.
    fn moved(&self, joints: &[ImpulseJointHandle]) -> bool {
        let movers = (self.joints.iter())
            .filter(|(_, h)| joints.contains(h))
            .all(|(key, _)| self.drives.get(key).is_some_and(Drive::moves));
        movers
            && joints.iter().all(|h| {
                (self.world.impulse_joints.get(*h))
                    .and_then(|j| self.world.bodies.get(j.body1()))
                    .is_some_and(|b| !b.is_dynamic())
            })
    }
    // Bodies that joints hold together, with those joints and whether anything drives or
    // carries them.
    fn mechanisms(&self) -> Vec<(Vec<RigidBodyHandle>, Vec<ImpulseJointHandle>, bool)> {
        let bodies = &self.world.bodies;
        let loose = |h: &RigidBodyHandle| bodies.get(*h).is_some_and(RigidBody::is_dynamic);
        let mut lead: HashMap<RigidBodyHandle, RigidBodyHandle> = HashMap::new();
        fn first(
            lead: &HashMap<RigidBodyHandle, RigidBodyHandle>,
            h: RigidBodyHandle,
        ) -> RigidBodyHandle {
            let mut at = h;
            while let Some(next) = lead.get(&at).filter(|n| **n != at) {
                at = *next;
            }
            at
        }
        let joined: Vec<_> = (self.joints.iter())
            .filter_map(|(key, h)| {
                let j = self.world.impulse_joints.get(*h)?;
                let ends = [j.body1(), j.body2()];
                let driven = self.drives.contains_key(key)
                    || self.winches.contains_key(key)
                    || j.data.motor_axes != JointAxesMask::empty();
                (j.data.is_enabled() && ends.iter().any(loose)).then_some((*h, ends, driven))
            })
            .collect();
        for (_, ends, _) in &joined {
            let ends: Vec<_> = ends.iter().copied().filter(loose).collect();
            for h in &ends {
                lead.entry(*h).or_insert(*h);
            }
            if let [a, b] = ends[..] {
                let (a, b) = (first(&lead, a), first(&lead, b));
                lead.insert(b, a);
            }
        }
        let mut found: Vec<(Vec<RigidBodyHandle>, Vec<ImpulseJointHandle>, bool)> = vec![];
        let mut place = HashMap::new();
        for h in self.bodies.values().filter(|h| lead.contains_key(h)) {
            let at = *place.entry(first(&lead, *h)).or_insert_with(|| {
                found.push(Default::default());
                found.len() - 1
            });
            found[at].0.push(*h);
            found[at].2 |= self.capsules.contains(h);
        }
        for (joint, ends, driven) in joined {
            for h in ends.iter().filter(|h| loose(h)).take(1) {
                if let Some(at) = place.get(&first(&lead, *h)) {
                    found[*at].1.push(joint);
                    found[*at].2 |= driven;
                }
            }
        }
        found.retain(|(bodies, ..)| bodies.iter().any(|h| !self.world.bodies[*h].is_sleeping()));
        found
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
    let mut d = Dynamics::default();
    d.world.narrow_phase = NarrowPhase::with_query_dispatcher(crate::floors::Floors);
    let d = Rc::new(RefCell::new(d));
    let api = lua.create_table()?;
    // static(key, part) adds or replaces a fixed collider; static(key) removes it.
    let s = d.clone();
    api.set(
        "static",
        lua.create_function(move |_, (key, part): (u32, Option<Table>)| {
            let mut d = s.borrow_mut();
            let was = d.fixed(key).map(|c| *c.position());
            d.dozing.clear();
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
                    let kind: String = part.get("kind")?;
                    if let Some(s) = crate::terrain::surface(&kind) {
                        d.grounds.retain(|_, s| Arc::strong_count(s) > 1);
                        d.grounds.insert(c.user_data as u32, s);
                    }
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
    // earth(list) tells the friction, elasticity and their weights of terrain's materials.
    let s = d.clone();
    api.set(
        "earth",
        lua.create_function(move |_, list: Vec<[f32; 4]>| {
            s.borrow_mut().earth = list;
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
                    RigidBodyBuilder::dynamic().allow_fast_rotation(true)
                };
                let body = builder
                    .pose(pose)
                    .linvel(linvel.map_or(Vector::ZERO, |v| vec(&v)))
                    .angvel(angvel.map_or(Vector::ZERO, |v| vec(&v)))
                    .build();
                let h = d.world.insert_body(body);
                let mut around = Aabb::new_invalid();
                for part in parts.sequence_values::<Table>() {
                    let c = collider(&part?, Some(&pose))?;
                    let at = c.position_wrt_parent().copied().unwrap_or_default();
                    around.merge(&c.shape().compute_aabb(&at));
                    d.world.insert_collider(c, Some(h));
                }
                d.bodies.insert(key, h);
                d.boxes.insert(h, around.extents());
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
                d.winches.remove(&key);
                d.bends.remove(&key);
                d.springs.remove(&key);
                d.snaps.remove(&key);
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
                if kind == "spring" && !joint.motor_axes.is_empty() {
                    d.springs.insert(key);
                }
                if let Some(most) = spec.get::<Option<[f32; 2]>>("lean")? {
                    d.bends.insert(key, Bend::Rod(most));
                } else if let Some(least) = spec.get::<Option<f32>>("least")? {
                    d.bends.insert(key, Bend::Least(least));
                } else if let Some([x, y, z]) = spec.get::<Option<[f32; 3]>>("square")? {
                    d.bends.insert(key, Bend::Square(Vector::new(x, y, z)));
                }
                if spec.get::<Option<bool>>("snap")?.unwrap_or(false) {
                    d.snaps.insert(key, [0; 2]);
                }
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
    // sides(only, without) says whose fixed colliders are, {[id] = view} with 0 for all,
    // and what the bodies of a view go through, a list of {id, view, 1 or 0}.
    let s = d.clone();
    api.set(
        "sides",
        lua.create_function(move |_, (only, without): (Table, Table)| {
            let mut d = s.borrow_mut();
            let mut ids = HashSet::new();
            for pair in only.pairs::<u32, u32>() {
                let (id, view) = pair?;
                if view == 0 {
                    d.only.remove(&id);
                } else {
                    d.only.insert(id, view);
                }
            }
            for entry in without.sequence_values::<[u32; 3]>() {
                let [id, view, on] = entry?;
                if on == 0 {
                    d.without.remove(&(id, view));
                } else {
                    d.without.insert((id, view));
                }
                ids.insert(id);
            }
            let changed: Vec<ColliderHandle> = (d.world.colliders.iter())
                .filter(|(_, c)| ids.contains(&(c.user_data as u32)))
                .map(|(h, _)| h)
                .collect();
            for c in changed {
                d.wake_on(c);
            }
            Ok(())
        })?,
    )?;
    // owner(key, view) says whose a body is.
    let s = d.clone();
    api.set(
        "owner",
        lua.create_function(move |_, (key, view): (u32, u32)| {
            let mut d = s.borrow_mut();
            d.dozing.clear();
            let body = d.body(key)?;
            body.user_data = u128::from(view);
            body.wake_up(true);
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
                if wake && (vec(&force) != Vector::ZERO || vec(&torque) != Vector::ZERO) {
                    let h = d.bodies[&key];
                    d.still.remove(&h);
                    d.dozing.remove(&h);
                }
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
    // winch(key, reel, target, speed, rate, maxForce) winds a rope joint's reel, from
    // `reel` when it has none yet, and returns how long it is.
    let s = d.clone();
    api.set(
        "winch",
        lua.create_function(
            move |_, (key, reel, target, speed, rate, max): (u32, f32, f32, f32, f32, f32)| {
                let mut d = s.borrow_mut();
                d.driven = true;
                if d.joints.contains_key(&key) {
                    let w = d.winches.entry(key).or_insert_with(|| Winch::new(reel));
                    w.target = target.max(0.);
                    w.speed = speed.max(0.);
                    w.rate = rate.clamp(0., 1e4);
                    w.max = max.max(0.);
                    return Ok(w.reel);
                }
                Ok(reel)
            },
        )?,
    )?;
    // turn(key, other, torque, cap, brake) turns a body against another through the next
    // step while it turns at less than cap radians a second. With brake it slows its turn
    // about that axis instead, in full from brake radians a second on, or speeds it up
    // where brake is below zero.
    let s = d.clone();
    api.set(
        "turn",
        lua.create_function(
            move |_,
                  (key, other, torque, cap, brake): (
                u32,
                u32,
                Ref<Vector3>,
                f32,
                Option<f32>,
            )| {
                let mut d = s.borrow_mut();
                for k in [key, other] {
                    if let Some(h) = d.bodies.get(&k).copied() {
                        d.still.remove(&h);
                        d.dozing.remove(&h);
                        if let Some(b) = d.world.bodies.get_mut(h) {
                            b.wake_up(true);
                        }
                    }
                }
                d.turns.push(Turn {
                    keys: (key, other),
                    torque: vec(&torque),
                    cap,
                    brake,
                });
                Ok(())
            },
        )?,
    )?;
    // reel(key) returns how long a winch's reel is.
    let s = d.clone();
    api.set(
        "reel",
        lua.create_function(move |_, key: u32| Ok(s.borrow().winches.get(&key).map(|w| w.reel)))?,
    )?;
    // drive(key, first, count, aim, target, max, total, cap, rate, accel, react) drives a joint's
    // axes from the first, as motor names them. aim is "velocity", "spring" or "creep";
    // max is each axis's most force and total the most for all, nil for no such limit;
    // accel is a motor's most acceleration, and react pushes the first body back.
    let s = d.clone();
    api.set(
        "drive",
        lua.create_function(
            move |_,
                  (key, first, count, aim, target, max, total, cap, rate, rest): (
                u32,
                usize,
                usize,
                String,
                Ref<Vector3>,
                Ref<Vector3>,
                Option<f32>,
                Option<f32>,
                Option<f32>,
                Variadic<Value>,
            )| {
                let mut d = s.borrow_mut();
                d.driven = true;
                let accel = match rest.first() {
                    Some(Value::Integer(n)) => Some(*n as f32),
                    Some(Value::Number(n)) => Some(*n as f32),
                    _ => None,
                };
                let react = rest.get(1).and_then(Value::as_boolean).unwrap_or(false);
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
                    accel: accel.map(|a| a.max(0.)),
                    react,
                    going: d.drives.get(&key).and_then(|was| was.going),
                    held: None,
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
    // pose(key, places) puts the body's colliders, by their number, elsewhere in its frame
    // and returns its mass and center of mass.
    let s = d.clone();
    api.set(
        "pose",
        lua.create_function(move |_, (key, places): (u32, Table)| {
            let mut d = s.borrow_mut();
            let h = *d
                .bodies
                .get(&key)
                .ok_or_else(|| mlua::Error::runtime("no such body"))?;
            let world = &mut d.world;
            let own = world.bodies[h].colliders().to_vec();
            for place in places.pairs::<usize, Ref<CFrame>>() {
                let (i, cf) = place?;
                let pose = pose_of(&cf);
                if let Some(c) = own.get(i - 1).and_then(|c| world.colliders.get_mut(*c))
                    && pose.is_finite()
                {
                    // A union's collider lies apart from its part's own frame.
                    let kept = c.position_wrt_parent().copied().unwrap_or(Pose::IDENTITY);
                    c.set_position_wrt_parent(pose * kept);
                }
            }
            let b = &mut world.bodies[h];
            b.recompute_mass_properties_from_colliders(&world.colliders);
            Ok((b.mass(), lua_vec(b.center_of_mass())))
        })?,
    )?;
    // upright(key, up, pull, damping) turns a body's own up toward the world's.
    let s = d.clone();
    api.set(
        "upright",
        lua.create_function(
            move |_, (key, up, pull, damping): (u32, Ref<Vector3>, f32, f32)| {
                s.borrow_mut()
                    .righted
                    .insert(key, (vec(&up), pull, damping));
                Ok(())
            },
        )?,
    )?;
    // reach(key, speed, force) brings a body to a speed with at most a force on each axis.
    let s = d.clone();
    api.set(
        "reach",
        lua.create_function(
            move |_, (key, speed, force): (u32, Ref<Vector3>, Ref<Vector3>)| {
                let mut d = s.borrow_mut();
                let force = vec(&force).clamp(Vector::ZERO, Vector::splat(3e38));
                let speed = vec(&speed);
                let falls = d.world.gravity;
                let b = d.body(key)?;
                b.wake_up(true);
                // One that is where it is to be may fall asleep.
                if force != Vector::ZERO && speed.distance(b.linvel() + falls / 60.) > 1e-4 {
                    let h = d.bodies[&key];
                    d.still.remove(&h);
                    d.dozing.remove(&h);
                }
                if speed.is_finite() {
                    d.reached.push((key, speed, force));
                }
                Ok(())
            },
        )?,
    )?;
    let s = d.clone();
    api.set(
        "brisk",
        lua.create_function(move |_, (key, brisk): (u32, bool)| {
            let mut d = s.borrow_mut();
            if let Some(h) = d.bodies.get(&key).copied() {
                match brisk {
                    true => d.brisk.insert(h),
                    false => d.brisk.remove(&h),
                };
            }
            Ok(())
        })?,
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
                // Roblox does not sweep: what moves fast enough passes through.
                d.world.integration_parameters.max_ccd_substeps = 0;
                // Nor does it limit speeds.
                d.world
                    .integration_parameters
                    .normalized_max_linear_velocity = f32::MAX;
                d.hand_on();
                d.push_out();
                d.surface_out();
                // A motor holds its speed under load only once its rows have converged.
                d.world.integration_parameters.num_internal_pgs_iterations =
                    if std::mem::take(&mut d.driven)
                        || !d.drives.is_empty()
                        || !d.winches.is_empty()
                        || !d.turns.is_empty()
                    {
                        d.sweeps()
                    } else {
                        1
                    };
                // Steering wheels slip lengthwise and sideways at once, each point by itself.
                d.world.integration_parameters.friction_model =
                    if d.world.integration_parameters.num_internal_pgs_iterations > 1 {
                        FrictionModel::Coulomb
                    } else {
                        FrictionModel::Simplified
                    };
                if !coarse {
                    d.brisk = d.bodies.values().copied().collect();
                }
                d.jolted.retain(|_, left| {
                    *left = left.saturating_sub(1);
                    *left > 0
                });
                let jolted: Vec<_> = d.jolted.keys().copied().collect();
                let mut lent: Vec<_> = (jolted.into_iter())
                    .filter(|h| d.brisk.insert(*h))
                    .collect();
                // Each step begins with the speed that gravity and forces give over it.
                let loose = d.free();
                d.rouse(&loose);
                let dozing = std::mem::take(&mut d.dozing);
                for h in &dozing {
                    if let Some(b) = d.world.bodies.get_mut(*h) {
                        b.set_gravity_scale(0., false);
                        b.set_linvel(Vector::ZERO, false);
                        b.set_angvel(Vector::ZERO, false);
                    }
                }
                let free = loose.iter().copied().filter(|h| !dozing.contains(h));
                // A walker's push and what holds against it are solved as one.
                let pressed = d.pressed();
                let mut rates = HashMap::new();
                for h in d.bodies.values() {
                    let (b, size) = (&d.world.bodies[*h], d.boxes.get(h));
                    let steps = if d.brisk.contains(h) || pressed.contains(h) {
                        n
                    } else if !b.is_dynamic() || b.is_sleeping() {
                        1
                    } else {
                        size.map_or(1, |size| rate(b, *size, dt)).min(n)
                    };
                    if steps > 1 {
                        rates.insert(*h, steps);
                    }
                }
                // What is joined moves in the same steps, long ones only if nothing drives it.
                let mut catching = vec![];
                let mut hinged = vec![];
                let mut strode: HashMap<RigidBodyHandle, u32> = HashMap::new();
                if coarse && n == 4 {
                    for (bodies, joints, driven) in d.mechanisms() {
                        // Movers let a lone body in the air take long steps.
                        let lone = driven
                            && bodies.len() == 1
                            && !d.brisk.contains(&bodies[0])
                            && !pressed.contains(&bodies[0])
                            && !d.touching(&d.world.bodies[bodies[0]])
                            && d.moved(&joints);
                        if lone {
                            let steps = rates.get(&bodies[0]).copied().unwrap_or(1);
                            strode.insert(bodies[0], n / steps);
                            hinged.push(bodies[0]);
                            continue;
                        }
                        // Long steps would bounce what rests on something.
                        let driven = driven
                            || (bodies.iter())
                                .any(|h| pressed.contains(h) || d.touching(&d.world.bodies[*h]));
                        let strain = (joints.iter())
                            .map(|j| drives::strain(&d.world, *j))
                            .fold(1., f32::max);
                        let least = match strain {
                            _ if driven => n,
                            s if s > 100. => 4,
                            s if s > 52. => 2,
                            _ => 1,
                        };
                        let most = (bodies.iter())
                            .map(|h| rates.get(h).copied().unwrap_or(1))
                            .fold(least, u32::max);
                        for h in &bodies {
                            if most > 1 {
                                rates.insert(*h, most);
                            }
                        }
                        if !driven {
                            hinged.extend(bodies);
                        }
                        if most < n {
                            catching.extend(joints.into_iter().map(|j| (j, n / most)));
                        }
                    }
                }
                let before = std::mem::replace(&mut d.rates, rates.clone());
                let free: Vec<_> = free
                    .chain(hinged.iter().copied())
                    .map(|h| {
                        let every = n / rates.get(&h).copied().unwrap_or(1);
                        let b = &mut d.world.bodies[h];
                        let (force, torque) = (b.user_force(), b.user_torque());
                        b.set_gravity_scale(0., false);
                        b.reset_forces(false);
                        b.reset_torques(false);
                        (h, every, force, torque)
                    })
                    .collect();
                let paces: HashMap<_, _> = catching.iter().map(|c| (c.0, n / c.1)).collect();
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
                let mut steered: Vec<_> = (d.drives.iter())
                    .filter_map(|(k, drive)| Some((*d.joints.get(k)?, drive.clone(), *k)))
                    .collect();
                let mut turns: Vec<_> = (std::mem::take(&mut d.turns).into_iter())
                    .filter_map(|t| {
                        let wheel = *d.bodies.get(&t.keys.0)?;
                        Some((wheel, d.bodies.get(&t.keys.1).copied(), t, Vector::ZERO))
                    })
                    .collect();
                let whirling: HashSet<u32> = (turns.iter())
                    .filter(|(wheel, car, ..)| {
                        let b = &d.world.bodies[*wheel];
                        d.brisk.contains(wheel)
                            || car.is_some_and(|c| d.brisk.contains(&c))
                            || b.angvel().length() * dt > std::f32::consts::PI
                    })
                    .map(|(_, _, t, _)| t.keys.1)
                    .collect();
                let reels: Vec<_> = (d.winches.keys())
                    .filter_map(|k| Some((*k, *d.joints.get(k)?)))
                    .collect();
                let springs: Vec<_> = (d.springs.iter())
                    .filter_map(|k| d.joints.get(k).copied())
                    .collect();
                let bends: Vec<_> = (d.bends.iter())
                    .filter_map(|(k, bend)| Some((*d.joints.get(k)?, *bend)))
                    .collect();
                let mut snaps: Vec<_> = (d.snaps.iter())
                    .filter_map(|(k, tries)| Some((*k, *d.joints.get(k)?, *tries)))
                    .collect();
                let bouncy: Vec<_> = (d.bouncy.iter())
                    .filter_map(|(k, e)| Some((*d.joints.get(k)?, *e)))
                    .collect();
                let catching: Vec<_> = (catching.into_iter())
                    .map(|(j, every)| {
                        let e = bouncy.iter().find(|(b, _)| *b == j).map_or(0., |b| b.1);
                        (j, every, e)
                    })
                    .collect();
                let mut caught: HashMap<_, (JointAxesMask, _)> = HashMap::new();
                let strides: HashMap<_, _> = catching.iter().map(|c| (c.0, c.1)).collect();
                let righted: Vec<_> = std::mem::take(&mut d.righted)
                    .into_iter()
                    .filter_map(|(k, r)| Some((*d.bodies.get(&k)?, r)))
                    .collect();
                let step = dt / n as f32;
                let Dynamics {
                    world,
                    apart,
                    only,
                    without,
                    grounds,
                    earth,
                    capsules,
                    held,
                    steps,
                    belts,
                    brisk,
                    winches,
                    bends: d_bends,
                    reached,
                    bodies,
                    jolted: d_jolted,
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
                let reached: Vec<_> = (std::mem::take(reached).into_iter())
                    .filter_map(|(key, speed, force)| Some((*bodies.get(&key)?, speed, force)))
                    .collect();
                let mut short: HashSet<_> = rates.keys().copied().collect();
                let mut thrown: Vec<RigidBodyHandle> = vec![];
                let long: HashSet<_> = (free.iter().map(|f| f.0))
                    .filter(|h| !pressed.contains(h))
                    .collect();
                let bound: HashSet<_> = (world.impulse_joints.iter())
                    .filter(|(_, j)| j.data.is_enabled())
                    .flat_map(|(_, j)| [j.body1(), j.body2()])
                    .filter(|h| world.bodies.get(*h).is_some_and(|b| b.is_dynamic()))
                    .collect();
                let mut struck = HashSet::new();
                let met = Mutex::new(HashSet::new());
                for i in 0..n {
                    let mut snapped = vec![];
                    let mut leaning = vec![];
                    let mut parted = vec![];
                    for (key, joint, tries) in &mut snaps {
                        let least = match d_bends.get(key) {
                            Some(Bend::Least(least)) => *least,
                            _ => 0.,
                        };
                        let square = match d_bends.get(key) {
                            Some(Bend::Square(y)) => Some(*y),
                            _ => None,
                        };
                        // What coasted since had no load.
                        let every = strides.get(joint).copied().unwrap_or(1);
                        if every == 1 || i % every == 1 {
                            drives::rub(world, *joint);
                        }
                        if let Some(real) = drives::level(world, *joint, square, &mut tries[1]) {
                            leaning.push((*joint, real));
                        }
                        let (limited, apart) = drives::snap(world, *joint, least, &mut tries[0]);
                        if limited {
                            snapped.push(*joint);
                        }
                        if let Some(real) = apart {
                            parted.push((*joint, real));
                        }
                    }
                    let mut pushes = vec![];
                    for (joint, drive, _) in &mut steered {
                        let body = world.impulse_joints.get(*joint).map(|j| j.body2());
                        let every = body.and_then(|h| strode.get(&h)).copied().unwrap_or(1);
                        let mass = body.and_then(|h| Some(world.bodies.get(h)?.mass()));
                        let more = every > 1 || body.is_some_and(|h| strode.contains_key(&h));
                        let more = (free.iter()).find(|f| more && Some(f.0) == body).map(|f| {
                            let span = step * every as f32;
                            let gives = f.2 / mass.unwrap_or(1.).max(1e-9);
                            (f.0, (world.gravity + gives) * span)
                        });
                        let more = |h| more.filter(|m| m.0 == h).map(|m| m.1);
                        let coasts = !i.is_multiple_of(every);
                        if let Some(want) = drive.steer(world, *joint, step, every, coasts, more) {
                            pushes.push((*joint, drive.clone(), want));
                        }
                    }
                    for (wheel, car, t, by) in &mut turns {
                        if i == 0 || whirling.contains(&t.keys.1) {
                            let spin = |h: RigidBodyHandle| {
                                (world.bodies.get(h)).map_or(Vector::ZERO, |b| b.angvel())
                            };
                            let way = t.torque.normalize_or_zero();
                            let now = (spin(*wheel) - car.map_or(Vector::ZERO, spin)).dot(way);
                            *by = match t.brake {
                                _ if now.abs() >= t.cap => Vector::ZERO,
                                None => t.torque,
                                Some(0.) if now > 0. => -t.torque,
                                Some(0.) => t.torque,
                                Some(b) => -t.torque * (now / b).clamp(-1., 1.),
                            };
                        }
                        for (h, by) in [(Some(*wheel), *by), (*car, -*by)] {
                            if let Some(b) = h.and_then(|h| world.bodies.get_mut(h)) {
                                b.apply_torque_impulse(by * step, true);
                            }
                        }
                    }
                    for (key, joint) in &reels {
                        if let Some(w) = winches.get_mut(key) {
                            w.wind(world, *joint, step);
                        }
                    }
                    // The turn accelerates alike whatever the body weighs, and leaves its
                    // spin about its own up alone.
                    for (h, (up, pull, damping)) in &righted {
                        if let Some(b) = world.bodies.get_mut(*h) {
                            let up = b.rotation() * *up;
                            let spin = b.angvel();
                            let own = up * spin.dot(up);
                            // Even one on its head topples over at last.
                            let lean = up.cross(Vector::Y) + b.rotation() * Vector::X * 1e-3;
                            let turn = spin - own + lean * (pull * step);
                            b.set_angvel(turn / (1. + damping * step) + own, true);
                        }
                    }
                    let mut hits = vec![];
                    for (joint, every, e) in &catching {
                        if !i.is_multiple_of(*every) {
                            continue;
                        }
                        let Some(j) = world.impulse_joints.get_mut(*joint, false) else {
                            continue;
                        };
                        let ends = (j.data.limit_axes, j.data.limits);
                        let limits = *caught.get(joint).unwrap_or(&ends);
                        (j.data.limit_axes, j.data.limits) = limits;
                        if let Some(hit) = drives::catch(world, *joint, *e) {
                            caught.insert(*joint, limits);
                            hits.extend(hit);
                        }
                    }
                    let fine = bouncy
                        .iter()
                        .copied()
                        .filter(|b| !caught.contains_key(&b.0));
                    let later = drives::closing(world, fine, &snapped, step);
                    let (impacts, holds) = (Mutex::new(vec![]), Mutex::new(vec![]));
                    let deep = Mutex::new(vec![]);
                    *steps += 1;
                    let mut gained = HashMap::new();
                    for (h, every, force, torque) in &free {
                        if !i.is_multiple_of(*every) {
                            continue;
                        }
                        let span = step * *every as f32;
                        let falls = world.gravity * span;
                        if let Some(b) = world.bodies.get_mut(*h) {
                            let (speed, spin) = (b.linvel(), b.angvel());
                            let more = falls + *force * (span / b.mass().max(1e-9));
                            b.set_linvel(speed + more, false);
                            if *torque != Vector::ZERO {
                                b.apply_torque_impulse(*torque * span, false);
                            }
                            gained.insert(*h, (more, b.angvel() - spin));
                        }
                    }
                    for (h, goal, force) in &reached {
                        let every = n / rates.get(h).copied().unwrap_or(1);
                        let Some(b) = world.bodies.get_mut(*h).filter(|b| b.is_dynamic()) else {
                            continue;
                        };
                        // One whose gravity the solver adds takes short steps.
                        let falls = b.gravity_scale();
                        if falls == 0. && !i.is_multiple_of(every) {
                            continue;
                        }
                        let span = step * if falls == 0. { every as f32 } else { 1. };
                        let give = 1. / b.mass().max(1e-9);
                        let more = (world.gravity * falls + b.user_force() * give) * step;
                        let most = *force * (span * give);
                        let by = (*goal - b.linvel() - more).clamp(-most, most);
                        b.set_linvel(b.linvel() + by, true);
                        gained.entry(*h).or_default().0 += by;
                    }
                    drives::rebound(world, hits);
                    for (joint, drive, want) in pushes {
                        drive.push(world, joint, want, step);
                    }
                    for joint in &springs {
                        drives::rest(world, *joint);
                    }
                    for (joint, bend) in &bends {
                        drives::bend(world, *joint, *bend, step);
                    }
                    let hooks = Apart {
                        gained: &gained,
                        long: &long,
                        dozing: &dozing,
                        bound: &bound,
                        pressed: &pressed,
                        apart,
                        only,
                        without,
                        grounds,
                        earth,
                        capsules,
                        rates: &rates,
                        before: &before,
                        at: i,
                        steps: n,
                        met: &met,
                        impacts: &impacts,
                        deep: &deep,
                        struck: &struck,
                        held,
                        holds: &holds,
                        step: *steps,
                    };
                    // Joints hold as a long step begins, and what they join then moves on
                    // straight until the next.
                    let mut coasting = vec![];
                    for (joint, every, _) in &catching {
                        if !i.is_multiple_of(*every)
                            && let Some(j) = world.impulse_joints.get_mut(*joint, false)
                        {
                            let none = JointAxesMask::empty();
                            let locks = std::mem::replace(&mut j.data.locked_axes, none);
                            let limits = std::mem::replace(&mut j.data.limit_axes, none);
                            coasting.push((*joint, locks, limits));
                        }
                    }
                    world.step_with_events(&hooks, &());
                    for (joint, locks, limits) in coasting {
                        if let Some(j) = world.impulse_joints.get_mut(joint, false) {
                            (j.data.locked_axes, j.data.limit_axes) = (locks, limits);
                        }
                    }
                    for (h, pose) in belts.values() {
                        if let Some(b) = world.bodies.get_mut(*h) {
                            b.set_position(*pose, false);
                        }
                    }
                    drives::rebound(world, later);
                    for (joint, real) in parted {
                        drives::rejoin(world, joint, real);
                    }
                    for (joint, real) in leaning {
                        drives::settle_frame(world, joint, real);
                    }
                    impact::part(world, deep.into_inner().expect("no step panics"));
                    let holds = holds.into_inner().expect("no step panics");
                    held.extend(holds.into_iter().map(|t| (t, (*steps, Default::default()))));
                    let impacts = impacts.into_inner().expect("no step panics");
                    if !impacts.is_empty() {
                        struck.extend(impacts.iter().map(|i| i.pair));
                        // What was hit keeps its speed for the rest of a long step.
                        let rest = if i == 0 { dt - step } else { 0. };
                        let (hit, loads, jolts) = impact::strike(
                            world, impacts, capsules, brisk, step, rest, &short, d_jolted,
                        );
                        held.extend(loads.into_iter().map(|(t, load)| (t, (*steps, load))));
                        for h in jolts {
                            if !world.bodies.get(h).is_some_and(|b| b.is_dynamic()) {
                                continue;
                            }
                            d_jolted.insert(h, impact::JOLTED);
                            if brisk.insert(h) {
                                lent.push(h);
                            }
                            if short.insert(h) {
                                rates.insert(h, n);
                                world.bodies[h].set_gravity_scale(1., false);
                                thrown.push(h);
                            }
                        }
                        for h in hit.into_iter().filter(|h| !brisk.contains(h)) {
                            if let Some(b) = world.bodies.get_mut(h) {
                                b.set_gravity_scale(0., false);
                                thrown.push(h);
                            }
                        }
                    }
                }
                // Every limit holds again.
                for (joint, limits) in caught {
                    if let Some(j) = world.impulse_joints.get_mut(joint, false) {
                        (j.data.limit_axes, j.data.limits) = limits;
                    }
                }
                for (key, _, tries) in snaps {
                    d.snaps.insert(key, tries);
                }
                for (joint, drive, key) in steered {
                    if let Some((_, point)) = drive.held
                        && let Some(j) = d.world.impulse_joints.get_mut(joint, false)
                    {
                        j.data.local_frame2.translation = point;
                    }
                    if let Some(d) = d.drives.get_mut(&key) {
                        d.going = drive.going;
                    }
                }
                for h in lent {
                    d.brisk.remove(&h);
                }
                let since = d.steps - u64::from(n);
                d.doze(&loose, since, dt);
                let old = d.steps.saturating_sub(2 * u64::from(n));
                let Dynamics {
                    held, world, steps, ..
                } = &mut *d;
                let asleep = |c: &ColliderHandle| {
                    let body = world.colliders.get(*c).and_then(|c| c.parent());
                    body.is_some_and(|h| {
                        dozing.contains(&h) || world.bodies.get(h).is_some_and(|b| b.is_sleeping())
                    })
                };
                held.retain(|((a, b), _), (last, _)| {
                    // Those of sleeping bodies stay as they were.
                    if *last < *steps && (asleep(a) || asleep(b)) {
                        *last = *steps;
                    }
                    *last >= old
                });
                for h in thrown.into_iter().chain(loose).chain(hinged) {
                    if let Some(b) = d.world.bodies.get_mut(h) {
                        b.set_gravity_scale(1., false);
                    }
                }
                let pieces = n * d.world.integration_parameters.num_solver_iterations as u32;
                drives::settle(&mut d.world, hung, pieces, &paces);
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
