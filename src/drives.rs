// How Studio's constraints move bodies, as measured there on 2026-12-22: servos and
// align constraints pull like critically damped springs, movers share one force limit
// among their axes, limits bounce by their Restitution, a hinge under load rubs, and a
// swinging body loses the speed that a step of a whole frame costs it. Where nothing
// drives a joint, it holds only as each step of its bodies begins.
use rapier3d::prelude::*;

pub const AXES: [JointAxis; 6] = [
    JointAxis::LinX,
    JointAxis::LinY,
    JointAxis::LinZ,
    JointAxis::AngX,
    JointAxis::AngY,
    JointAxis::AngZ,
];

const AXES3: [Vector; 3] = [Vector::X, Vector::Y, Vector::Z];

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
    // How fast a motor may change speed: a turning one speeds up at this rate whatever
    // it carries, and a sliding one pushes with at most the force that gives it to the
    // two bodies' mass.
    pub accel: Option<f32>,
    // Whether the first body is pushed back as hard as the second is pushed.
    pub react: bool,
    // Which way the second body faced when the frame began, and the joint's own point
    // on it.
    pub held: Option<(Rot3, Vector)>,
    // The speed a motor that speeds up slowly has got to.
    pub going: Option<f32>,
}

// One over a body's mass: nothing for one that does not move.
fn weight(b: &RigidBody) -> f32 {
    if b.is_dynamic() {
        1. / b.mass().max(1e-9)
    } else {
        0.
    }
}

// How readily a body gives way when Roblox closes a joint's gap: not by its mass, but by
// its mass to the power of 0.3.
fn yields(b: &RigidBody) -> f32 {
    if b.is_dynamic() {
        b.mass().max(1e-9).powf(-0.3)
    } else {
        0.
    }
}
// The same for a turn, by the shape of its inertia.
fn bends(b: &RigidBody, by: Vector) -> Vector {
    b.mass_properties().effective_world_inv_inertia * by * (b.mass() * yields(b))
}

// Leaves a joint's axis alone for this step.
fn idle(world: &mut PhysicsWorld, handle: ImpulseJointHandle, axis: JointAxis) {
    if let Some(j) = world.impulse_joints.get_mut(handle, true) {
        j.data.set_motor_max_force(axis, 0.);
    }
}

fn turn(from: &Pose, to: &Pose) -> Rot3 {
    let q = from.rotation.inverse() * to.rotation;
    if q.w < 0. { -q } else { q }
}

impl Drive {
    // Whether it moves a body as LinearVelocity and the align constraints do.
    pub fn moves(&self) -> bool {
        self.accel.is_none() && !self.react && self.aim != Aim::Creep
    }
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

