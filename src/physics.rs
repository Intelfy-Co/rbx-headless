use mlua::{Function, Lua, Table, ffi};
pub fn install(lua: &Lua, host: &Table) -> mlua::Result<()> {
    // Lune resolves reflected properties before extension getters. Interpose
    // Position/CFrame and change tracking on this worker's Instance type only.
    // SAFETY: game is a live userdata. The protected callback replaces its
    // one argument with its metatable and never holds the state beyond it.
    let game = lua.globals().get::<mlua::AnyUserData>("game")?;
    let mt: Table = unsafe {
        lua.exec_raw(game, |l| {
            ffi::lua_getmetatable(l, -1);
            ffi::lua_remove(l, -2);
        })?
    };
    host.set("instanceMeta", mt)?;
    // Each tracked member's thread safety and simulation access, from
    // tests/parity/refresh.py.
    host.set("memberRules", include_str!("members.json"))?;
    host.set("reportList", include_str!("reports.txt"))?;
    host.set(
        "physics",
        lua.load(include_str!("physics.luau"))
            .set_name("@physics")
            .eval::<Function>()?,
    )?;
    host.set(
        "clientWorlds",
        lua.load(include_str!("clientworlds.luau"))
            .set_name("@clientworlds")
            .eval::<Function>()?,
    )?;
    bind(lua, host)?;
    crate::solid::bind(lua, host)?;
    crate::dynamics::bind(lua, host)
}

use lune_roblox::datatypes::types::{CFrame, Vector3};
use mlua::{Error, Result, UserDataRef as Ref};
use parry3d::{
    bounding_volume::{Aabb, BoundingVolume},
    math::{Pose, Rot3, Vector as V},
    query::{self, Ray, ShapeCastOptions},
    shape::{Ball, Capsule, Shape, SharedShape},
};
use std::{
    cell::RefCell,
    collections::{HashMap, HashSet},
    rc::Rc,
};

#[path = "paths.rs"]
mod paths;

