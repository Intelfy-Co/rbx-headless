// How Studio's constraints move bodies, as measured there on 2026-12-22: servos and
// align constraints pull like critically damped springs, movers share one force limit
// among their axes, limits bounce by their Restitution, and a body swinging from an
// anchored part loses the speed that a step of a whole frame costs it.
use rapier3d::prelude::*;

pub const AXES: [JointAxis; 6] = [
    JointAxis::LinX,
    JointAxis::LinY,
    JointAxis::LinZ,
    JointAxis::AngX,
    JointAxis::AngY,
    JointAxis::AngZ,
];

// What a drive does with its axes.
#[derive(Clone, Copy, PartialEq)]
pub enum Aim {
    // Reach the target velocity at once.
    Velocity,
    // Reach the target place as a critically damped spring of this rate, a second,
    // at most at the cap.
    Spring(f32),
    // Carry the joint's first frame to the target, a place in the world, at most at
    // the cap.
    Creep,
}

// A joint's driven axes: `count` of them from `first`, 0 to 2 linear and 3 to 5
// angular, in the joint's first frame.
#[derive(Clone)]
pub struct Drive {
    pub aim: Aim,
    pub first: usize,
    pub count: usize,
    pub target: [f32; 3],
    pub cap: f32,
    // The most force or torque, per axis or for all axes together.
    pub max: [f32; 3],
    pub total: Option<f32>,
}

fn turn(from: &Pose, to: &Pose) -> Rot3 {
    let q = from.rotation.inverse() * to.rotation;
    if q.w < 0. { -q } else { q }
}

impl Drive {
    // How far the second frame is from its target, in the first frame.
    fn error(&self, one: &Pose, two: &Pose) -> Vector {
        if self.first < 3 {
            let at = one.rotation.inverse() * (two.translation - one.translation);
            return Vector::from_array(self.target) - at;
        }
        let q = turn(one, two);
        if self.count == 1 {
            let angle = 2. * q.x.atan2(q.w);
            let gap = self.target[0] - angle;
            let pi = std::f32::consts::PI;
            return Vector::X * ((gap + pi).rem_euclid(2. * pi) - pi);
        }
        if self.count == 2 {
            // Only the X axis has a target.
            let now = q * Vector::X;
            let across = now.cross(Vector::X);
            let sine = across.length();
            return if sine > 1e-9 {
                across / sine * sine.atan2(now.x)
            } else {
                Vector::ZERO
            };
        }
        let axis = Vector::new(q.x, q.y, q.z);
        let sine = axis.length();
        if sine > 1e-9 {
            axis / sine * (-2. * sine.atan2(q.w))
        } else {
            Vector::ZERO
        }
    }

    // Set the joint's motors for one step.
    pub fn steer(&self, world: &mut PhysicsWorld, handle: ImpulseJointHandle, dt: f32) {
        let gravity = world.gravity;
        let Some(joint) = world.impulse_joints.get(handle) else {
            return;
        };
        let (one, two) = (&world.bodies[joint.body1()], &world.bodies[joint.body2()]);
        let frame1 = *one.position() * joint.data.local_frame1;
        let frame2 = *two.position() * joint.data.local_frame2;
        let linear = self.first < 3;
        let into = frame1.rotation.inverse();
        let error = self.error(&frame1, &frame2);
        let (now, free) = if linear {
            // The velocity the bodies would have with no help from the drive.
            let push = |b: &RigidBody| {
                if b.is_dynamic() {
                    (gravity * b.gravity_scale() + b.user_force() / b.mass().max(1e-9)) * dt
                } else {
                    Vector::ZERO
                }
            };
            let at = frame2.translation;
            let now = two.velocity_at_point(at) - one.velocity_at_point(at);
            (into * now, into * (now + push(two) - push(one)))
        } else {
            let now = into * (two.angvel() - one.angvel());
            (now, now)
        };
        let mut want = match self.aim {
            Aim::Velocity => Vector::from_array(self.target),
            Aim::Spring(rate) => {
                (now + error * (dt * rate * rate)) / (1. + 2. * rate * dt + (rate * dt).powi(2))
            }
            Aim::Creep => {
                let to = Vector::from_array(self.target) - frame2.translation;
                let step = to.clamp_length_max(self.cap * dt);
                let place = frame2.translation + step;
                let local = one.position().inverse() * Pose::from_parts(place, frame1.rotation);
                if let Some(j) = world.impulse_joints.get_mut(handle, true) {
                    j.data.set_local_frame1(local);
                }
                return;
            }
        };
        // Axes the drive leaves alone have no say in its speed.
        let base = self.first % 3;
        for i in 0..3 {
            if i < base || i >= base + self.count {
                want[i] = 0.;
            }
        }
        if self.aim != Aim::Velocity {
            want = want.clamp_length_max(self.cap);
        }
        let mut need = want - free;
        for i in 0..3 {
            if i < base || i >= base + self.count {
                need[i] = 0.;
            }
        }
        let size = need.length().max(1e-9);
        let Some(j) = world.impulse_joints.get_mut(handle, true) else {
            return;
        };
        for i in 0..self.count {
            let k = base + i;
            let axis = AXES[self.first + i];
            // One limit for every axis is spent along the change it has to make.
            let max = match self.total {
                Some(total) if self.count > 1 => {
                    self.max[i].min(total * (need[k].abs() / size).max(1e-4))
                }
                Some(total) => self.max[i].min(total),
                None => self.max[i],
            };
            j.data.set_motor_model(axis, MotorModel::ForceBased);
            j.data.set_motor(axis, 0., want[k], 0., 1e9);
            j.data.set_motor_max_force(axis, max.clamp(0., 3e38));
        }
    }
}