    // Set the joint's motors for one step, or give the speed to reach for one that
    // pushes both bodies. `every` is how many such steps the bodies take as one: the
    // drive acts in the first of them for all, and `coasts` says it is a later one. `more`
    // is the speed that gravity and forces are about to give a body for all of them.
    pub fn steer(
        &mut self,
        world: &mut PhysicsWorld,
        handle: ImpulseJointHandle,
        dt: f32,
        every: u32,
        coasts: bool,
        more: impl Fn(RigidBodyHandle) -> Option<Vector>,
    ) -> Option<Vector> {
        if coasts {
            for axis in &AXES[self.first..self.first + self.count] {
                idle(world, handle, *axis);
            }
            return None;
        }
        let span = dt * every as f32;
        let gravity = world.gravity;
        let joint = world.impulse_joints.get(handle)?;
        let (one, two) = (&world.bodies[joint.body1()], &world.bodies[joint.body2()]);
        let frame1 = *one.position() * joint.data.local_frame1;
        let mut frame2 = *two.position() * joint.data.local_frame2;
        let linear = self.first < 3;
        let into = frame1.rotation.inverse();
        // An align mover pulls all frame long at the arm its attachment had from the
        // body's center of mass when the frame began.
        let mut local = None;
        if linear && matches!(self.aim, Aim::Spring(_)) && !self.react {
            let middle = two.center_of_mass();
            let point = joint.data.local_frame2.translation;
            let (was, point) = *self.held.get_or_insert((*two.rotation(), point));
            let own = two.position().inverse() * middle;
            let arm = was * (point - own);
            let turned = *two.rotation() * was.inverse();
            let turned = if turned.w < 0. { -turned } else { turned };
            let by = Vector::new(turned.x, turned.y, turned.z) * 2.;
            frame2.translation = middle + arm + by.cross(arm);
            local = Some((middle + arm, own + two.rotation().inverse() * arm));
        }
        let error = self.error(&frame1, &frame2);
        let (now, free) = if linear {
            // The velocity the bodies would have with no help from the drive.
            let push = |b: &RigidBody, h: RigidBodyHandle| {
                if let Some(more) = more(h) {
                    more
                } else if b.is_dynamic() {
                    (gravity * b.gravity_scale() + b.user_force() / b.mass().max(1e-9)) * dt
                } else {
                    Vector::ZERO
                }
            };
            let at = local.map_or(frame2.translation, |l| l.0);
            // One that pushes both bodies does so at each one's own attachment.
            let from = if self.react { frame1.translation } else { at };
            let now = two.velocity_at_point(at) - one.velocity_at_point(from);
            let gains = push(two, joint.body2()) - push(one, joint.body1());
            (into * now, into * (now + gains))
        } else {
            let now = into * (two.angvel() - one.angvel());
            (now, now)
        };
        let mut pulled = None;
        let mut want = match self.aim {
            Aim::Velocity => {
                let mut want = Vector::from_array(self.target);
                if let Some(a) = self.accel
                    && !linear
                {
                    // It goes on from the speed it was to have, unless its load kept it
                    // well away from that.
                    let most = a * span;
                    let i = self.first % 3;
                    let was = self.going.unwrap_or(now[i]).clamp(now[i] - 1., now[i] + 1.);
                    want[i] = was + (want[i] - was).clamp(-most, most);
                    self.going = Some(want[i]);
                }
                want
            }
            Aim::Spring(rate) => {
                // Only the speed toward the target counts. What goes across it is gone at
                // once, and so is what goes away from it, but for a turn. The last of the
                // way is closed in one step. With a force limit for each axis, every axis
                // is a spring of its own.
                let mut error = error;
                let mut now = now;
                for i in 0..3 {
                    if i < self.first % 3 || i >= self.first % 3 + self.count {
                        (error[i], now[i]) = (0., 0.);
                    }
                }
                let left = error.length();
                if linear && self.total.is_none() {
                    // A long step moves as four short ones would.
                    for _ in 0..every {
                        now += dt * (rate * rate * error - 2. * rate * now);
                        error -= now * dt;
                    }
                    now
                } else if left < if linear { LANDED } else { TURNED } {
                    error * if linear { 1. / span } else { 0. }
                } else {
                    let way = error / left;
                    pulled = Some(way);
                    let (mut speed, mut left) = (now.dot(way), left);
                    for _ in 0..every {
                        speed += dt * (rate * rate * left - 2. * rate * speed);
                        left -= speed * dt;
                    }
                    way * if linear { speed.max(0.) } else { speed }
                }
            }
            Aim::Creep => {
                let mut goal = Vector::from_array(self.target);
                if self.react {
                    goal = *one.position() * goal;
                }
                let to = goal - frame2.translation;
                let step = to.clamp_length_max(self.cap * span);
                let place = frame2.translation + step;
                let local = one.position().inverse() * Pose::from_parts(place, frame1.rotation);
                if let Some(j) = world.impulse_joints.get_mut(handle, true) {
                    j.data.set_local_frame1(local);
                }
                return None;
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
        if self.react {
            return Some(want);
        }
        let mut need = want - free;
        for i in 0..3 {
            if i < base || i >= base + self.count {
                need[i] = 0.;
            }
        }
        let size = need.length().max(1e-9);
        let haul = match self.accel {
            Some(a) if linear => a / (weight(one) + weight(two)).max(1e-9),
            _ => f32::MAX,
        };
        // Firm against the heaviest.
        let heft = |b: &RigidBody| {
            if !b.is_dynamic() {
                0.
            } else if linear {
                b.mass()
            } else {
                (b.mass_properties().local_mprops.principal_inertia()).max_element()
            }
        };
        let stiff = (1e5 * heft(one).max(heft(two))).max(1e9);
        let whole = linear && !one.is_dynamic();
        let bodies = [joint.body1(), joint.body2()];
        let at = [
            frame1.translation,
            local.map_or(frame2.translation, |l| l.0),
        ];
        // An align mover pulls at most as hard as it may along the way, and as hard again
        // across it, as Studio showed on 2026-12-25.
        let mut most = self.max;
        let mut total = self.total;
        // The push that gives a body off its center of mass its speed at that point.
        let mut shove = None;
        if whole && self.count == 3 && two.is_dynamic() {
            let arm = at[1] - two.center_of_mass();
            let turns = two.mass_properties().effective_world_inv_inertia;
            let gives = |push: Vector| push * weight(two) + (turns * arm.cross(push)).cross(arm);
            let gives = Mat3::from_cols(gives(Vector::X), gives(Vector::Y), gives(Vector::Z));
            let push = gives.inverse() * (frame1.rotation * need);
            if push.is_finite() {
                shove = Some(into * push / span);
            }
        }
        if let (true, Some(limit), Some(way), false) = (linear, self.total, pulled, self.react) {
            let mass = 1. / (weight(one) + weight(two)).max(1e-9);
            let force = shove.unwrap_or(need * (mass / span));
            let along = way * force.dot(way);
            let held = along.clamp_length_max(limit) + (force - along).clamp_length_max(limit);
            if (held - force).length() > 1e-3 * force.length() {
                shove = shove.map(|_| held);
                for i in base..base + self.count {
                    want[i] = free[i] + held[i] * span / mass;
                    most[i - base] = held[i].abs() * 1.02;
                }
                total = None;
            } else {
                shove = None;
            }
        } else {
            shove = None;
        }
        // A pull that its limit holds back is all that the body gets.
        if let Some(force) = shove {
            let push = frame1.rotation * force * span;
            for i in 0..self.count {
                idle(world, handle, AXES[self.first + i]);
            }
            if let Some(b) = world.bodies.get_mut(bodies[1]) {
                b.apply_impulse_at_point(push, at[1], true);
            }
            return None;
        }
        let mut motors = vec![];
        for i in 0..self.count {
            let k = base + i;
            let axis = AXES[self.first + i];
            // One limit for every axis is spent along the change it has to make.
            let max = match total {
                Some(total) if self.count > 1 => {
                    most[i].min(total * (need[k].abs() / size).max(1e-4))
                }
                Some(total) => most[i].min(total),
                None => most[i],
            }
            .min(haul)
                * every as f32;
            // A push against the world acts as the step begins, so that the whole step goes
            // at the speed it gives. The solver has what is left of the force.
            let mut left = max;
            if whole {
                let row = Row {
                    bodies,
                    at,
                    push: frame1.rotation * AXES3[k],
                    twist: [Vector::ZERO; 2],
                };
                let (speed, give) = row.measure(world);
                if give > 0. {
                    let size = (want[k] - speed - (free[k] - now[k])) / give;
                    let size = size.clamp(-max * dt, max * dt);
                    row.apply(world, size);
                    left -= size.abs() / dt;
                }
            }
            motors.push((axis, k, left.max(0.)));
        }
        let j = world.impulse_joints.get_mut(handle, true)?;
        if let Some((_, at)) = local {
            j.data.local_frame2.translation = at;
        }
        for (axis, k, max) in motors {
            j.data.set_motor_model(axis, MotorModel::ForceBased);
            j.data.set_motor(axis, 0., want[k], 0., stiff);
            j.data.set_motor_max_force(axis, max.clamp(0., 3e38));
        }
        None
    }

    // Push both bodies to the speed `want` at their own attachments.
    pub fn push(
        &self,
        world: &mut PhysicsWorld,
        handle: ImpulseJointHandle,
        want: Vector,
        dt: f32,
    ) {
        let Some(j) = world.impulse_joints.get(handle) else {
            return;
        };
        let bodies = [j.body1(), j.body2()];
        let frames = [
            *world.bodies[bodies[0]].position() * j.data.local_frame1,
            *world.bodies[bodies[1]].position() * j.data.local_frame2,
        ];
        let rows: Vec<_> = (0..self.count)
            .map(|i| {
                let k = self.first % 3 + i;
                let axis = frames[0].rotation
                    * Vector::from_array(std::array::from_fn(|n| if n == k { 1. } else { 0. }));
                let linear = self.first < 3;
                let row = Row {
                    bodies,
                    at: [frames[0].translation, frames[1].translation],
                    push: if linear { axis } else { Vector::ZERO },
                    twist: if linear {
                        [Vector::ZERO; 2]
                    } else {
                        [-axis, axis]
                    },
                };
                let (speed, give) = row.measure(world);
                let most = self.max[i] * dt;
                let size = if give > 0. {
                    (want[k] - speed) / give
                } else {
                    0.
                };
                (row, size.clamp(-most, most))
            })
            .collect();
        let size = rows.iter().map(|r| r.1 * r.1).sum::<f32>().sqrt();
        let share = match self.total {
            Some(total) if size > total * dt => total * dt / size,
            _ => 1.,
        };
        for (row, size) in rows {
            row.apply(world, size * share);
        }
    }
}

// Put two bodies whose joint is far apart back together, as each of them yields, without
// giving them any speed: at once where a limit is overrun, and where a point or a rod is
// held by at most `STRIDE` a step, 72 studs a second. A joint that others keep apart gives
// up after a while.
const STRIDE: f32 = 0.3;
const FAR: f32 = 0.25;
// Returns whether it did for a limit, which may then bounce, and the joint's own point on
// its first body when they have further to go: until `rejoin` puts that back once the
// step is solved, the joint takes the bodies as they are.
pub fn snap(
    world: &mut PhysicsWorld,
    handle: ImpulseJointHandle,
    least: f32,
    tries: &mut u8,
) -> (bool, Option<Vector>) {
    let none = (false, None);
    let Some(j) = world
        .impulse_joints
        .get(handle)
        .filter(|j| j.data.is_enabled())
    else {
        return none;
    };
    let bodies = [j.body1(), j.body2()];
    let (one, two) = (&world.bodies[bodies[0]], &world.bodies[bodies[1]]);
    let frame1 = *one.position() * j.data.local_frame1;
    let frame2 = *two.position() * j.data.local_frame2;
    let gap = frame2.translation - frame1.translation;
    let mut limited = false;
    let mut off = Vector::ZERO;
    for (axis, bit) in [
        (Vector::X, JointAxesMask::LIN_X),
        (Vector::Y, JointAxesMask::LIN_Y),
        (Vector::Z, JointAxesMask::LIN_Z),
    ] {
        if j.data.locked_axes.contains(bit) {
            let line = frame1.rotation * axis;
            off += line * gap.dot(line);
        }
    }
    let mut rest = off;
    off = off.clamp_length_max(STRIDE);
    rest -= off;
    if let Some((line, at, [lo, hi], _)) = reach(world, handle) {
        let lo = if least > 0. { lo.max(least) } else { lo };
        let over = at - at.clamp(lo, hi.max(lo));
        limited = over != 0.;
        let now = if lo == hi {
            over.clamp(-STRIDE, STRIDE)
        } else {
            over
        };
        off += line * now;
        rest += line * (over - now);
    }
    if off.length() < FAR && *tries == 0 || !off.is_finite() {
        return none;
    } else if off.length() < 1e-3 {
        *tries = 0;
        return none;
    } else if *tries == u8::MAX {
        return none;
    }
    *tries += 1;
    let shares = [yields(one), -yields(two)];
    let all = shares[0] - shares[1];
    if all <= 0. {
        return none;
    }
    for (h, share) in bodies.into_iter().zip(shares) {
        if share != 0. {
            let b = &mut world.bodies[h];
            b.set_translation(b.translation() + off * (share / all), true);
        }
    }
    if rest.length() < 1e-4 {
        return (limited, None);
    }
    let into = world.bodies[bodies[0]].rotation().inverse();
    let Some(j) = world.impulse_joints.get_mut(handle, false) else {
        return none;
    };
    let real = j.data.local_frame1.translation;
    j.data.local_frame1.translation += into * rest;
    (limited, Some(real))
}
pub fn rejoin(world: &mut PhysicsWorld, handle: ImpulseJointHandle, real: Vector) {
    if let Some(j) = world.impulse_joints.get_mut(handle, false) {
        j.data.local_frame1.translation = real;
    }
}
// How two bodies pinned together at `at` turn when each gets the same twist about `axis`,
// the first one's to be taken the other way round.
// Studio's turn as if they weighed a twentieth of what they do (fitted to four universal
// joints with their attachments 0.6 to 3.1 studs from the middle).
const LIGHT: f32 = 20.;
fn twist(bodies: [&RigidBody; 2], at: Vector, axis: Vector) -> [Vector; 2] {
    let units = [Vector::X, Vector::Y, Vector::Z];
    let arms = bodies.map(|b| at - b.center_of_mass());
    let turned = |i: usize, by: Vector| {
        if bodies[i].is_dynamic() {
            bends(bodies[i], by)
        } else {
            Vector::ZERO
        }
    };
    // How far the ends come apart for a push on them, and for the twist.
    let slack = |push: Vector| {
        (0..2).fold(Vector::ZERO, |sum, i| {
            let moved = push * yields(bodies[i]) * LIGHT;
            sum + moved + turned(i, arms[i].cross(push)).cross(arms[i])
        })
    };
    let [x, y, z] = units.map(slack);
    let apart = turned(1, axis).cross(arms[1]) + turned(0, axis).cross(arms[0]);
    let all = x.dot(y.cross(z));
    let push = if all.abs() > 1e-20 {
        -Vector::new(
            apart.dot(y.cross(z)),
            x.dot(apart.cross(z)),
            x.dot(y.cross(apart)),
        ) / all
    } else {
        Vector::ZERO
    };
    [0, 1].map(|i| turned(i, axis + arms[i].cross(push)))
}
// Turn two bodies whose joint holds them at another angle into place, each in the
// measure of how easily it turns, without giving them any spin: 3 degrees a step, or at
// once where they are past a limit. When they have further to go it returns a frame's
// turn on its body and whether it is the second's, for `settle_frame` once the step is
// solved: meanwhile the joint takes the bodies as they are, so that it does not add
// speed to close the rest. A hinge's bodies spin on about the second's axis.
// A universal joint's bodies turn as a twist about its axis would turn them with their
// ends held together, and their spin turns with them.
const LEAN: f32 = std::f32::consts::PI / 60.;
pub fn level(
    world: &mut PhysicsWorld,
    handle: ImpulseJointHandle,
    square: Option<Vector>,
    tries: &mut u8,
) -> Option<(bool, Rot3)> {
    let j = world
        .impulse_joints
        .get(handle)
        .filter(|j| j.data.is_enabled())?;
    let bodies = [j.body1(), j.body2()];
    let locks = j.data.locked_axes;
    let frame1 = *world.bodies[bodies[0]].position() * j.data.local_frame1;
    let frame2 = *world.bodies[bodies[1]].position() * j.data.local_frame2;
    let across = JointAxesMask::ANG_Y | JointAxesMask::ANG_Z;
    // The axis and angle the second body turns by, and how much of it now.
    let (axis, left, most) = if let Some(y) = square {
        let (y0, y1) = (frame1.rotation * Vector::Y, frame2.rotation * y);
        let cross = y0.cross(y1);
        let angle = cross.length().atan2(y0.dot(y1));
        let axis = cross
            .try_normalize()
            .filter(|_| cross.length() > 1e-4)
            .unwrap_or_else(|| beside(y0));
        (axis, std::f32::consts::FRAC_PI_2 - angle, LEAN)
    } else if locks.contains(JointAxesMask::ANG_AXES) {
        let q = frame1.rotation * frame2.rotation.inverse();
        let q = if q.w < 0. { -q } else { q };
        let v = Vector::new(q.x, q.y, q.z);
        let angle = 2. * v.length().atan2(q.w);
        (v.try_normalize()?, angle, LEAN)
    } else if locks.contains(across) {
        let (x0, x1) = (frame1.rotation * Vector::X, frame2.rotation * Vector::X);
        let cross = x1.cross(x0);
        let angle = cross.length().atan2(x1.dot(x0));
        let axis = cross.try_normalize().unwrap_or_else(|| beside(x0));
        (axis, angle, LEAN)
    } else {
        (Vector::X, 0., LEAN)
    };
    let (axis, left, most) = match bent(world, handle) {
        Some((axis, at, [lo, hi], _)) if left.abs() < 1e-3 && (at < lo || at > hi) => {
            (axis, at.clamp(lo, hi) - at, f32::MAX)
        }
        _ => (axis, left, most),
    };
    if !left.is_finite() || left.abs() < 0.05 && *tries == 0 || *tries > 120 {
        return None;
    } else if left.abs() < 1e-4 {
        *tries = 0;
        return None;
    }
    *tries += 1;
    let now = left.clamp(-most, most);
    let turns = if square.is_some() {
        twist(bodies.map(|h| &world.bodies[h]), frame2.translation, axis)
    } else {
        bodies.map(|h| {
            let b = &world.bodies[h];
            if b.is_dynamic() {
                axis * axis.dot(bends(b, axis))
            } else {
                Vector::ZERO
            }
        })
    };
    let turns = [-turns[0], turns[1]];
    let all = axis.dot(turns[1] - turns[0]);
    if all <= 0. {
        return None;
    }
    for (h, turn) in bodies.into_iter().zip(turns) {
        if turn != Vector::ZERO {
            let b = &mut world.bodies[h];
            let q = Rot3::from_scaled_axis(turn * (now / all));
            if square.is_some() {
                b.set_angvel(q * b.angvel(), true);
            }
            let middle = b.center_of_mass();
            let place = Pose::from_parts(
                middle + q * (b.translation() - middle),
                (q * *b.rotation()).normalize(),
            );
            b.set_position(place, true);
        }
    }
    // The bodies turned about their middles: bring the joint's ends back together.
    let j = &world.impulse_joints.get(handle)?.data;
    let (one, two) = (&world.bodies[bodies[0]], &world.bodies[bodies[1]]);
    let was = frame2.translation - frame1.translation;
    let gap = (*two.position() * j.local_frame2).translation
        - (*one.position() * j.local_frame1).translation
        - was;
    let mut off = Vector::ZERO;
    for (line, bit) in [
        (Vector::X, JointAxesMask::LIN_X),
        (Vector::Y, JointAxesMask::LIN_Y),
        (Vector::Z, JointAxesMask::LIN_Z),
    ] {
        if locks.contains(bit) {
            let line = frame1.rotation * line;
            off += line * gap.dot(line);
        }
    }
    let ease = [one, two].map(yields);
    for (h, share) in [(bodies[0], ease[0]), (bodies[1], -ease[1])] {
        if share != 0. {
            let b = &mut world.bodies[h];
            b.set_translation(b.translation() + off * (share / (ease[0] + ease[1])), true);
        }
    }
    let rest = left - now;
    if rest.abs() < 1e-4 || square.is_some() || most != LEAN {
        return None;
    }
    let second = locks.contains(JointAxesMask::ANG_AXES);
    let body = *world.bodies[bodies[usize::from(second)]].rotation();
    let j = world.impulse_joints.get_mut(handle, false)?;
    let frame = if second {
        &mut j.data.local_frame2
    } else {
        &mut j.data.local_frame1
    };
    let real = frame.rotation;
    let turn = Rot3::from_axis_angle(axis, if second { rest } else { -rest });
    frame.rotation = (body.inverse() * turn * body * real).normalize();
    Some((second, real))
}
pub fn settle_frame(
    world: &mut PhysicsWorld,
    handle: ImpulseJointHandle,
    (second, real): (bool, Rot3),
) {
    if let Some(j) = world.impulse_joints.get_mut(handle, false) {
        if second {
            j.data.local_frame2.rotation = real;
        } else {
            j.data.local_frame1.rotation = real;
        }
    }
}
// The axis Studio turns a body about when any at right angles to `line` would do.
fn beside(line: Vector) -> Vector {
    let [x, y, z] = line.to_array();
    let largest = x.abs() >= y.abs() && x.abs() >= z.abs();
    if largest {
        Vector::new(-y, x, 0.)
    } else {
        Vector::new(0., z, -y)
    }
    .normalize()
}
// A joint whose limit is about to stop its bodies: how fast they close in on it.
pub struct Hit {
    joint: ImpulseJointHandle,
    restitution: f32,
    // Away from the limit's far side.
    outward: f32,
    // Whether it turns or slides.
    turning: bool,
}
// The axis a joint's limited turn goes about, the angle, its limits and the speed.
fn bent(world: &PhysicsWorld, handle: ImpulseJointHandle) -> Option<(Vector, f32, [f32; 2], f32)> {
    let j = world.impulse_joints.get(handle)?;
    let (one, two) = (&world.bodies[j.body1()], &world.bodies[j.body2()]);
    let frame1 = *one.position() * j.data.local_frame1;
    let frame2 = *two.position() * j.data.local_frame2;
    let spin = two.angvel() - one.angvel();
    if let Some(l) = j.data.limits(JointAxis::AngY) {
        let (x0, x1) = (frame1.rotation * Vector::X, frame2.rotation * Vector::X);
        let across = x0.cross(x1);
        let axis = across.try_normalize()?;
        let angle = across.length().atan2(x0.dot(x1));
        return Some((axis, angle, [f32::MIN, l.max], spin.dot(axis)));
    }
    let l = j.data.limits(JointAxis::AngX)?;
    let q = turn(&frame1, &frame2);
    let axis = frame1.rotation * Vector::X;
    Some((axis, 2. * q.x.atan2(q.w), [l.min, l.max], spin.dot(axis)))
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
// How far past its own ends what limits a joint starts, in studs and radians.
const GIVE: [f32; 2] = [0.05, 0.0152];
// A limit in a long step of `dt`, as Roblox takes it: it holds only what is past it as the
// step begins, and lets that go no farther. That bounces with the share `restitution` of its speed, whatever pulls on it
// meanwhile, and seven tenths of how far it went are taken back. `None` for a joint that
// has no such limit; else what bounces, if anything does. The caller puts the joint's
// limits back afterwards.
pub fn catch(
    world: &mut PhysicsWorld,
    joint: ImpulseJointHandle,
    restitution: f32,
) -> Option<Option<Hit>> {
    let (turning, (line, at, [lo, hi], speed)) = match reach(world, joint) {
        Some(line) => (false, line),
        None => {
            let cone = (world.impulse_joints.get(joint)?.data).limits(JointAxis::AngY);
            (true, cone.and_then(|_| bent(world, joint))?)
        }
    };
    if lo == hi {
        // A rod is as long as it is again as each long step begins.
        if !turning && (at - lo).abs() < STRIDE {
            shift(world, joint, line * (at - lo));
        }
        return None;
    }
    let give = GIVE[usize::from(turning)];
    let over = if at > hi - give {
        at - (hi - give)
    } else {
        (at - (lo + give)).min(0.)
    };
    let axes = if turning {
        JointAxesMask::ANG_Y | JointAxesMask::ANG_Z
    } else {
        JointAxesMask::LIN_X
    };
    let j = world.impulse_joints.get_mut(joint, false)?;
    if over == 0. {
        j.data.limit_axes.remove(axes);
        return Some(None);
    }
    j.data.limit_axes.insert(axes);
    let stay = at - over.signum() * (0.7 * (over.abs() - give)).max(0.);
    let row = usize::from(turning) * 4;
    if over > 0. {
        j.data.limits[row].max = stay;
    } else {
        j.data.limits[row].min = stay;
    }
    if !turning && over.abs() > give {
        shift(world, joint, line * (at - stay));
    }
    if speed * over <= 0. || speed.abs() < 0.5 || restitution == 0. {
        return Some(None);
    }
    Some(Some(Hit {
        joint,
        restitution,
        outward: speed,
        turning,
    }))
}
// Brings a joint's second body nearer to its first by `back`, the lighter one more.
fn shift(world: &mut PhysicsWorld, joint: ImpulseJointHandle, back: Vector) {
    let Some(j) = world.impulse_joints.get(joint) else {
        return;
    };
    let bodies = [j.body1(), j.body2()];
    let shares = bodies.map(|h| yields(&world.bodies[h]));
    for (h, share) in bodies.into_iter().zip([shares[0], -shares[1]]) {
        if share != 0. {
            let b = &mut world.bodies[h];
            b.set_translation(
                b.translation() + back * (share / (shares[0] + shares[1])),
                true,
            );
        }
    }
}
// How badly conditioned what a joint holds is: how much more easily its two bodies give
// way to it in one direction than in another, as far away from a joint they turn easily.
pub fn strain(world: &PhysicsWorld, joint: ImpulseJointHandle) -> f32 {
    let Some(j) = world.impulse_joints.get(joint) else {
        return 1.;
    };
    let ends = [
        (j.body1(), j.data.local_frame1),
        (j.body2(), j.data.local_frame2),
    ];
    let axes = (*world.bodies[ends[0].0].position() * ends[0].1).rotation;
    let units = [Vector::X, Vector::Y, Vector::Z].map(|v| axes * v);
    let held: Vec<_> = (0..6)
        .filter(|i| j.data.locked_axes.bits() & (1 << i) != 0)
        .collect();
    if held.len() < 2 {
        return 1.;
    }
    let mut all = [[0f64; 6]; 6];
    for (h, frame) in ends {
        let b = &world.bodies[h];
        if !b.is_dynamic() {
            continue;
        }
        let m = b.mass_properties();
        let arm = (*b.position() * frame).translation - m.world_com;
        let rows = held.iter().map(|i| {
            let unit = units[i % 3];
            if *i < 3 {
                (unit, arm.cross(unit))
            } else {
                (Vector::ZERO, unit)
            }
        });
        let rows: Vec<_> = rows.collect();
        for (r, (push, turn)) in rows.iter().enumerate() {
            let gives = m.effective_world_inv_inertia * *turn;
            for (c, (p, t)) in rows.iter().enumerate() {
                all[r][c] += f64::from(push.dot(*p) * weight(b) + gives.dot(*t));
            }
        }
    }
    let (least, most) = spread(all, held.len());
    if least > 0. {
        (most / least) as f32
    } else {
        f32::MAX
    }
}
// The least and greatest eigenvalue of a symmetric matrix, by Jacobi's rotations.
fn spread(mut a: [[f64; 6]; 6], n: usize) -> (f64, f64) {
    for _ in 0..12 {
        let mut off = 0.;
        for p in 0..n {
            for q in p + 1..n {
                off += a[p][q] * a[p][q];
                if a[p][q].abs() < 1e-14 {
                    continue;
                }
                let half = (a[q][q] - a[p][p]) / (2. * a[p][q]);
                let t = half.signum() / (half.abs() + (half * half + 1.).sqrt());
                let c = 1. / (t * t + 1.).sqrt();
                let s = t * c;
                for row in a.iter_mut().take(n) {
                    let (x, y) = (row[p], row[q]);
                    (row[p], row[q]) = (c * x - s * y, s * x + c * y);
                }
                for k in 0..n {
                    let (x, y) = (a[p][k], a[q][k]);
                    (a[p][k], a[q][k]) = (c * x - s * y, s * x + c * y);
                }
            }
        }
        if off < 1e-12 {
            break;
        }
    }
    (0..n).fold((f64::MAX, f64::MIN), |(l, h), i| {
        (l.min(a[i][i]), h.max(a[i][i]))
    })
}
pub fn closing(
    world: &PhysicsWorld,
    bouncy: impl Iterator<Item = (ImpulseJointHandle, f32)>,
    snapped: &[ImpulseJointHandle],
    dt: f32,
) -> Vec<Hit> {
    bouncy
        .filter_map(|(joint, restitution)| {
            let (turning, (_, at, [lo, hi], speed)) = match reach(world, joint) {
                Some(line) => (false, line),
                None => (true, bent(world, joint)?),
            };
            let next = at + speed * dt;
            let meets = (speed > 0.5 && (at < hi || snapped.contains(&joint)) && next >= hi)
                || (speed < -0.5 && at > lo && next <= lo);
            meets.then_some(Hit {
                joint,
                restitution,
                outward: speed,
                turning,
            })
        })
        .collect()
}
// Bring the speed two jointed bodies turn at about an axis to `want`: one that hangs
// from what does not move turns about the joint, and two loose ones against each other.
fn whirl(world: &mut PhysicsWorld, handle: ImpulseJointHandle, axis: Vector, want: f32) {
    let Some(j) = world.impulse_joints.get(handle) else {
        return;
    };
    let bodies = [j.body1(), j.body2()];
    let loose = bodies.map(|h| world.bodies[h].is_dynamic());
    if loose == [true, true] {
        let row = Row {
            bodies,
            at: [Vector::ZERO; 2],
            push: Vector::ZERO,
            twist: [-axis, axis],
        };
        row.solve(world, want);
        return;
    }
    let held = j.data.locked_axes.contains(JointAxesMask::LIN_AXES);
    let pivot = (*world.bodies[bodies[0]].position() * j.data.local_frame1).translation;
    let speed = (world.bodies[bodies[1]].angvel() - world.bodies[bodies[0]].angvel()).dot(axis);
    let end = usize::from(loose[1]);
    let spin = axis * if end == 1 { want - speed } else { speed - want };
    let b = &mut world.bodies[bodies[end]];
    if b.is_dynamic() {
        b.set_angvel(b.angvel() + spin, true);
        if held {
            let arm = b.center_of_mass() - pivot;
            b.set_linvel(b.linvel() + spin.cross(arm), true);
        }
    }
}
// How near its target an align mover closes the rest at once, and how small an angle it
// takes for none.
const LANDED: f32 = 0.008;
const TURNED: f32 = 1e-3;
// A hinge or cylinder rubs as it turns, by this share of the moment that bends it: what
// keeps its bodies from turning about any other axis. A motor has that to overcome.
const RUB: f32 = 0.02;
pub fn rub(world: &mut PhysicsWorld, handle: ImpulseJointHandle) {
    let Some(j) = world.impulse_joints.get(handle) else {
        return;
    };
    let locks = j.data.locked_axes;
    if !locks.contains(JointAxesMask::ANG_Y | JointAxesMask::ANG_Z)
        || locks.contains(JointAxesMask::ANG_X)
    {
        return;
    }
    let handles = [j.body1(), j.body2()];
    let bodies = handles.map(|h| &world.bodies[h]);
    let axis = *bodies[0].rotation() * (j.data.local_frame1.rotation * Vector::X);
    // The force that holds a body at the joint bends it where its middle lies along the
    // axis from there, or across it. Rapier's own angular impulses are not that moment:
    // it solves the rows in another basis.
    let end = usize::from(bodies[1].is_dynamic());
    let middle = bodies[end].center_of_mass();
    let mut twist = Vector::ZERO;
    for (_, j) in (world.impulse_joints).joints_between(handles[0], handles[1]) {
        let frame = *world.bodies[j.body1()].position() * j.data.local_frame1;
        let limits = j.data.limits;
        let force = Vector::from_array(std::array::from_fn(|i| j.impulses[i] + limits[i].impulse));
        let at = *world.bodies[j.body2()].position() * j.data.local_frame2;
        twist += (at.translation - middle).cross(frame.rotation * force);
    }
    let bend = (twist - axis * twist.dot(axis)).length()
        * world.integration_parameters.num_solver_iterations as f32;
    let speed = (bodies[1].angvel() - bodies[0].angvel()).dot(axis);
    if bend <= 0. || speed == 0. {
        return;
    }
    let pivot = (*bodies[0].position() * j.data.local_frame1).translation;
    let ends = bodies.map(|b| {
        let ease = axis.dot(b.mass_properties().effective_world_inv_inertia * axis);
        (b.is_dynamic() && ease > 0.).then(|| {
            let out = b.center_of_mass() - pivot;
            (
                ease,
                b.mass() * (out - axis * out.dot(axis)).length_squared(),
            )
        })
    });
    let give = match ends {
        [Some((one, _)), Some((two, _))] => one + two,
        [Some((ease, orbit)), None] | [None, Some((ease, orbit))] => 1. / (1. / ease + orbit),
        _ => return,
    };
    let lost = (RUB * bend * give).min(speed.abs());
    whirl(world, handle, axis, speed - lost * speed.signum());
}
pub fn rebound(world: &mut PhysicsWorld, hits: Vec<Hit>) {
    for hit in hits {
        if hit.turning {
            if let Some((axis, ..)) = bent(world, hit.joint) {
                whirl(world, hit.joint, axis, -hit.restitution * hit.outward);
            }
            continue;
        }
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

// A rope's winch. Its reel winds toward the target by itself, as a critically damped
// spring of this rate started anew each step, at most at its speed, and pays out four
// times as fast. What hangs from it comes along while the rope is taut, or faster where
// that spring lifts it, with at most the winch's force: a load too heavy for it takes
// the rope along.
#[derive(Clone)]
pub struct Winch {
    pub reel: f32,
    pub target: f32,
    pub speed: f32,
    pub rate: f32,
    pub max: f32,
    hauling: bool,
}
impl Winch {
    pub fn new(reel: f32) -> Self {
        Winch {
            reel,
            target: 0.,
            speed: 0.,
            rate: 0.,
            max: 0.,
            hauling: false,
        }
    }
    pub fn wind(&mut self, world: &mut PhysicsWorld, handle: ImpulseJointHandle, dt: f32) {
        let Some(j) = world.impulse_joints.get(handle) else {
            return;
        };
        let (one, two) = (&world.bodies[j.body1()], &world.bodies[j.body2()]);
        let a = (*one.position() * j.data.local_frame1).translation;
        let b = (*two.position() * j.data.local_frame2).translation;
        let gap = b - a;
        let long = gap.length();
        let line = gap.try_normalize().unwrap_or(Vector::ZERO);
        let inward = (one.velocity_at_point(a) - two.velocity_at_point(b)).dot(line);
        let drop = |b: &RigidBody| {
            if b.is_dynamic() {
                world.gravity
            } else {
                Vector::ZERO
            }
        };
        let falls = (drop(one) - drop(two)).dot(line) * dt;
        let w = self.rate * dt;
        let pull = |x: f32, v: f32| (v + w * self.rate * x) / (1. + 2. * w + w * w);
        let left = self.reel - self.target;
        let taut = long >= self.reel - 1e-3;
        let want = if left < 0. {
            let out = (-4. * pull(left, 0.)).min(self.speed).min(-left / dt);
            self.reel += out * dt;
            taut.then_some((long - self.reel) / dt)
        } else {
            let wound = pull(left, 0.).min(self.speed);
            self.reel -= wound * dt;
            let sprung = pull(long - self.target, inward + falls);
            let on = taut || self.hauling;
            self.hauling = on && sprung < self.speed && sprung > inward.max(wound);
            // It holds the load at the reel's length against gravity.
            let hold = wound + 40. * (long - self.reel).max(0.);
            on.then_some(sprung.max(hold).min(self.speed))
        };
        let Some(j) = world.impulse_joints.get_mut(handle, true) else {
            return;
        };
        // A rope does not push.
        let want = want.filter(|w| *w + 1e-3 >= inward);
        j.data
            .set_motor_model(JointAxis::LinX, MotorModel::ForceBased);
        j.data
            .set_motor(JointAxis::LinX, 0., -want.unwrap_or(0.), 0., 1e9);
        let max = if want.is_some() { self.max } else { 0. };
        j.data
            .set_motor_max_force(JointAxis::LinX, max.clamp(0., 3e38));
    }
}

// Something that turns two bodies against each other and pushes them apart: per unit,
// `push` on the second at its attachment, the reverse on the first, and `twist` on
// each.
struct Row {
    bodies: [RigidBodyHandle; 2],
    at: [Vector; 2],
    push: Vector,
    twist: [Vector; 2],
}
impl Row {
    fn each(&self) -> [(RigidBodyHandle, Vector, Vector, Vector); 2] {
        [
            (self.bodies[0], self.at[0], -self.push, self.twist[0]),
            (self.bodies[1], self.at[1], self.push, self.twist[1]),
        ]
    }
    // Its speed, and how much a unit of it changes that.
    fn measure(&self, world: &PhysicsWorld) -> (f32, f32) {
        let (mut speed, mut give) = (0., 0.);
        for (h, at, push, twist) in self.each() {
            let b = &world.bodies[h];
            speed += push.dot(b.velocity_at_point(at)) + twist.dot(b.angvel());
            if b.is_dynamic() {
                let m = b.mass_properties();
                let turn = (at - m.world_com).cross(push) + twist;
                give += push.length_squared() / b.mass().max(1e-9)
                    + turn.dot(m.effective_world_inv_inertia * turn);
            }
        }
        (speed, give)
    }
    // Bring its speed to `want`.
    fn solve(&self, world: &mut PhysicsWorld, want: f32) {
        let (speed, give) = self.measure(world);
        if give > 0. {
            self.apply(world, (want - speed) / give);
        }
    }
    fn apply(&self, world: &mut PhysicsWorld, size: f32) {
        for (h, at, push, twist) in self.each() {
            let b = &mut world.bodies[h];
            if b.is_dynamic() {
                b.apply_impulse_at_point(push * size, at, true);
                b.apply_torque_impulse(twist * size, true);
            }
        }
    }
}
// Limits Rapier's joints lack.
#[derive(Clone, Copy)]
pub enum Bend {
    // The most angle between each attachment's X axis and the rod to the other.
    Rod([f32; 2]),
    // The least length of a spring.
    Least(f32),
    // The first frame's Y axis and this one of the second stay at right angles.
    Square(Vector),
}
// A spring under a tenth of a stud long has no direction to push in, and rests. Studio's
// did at 0.07 studs and pushed at 0.1.
pub fn rest(world: &mut PhysicsWorld, handle: ImpulseJointHandle) {
    let Some(j) = world.impulse_joints.get(handle) else {
        return;
    };
    let end = |b: RigidBodyHandle, frame: Pose| (*world.bodies[b].position() * frame).translation;
    let gap = end(j.body2(), j.data.local_frame2) - end(j.body1(), j.data.local_frame1);
    let pulls = gap.length() >= 0.0999;
    if j.data.motor_axes.contains(JointAxesMask::LIN_X) != pulls
        && let Some(j) = world.impulse_joints.get_mut(handle, false)
    {
        j.data.motor_axes.set(JointAxesMask::LIN_X, pulls);
    }
}
pub fn bend(world: &mut PhysicsWorld, handle: ImpulseJointHandle, kind: Bend, dt: f32) {
    let Some(j) = world.impulse_joints.get(handle) else {
        return;
    };
    let bodies = [j.body1(), j.body2()];
    let frames = [
        *world.bodies[bodies[0]].position() * j.data.local_frame1,
        *world.bodies[bodies[1]].position() * j.data.local_frame2,
    ];
    let at = [frames[0].translation, frames[1].translation];
    match kind {
        Bend::Rod(most) => {
            let rod = at[1] - at[0];
            let long = rod.length();
            if long < 1e-3 {
                return;
            }
            for end in 0..2 {
                let line = rod / if end == 0 { long } else { -long };
                let x = frames[end].rotation * Vector::X;
                let angle = x.dot(line).clamp(-1., 1.).acos();
                let Some(axis) = x.cross(line).try_normalize() else {
                    continue;
                };
                // How fast the angle opens: the far end across the rod, less the near
                // one's turn.
                let across = axis.cross(line) / long;
                let mut twist = [Vector::ZERO; 2];
                twist[end] = -axis;
                let row = Row {
                    bodies,
                    at,
                    push: if end == 0 { across } else { -across },
                    twist,
                };
                let over = angle - most[end];
                let want = if over > 0. { -10. * over } else { -over / dt };
                if row.measure(world).0 > want {
                    row.solve(world, want);
                }
            }
        }
        Bend::Least(least) => {
            let gap = at[1] - at[0];
            let short = least - gap.length();
            let Some(line) = gap.try_normalize() else {
                return;
            };
            let row = Row {
                bodies,
                at,
                push: line,
                twist: [Vector::ZERO; 2],
            };
            let want = if short > 0. { 10. * short } else { short / dt };
            if row.measure(world).0 < want {
                row.solve(world, want);
            }
        }
        Bend::Square(y) => {
            let (y0, y1) = (frames[0].rotation * Vector::Y, frames[1].rotation * y);
            let across = y0.cross(y1);
            let angle = across.length().atan2(y0.dot(y1));
            let left = std::f32::consts::FRAC_PI_2 - angle;
            let axis = across.try_normalize().unwrap_or_else(|| beside(y0));
            // A small slip closes like any joint's. `level` turns a larger one.
            let close = if left.abs() < 0.05 { left * 30. } else { 0. };
            whirl(world, handle, axis, close);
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
// Hinges take a quarter of the frame at a time and lose a quarter as much. `long` has
// how many steps a frame joints take that hold only as each begins, which the solver
// makes them lose two thirds of by itself.
pub fn settle(
    world: &mut PhysicsWorld,
    swings: Vec<Swing>,
    pieces: u32,
    long: &std::collections::HashMap<ImpulseJointHandle, u32>,
) {
    for s in swings {
        let Some((.., now)) = arm(world, s.joint) else {
            continue;
        };
        let Some(kind) = (world.impulse_joints.get(s.joint)).and_then(|j| link(&j.data)) else {
            continue;
        };
        let share = match long.get(&s.joint) {
            Some(steps) => 1. / (3 * steps) as f32,
            None if kind == Link::Hinge => 0.25 - 1. / pieces as f32,
            None => 1. - 1. / pieces as f32,
        };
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
