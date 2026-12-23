// Impacts, as Studio showed on 2026-12-23. A step begins by finding what overlaps, and
// only that is hit: what comes near later passes in until the next step. All of the
// blow, the step's gravity included, then acts at once at every point of the contact,
// halfway into the overlap. The bounce follows from how fast a point closed, and friction
// only works against the way it slid at first, so that a block that lands flat while it
// slides stops without tipping over. The overlap is pushed out, all but some of the last
// twentieth of a stud, without giving speed.
use rapier3d::prelude::*;
use std::collections::{HashSet, VecDeque};

pub type Pair = (ColliderHandle, ColliderHandle);
// A point where two colliders touch, by the features that meet there.
pub type Touch = (Pair, (u32, u32));
pub type Load = (f32, Vector);

// Two bodies that met: which way the second lies from the first, and where they overlap,
// with how deep and how fast each point closed before the step.
pub struct Impact {
    pub pair: Pair,
    // Each body, and where its center of mass was before the step.
    pub one: Meeting,
    pub two: Meeting,
    pub normal: Vector,
    pub friction: f32,
    pub bounce: f32,
    pub points: Vec<Point>,
}
pub type Meeting = (Option<RigidBodyHandle>, Vector);
pub struct Point {
    pub at: Vector,
    pub depth: f32,
    // The second body's side against the first's.
    pub speed: Vector,
    // What it bore a step before, straight and sideways, if they touched here already.
    pub bore: Option<Load>,
    pub touch: Touch,
}
// Slower than this, in studs a second, nothing is hit.
pub const LEAST: f32 = 1.;
// How far the solver is told that bodies at rest overlap, which keeps them from sinking.
pub const HOLD: f32 = 0.0008;
// A point this close goes with one of its contact that overlaps.
pub const NEAR: f32 = 0.005;
// How deep bodies rest in each other, which nothing pushes out.
const KEPT: f32 = 0.053;
// The sweeps end once no push changes by more than a ten-thousandth of itself.
const SWEEPS: usize = 200;
const CLOSE: f32 = 1e-4;
// The share of a blow that a contact gives way to.
const SOFT: f32 = 0.00075;
// How many bodies that rest on each other share a blow.
const SHARERS: usize = 64;

// A body as the sweeps move it; one that nothing moves has no give.
struct Side {
    handle: Option<RigidBodyHandle>,
    give: f32,
    turn: AngularInertia,
    center: Vector,
    linear: Vector,
    angular: Vector,
    shift: Vector,
}
impl Side {
    fn of(bodies: &RigidBodySet, (handle, center): Meeting, falls: Vector) -> Self {
        let body = handle.and_then(|h| bodies.get(h));
        let moving = body.filter(|b| b.is_dynamic());
        Self {
            handle: moving.and(handle),
            give: moving.map_or(0., |b| 1. / b.mass().max(1e-9)),
            turn: moving.map_or(AngularInertia::zero(), |b| {
                b.mass_properties().effective_world_inv_inertia
            }),
            center,
            linear: body.map_or(Vector::ZERO, |b| b.linvel())
                + moving.map_or(Vector::ZERO, |b| falls * b.gravity_scale()),
            angular: body.map_or(Vector::ZERO, |b| b.angvel()),
            shift: Vector::ZERO,
        }
    }
    fn at(&self, point: Vector) -> Vector {
        self.linear + self.angular.cross(point - self.center)
    }
    fn gives(&self, point: Vector, along: Vector) -> f32 {
        let arm = (point - self.center).cross(along);
        self.give + arm.dot(self.turn * arm)
    }
    fn push(&mut self, point: Vector, push: Vector) {
        self.linear += push * self.give;
        self.angular += self.turn * (point - self.center).cross(push);
    }
}