// A joint whose limit is about to stop its bodies: how fast they close in on it.
pub struct Hit {
    joint: ImpulseJointHandle,
    restitution: f32,
    // Away from the limit's far side.
    outward: f32,
}
// The line a joint's length is measured along, the length, and the limit range.
fn reach(world: &PhysicsWorld, handle: ImpulseJointHandle) -> Option<(Vector, f32, [f32; 2], f32)> {
    let j = world.impulse_joints.get(handle)?;
    let (one, two) = (&world.bodies[j.body1()], &world.bodies[j.body2()]);
    let frame1 = *one.position() * j.data.local_frame1;
    let frame2 = *two.position() * j.data.local_frame2;
    let gap = frame2.translation - frame1.translation;
    let line = if j.data.coupled_axes.contains(JointAxesMask::LIN_AXES) {
        gap.try_normalize()?
    } else {
        frame1.rotation * Vector::X
    };
    let limits = j.data.limits(JointAxis::LinX)?;
    let at = frame2.translation;
    let speed = (two.velocity_at_point(at) - one.velocity_at_point(at)).dot(line);
    Some((line, gap.dot(line), [limits.min, limits.max], speed))
}
pub fn closing(
    world: &PhysicsWorld,
    bouncy: impl Iterator<Item = (ImpulseJointHandle, f32)>,
    dt: f32,
) -> Vec<Hit> {
    bouncy
        .filter_map(|(joint, restitution)| {
            let (_, at, [lo, hi], speed) = reach(world, joint)?;
            let next = at + speed * dt;
            let meets =
                (speed > 0.5 && at < hi && next >= hi) || (speed < -0.5 && at > lo && next <= lo);
            meets.then_some(Hit {
                joint,
                restitution,
                outward: speed,
            })
        })
        .collect()
}
pub fn rebound(world: &mut PhysicsWorld, hits: Vec<Hit>) {
    for hit in hits {
        let Some((line, _, _, speed)) = reach(world, hit.joint) else {
            continue;
        };
        let j = &world
            .impulse_joints
            .get(hit.joint)
            .expect("a joint just read");
        let (one, two) = (j.body1(), j.body2());
        let at = (*world.bodies[two].position() * j.data.local_frame2).translation;
        let give = |b: &RigidBody| {
            if !b.is_dynamic() {
                return 0.;
            }
            let m = b.mass_properties();
            let arm = (at - m.world_com).cross(line);
            1. / b.mass().max(1e-9) + arm.dot(m.effective_world_inv_inertia * arm)
        };
        let give = give(&world.bodies[one]) + give(&world.bodies[two]);
        if give > 0. {
            let push = line * ((-hit.restitution * hit.outward - speed) / give);
            for (h, push) in [(two, push), (one, -push)] {
                if world.bodies[h].is_dynamic() {
                    world.bodies[h].apply_impulse_at_point(push, at, true);
                }
            }
        }
    }
}