fn vec(v: &Vector3) -> V {
    V::from_array(v.0.to_array())
}
fn lua_vec(v: V) -> Vector3 {
    Vector3(glam::Vec3::from_array(v.to_array()))
}
type Cell = (i32, i32);
pub(crate) struct Body {
    pub(crate) pose: Pose,
    pub(crate) shape: SharedShape,
    bounds: Aabb,
    solid: bool,
}
impl Body {
    pub(crate) fn new(cf: &CFrame, size: &Vector3, kind: &str, solid: bool) -> Result<Self> {
        Self::probe(cf, size, kind, solid, 0., 1.)
    }
    // A part shape scaled by `scale` and grown by `border` in every direction.
    fn probe(
        cf: &CFrame,
        size: &Vector3,
        kind: &str,
        solid: bool,
        border: f32,
        scale: f32,
    ) -> Result<Self> {
        let rot = glam::Quat::from_mat4(&cf.0).normalize();
        let mut pose = Pose::from_parts(
            V::from_array(cf.0.w_axis.truncate().to_array()),
            Rot3::from_array(rot.to_array()),
        );
        let half = vec(size).abs() * 0.5 * scale;
        if !pose.is_finite() || !half.is_finite() || !border.is_finite() {
            return Err(Error::runtime("nonfinite collision geometry"));
        }
        let h = half.max(V::splat(0.0001));
        if let Some(shape) = crate::solid::shape(kind, h * 2., border.max(0.)) {
            let bounds = shape.compute_aabb(&pose);
            return Ok(Self {
                pose,
                shape,
                bounds,
                solid,
            });
        }
        let round = border > 0.;
        let box_shape = || match round {
            true => SharedShape::round_cuboid(h.x, h.y, h.z, border),
            false => SharedShape::cuboid(h.x, h.y, h.z),
        };
        let shape = match kind {
            "Ball" => SharedShape::ball(h.min_element() + border.max(0.)),
            "Capsule" => SharedShape::capsule_y((h.y - h.x).max(0.), h.x),
            "Cylinder" => {
                pose.rotation *= Rot3::from_rotation_z(std::f32::consts::FRAC_PI_2);
                match round {
                    true => SharedShape::round_cylinder(h.x, h.y.min(h.z), border),
                    false => SharedShape::cylinder(h.x, h.y.min(h.z)),
                }
            }
            "Wedge" | "WedgePart" | "CornerWedgePart" | "CornerWedge" => {
                let mut pts = vec![];
                for x in [-h.x, h.x] {
                    for z in [-h.z, h.z] {
                        pts.push(V::new(x, -h.y, z));
                    }
                    if kind.starts_with("Wedge") {
                        pts.push(V::new(x, h.y, h.z));
                    }
                }
                if kind.starts_with("Corner") {
                    pts.push(V::new(h.x, h.y, -h.z));
                }
                match round {
                    true => SharedShape::round_convex_hull(&pts, border),
                    false => SharedShape::convex_hull(&pts),
                }
                .unwrap_or_else(box_shape)
            }
            _ => box_shape(),
        };
        let bounds = shape.compute_aabb(&pose);
        Ok(Self {
            pose,
            shape,
            bounds,
            solid,
        })
    }
}
#[derive(Default)]
struct World {
    parts: HashMap<u32, Body>,
    grid: HashMap<Cell, Vec<u32>>,
    large: Vec<u32>,
    // Parts a path search treats as open, from PassThrough modifiers. Empty
    // outside a search, so character movement still collides with them.
    ignore: RefCell<HashSet<u32>>,
    // A client sees the server's parts, but for those whose copies it changed, and
    // its own, which nobody else sees. Views are numbered from 1; 0 is the server's.
    view: std::cell::Cell<u32>,
    owners: HashMap<u32, u32>,
    hidden: HashSet<(u32, u32)>,
}
// What one path search weighs: material costs by part, labeled modifier
// regions, and PathfindingLinks as (from, to, cost, link number).
#[derive(Default)]
struct Costs {
    parts: HashMap<u32, f32>,
    regions: Vec<(Body, f32)>,
    links: Vec<(V, V, f32, u32)>,
    water: HashSet<u32>,
    least: f32,
}
fn span(a: &Aabb) -> Option<(Cell, Cell)> {
    let cell = |v: f32| (v / 16.).floor() as i32;
    let (x, z, u, w) = (
        cell(a.mins.x),
        cell(a.mins.z),
        cell(a.maxs.x),
        cell(a.maxs.z),
    );
    if u.abs_diff(x) > 64 || w.abs_diff(z) > 64 {
        None
    } else {
        Some(((x, z), (u, w)))
    }
}
impl World {
    fn change(&mut self, id: u32, b: Option<Body>) {
        if let Some(old) = self.parts.remove(&id) {
            if let Some(((x, z), (u, w))) = span(&old.bounds) {
                for a in x..=u {
                    for b in z..=w {
                        if let Some(v) = self.grid.get_mut(&(a, b)) {
                            v.retain(|&i| i != id);
                            if v.is_empty() {
                                self.grid.remove(&(a, b));
                            }
                        }
                    }
                }
            } else {
                self.large.retain(|&i| i != id)
            }
        }
        if let Some(o) = b {
            if let Some(((x, z), (u, w))) = span(&o.bounds) {
                for a in x..=u {
                    for b in z..=w {
                        self.grid.entry((a, b)).or_default().push(id);
                    }
                }
            } else {
                self.large.push(id);
            }
            self.parts.insert(id, o);
        }
    }
    fn seen(&self, id: u32) -> bool {
        let view = self.view.get();
        match self.owners.get(&id) {
            Some(owner) => *owner == view,
            None => view == 0 || !self.hidden.contains(&(view, id)),
        }
    }
    fn nearby(&self, bounds: &Aabb) -> Vec<u32> {
        let mut ids = Vec::new();
        if let Some(((x, z), (u, w))) = span(bounds) {
            ids.extend_from_slice(&self.large);
            for a in x..=u {
                for b in z..=w {
                    if let Some(v) = self.grid.get(&(a, b)) {
                        ids.extend_from_slice(v)
                    }
                }
            }
        } else {
            ids.extend(self.parts.keys().copied())
        }
        if !self.owners.is_empty() || !self.hidden.is_empty() {
            ids.retain(|id| self.seen(*id));
        }
        ids.sort_unstable();
        ids.dedup();
        ids.retain(|i| self.parts[i].bounds.intersects(bounds));
        ids
    }
    fn ray(&self, p: V, d: V, r: f32) -> Vec<(u32, f32, V)> {
        let mut hits = vec![];
        if !p.is_finite() || !d.is_finite() || d.length_squared() < 1e-12 {
            return hits;
        }
        let ext = V::splat(r);
        for id in self.nearby(&Aabb::new(p.min(p + d) - ext, p.max(p + d) + ext)) {
            let b = &self.parts[&id];
            if r == 0. {
                // A ray that starts inside a part does not hit it, as in Roblox.
                if b.shape.contains_point(&b.pose, p) {
                    continue;
                }
                if let Some(h) =
                    b.shape
                        .cast_ray_and_get_normal(&b.pose, &Ray::new(p, d), 1., false)
                {
                    hits.push((id, h.time_of_impact, h.normal));
                }
            } else if let Some((t, n)) = sweep(b, &Ball::new(r), p, d)
                && t > 0.
            {
                hits.push((id, t, n));
            }
        }
        hits.sort_by(|a, b| a.1.total_cmp(&b.1));
        hits
    }
    // Sweep a part-shaped probe grown by `border`, whose size scales by 1 + gradient
    // over the cast. Parts it starts inside are skipped, as in Roblox.
    fn shapecast(
        &self,
        cf: &CFrame,
        size: &Vector3,
        kind: &str,
        border: f32,
        gradient: f32,
        d: V,
    ) -> Result<Vec<(u32, f32, V, V)>> {
        let mut hits = vec![];
        if !d.is_finite() || d.length_squared() < 1e-12 {
            return Ok(hits);
        }
        let at = |t: f32| -> Result<Body> {
            let mut b = Body::probe(cf, size, kind, false, border, 1. + gradient * t)?;
            b.pose.translation += d * t;
            b.bounds = b.shape.compute_aabb(&b.pose);
            Ok(b)
        };
        let probe = at(0.)?;
        // Every point of the unscaled shape moves at most this fast.
        let speed = d.length() + gradient.abs() * (vec(size).abs() * 0.5).length();
        for id in self.nearby(&probe.bounds.merged(&at(1.)?.bounds)) {
            let b = &self.parts[&id];
            let inside = query::intersection_test(
                &probe.pose,
                probe.shape.as_ref(),
                &b.pose,
                b.shape.as_ref(),
            )
            .is_ok_and(|h| h.intersecting);
            if inside {
                continue;
            }
            if gradient == 0. {
                let opts = ShapeCastOptions {
                    stop_at_penetration: false,
                    ..ShapeCastOptions::with_max_time_of_impact(1.)
                };
                if let Ok(Some(h)) = query::cast_shapes(
                    &b.pose,
                    V::ZERO,
                    b.shape.as_ref(),
                    &probe.pose,
                    d,
                    probe.shape.as_ref(),
                    opts,
                ) {
                    let normal = b.pose.rotation * h.normal1;
                    hits.push((id, h.time_of_impact, normal, b.pose * h.witness1));
                }
                continue;
            }
            // Conservative advancement: the shape cannot reach the part sooner than
            // its distance over the fastest speed of any point on it.
            let mut t = 0.;
            for _ in 0..256 {
                let s = at(t)?;
                let Ok(gap) = query::distance(&b.pose, b.shape.as_ref(), &s.pose, s.shape.as_ref())
                else {
                    break;
                };
                if gap.distance <= 0.001 {
                    if let Ok(Some(c)) =
                        query::contact(&b.pose, b.shape.as_ref(), &s.pose, s.shape.as_ref(), 0.01)
                    {
                        hits.push((id, t, c.normal1, c.point1));
                    }
                    break;
                }
                t += gap.distance / speed;
                if t > 1. {
                    break;
                }
            }
        }
        hits.sort_by(|a, b| a.1.total_cmp(&b.1));
        Ok(hits)
    }
    fn motion(&self, p: V, d: V, r: f32, half: f32) -> Option<(f32, V, u32)> {
        let ext = V::new(r, half, r);
        let capsule = Capsule::new_y((half - r).max(0.), r);
        let mut best = None;
        for id in self.nearby(&Aabb::new(p.min(p + d) - ext, p.max(p + d) + ext)) {
            let b = &self.parts[&id];
            if self.blocks(id)
                && let Some((t, n)) = sweep(b, &capsule, p, d)
                && n.dot(d) < -0.000001
                && best.is_none_or(|(prev, _, _)| t < prev)
            {
                best = Some((t, n, id))
            }
        }
        best
    }
    // `walkable` is the cosine of the steepest slope the character stands on and
    // walks up. On such a surface it keeps its horizontal velocity, rising or
    // falling with the slope, and gravity does not slide it; a steeper one
    // deflects it, so it slides off.
    // The cosine of the steepest face that can be ground, about 78 degrees, so a
    // wall tilted a few degrees off vertical stays a wall.
    const STEEPEST: f32 = 0.2;
    // The normal of the part's face that a contact at `at` with normal `n` lies on,
    // where a ray back along the normal meets the surface square on.
    fn on_face(&self, id: u32, at: V, n: V) -> Option<V> {
        let b = &self.parts[&id];
        b.shape
            .cast_ray_and_get_normal(&b.pose, &Ray::new(at + n * 0.05, -n), 0.1, true)
            .map(|hit| hit.normal)
            .filter(|face| face.dot(n) > 0.995)
    }
    // The character's capsule runs from its feet, `stand` below the root, to the
    // top of its head, 2.3 studs above the root at scale 1.
    fn step(
        &self,
        mut p: V,
        mut v: V,
        dt: f32,
        scale: f32,
        stand: f32,
        walkable: f32,
    ) -> (V, V, u32) {
        let half = ((2.3 * scale + stand) / 2.).max(0.05 * scale);
        let r = (1.05 * scale).min(half);
        let offset = V::Y * (2.3 * scale - half);
        p += offset;
        // A capsule that starts inside solids, as after a teleport into a floor, is
        // pushed out the shortest way, deepest overlap first, as Roblox separates
        // overlapping parts; sweeps from inside a part would pass through it.
        let capsule = Capsule::new_y((half - r).max(0.), r);
        for _ in 0..3 {
            let pose = Pose::from_translation(p);
            let mut deepest: Option<(f32, V)> = None;
            for id in self.nearby(&capsule.compute_aabb(&pose)) {
                let b = &self.parts[&id];
                if self.blocks(id)
                    && let Ok(Some(c)) =
                        query::contact(&b.pose, b.shape.as_ref(), &pose, &capsule, 0.)
                    && c.dist < -0.02
                    && deepest.is_none_or(|(d, _)| c.dist < d)
                {
                    deepest = Some((c.dist, c.normal1))
                }
            }
            let Some((depth, n)) = deepest else { break };
            p += n * (0.003 - depth);
        }
        let mut left = dt;
        let mut floor = 0;
        for _ in 0..4 {
            let d = v * left;
            if d.length_squared() < 1e-12 {
                break;
            }
            let Some((t, mut n, id)) = self.motion(p, d, r, half) else {
                p += d;
                // A fast sweep can also graze past the ground it ends in, so what it
                // sank into is looked for straight down.
                let down = V::Y * d.y;
                if d.y < 0.
                    && -d.y < 0.1 * d.length()
                    && let Some((t, n, id)) = self.motion(p - down, down, r, half)
                    && n.y >= walkable.max(Self::STEEPEST)
                {
                    p += V::Y * (0.003 / n.y - d.y * (1. - t));
                    floor = id;
                    v.y = 0.;
                }
                break;
            };
            // Try stepping onto a low ledge only from a supported stance.
            // A slope counts only where the capsule rests on a part's face; at an
            // edge or corner the contact normal tilts between faces, so it keeps
            // the old ground test and slides over the edge.
            let exact = if n.y > 0. {
                self.on_face(id, p + d * t - V::Y * (half - r) - n * r, n)
            } else {
                None
            };
            // A fast sweep's normal tilts a degree or two off the face's own, which at
            // 50 studs a second or more would throw the character off the ground.
            n = exact.unwrap_or(n);
            let face = exact.is_some();
            let floor_like = face && n.y >= walkable.max(Self::STEEPEST);
            if n.y < 0.5
                && !floor_like
                && v.y <= 0.
                && v.y > -12.
                && (d.x * d.x + d.z * d.z) > 0.00001
            {
                let up = V::Y * 1.45 * scale;
                let flat = d.with_y(0.);
                if self
                    .motion(p, -V::Y * 0.12, r, half)
                    .is_some_and(|(_, n, _)| n.y >= walkable)
                    && self.motion(p, up, r, half).is_none()
                    && self.motion(p + up, flat, r, half).is_none()
                    && let Some((f, support, part)) = self.motion(p + up + flat, -up, r, half)
                    && support.y >= walkable
                {
                    p += flat + up * (1. - f) + V::Y * 0.003;
                    floor = part;
                    v.y = 0.;
                    break;
                }
            }
            left *= 1. - t;
            // An edge under the capsule that it walks into, as after stepping up onto
            // a ledge, is ridden over like a slope, as a humanoid's legs carry it
            // onto a step, rather than sliding the capsule back off it.
            let over = !face && n.y >= Self::STEEPEST && n.x * v.x + n.z * v.z < 0.;
            if floor_like || over {
                // Rise off the surface rather than step back along its normal, and
                // keep the horizontal velocity, rising or falling with the slope.
                p += d * t + V::Y * (0.003 / n.y);
                floor = id;
                v.y = -(n.x * v.x + n.z * v.z) / n.y;
            } else {
                p += d * t + n * 0.003;
                if !face && n.y > 0.65 {
                    floor = id;
                }
                v -= n * v.dot(n).min(0.);
            }
        }
        (p - offset, v, floor)
    }
}
fn sweep(b: &Body, s: &dyn Shape, p: V, d: V) -> Option<(f32, V)> {
    let opts = ShapeCastOptions {
        stop_at_penetration: false,
        ..ShapeCastOptions::with_max_time_of_impact(1.)
    };
    let h = query::cast_shapes(
        &b.pose,
        V::ZERO,
        b.shape.as_ref(),
        &Pose::from_translation(p),
        d,
        s,
        opts,
    )
    .ok()??;
    Some((h.time_of_impact, b.pose.rotation * h.normal1))
}