fn flat(v: Vector, normal: Vector) -> Vector {
    v - normal * v.dot(normal)
}
// A point that slides is pushed out more.
pub fn kept(p: &Point, normal: Vector) -> f32 {
    (KEPT - 0.0023 * flat(p.speed, normal).length()).max(0.)
}
// What the hit bodies rest on, or carry: it takes its share, and does not bounce.
fn supports(world: &PhysicsWorld, impacts: &mut Vec<Impact>, skip: &HashSet<RigidBodyHandle>) {
    let mut seen: HashSet<Pair> = impacts.iter().map(|i| i.pair).collect();
    let moves = |h: &RigidBodyHandle| world.bodies.get(*h).is_some_and(|b| b.is_dynamic());
    let mut known: HashSet<RigidBodyHandle> = (impacts.iter())
        .flat_map(|i| [i.one.0, i.two.0])
        .flatten()
        .filter(moves)
        .collect();
    let mut queue: VecDeque<_> = known.iter().copied().collect();
    // In a fixed order, for the same outcome each run.
    queue.make_contiguous().sort_by_key(|h| h.into_raw_parts());
    while let Some(h) = queue.pop_front() {
        for collider in world.bodies[h].colliders() {
            for pair in world.narrow_phase.contact_pairs_with(*collider) {
                let id = (pair.collider1, pair.collider2);
                if !pair.has_any_active_contact() || !seen.insert(id) {
                    continue;
                }
                let sides = (world.colliders.get(id.0), world.colliders.get(id.1));
                let (Some(a), Some(b)) = sides else {
                    continue;
                };
                let meeting = |c: &Collider| {
                    let h = c.parent();
                    let at = |h: RigidBodyHandle| world.bodies[h].mass_properties().world_com;
                    (h, h.map_or(Vector::ZERO, at))
                };
                let (one, two) = (meeting(a), meeting(b));
                let both = [one.0, two.0];
                if both.iter().flatten().any(|h| skip.contains(h)) {
                    continue;
                }
                for m in pair.manifolds() {
                    let normal = m.data.normal;
                    let points: Vec<_> = (m.points.iter())
                        .filter(|p| p.dist < 0.01)
                        .map(|p| Point {
                            at: (a.position() * p.local_p1 + b.position() * p.local_p2) / 2.,
                            depth: 0.,
                            speed: Vector::ZERO,
                            bore: Some((0., Vector::ZERO)),
                            touch: (id, (0, 0)),
                        })
                        .collect();
                    if !points.is_empty() {
                        impacts.push(Impact {
                            pair: id,
                            one,
                            two,
                            normal,
                            friction: m.data.friction,
                            bounce: 0.,
                            points,
                        });
                    }
                }
                for other in both.into_iter().flatten().filter(moves) {
                    if known.len() < SHARERS && known.insert(other) {
                        queue.push_back(other);
                    }
                }
            }
        }
    }
}

