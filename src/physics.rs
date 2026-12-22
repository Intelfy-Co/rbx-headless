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
    host.set(
        "physics",
        lua.load(include_str!("physics.luau"))
            .set_name("@physics")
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
    cmp::Reverse,
    collections::{BinaryHeap, HashMap, HashSet},
    rc::Rc,
};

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
}
// What one path search weighs: material costs by part, labeled modifier
// regions, and PathfindingLinks as (from, to, cost, link number).
#[derive(Default)]
struct Costs {
    parts: HashMap<u32, f32>,
    regions: Vec<(Body, f32)>,
    links: Vec<(V, V, f32, u32)>,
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
    host.set("upsert",lua.create_function(move |_,(id,cf,size,kind,solid):(u32,Ref<CFrame>,Ref<Vector3>,String,bool)|{
    let b=Body::new(&cf,&size,&kind,solid)?;
    scene.borrow_mut().change(id,Some(b)); Ok(())
 })?)?;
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
            scene.borrow_mut().change(id, None);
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
    // Whether an agent can still move between two waypoint feet positions,
    // by the same test the path search used to link them.
    let scene = w.clone();
    host.set(
        "pathClear",
        lua.create_function(
            move |_,
                  (a, b, r, h, jump, ignore): (
                Ref<Vector3>,
                Ref<Vector3>,
                f32,
                f32,
                bool,
                Option<Vec<u32>>,
            )| {
                let agent = Agent {
                    radius: r,
                    half: h.max(2. * r) * 0.5,
                    jump,
                };
                let world = scene.borrow();
                world
                    .ignore
                    .replace(ignore.unwrap_or_default().into_iter().collect());
                let clear = world.transition(vec(&a), vec(&b), agent, false).is_some();
                world.ignore.borrow_mut().clear();
                Ok(clear)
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
                if !(r > 0. && h > 0. && h <= 100. && r <= 100. && spacing > 0.) {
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
                            let body = Body::probe(&cf, &size, "Block", false, 0.2, 1.)?;
                            costs
                                .regions
                                .push((body, region.get::<f32>("cost")?.max(0.)));
                        }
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
                            if let (Some(a), Some(b)) =
                                (world.endpoint(vec(&a)), world.endpoint(vec(&b)))
                            {
                                let c = link.get::<f32>("cost")?.max(0.);
                                costs.links.push((a, b, c, n as u32));
                            }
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
                let route = world.path(vec(&p), vec(&q), r, h.max(2. * r), jump, spacing, &costs);
                world.ignore.borrow_mut().clear();
                let out = lua.create_table()?;
                for (i, (at, kind)) in route.into_iter().enumerate() {
                    let wp = lua.create_table()?;
                    wp.set("Position", lua_vec(at))?;
                    wp.set("jump", kind == 1)?;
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
#[derive(Clone, Copy)]
struct Agent {
    radius: f32,
    half: f32,
    jump: bool,
}
impl Agent {
    fn rise(self) -> f32 {
        if self.jump { 5. } else { 1.5 }
    }
}

// A bounded, lazy height graph. Probe only cells reached by this search.
// Check swept clearance between nodes as well as the landing surface.
impl World {
    fn blocks(&self, id: u32) -> bool {
        self.parts[&id].solid && !self.ignore.borrow().contains(&id)
    }
    // The solid part a floor point stands on.
    fn floor_under(&self, at: V) -> Option<u32> {
        let start = at + V::Y * 0.25;
        let down = -V::Y * 0.6;
        let mut best: Option<(f32, u32)> = None;
        for id in self.nearby(&Aabb::new(start + down, start)) {
            let b = &self.parts[&id];
            if self.blocks(id)
                && let Some(t) = b.shape.cast_ray(&b.pose, &Ray::new(start, down), 1., true)
                && best.is_none_or(|(prev, _)| t < prev)
            {
                best = Some((t, id))
            }
        }
        best.map(|(_, id)| id)
    }
    // A modifier region's cost, the highest where regions overlap, or else the
    // cost of the floor's material. Infinite cost means impassable.
    fn cost_at(&self, at: V, costs: &Costs) -> f32 {
        let probe = at + V::Y * 0.1;
        let mut region: Option<f32> = None;
        for (b, c) in &costs.regions {
            if b.shape.contains_point(&b.pose, probe) {
                region = Some(region.map_or(*c, |r: f32| r.max(*c)));
            }
        }
        if let Some(c) = region {
            return c;
        }
        if costs.parts.is_empty() {
            return 1.;
        }
        self.floor_under(at)
            .and_then(|id| costs.parts.get(&id).copied())
            .unwrap_or(1.)
    }
    fn ground(&self, at: V, rise: f32, depth: f32) -> Option<V> {
        let start = at + V::Y * (rise + 0.1);
        let down = -V::Y * (rise + depth);
        let mut best = None;
        for id in self.nearby(&Aabb::new(start + down, start)) {
            let b = &self.parts[&id];
            if self.blocks(id)
                && let Some(hit) =
                    b.shape
                        .cast_ray_and_get_normal(&b.pose, &Ray::new(start, down), 1., true)
                && hit.normal.y > 0.64
                && best.is_none_or(|t| t > hit.time_of_impact)
            {
                best = Some(hit.time_of_impact)
            }
        }
        Some(start + down * best?)
    }

    fn endpoint(&self, at: V) -> Option<V> {
        // Some callers supply a platform's position, which can sit just
        // inside the supporting part. Project up only from *inside* a solid,
        // never onto an unrelated floor or a ceiling above the endpoint.
        let mut support = None;
        for id in self.nearby(&Aabb::new(at, at)) {
            let b = &self.parts[&id];
            if !self.blocks(id) || !b.shape.contains_point(&b.pose, at) {
                continue;
            }
            let ray = Ray::new(at + V::Y * 1.6, -V::Y);
            let hit = b.shape.cast_ray_and_get_normal(&b.pose, &ray, 1.61, true)?;
            if hit.normal.y < 0.64 || hit.time_of_impact < 0.099 {
                return None;
            }
            let y = at.y + 1.6 - hit.time_of_impact;
            support = Some(support.map_or(y, |prev: f32| prev.max(y)));
        }
        support
            .map(|y| at.with_y(y))
            .or_else(|| self.ground(at, 0.5, 40.))
    }

    fn surface(&self, at: V, r: f32, height: f32, rise: f32) -> Option<V> {
        let floor = self.ground(at, rise, 12.)?;
        self.stance(floor, r, height)
    }

    fn stance(&self, floor: V, r: f32, height: f32) -> Option<V> {
        // A vertical ray hits the centre of a ramp. A capsule at that
        // height can still clip the uphill face, or an adjacent stair tread.
        // Solve for contact from above, within a single walking step.
        let half = height * 0.5;
        let capsule = Capsule::new_y(half - r, r);
        let center = floor + V::Y * (half + 0.06);
        let fits = |pos| {
            let pose = Pose::from_translation(pos);
            self.nearby(&capsule.compute_aabb(&pose))
                .into_iter()
                .all(|id| {
                    let b = &self.parts[&id];
                    !self.blocks(id)
                        || query::intersection_test(&pose, &capsule, &b.pose, b.shape.as_ref())
                            .is_ok_and(|hit| !hit.intersecting)
                })
        };
        if fits(center) {
            return Some(floor);
        }
        let lift = V::Y * 1.5;
        if !fits(center + lift) {
            return None;
        }
        let (t, n, _) = self.motion(center + lift, -lift, r, half)?;
        if n.y < 0.64 {
            return None;
        }
        let raised = floor + lift * (1. - t) + V::Y * 0.06;
        fits(raised + V::Y * (half + 0.06)).then_some(raised)
    }
    // For a point too close to an obstacle to stand on, consider
    // supported approach points all around it, not only along the last
    // grid edge. The line of sight check keeps walls between rooms solid.
    fn approaches(&self, target: V, r: f32, h: f32) -> Vec<V> {
        if let Some(pt) = self.stance(target, r, h) {
            return vec![pt];
        }
        let mut out = vec![];
        let chest = V::Y * (h * 0.5);
        let center = target + chest;
        // A ledge near the target can be higher than a walking step.
        // Allow a supported point on its lip if the target remains visible.
        let reach = (h * 0.5).clamp(1.5, 4.);
        for k in 0..16 {
            let (x, z) = (k as f32 * std::f32::consts::TAU / 16.).sin_cos();
            for scale in [0.5, 0.8, 1.] {
                let pos = target + V::new(x, 0., z) * ((r + 0.5) * scale);
                if let Some(foot) = self
                    .surface(pos, r, h, 1.5)
                    .filter(|foot| (foot.y - target.y).abs() <= reach)
                    .or_else(|| self.surface(pos, r, h, reach))
                    && (foot.y - target.y).abs() <= reach
                    && !self
                        .ray(foot + chest, center - (foot + chest), 0.)
                        .iter()
                        .any(|(id, _, _)| self.blocks(*id))
                {
                    out.push(foot);
                    break;
                }
            }
        }
        out
    }
    // Each waypoint's kind is 0 for a walk, 1 for a jump and 2 + n for the end of
    // link n.
    #[allow(clippy::too_many_arguments)]
    fn path(
        &self,
        from: V,
        to: V,
        r: f32,
        h: f32,
        jump: bool,
        spacing: f32,
        costs: &Costs,
    ) -> Vec<(V, u32)> {
        if !from.is_finite() || !to.is_finite() || from.distance(to) > 3000.0 {
            return vec![];
        }
        // Project endpoints independently of the maximum drop between steps.
        // In particular a jumping character can ask for a route to another
        // airborne character. Never treat empty air as a walkable surface.
        let Some(start) = self.endpoint(from) else {
            return vec![];
        };
        let Some(goal) = self.endpoint(to) else {
            return vec![];
        };
        // A root may be closer to a wall than the requested agent radius.
        // Start at the nearest visible, supported stance instead of sweeping
        // the capsule out of an initial penetration through a wall.
        let Some(start) = self.approaches(start, r, h).into_iter().min_by(|a, b| {
            a.distance_squared(start)
                .total_cmp(&b.distance_squared(start))
        }) else {
            return vec![];
        };
        let goals = self.approaches(goal, r, h);
        if goals.is_empty() {
            return vec![];
        }
        let step = spacing.clamp(1., 4.);
        let route = self.grid_path(
            (from, start),
            (goal, &goals),
            r,
            h,
            jump,
            (step, spacing),
            costs,
        );
        if route.is_empty() && step > 2. {
            // The coarse lattice may straddle a narrow doorway. Retry at
            // half the grid spacing with the same capsule and search budget.
            self.grid_path(
                (from, start),
                (goal, &goals),
                r,
                h,
                jump,
                (step * 0.5, spacing),
                costs,
            )
        } else {
            route
        }
    }
    // Some(true) marks a jump, Some(false) a walk. An invalid transition
    // must be rejected both during expansion and on the final off-grid edge.
    fn transition(&self, a: V, b: V, agent: Agent, skipped_cell: bool) -> Option<bool> {
        let dy = b.y - a.y;
        if dy > agent.rise() + 0.001 || dy < -12. {
            return None;
        }
        let travel = (b - a).with_y(0.);
        let offset = V::Y * (agent.half + 0.08);
        let blocked = |pos: V, delta: V| {
            self.motion(pos + offset, delta, agent.radius, agent.half)
                .is_some()
        };
        let top = a.y.max(b.y);
        // Sweep vertically too, so a drop can't pass through a bridge deck.
        let low = if dy > 0. { a } else { b };
        if (dy.abs() > 0.001 && blocked(low, V::Y * dy.abs())) || blocked(a.with_y(top), travel) {
            return None;
        }
        // Swept clearance alone allows walking across empty air. Check
        // for support between landings, including on the last edge.
        let hop = skipped_cell
            || dy > 1.5
            || (dy.abs() <= 1.5
                && travel.length_squared() > 1.
                && [0.5, 0.25, 0.75]
                    .into_iter()
                    .any(|t| self.ground(a + (b - a) * t, 1.5, 1.6).is_none()));
        if hop {
            if !agent.jump {
                return None;
            }
            // Approximate the jump envelope with an upper sweep. Check
            // headroom above takeoff and landing as well as over the gap.
            let apex = top.max(a.y + 2.);
            if apex > top
                && (blocked(a.with_y(top), V::Y * (apex - top))
                    || blocked(b.with_y(top), V::Y * (apex - top))
                    || blocked(a.with_y(apex), travel))
            {
                return None;
            }
        }
        Some(hop)
    }
    #[allow(clippy::too_many_arguments)]
    fn grid_path(
        &self,
        (from, start): (V, V),
        (to, goals): (V, &[V]),
        r: f32,
        h: f32,
        jump: bool,
        (step, spacing): (f32, f32),
        costs: &Costs,
    ) -> Vec<(V, u32)> {
        let agent = Agent {
            radius: r,
            half: h * 0.5,
            jump,
        };
        let rise = agent.rise();
        let horiz = V::new(1., 0., 1.);
        let origin = start * horiz;
        let dist = |a: V| ((to - a) * horiz).length();

        // Two floors can share the same horizontal cell. Quantize the
        // support height to absorb small differences in ray intersections.
        let layer = |y: f32| (y * 4.).round() as i32;
        let root = (0, 0, layer(start.y));
        let mut nodes = HashMap::from([(root, (start, root, 0i64, 0u32))]);
        let mut open = BinaryHeap::from([Reverse((0i64, 0i64, root))]);
        let guess = |a: V| (dist(a) * 100. / step * costs.least) as i64;
        let cell_of = |a: V| {
            let d = (a - origin) / step;
            (d.x.round() as i32, d.z.round() as i32, layer(a.y))
        };
        let mut samples = HashMap::new();
        let half = h * 0.5;
        while let Some(Reverse((_, cost, cell))) = open.pop() {
            let (here, _, g, _) = nodes[&cell];
            if cost != g {
                continue;
            }
            let end = if dist(here) <= step * 1.45 + r + 0.5 {
                goals
                    .iter()
                    .copied()
                    .filter(|pt| ((*pt - here) * horiz).length() <= step * 1.45)
                    .filter_map(|pt| {
                        self.transition(here, pt, agent, false)
                            .map(|hop| (pt, u32::from(hop)))
                    })
                    .min_by(|a, b| {
                        let score = |pt: V| (pt - here).length() + dist(pt);
                        score(a.0).total_cmp(&score(b.0))
                    })
            } else {
                None
            };
            if let Some((last, hop)) = end {
                let mut rev = if last.distance_squared(here) > 1e-6 || cell == root {
                    vec![(last + V::Y * half, hop)]
                } else {
                    vec![]
                };
                let mut c = cell;
                while c != root {
                    let (pt, prev, _, hop) = nodes[&c];
                    rev.push((pt + V::Y * half, hop));
                    // A link ends here: walk to its start first.
                    if hop >= 2
                        && let Some(link) = costs.links.iter().find(|l| l.3 + 2 == hop && l.1 == pt)
                    {
                        rev.push((link.0 + V::Y * half, 0));
                    }
                    c = prev;
                }
                if (origin - from * horiz).length_squared() > 0.001 {
                    rev.push((start + V::Y * half, 0));
                }
                rev.push((from, 0));
                rev.reverse();
                // The search resolution is independent of waypoint spacing.
                // Collapse straight level runs only. Keep every turn, ledge
                // and jump so the simplified route stays on the tested path.
                if spacing <= step || rev.len() < 3 {
                    return rev;
                }
                let mut path = vec![rev[0]];
                for segment in rev.windows(3) {
                    let [(a, _), (b, hop), (c, next_hop)] = segment else {
                        unreachable!()
                    };
                    let anchor = path.last().unwrap().0;
                    let ab = *b - *a;
                    let bc = *c - *b;
                    if *hop != 0
                        || *next_hop != 0
                        || ab.y.abs() > 0.01
                        || bc.y.abs() > 0.01
                        || ab.dot(bc) <= 0.
                        || ab.cross(bc).length_squared() > 1e-6
                        || anchor.distance(*c) > spacing
                    {
                        path.push((*b, *hop));
                    }
                }
                path.push(*rev.last().unwrap());
                return path;
            }
            if samples.len() > 4500 {
                break;
            }
            // A link starting within one grid step leads straight to its end.
            for &(a, b, weight, n) in &costs.links {
                if weight.is_finite()
                    && ((a - here) * horiz).length() <= step * 1.45
                    && (a.y - here.y).abs() <= rise
                    && self.transition(here, a, agent, false) == Some(false)
                {
                    let key = cell_of(b);
                    let travel = (a - here).length() * 100. / step;
                    let ride = (b - a).length() * 100. / step * weight;
                    let new_cost = cost + (travel + ride).round() as i64;
                    if key != cell && nodes.get(&key).is_none_or(|v| v.2 > new_cost) {
                        nodes.insert(key, (b, cell, new_cost, n + 2));
                        open.push(Reverse((new_cost + guess(b), new_cost, key)));
                    }
                }
            }
            for dx in -1i32..=1 {
                for dz in -1i32..=1 {
                    if dx == 0 && dz == 0 {
                        continue;
                    }
                    let edge = if dx * dz == 0 { 100 } else { 141 };
                    // A short jump can span more than one fine grid cell.
                    // Only look past a void or drop. A normal landing, even
                    // an obstructed one, ends this direction's search.
                    let range = if jump {
                        (6. / (step * edge as f32 / 100.)).floor() as i32
                    } else {
                        1
                    };
                    for stride in 1..=range {
                        let x = cell.0 + dx * stride;
                        let z = cell.1 + dz * stride;
                        let at = origin + V::new(x as f32 * step, here.y, z as f32 * step);
                        let sample = samples
                            .entry((x, z, layer(here.y)))
                            .or_insert_with(|| self.surface(at, r, h, rise));
                        let Some(next) = *sample else { continue };
                        let drop = here.y - next.y > 1.5;
                        if stride > 1 && drop {
                            continue;
                        }
                        let key = (x, z, layer(next.y));
                        let weight = self.cost_at(next, costs);
                        let score = cost + ((stride * edge) as f32 * weight).round() as i64;
                        if weight.is_finite()
                            && nodes.get(&key).is_none_or(|v| v.2 > score)
                            && let Some(hop) = self.transition(here, next, agent, stride > 1)
                        {
                            let new_cost = score + if hop { 40 } else { 0 };
                            if nodes.get(&key).is_none_or(|v| v.2 > new_cost) {
                                nodes.insert(key, (next, cell, new_cost, u32::from(hop)));
                                open.push(Reverse((new_cost + guess(next), new_cost, key)));
                            }
                        }
                        if !drop {
                            break;
                        }
                    }
                }
            }
        }
        vec![]
    }
}
