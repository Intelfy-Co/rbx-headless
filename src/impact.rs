// Impacts of loose bodies, as Studio showed on 2026-12-23. A step begins by finding what
// overlaps, and only that is hit: what comes near later passes in until the next step. All
// of the blow, the step's gravity included, then acts at once at every point of the
// contact, halfway into the overlap. The bounce follows from how fast a point closed.
// Friction only works against the way a point slid when it was hit, or, if it hardly did,
// against the way the blow alone turns it, so that a block that lands flat while it slides
// stops without tipping over. A point that touched a step before is held whichever way it
// is pulled, does not bounce, and starts from what held it then. The overlap is pushed out, all but some of
// the last twentieth of a stud, without giving speed.
use rapier3d::prelude::*;
use std::collections::{BTreeMap, HashMap, HashSet, VecDeque};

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
    // A mesh's corner that is not its deepest passes in for now.
    pub late: bool,
}
// Slower than this, in studs a second, a point does not slide when it is hit.
const SLIDES: f32 = 0.85;
// Slower than this, in studs a second, nothing is hit.
pub const LEAST: f32 = 1.;
// How far the solver is told that bodies at rest overlap, which keeps them from sinking.
pub const HOLD: f32 = 0.0008;
// Rounding lifts what stands on something by up to this.
pub const LIFTS: f32 = 1e-4;
// Those that touched still do across a gap this wide.
pub const STILL: f32 = 0.0003;
// Corners of a mesh that lie this evenly touch at once.
pub const LEVEL: f32 = 0.0001;
// A point this close goes with one of its contact that overlaps.
pub const NEAR: f32 = 0.005;
const SKIPS: f32 = 20.15;
const CLEAR: f32 = 0.002;
const CLEARS: f32 = 0.0004;
// How deep bodies rest in each other, which nothing pushes out.
pub const KEPT: f32 = 0.053;
// The sweeps end once no push changes by more than a ten-thousandth of itself.
const SWEEPS: usize = 200;
const CLOSE: f32 = 1e-4;
// Frames in a second.
const FRAMES: f32 = 60.;
// Two bodies share the way out of each other by this power of what a push gives them.
const YIELD: f32 = 0.3;
// How much of the overlap a jolt pushes out.
const PIECE: f32 = 0.6;
// How much of what a push would turn a body by it does while it parts two.
const TURNS: f32 = 0.03;
// A side that lies this flat (the cosine of its tilt) and lands this much deeper at one
// end than at the other, or than that touches, for the box's height too, jolts a box,
// which then takes short steps for this many frames.
const FLAT: f32 = 0.94;
const JOLT: f32 = 0.15;
// The same where the other end touches too.
const FULL: f32 = 0.18;
const SHARE: f32 = 0.0435;
pub const JOLTED: u32 = 14;
// Two boxes at least this deep in each other may part along another axis than the solver's.
pub const DEEP: f32 = 0.1;
// Rounds in which bodies are pushed out of each other.
const PARTS: usize = 30;
// More contacts at once than this are a heap.
const HEAP: usize = 64;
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
    lean: Vector,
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
            lean: Vector::ZERO,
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