// Moves what was hit in the first of a frame's steps, which the solver left alone, and
// returns those bodies. `step` is that step's length and `rest` the rest of the frame's,
// which the `brisk` find what they hit in themselves.
pub fn strike(
    world: &mut PhysicsWorld,
    mut impacts: Vec<Impact>,
    capsules: &HashSet<RigidBodyHandle>,
    brisk: &HashSet<RigidBodyHandle>,
    step: f32,
    rest: f32,
) -> (Vec<RigidBodyHandle>, Vec<(Touch, Load)>) {
    // The order that threads found them in does not matter.
    let key = |h: ColliderHandle| h.into_raw_parts();
    impacts.sort_by_key(|i| (key(i.pair.0), key(i.pair.1)));
    let met = impacts.len();
    supports(world, &mut impacts, capsules);
    let falls = world.gravity * rest;
    let mut sides: Vec<Side> = vec![];
    let mut find = |body: Meeting| {
        let known = |s: &Side| body.0.is_some() && s.handle == body.0;
        sides.iter().position(known).unwrap_or_else(|| {
            let short = body.0.is_some_and(|h| brisk.contains(&h));
            let falls = if short { Vector::ZERO } else { falls };
            sides.push(Side::of(&world.bodies, body, falls));
            sides.len() - 1
        })
    };
    // Each contact with its bodies, and each point with the way that friction pushes and
    // how much it was pushed out and held.
    let mut hits: Vec<_> = (impacts.into_iter())
        .map(|i| {
            let (a, b) = (find(i.one), find(i.two));
            (a, b, i)
        })
        .collect::<Vec<_>>()
        .into_iter()
        .map(|(a, b, i)| {
            // What the step's own forces added counts too.
            let slip = |p: &Point| sides[b].at(p.at) - sides[a].at(p.at);
            let ways: Vec<_> = (i.points.iter())
                .map(|p| (-flat(slip(p), i.normal), p.bore.unwrap_or_default()))
                .map(|(way, (out, held))| {
                    let way = way.try_normalize().filter(|_| way.length() > 1e-3);
                    (way, out, flat(held, i.normal))
                })
                .collect();
            (a, b, i, ways)
        })
        .collect();
    let before: Vec<_> = sides.iter().map(|s| (s.linear, s.angular)).collect();
    // What held bodies a step ago mostly holds them now.
    for (a, b, hit, ways) in &hits {
        for (p, (_, out, held)) in hit.points.iter().zip(ways) {
            let by = hit.normal * *out + *held;
            sides[*a].push(p.at, -by);
            sides[*b].push(p.at, by);
        }
    }
    let mut turned = false;
    for sweep in 0..SWEEPS {
        let mut settled = true;
        for (a, b, hit, ways) in &mut hits {
            let (a, b, n) = (*a, *b, hit.normal);
            for (p, (way, normal, held)) in hit.points.iter().zip(ways) {
                let gives =
                    |sides: &[Side], n: Vector| sides[a].gives(p.at, n) + sides[b].gives(p.at, n);
                let push = |sides: &mut [Side], by: Vector| {
                    sides[a].push(p.at, -by);
                    sides[b].push(p.at, by);
                };
                let give = gives(&sides, n);
                if give <= 0. {
                    continue;
                }
                let past = sides[b].at(p.at) - sides[a].at(p.at);
                let bounce = if p.depth < 0. { 0. } else { hit.bounce };
                let goal = (bounce - SOFT * (1. + bounce)) * (-p.speed.dot(n)).max(0.);
                let was = *normal;
                *normal = (was + (goal - past.dot(n)) / give).max(0.);
                push(&mut sides, n * (*normal - was));
                settled &= (*normal - was).abs() <= CLOSE * *normal;
                let past = flat(sides[b].at(p.at) - sides[a].at(p.at), n);
                let most = hit.friction * *normal;
                let was = *held;
                if p.bore.is_some() {
                    // One that touched before is held whichever way it goes.
                    if let Some(way) = past.try_normalize() {
                        let more = -past / gives(&sides, way).max(1e-9);
                        *held = (was + more).clamp_length_max(most);
                    }
                } else if let Some(way) = *way {
                    let more = -past.dot(way) / gives(&sides, way).max(1e-9);
                    *held = way * (was.dot(way) + more).clamp(0., most);
                }
                push(&mut sides, *held - was);
                settled &= (*held - was).length() <= CLOSE * *normal;
            }
        }
        if settled && turned {
            break;
        } else if settled || sweep == SWEEPS / 2 {
            // One that did not slide is held from the way the blow alone turns it.
            for (a, b, hit, ways) in &mut hits {
                for (p, (way, ..)) in hit.points.iter().zip(ways) {
                    let past = flat(sides[*b].at(p.at) - sides[*a].at(p.at), hit.normal);
                    if way.is_none() && past.length() > 1e-3 {
                        *way = (-past).try_normalize();
                    }
                }
            }
            turned = true;
        }
    }
    for (a, b, hit, _) in hits.iter().take(met) {
        let give = sides[*a].give + sides[*b].give;
        let out = |p: &Point| (p.depth - kept(p, hit.normal)).max(0.);
        let out = hit.points.iter().map(out).sum::<f32>() / hit.points.len() as f32;
        // Contacts that push one way do not add up.
        for (side, sign) in [(*a, -1.), (*b, 1.)] {
            let by = hit.normal * sign;
            let share = out * sides[side].give / give.max(1e-9);
            let more = share - sides[side].shift.dot(by);
            sides[side].shift += by * more.max(0.);
        }
    }
    let mut struck = vec![];
    for (side, (linear, angular)) in sides.into_iter().zip(before) {
        let Some(h) = side.handle else { continue };
        let changed = side.linear - linear;
        let turned = side.angular - angular;
        if let Some(b) = world.bodies.get_mut(h)
            && (changed != Vector::ZERO || turned != Vector::ZERO)
        {
            // The step moved it at the speed it came with.
            let com = b.mass_properties().world_com;
            let turn = Rot3::from_scaled_axis(turned * step);
            let mut pose = *b.position();
            let center = com + (side.linear - b.linvel()) * step + side.shift;
            pose.translation = center + turn * (pose.translation - com);
            pose.rotation = (turn * pose.rotation).normalize();
            b.set_position(pose, true);
            b.set_linvel(side.linear, true);
            b.set_angvel(side.angular, true);
            struck.push(h);
        }
    }
    let loads = (hits.iter().take(met))
        .flat_map(|(.., hit, ways)| hit.points.iter().zip(ways))
        .map(|(p, (_, out, held))| (p.touch, (*out, *held)))
        .collect();
    (struck, loads)
}