// Two bodies a joint keeps at a distance, before a frame's steps: the one that swings,
// and what it swings from, which may move too.
pub struct Swing {
    pub body: RigidBodyHandle,
    pub post: RigidBodyHandle,
    joint: ImpulseJointHandle,
    arm: Vector,
}
// How a joint lets its bodies turn about each other.
#[derive(PartialEq)]
enum Link {
    // A rope or rod: each body also turns by itself.
    Line,
    Ball,
    Hinge,
}
fn link(j: &GenericJoint) -> Option<Link> {
    let locks = j.locked_axes;
    if j.motor_axes != JointAxesMask::empty() {
        None
    } else if !locks.contains(JointAxesMask::LIN_AXES) {
        let line = j.coupled_axes.contains(JointAxesMask::LIN_AXES);
        line.then_some(Link::Line)
    } else if !locks.contains(JointAxesMask::ANG_Y) {
        Some(Link::Ball)
    } else {
        (!locks.contains(JointAxesMask::ANG_X)).then_some(Link::Hinge)
    }
}
// The line from the post to the body's center of mass, while the joint holds them.
fn arm(
    world: &PhysicsWorld,
    joint: ImpulseJointHandle,
) -> Option<(RigidBodyHandle, RigidBodyHandle, Vector)> {
    let j = world.impulse_joints.get(joint)?;
    let kind = link(&j.data)?;
    let (one, two) = (&world.bodies[j.body1()], &world.bodies[j.body2()]);
    if kind == Link::Line {
        // A slack rope lets go of its bodies.
        let (_, at, [_, hi], _) = reach(world, joint)?;
        if at < hi - 0.01 {
            return None;
        }
    }
    let (body, post, frame) = match (one.is_dynamic(), two.is_dynamic()) {
        (false, true) => (j.body2(), j.body1(), j.data.local_frame1),
        (true, false) => (j.body1(), j.body2(), j.data.local_frame2),
        (true, true) if kind == Link::Line => {
            let out = two.center_of_mass() - one.center_of_mass();
            return (out.length() > 1e-3).then_some((j.body2(), j.body1(), out));
        }
        _ => return None,
    };
    let from = *world.bodies[post].position() * frame;
    let mut out = world.bodies[body].center_of_mass() - from.translation;
    if kind == Link::Hinge {
        let axis = from.rotation * Vector::X;
        out -= axis * out.dot(axis);
    }
    (out.length() > 1e-3).then_some((body, post, out))
}
pub fn swinging(
    world: &PhysicsWorld,
    joints: impl Iterator<Item = ImpulseJointHandle>,
) -> Vec<Swing> {
    let mut held = std::collections::HashSet::new();
    joints
        .filter_map(|joint| {
            let (body, post, arm) = arm(world, joint)?;
            let still = world.bodies[body].is_sleeping()
                && (world.bodies[post].is_sleeping() || !world.bodies[post].is_dynamic());
            // A second anchor adds nothing to what the first one costs.
            let first = world.bodies[post].is_dynamic() || held.insert(body);
            (!still && first).then_some(Swing {
                body,
                post,
                joint,
                arm,
            })
        })
        .collect()
}
// Roblox steps such bodies once a frame: one moves in a straight line, is pulled back
// onto its circle, and keeps only the speed along the circle there. That is the
// cosine of the angle it went, of which shorter steps have cost a share already.
// Hinges take a quarter of the frame at a time and lose a quarter as much.
pub fn settle(world: &mut PhysicsWorld, swings: Vec<Swing>, pieces: u32) {
    for s in swings {
        let Some((.., now)) = arm(world, s.joint) else {
            continue;
        };
        let Some(kind) = (world.impulse_joints.get(s.joint)).and_then(|j| link(&j.data)) else {
            continue;
        };
        let share = if kind == Link::Hinge { 0.25 } else { 1. } - 1. / pieces as f32;
        let cosine = (now.dot(s.arm) / (now.length() * s.arm.length())).clamp(0.1, 1.);
        let kept = cosine.powf(share.max(0.));
        if world.bodies[s.post].is_dynamic() {
            // The pair loses speed about each other and keeps its momentum.
            let (a, b) = (&world.bodies[s.post], &world.bodies[s.body]);
            let (ma, mb) = (a.mass(), b.mass());
            let (va, vb) = (a.linvel(), b.linvel());
            let lost = (vb - va) * ((1. - kept) / (ma + mb).max(1e-9));
            world.bodies[s.body].set_linvel(vb - lost * ma, false);
            world.bodies[s.post].set_linvel(va + lost * mb, false);
            continue;
        }
        let b = &mut world.bodies[s.body];
        let (linear, spin) = (b.linvel(), b.angvel());
        if kind == Link::Line {
            b.set_linvel(linear * kept, false);
        } else if let Some(axis) = spin.try_normalize() {
            // The body turns with its arm, and its own turning costs it nothing.
            let give = axis.dot(b.mass_properties().effective_world_inv_inertia * axis);
            let own = if give > 0. { 1. / give } else { 0. };
            let orbit = b.mass() * now.length_squared();
            let kept = (orbit * kept + own) / (orbit + own).max(1e-9);
            b.set_linvel(linear * kept, false);
            b.set_angvel(spin * kept, false);
        }
    }
}