// Which way friction pushes at a point, if it is known, and how much the point was pushed
// out and held.
type Way = (Option<Vector>, f32, Vector);
// A contact between two of the sides.
type Hit = (usize, usize, Impact, Vec<Way>);
// The contacts of each lot of bodies that touch, which no other lot moves.
fn groups(sides: &[Side], hits: &[Hit]) -> Vec<Vec<usize>> {
    let mut lead: Vec<usize> = (0..sides.len()).collect();
    fn first(lead: &mut [usize], mut i: usize) -> usize {
        while lead[i] != i {
            lead[i] = lead[lead[i]];
            i = lead[i];
        }
        i
    }
    for (a, b, ..) in hits {
        if sides[*a].give > 0. && sides[*b].give > 0. {
            let (a, b) = (first(&mut lead, *a), first(&mut lead, *b));
            lead[a.max(b)] = a.min(b);
        }
    }
    let mut of: BTreeMap<usize, Vec<usize>> = BTreeMap::new();
    for (i, (a, b, ..)) in hits.iter().enumerate() {
        let moves = if sides[*a].give > 0. { *a } else { *b };
        of.entry(first(&mut lead, moves)).or_default().push(i);
    }
    of.into_values().collect()
}
// How much energy the pushes at a group's contacts gave its bodies, less a thousandth of
// what they moved.
fn gained(sides: &[Side], before: &[(Vector, Vector)], hits: &[Hit], group: &[usize]) -> f32 {
    let was = |i: usize, at: Vector| before[i].0 + before[i].1.cross(at - sides[i].center);
    (group.iter())
        .flat_map(|i| {
            let (a, b, hit, ways) = &hits[*i];
            hit.points.iter().zip(ways).map(move |(p, (_, out, held))| {
                let first = was(*b, p.at) - was(*a, p.at);
                let last = sides[*b].at(p.at) - sides[*a].at(p.at);
                let work = (hit.normal * *out + *held).dot(first + last) / 2.;
                work - 1e-3 * work.abs()
            })
        })
        .sum::<f32>()
}
// Pushes at each point of a group's contacts in turn until none of the pushes changes.
// `ease` is how much of its bounce each keeps.
fn settle(sides: &mut [Side], hits: &mut [Hit], group: &[usize], ease: f32) {
    // How each point gives way along its normal.
    let gives = |sides: &[Side], a: usize, b: usize, at: Vector, along: Vector| {
        sides[a].gives(at, along) + sides[b].gives(at, along)
    };
    let eases: Vec<Vec<f32>> = (group.iter())
        .map(|i| {
            let (a, b, hit, _) = &hits[*i];
            (hit.points.iter())
                .map(|p| {
                    if p.late {
                        0.
                    } else {
                        gives(sides, *a, *b, p.at, hit.normal)
                    }
                })
                .collect()
        })
        .collect();
    // A heap needs no such care.
    let (close, sweeps) = if group.len() > HEAP {
        (10. * CLOSE, SWEEPS / 5)
    } else {
        (CLOSE, SWEEPS)
    };
    let mut turned = false;
    for sweep in 0..sweeps {
        let mut settled = true;
        for (i, eases) in group.iter().zip(&eases) {
            let (a, b, hit, ways) = &mut hits[*i];
            let (a, b, n) = (*a, *b, hit.normal);
            for ((p, (way, normal, held)), give) in hit.points.iter().zip(ways).zip(eases) {
                if *give <= 0. {
                    continue;
                }
                let push = |sides: &mut [Side], by: Vector| {
                    sides[a].push(p.at, -by);
                    sides[b].push(p.at, by);
                };
                let past = sides[b].at(p.at) - sides[a].at(p.at);
                let bounce = if p.depth < 0. || p.bore.is_some() {
                    0.
                } else {
                    hit.bounce * ease
                };
                let mut goal = (bounce - SOFT * (1. + bounce)) * (-p.speed.dot(n)).max(0.);
                // Rounding would lift what slides far from the origin a little each frame,
                // until it no longer touched.
                if p.bore.is_some() && p.depth < 0. {
                    goal += p.depth * FRAMES;
                }
                let was = *normal;
                *normal = (was + (goal - past.dot(n)) / give).max(0.);
                if *normal != was {
                    push(sides, n * (*normal - was));
                }
                settled &= (*normal - was).abs() <= close * *normal;
                let most = hit.friction * *normal;
                let was = *held;
                if most == 0. && was == Vector::ZERO {
                    continue;
                }
                let past = flat(sides[b].at(p.at) - sides[a].at(p.at), n);
                if p.bore.is_some() {
                    // One that touched before is held whichever way it goes.
                    if let Some(way) = past.try_normalize() {
                        let more = -past / gives(sides, a, b, p.at, way).max(1e-9);
                        *held = (was + more).clamp_length_max(most);
                    }
                } else if let Some(way) = *way {
                    let more = -past.dot(way) / gives(sides, a, b, p.at, way).max(1e-9);
                    *held = way * (was.dot(way) + more).clamp(0., most);
                }
                push(sides, *held - was);
                settled &= (*held - was).length() <= close * *normal;
            }
        }
        if settled && turned {
            break;
        } else if settled || sweep == sweeps / 2 {
            // One that did not slide is held from the way the blow alone turns it.
            for i in group {
                let (a, b, hit, ways) = &mut hits[*i];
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
}

// A loose body, the jointed one it is deep in, and the way out.
pub type Deep = (RigidBodyHandle, RigidBodyHandle, Vector);
// Parts them: what the joints hold goes the other way as one, unless something holds it
// there, when the loose body goes instead.
pub fn part(world: &mut PhysicsWorld, deep: Vec<Deep>) {
    let mut done = HashSet::new();
    for (loose, bound, out) in deep {
        if !done.insert(loose) {
            continue;
        }
        let mut group = vec![bound];
        let mut i = 0;
        while let Some(h) = group.get(i).copied() {
            i += 1;
            for (a, b, ..) in world.impulse_joints.attached_joints(h) {
                for other in [a, b] {
                    if !group.contains(&other) {
                        group.push(other);
                    }
                }
            }
        }
        let away = -out.normalize_or_zero();
        let stopped = |h: &RigidBodyHandle| {
            let body = &world.bodies[*h];
            !body.is_dynamic()
                || body.colliders().iter().any(|c| {
                    world.narrow_phase.contact_pairs_with(*c).any(|pair| {
                        let first = pair.collider1 == *c;
                        let other = if first {
                            pair.collider2
                        } else {
                            pair.collider1
                        };
                        let other = world.colliders.get(other).and_then(|c| c.parent());
                        other.is_none_or(|h| h != loose && !group.contains(&h))
                            && pair.manifolds().iter().any(|m| {
                                let toward = if first { m.data.normal } else { -m.data.normal };
                                m.points.iter().any(|p| p.dist < 0.01) && toward.dot(away) > 0.5
                            })
                    })
                })
        };
        let (moves, by) = if group.iter().any(stopped) {
            (vec![loose], out)
        } else {
            (group, -out)
        };
        for h in moves {
            if let Some(b) = world.bodies.get_mut(h) {
                let mut pose = *b.position();
                pose.translation += by;
                b.set_position(pose, true);
            }
        }
    }
}
// Which way two balls with one middle part, or two boxes when they lie as deep in each other along several of their axes,
// or their middles meet, and how deep that is: along the last such axis, the one that came
// first toward its positive end. None when the solver found that way itself; it keeps the
// one it found before where the two have just been moved.
pub fn parting(a: &Collider, b: &Collider, normal: Vector) -> Option<(Vector, f32)> {
    let first = (a.user_data as u32) < (b.user_data as u32);
    let away = b.translation() - a.translation();
    if let (Some(one), Some(two)) = (a.shape().as_ball(), b.shape().as_ball()) {
        let way = if first { Vector::X } else { -Vector::X };
        return (away.length() < 1e-3).then_some((way, one.radius + two.radius));
    }
    let (one, two) = (a.shape().as_cuboid()?, b.shape().as_cuboid()?);
    let reach = |c: &Collider, half: Vector, axis: Vector| {
        let r = c.rotation();
        (r * Vector::X).dot(axis).abs() * half.x
            + (r * Vector::Y).dot(axis).abs() * half.y
            + (r * Vector::Z).dot(axis).abs() * half.z
    };
    let mut ways: Vec<(Vector, f32)> = vec![];
    for c in [a, b] {
        for axis in [Vector::X, Vector::Y, Vector::Z] {
            let axis = c.rotation() * axis;
            let reach = reach(a, one.half_extents, axis) + reach(b, two.half_extents, axis);
            let way = (axis, reach - away.dot(axis).abs());
            // Of two axes that nearly agree the shorter way out counts: on a wide floor
            // that is the floor's own.
            match ways.iter_mut().find(|(w, _)| w.dot(axis).abs() >= 0.999) {
                Some(known) if way.1 < known.1 - 1e-3 => *known = way,
                Some(_) => {}
                None => ways.push(way),
            }
        }
    }
    let least = ways.iter().map(|w| w.1).fold(f32::MAX, f32::min);
    let mut tied = ways.iter().filter(|w| w.1 < least + 1e-3);
    let (axis, depth) = *tied.next_back()?;
    let side = away.dot(axis);
    let met = side.abs() < 1e-3;
    let sign = if met && first || side < 0. && !met {
        -1.
    } else {
        1.
    };
    let way = axis * sign;
    let lone = !met && tied.next_back().is_none();
    let known = way.dot(normal);
    (known < -0.9 || least >= DEEP && !(lone && known > 0.9)).then_some((way, depth))
}
fn jolts(world: &PhysicsWorld, hit: &Impact) -> bool {
    let most = hit.points.iter().map(|p| p.depth).fold(0f32, f32::max);
    let closes = hit.points.iter().any(|p| -p.speed.dot(hit.normal) > LEAST);
    // For a box that lies nearly flat, how high what moves of it stands, and how much
    // deeper one end of its side is than the other.
    let level = |c: ColliderHandle| {
        let c = world.colliders.get(c)?;
        // A mesh that meets something with a whole face counts as the box around it.
        let half = match c.shape().as_cuboid() {
            Some(b) => b.half_extents,
            None if hit.points.len() > 2 => {
                (c.shape().as_convex_polyhedron()?.local_aabb()).half_extents()
            }
            None => return None,
        };
        let n = (c.rotation().inverse() * hit.normal).abs();
        let moves = (c.parent().and_then(|h| world.bodies.get(h))).is_some_and(|b| b.is_dynamic());
        let height = if moves { 2. * half.dot(n) } else { f32::MAX };
        let slope = 2. * (half * n).element_sum() - 2. * (half * n)[n.max_position()];
        (n.max_element() > FLAT).then_some((height, slope))
    };
    let (Some(a), Some(b)) = (level(hit.pair.0), level(hit.pair.1)) else {
        return false;
    };
    // A mesh gets the corners of a face one by one, and settles on them in short steps.
    let mesh = |c| (world.colliders.get(c)).is_some_and(|c| crate::dynamics::hewn(c.user_data));
    if closes && most > KEPT && (mesh(hit.pair.0) || mesh(hit.pair.1)) {
        return true;
    }
    // Two loose boxes that meet flat are jolted as well.
    if a.0.max(b.0) < f32::MAX {
        return closes && most > JOLT;
    }
    // One that lands on a corner is not.
    let slope = a.1.max(b.1);
    if hit.points.iter().filter(|p| p.depth > most / 2.).count() < 2 {
        return false;
    }
    let uneven = most.min(slope);
    closes && uneven > if slope < most { FULL } else { JOLT } && uneven > SHARE * a.0.min(b.0)
}
fn flat(v: Vector, normal: Vector) -> Vector {
    v - normal * v.dot(normal)
}
// A point that slides is pushed out more, and a fast one until it no longer touches: what
// slides at more than `SKIPS` falls again, and skips along.
// `long` says that this step is a whole frame.
pub fn kept(p: &Point, normal: Vector, long: bool) -> f32 {
    let slides = flat(p.speed, normal).length();
    if slides > SKIPS {
        if long { -CLEAR } else { -CLEARS }
    } else {
        (KEPT - 0.0023 * slides).max(0.)
    }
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
                            late: false,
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
    // Those that take more than one step in this frame, and those that a jolt made do so.
    short: &HashSet<RigidBodyHandle>,
    known_jolts: &HashMap<RigidBodyHandle, u32>,
) -> (
    Vec<RigidBodyHandle>,
    Vec<(Touch, Load)>,
    Vec<RigidBodyHandle>,
) {
    // The order that threads found them in does not matter.
    let key = |h: ColliderHandle| h.into_raw_parts();
    impacts.sort_by_key(|i| (key(i.pair.0), key(i.pair.1)));
    let met = impacts.len();
    supports(world, &mut impacts, capsules);
    let falls = world.gravity * rest;
    let mut sides: Vec<Side> = vec![];
    // Each body's side, by its index in the world.
    let mut known: Vec<Option<usize>> = vec![];
    let mut find = |body: Meeting| {
        let at = body.0.map(|h| h.into_raw_parts().0 as usize);
        if let Some(side) = at.and_then(|at| known.get(at).copied().flatten()) {
            return side;
        }
        let quick = body.0.is_some_and(|h| brisk.contains(&h));
        let falls = if quick { Vector::ZERO } else { falls };
        sides.push(Side::of(&world.bodies, body, falls));
        // What nothing moves may have a side at each contact.
        if let (Some(at), Some(_)) = (at, sides[sides.len() - 1].handle) {
            if known.len() <= at {
                known.resize(at + 1, None);
            }
            known[at] = Some(sides.len() - 1);
        }
        sides.len() - 1
    };
    let mut hits: Vec<Hit> = (impacts.into_iter())
        .map(|i| {
            let (a, b) = (find(i.one), find(i.two));
            (a, b, i)
        })
        .collect::<Vec<_>>()
        .into_iter()
        .map(|(a, b, i)| {
            let ways: Vec<_> = (i.points.iter())
                .map(|p| (-flat(p.speed, i.normal), p.bore.unwrap_or_default()))
                .map(|(way, (out, held))| {
                    let way = way.try_normalize().filter(|_| way.length() > SLIDES);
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
    for group in groups(&sides, &hits) {
        // Bounces of bodies in a row can add up to more than what hit them, as when a foot
        // between the floor and a leg throws up all above it. They then bounce less.
        let members: HashSet<usize> = group
            .iter()
            .flat_map(|i| [hits[*i].0, hits[*i].1])
            .collect();
        let bounces = group.len() > 1 && group.iter().any(|i| hits[*i].2.bounce > 0.);
        let start: Vec<_> = (members.iter())
            .map(|i| (*i, sides[*i].linear, sides[*i].angular))
            .collect();
        let ways: Vec<_> = group.iter().map(|i| hits[*i].3.clone()).collect();
        for ease in [1., 0.] {
            settle(&mut sides, &mut hits, &group, ease);
            if !bounces || ease == 0. || gained(&sides, &before, &hits, &group) <= 0. {
                break;
            }
            for (i, linear, angular) in &start {
                (sides[*i].linear, sides[*i].angular) = (*linear, *angular);
            }
            for (i, way) in group.iter().zip(&ways) {
                hits[*i].3.clone_from(way);
            }
        }
    }
    // A box that lands deep on a side that lies nearly flat takes short steps from then on.
    let mut jolted = vec![];
    for (_, _, hit, _) in hits.iter().take(met) {
        if jolts(world, hit) {
            jolted.extend([hit.one.0, hit.two.0].into_iter().flatten());
        }
    }
    // What is pushed out of one body does not go into another: a stack rises whole.
    let gives: Vec<f32> = sides.iter().map(|s| s.give.powf(YIELD)).collect();
    // How a push of one along a way at an arm turns a body.
    let turn = |s: &Side, arm: Vector, way: Vector| {
        if s.give > 0. {
            s.turn * arm.cross(way) * (TURNS / s.give)
        } else {
            Vector::ZERO
        }
    };
    let ways: Vec<_> = (hits.iter().enumerate())
        .filter_map(|(k, (a, b, hit, _))| {
            let both = [hit.one.0, hit.two.0];
            let quick = |h: &RigidBodyHandle| short.contains(h) || jolted.contains(h);
            let quick = both.iter().flatten().any(quick);
            // A contact that was not hit bears what it may, and is not pushed out.
            let (mut deep, mut at, mut sum) = (0f32, Vector::ZERO, 0f32);
            for p in hit.points.iter().filter(|p| k < met && !p.late) {
                let out = p.depth - kept(p, hit.normal, !quick);
                if out > 0. {
                    (deep, at, sum) = (deep.max(out), at + p.at * out, sum + out);
                }
            }
            // A contact that nothing is left of has no way out.
            let at = if sum > 0. { at / sum } else { sides[*a].center };
            let part = |h: &RigidBodyHandle| known_jolts.contains_key(h) || jolted.contains(h);
            let part = both.iter().flatten().any(part);
            let out = if part { deep * PIECE } else { deep };
            let arms = [at - sides[*a].center, at - sides[*b].center];
            let n = hit.normal;
            // Two loose bodies part straight.
            let turns = if sides[*a].give > 0. && sides[*b].give > 0. {
                [Vector::ZERO; 2]
            } else {
                [turn(&sides[*a], arms[0], n), turn(&sides[*b], arms[1], n)]
            };
            let gives = [gives[*a], gives[*b]];
            let ease = gives[0] * (1. + turns[0].cross(arms[0]).dot(n))
                + gives[1] * (1. + turns[1].cross(arms[1]).dot(n));
            (ease > 0.).then_some((*a, *b, n, out, arms, turns, gives, ease))
        })
        .collect();
    let rounds = if ways.iter().any(|w| w.3 > 0.) {
        PARTS
    } else {
        0
    };
    for _ in 0..rounds {
        let mut most = 0f32;
        for (a, b, n, out, arms, turns, gives, ease) in &ways {
            let moved = |s: &Side, arm: Vector| (s.shift + s.lean.cross(arm)).dot(*n);
            let left = out - moved(&sides[*b], arms[1]) + moved(&sides[*a], arms[0]);
            if left > 1e-5 {
                let by = left / ease;
                sides[*a].shift -= *n * (by * gives[0]);
                sides[*a].lean -= turns[0] * (by * gives[0]);
                sides[*b].shift += *n * (by * gives[1]);
                sides[*b].lean += turns[1] * (by * gives[1]);
                most = most.max(left);
            }
        }
        if most < 1e-3 {
            break;
        }
    }
    let mut struck = vec![];
    for (side, (linear, angular)) in sides.into_iter().zip(before) {
        let Some(h) = side.handle else { continue };
        let changed = side.linear - linear;
        let turned = side.angular - angular;
        if let Some(b) = world.bodies.get_mut(h)
            && (changed != Vector::ZERO || turned != Vector::ZERO || side.shift != Vector::ZERO)
        {
            // The step moved it at the speed it came with.
            let com = b.mass_properties().world_com;
            let turn = Rot3::from_scaled_axis(turned * step + side.lean);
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
        .filter(|(p, _)| !p.late)
        .map(|(p, (_, out, held))| (p.touch, (*out, *held)))
        .collect();
    (struck, loads, jolted)
}