fn bind(lua: &Lua, host: &Table) -> Result<()> {
    let w = Rc::new(RefCell::new(World::default()));
    let scene = w.clone();
    host.set(
        "upsert",
        lua.create_function(
            move |_,
                  (id, cf, size, kind, solid, view): (
                u32,
                Ref<CFrame>,
                Ref<Vector3>,
                String,
                bool,
                Option<u32>,
            )| {
                let b = Body::new(&cf, &size, &kind, solid)?;
                let mut world = scene.borrow_mut();
                if let Some(view) = view {
                    world.owners.insert(id, view);
                }
                world.change(id, Some(b));
                Ok(())
            },
        )?,
    )?;
    // look(n) sets whose parts queries see and returns whose they saw.
    let scene = w.clone();
    host.set(
        "look",
        lua.create_function(move |_, view: u32| Ok(scene.borrow().view.replace(view)))?,
    )?;
    // hide(view, id, hidden) hides one of the server's parts from a client.
    let scene = w.clone();
    host.set(
        "hide",
        lua.create_function(move |_, (view, id, hidden): (u32, u32, bool)| {
            let mut world = scene.borrow_mut();
            if hidden {
                world.hidden.insert((view, id));
            } else {
                world.hidden.remove(&(view, id));
            }
            Ok(())
        })?,
    )?;
    // The point on a part's shape nearest to a position; a position inside is kept.
    host.set(
        "closestPoint",
        lua.create_function(
            |_, (cf, size, kind, p): (Ref<CFrame>, Ref<Vector3>, String, Ref<Vector3>)| {
                let b = Body::new(&cf, &size, &kind, true)?;
                Ok(lua_vec(b.shape.project_point(&b.pose, vec(&p), true).point))
            },
        )?,
    )?;
    // The distance between two shapes, 0 when they touch or overlap.
    host.set(
        "shapeGap",
        lua.create_function(
            |_,
             (a, asize, akind, b, bsize, bkind): (
                Ref<CFrame>,
                Ref<Vector3>,
                String,
                Ref<CFrame>,
                Ref<Vector3>,
                String,
            )| {
                let a = Body::new(&a, &asize, &akind, true)?;
                let b = Body::new(&b, &bsize, &bkind, true)?;
                parry3d::query::distance(&a.pose, &*a.shape, &b.pose, &*b.shape)
                    .map(|d| d.distance)
                    .map_err(|e| mlua::Error::runtime(e.to_string()))
            },
        )?,
    )?;
    let scene = w.clone();
    host.set(
        "remove",
        lua.create_function(move |_, id: u32| {
            let mut world = scene.borrow_mut();
            world.change(id, None);
            world.owners.remove(&id);
            Ok(())
        })?,
    )?;
    let scene = w.clone();
    host.set(
        "cast",
        lua.create_function(move |lua, (p, d, r): (Ref<Vector3>, Ref<Vector3>, f32)| {
            let hits = scene.borrow().ray(vec(&p), vec(&d), r);
            let out = lua.create_table()?;
            for (i, (id, t, n)) in hits.into_iter().enumerate() {
                out.raw_set(3 * i + 1, id)?;
                out.raw_set(3 * i + 2, t)?;
                out.raw_set(3 * i + 3, lua_vec(n))?;
            }
            Ok(out)
        })?,
    )?;
    let scene = w.clone();
    host.set(
        "shapecast",
        lua.create_function(
            move |lua,
                  (cf, size, kind, d, border, gradient): (
                Ref<CFrame>,
                Ref<Vector3>,
                String,
                Ref<Vector3>,
                Option<f32>,
                Option<f32>,
            )| {
                let hits = scene.borrow().shapecast(
                    &cf,
                    &size,
                    &kind,
                    border.unwrap_or(0.),
                    gradient.unwrap_or(0.),
                    vec(&d),
                )?;
                let out = lua.create_table()?;
                for (i, (id, t, n, at)) in hits.into_iter().enumerate() {
                    out.raw_set(4 * i + 1, id)?;
                    out.raw_set(4 * i + 2, t)?;
                    out.raw_set(4 * i + 3, lua_vec(n))?;
                    out.raw_set(4 * i + 4, lua_vec(at))?;
                }
                Ok(out)
            },
        )?,
    )?;
    let scene = w.clone();
    host.set(
        "overlap",
        lua.create_function(
            move |_, (cf, size, kind, border): (Ref<CFrame>, Ref<Vector3>, String, Option<f32>)| {
                let probe = Body::probe(&cf, &size, &kind, false, border.unwrap_or(0.), 1.)?;
                let world = scene.borrow();
                let mut list = world.nearby(&probe.bounds);
                list.retain(|id| {
                    let b = &world.parts[id];
                    query::intersection_test(
                        &probe.pose,
                        probe.shape.as_ref(),
                        &b.pose,
                        b.shape.as_ref(),
                    )
                    .is_ok_and(|h| h.intersecting)
                });
                Ok(list)
            },
        )?,
    )?;
    // `ignore` lists parts the character passes through: its own. `stand` is how
    // far above its feet the root stands, 3 studs at scale 1 by default.
    let scene = w.clone();
    host.set(
        "step",
        lua.create_function(
            move |_,
                  (p, v, dt, scale, walkable, ignore, stand): (
                Ref<Vector3>,
                Ref<Vector3>,
                f32,
                f32,
                Option<f32>,
                Option<Vec<u32>>,
                Option<f32>,
            )| {
                let walkable = walkable.unwrap_or(0.65);
                let stand = stand.unwrap_or(3. * scale);
                let world = scene.borrow();
                if let Some(ids) = ignore {
                    world.ignore.replace(ids.into_iter().collect());
                }
                let (p, v, id) = world.step(vec(&p), vec(&v), dt, scale, stand, walkable);
                world.ignore.borrow_mut().clear();
                Ok((lua_vec(p), lua_vec(v), id))
            },
        )?,
    )?;
    // Whether an agent can still stand at a waypoint.
    let scene = w.clone();
    host.set(
        "pathStands",
        lua.create_function(
            move |_, (at, r, h, ignore, water): (Ref<Vector3>, f32, f32, Vec<u32>, Vec<u32>)| {
                let world = scene.borrow();
                world.ignore.replace(ignore.into_iter().collect());
                let costs = Costs {
                    water: water.into_iter().collect(),
                    ..Costs::default()
                };
                let stands = paths::Search::new(&world, &costs, r, h, false).stands(vec(&at));
                world.ignore.borrow_mut().clear();
                Ok(stands)
            },
        )?,
    )?;
    // opts holds the search's weights: parts = {[id] = cost} by material,
    // regions = {{cf, size, cost}}, ignore = {id} for PassThrough modifiers and
    // links = {{a, b, cost}}, one per direction.
    host.set(
        "path",
        lua.create_function(
            move |lua,
                  (p, q, r, h, jump, spacing, opts): (
                Ref<Vector3>,
                Ref<Vector3>,
                f32,
                f32,
                bool,
                f32,
                Option<Table>,
            )| {
                if !(r > 0. && h > 0. && h <= 100. && r <= 100.) || spacing.is_nan() {
                    return Err(Error::runtime("Invalid agent parameters"));
                }
                let mut costs = Costs {
                    least: 1.,
                    ..Costs::default()
                };
                let mut ignore = HashSet::new();
                let world = w.borrow();
                if let Some(opts) = opts {
                    if let Some(parts) = opts.get::<Option<Table>>("parts")? {
                        for pair in parts.pairs::<u32, f32>() {
                            let (id, c) = pair?;
                            costs.parts.insert(id, c.max(0.));
                        }
                    }
                    if let Some(regions) = opts.get::<Option<Table>>("regions")? {
                        for region in regions.sequence_values::<Table>() {
                            let region = region?;
                            let cf: Ref<CFrame> = region.get("cf")?;
                            let size: Ref<Vector3> = region.get("size")?;
                            let body = Body::probe(&cf, &size, "Block", false, 0., 1.)?;
                            costs
                                .regions
                                .push((body, region.get::<f32>("cost")?.max(0.)));
                        }
                    }
                    if let Some(ids) = opts.get::<Option<Vec<u32>>>("water")? {
                        costs.water.extend(ids);
                    }
                    if let Some(ids) = opts.get::<Option<Vec<u32>>>("ignore")? {
                        ignore.extend(ids);
                    }
                    world.ignore.replace(ignore);
                    if let Some(links) = opts.get::<Option<Table>>("links")? {
                        for (n, link) in links.sequence_values::<Table>().enumerate() {
                            let link = link?;
                            let a: Ref<Vector3> = link.get("a")?;
                            let b: Ref<Vector3> = link.get("b")?;
                            let c = link.get::<f32>("cost")?.max(0.);
                            costs.links.push((vec(&a), vec(&b), c, n as u32));
                        }
                    }
                }
                let all = costs
                    .parts
                    .values()
                    .chain(costs.regions.iter().map(|r| &r.1));
                for c in all.chain(costs.links.iter().map(|l| &l.2)) {
                    costs.least = costs.least.min(*c);
                }
                let route =
                    paths::Search::new(&world, &costs, r, h, jump).path(vec(&p), vec(&q), spacing);
                world.ignore.borrow_mut().clear();
                let out = lua.create_table()?;
                for (i, paths::Way { at, kind, part }) in route.into_iter().enumerate() {
                    let wp = lua.create_table()?;
                    wp.set("Position", lua_vec(at))?;
                    wp.set("jump", kind == 1)?;
                    wp.set("part", part)?;
                    if kind >= 2 {
                        wp.set("link", kind - 1)?;
                    }
                    out.raw_set(i + 1, wp)?;
                }
                Ok(out)
            },
        )?,
    )?;
    Ok(())
}
impl World {
    fn blocks(&self, id: u32) -> bool {
        self.parts[&id].solid && !self.ignore.borrow().contains(&id)
    }
}
