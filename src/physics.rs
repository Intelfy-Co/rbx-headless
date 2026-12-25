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
        "reads",
        lua.load(include_str!("reads.luau"))
            .set_name("@reads")
            .eval::<Function>()?,
    )?;
    host.set(
        "physics",
        lua.load(include_str!("physics.luau"))
            .set_name("@physics")
            .eval::<Function>()?,
    )?;
    host.set(
        "sides",
        lua.load(include_str!("sides.luau"))
            .set_name("@sides")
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
    crate::terrain::bind(lua, host)?;
    crate::dynamics::bind(lua, host)
}

use lune_roblox::datatypes::types::{CFrame, Vector3};
use mlua::{Error, Result, UserDataRef as Ref};
use parry3d::{
    bounding_volume::{Aabb, BoundingVolume},
    math::{Pose, Rot3, Vector as V},
    query::{self, ContactManifold, PersistentQueryDispatcher, ShapeCastOptions},
    shape::{Ball, Cuboid, Shape, SharedShape, TriMesh, Triangle},
};
use std::{
    cell::RefCell,
    collections::{HashMap, HashSet},
    rc::Rc,
};

#[path = "exact.rs"]
mod exact;
#[path = "navmesh.rs"]
mod navmesh;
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
    // The way its sides point, exactly as its CFrame has it.
    sides: [V; 3],
    pub(crate) shape: SharedShape,
    bounds: Aabb,
    solid: bool,
    // Of a union or a mesh.
    carved: bool,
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
        let sides =
            [cf.0.x_axis, cf.0.y_axis, cf.0.z_axis].map(|v| V::from_array(v.truncate().to_array()));
        if let Some(surface) = crate::terrain::surface(kind) {
            return Ok(Self {
                pose: Pose::IDENTITY,
                sides,
                shape: surface.shape.clone(),
                bounds: surface.shape.compute_local_aabb(),
                solid,
                carved: false,
            });
        }
        let half = vec(size).abs() * 0.5 * scale;
        if !pose.is_finite() || !half.is_finite() || !border.is_finite() {
            return Err(Error::runtime("nonfinite collision geometry"));
        }
        let h = half.max(V::splat(0.0001));
        if let Some(shape) = crate::solid::shape(kind, h * 2., border.max(0.)) {
            let bounds = shape.compute_aabb(&pose);
            return Ok(Self {
                pose,
                sides,
                shape,
                bounds,
                solid,
                carved: true,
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
            sides,
            shape,
            bounds,
            solid,
            carved: false,
        })
    }
}
#[derive(Default)]
struct World {
    parts: HashMap<u32, Body>,
    // Colliding parts of living characters' bodies: others stand on them and climb them,
    // but meet them side by side in Luau.
    flesh: HashSet<u32>,
    grid: HashMap<Cell, Vec<u32>>,
    large: Vec<u32>,
    // Parts a character passes through while it moves: its own.
    ignore: RefCell<HashSet<u32>>,
    // Solid parts welded to the character that moves now, from its root's middle.
    worn: RefCell<Vec<Boxed>>,
    // A client sees the server's parts, but for those whose copies it changed, and
    // its own, which nobody else sees. Views are numbered from 1; 0 is the server's.
    view: std::cell::Cell<u32>,
    owners: HashMap<u32, u32>,
    hidden: HashSet<(u32, u32)>,
    // What parts are made of, but for the first material.
    areas: HashMap<u32, u32>,
    // The ground as path searches found it, while it stays the same.
    ground: RefCell<paths::Ground>,
    order: RefCell<crate::order::Order>,
}
// What a PathfindingModifier marks: a shape, what it was made from, and its label's area.
struct Region {
    body: Body,
    from: (String, V),
    area: u32,
    // Whether solids are open where it is.
    pass: bool,
}
impl PartialEq for Region {
    fn eq(&self, other: &Self) -> bool {
        let key = |r: &Self| (r.area, r.pass, r.body.pose);
        key(self) == key(other) && self.from == other.from
    }
}
// A PathfindingLink's ends and what a stud of it costs.
struct Link {
    from: V,
    to: V,
    cost: f32,
    // Whether it goes back as well.
    both: bool,
}
// What one path search weighs: the cost of a stud of each area that has one, labeled
// modifier regions, and links.
struct Costs {
    areas: HashMap<u32, f32>,
    regions: Rc<Vec<Region>>,
    links: Vec<Link>,
    // The trusses an agent may climb, and what a stud of that costs.
    trusses: Vec<u32>,
    climb: f32,
    water: HashSet<u32>,
    // What a stud of a jump costs.
    jump: f32,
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
impl Default for Costs {
    fn default() -> Self {
        Self {
            areas: HashMap::new(),
            regions: Rc::default(),
            links: vec![],
            trusses: vec![],
            climb: 1.,
            water: HashSet::new(),
            jump: 4.,
            least: 1.,
        }
    }
}
impl Costs {
    fn from(opts: &Table) -> Result<Self> {
        let mut costs = Self::default();
        if let Some(c) = opts.get::<Option<f32>>("jump")? {
            costs.jump = c;
        }
        if let Some(areas) = opts.get::<Option<Table>>("areas")? {
            for pair in areas.pairs::<u32, f32>() {
                let (area, c) = pair?;
                costs.areas.insert(area, c);
            }
        }
        if let Some(regions) = opts.get::<Option<Table>>("regions")? {
            let mut marked = vec![];
            for region in regions.sequence_values::<Table>() {
                let region = region?;
                let cf: Ref<CFrame> = region.get("cf")?;
                let size: Ref<Vector3> = region.get("size")?;
                let kind: String = region.get("kind")?;
                marked.push(Region {
                    body: Body::new(&cf, &size, &kind, false)?,
                    from: (kind, vec(&size)),
                    area: region.get("area")?,
                    pass: region.get("pass")?,
                });
            }
            costs.regions = Rc::new(marked);
        }
        if let Some(ids) = opts.get::<Option<Vec<u32>>>("water")? {
            costs.water.extend(ids);
        }
        if let Some(links) = opts.get::<Option<Table>>("links")? {
            for link in links.sequence_values::<Table>() {
                let link = link?;
                let a: Ref<Vector3> = link.get("a")?;
                let b: Ref<Vector3> = link.get("b")?;
                costs.links.push(Link {
                    from: vec(&a),
                    to: vec(&b),
                    cost: link.get::<f32>("cost")?.max(0.),
                    both: link.get("both")?,
                });
            }
        }
        if let Some(ids) = opts.get::<Option<Vec<u32>>>("trusses")? {
            costs.trusses = ids;
            costs.climb = opts.get("climb")?;
        }
        let climb = costs.climb;
        for c in (costs.areas.values())
            .chain(costs.links.iter().map(|l| &l.cost))
            .chain([&climb])
        {
            costs.least = costs.least.min(*c);
        }
        Ok(costs)
    }
    fn of(&self, area: u32) -> f32 {
        self.areas.get(&area).copied().unwrap_or(1.)
    }
}
impl World {
    fn change(&mut self, id: u32, b: Option<Body>) {
        if let Some(old) = self.parts.remove(&id) {
            self.ground.get_mut().changed(id, &old);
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
            self.ground.get_mut().changed(id, &o);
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
    // What a ray or a moving ball meets, from near to far: the part, how much of `d` comes
    // before it, the normal and the place.
    fn ray(&self, p: V, d: V, r: f32) -> Vec<(u32, f32, V, V)> {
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
                // One that ends on a part's surface does not reach it either.
                if b.shape.as_cuboid().is_some() || b.shape.as_ball().is_some() {
                    let middle = b.pose.translation;
                    if let Some((t, n, at)) =
                        exact::surface(b.shape.as_ref(), &b.sides, middle, p, d)
                    {
                        hits.push((id, t, n, at));
                    }
                } else if let Some((t, n)) = exact::ray(b.shape.as_ref(), &b.pose, p, d, 1.)
                    && t < 1.
                {
                    hits.push((id, t, n, p + d * t));
                }
            } else if let Some(mesh) = b.shape.as_trimesh() {
                let ball = (&Ball::new(r) as &dyn Shape, Pose::from_translation(p));
                if let Some((t, n, _)) = over(mesh, ball, ball.0, d, 0.) {
                    hits.push((id, t, n, p + d * t - n * r));
                }
            } else if let Some((t, n)) = sweep(b, &Ball::new(r), &Pose::from_translation(p), d)
                && t > 0.
            {
                let (t, n) = exact::ball(b.shape.as_ref(), &b.pose, p, r, d, t).unwrap_or((t, n));
                if t > 0. && t < 1. {
                    hits.push((id, t, n, p + d * t - n * r));
                }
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
        let (probe, end) = (at(0.)?, at(1.)?);
        // Every point of the unscaled shape moves at most this fast.
        let speed = d.length() + gradient.abs() * (vec(size).abs() * 0.5).length();
        for id in self.nearby(&probe.bounds.merged(&end.bounds)) {
            let b = &self.parts[&id];
            if let Some(mesh) = b.shape.as_trimesh() {
                let from = (probe.shape.as_ref(), probe.pose);
                let hit = over(mesh, from, end.shape.as_ref(), d, gradient);
                hits.extend(hit.map(|(t, n, at)| (id, t, n, at)));
                continue;
            }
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
            if let Some(hit) = exact::solid(
                (b.shape.as_ref(), &b.pose),
                (probe.shape.as_ref(), &probe.pose),
                end.shape.as_ref(),
                d,
                gradient,
            ) {
                hits.extend(hit.map(|(t, n, at)| (id, t, n, at)));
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
    // Where a humanoid's legs find the ground, and how high it is, as Studio showed on
    // 2026-12-22: five rays down the middle, 0.4 studs apart from front to back, whose
    // hits it averages. The middle three hold it up; when all of them miss, rays under
    // the four corners do. They start at the bottom of the torso and end `reach`
    // below the feet. `walkable` is the cosine of the steepest slope that holds it.
    // What a climber's eyes find: the nearest part each of a fan of level rays hits, with
    // its distance and normal. The rays leave a line up from `from`, `step` apart.
    // Only parts that reach into a box around the rays count, up to the height ceiling.
    fn rungs(
        &self,
        from: V,
        step: f32,
        count: usize,
        d: V,
        ceiling: f32,
    ) -> Vec<Option<(u32, f32, V)>> {
        let half = V::new(
            d.length() / 2.,
            (ceiling - from.y) / 2. - 0.005,
            d.length() / 2.,
        );
        if half.y <= 0. {
            return vec![];
        }
        let space = Cuboid::new(half);
        let at = Pose::new(
            from + d / 2. + V::Y * (half.y + 0.005),
            V::Y * (-d.z).atan2(d.x),
        );
        let top = from + V::Y * (step * count as f32);
        let ids: Vec<u32> = self
            .nearby(&Aabb::new(
                from.min(top).min(from + d).min(top + d),
                from.max(top).max(from + d).max(top + d),
            ))
            .into_iter()
            .filter(|id| {
                let part = &self.parts[id];
                (part.solid || self.flesh.contains(id))
                    && !self.ignore.borrow().contains(id)
                    && query::intersection_test(&at, &space, &part.pose, part.shape.as_ref())
                        .is_ok_and(|h| h.intersecting)
            })
            .collect();
        if ids.is_empty() {
            return vec![];
        }
        let length = d.length();
        (0..count)
            .map(|i| {
                let at = from + V::Y * (step * i as f32);
                let mut best: Option<(u32, f32, V)> = None;
                for id in &ids {
                    let part = &self.parts[id];
                    // One that starts inside a part is no distance from it.
                    if part.shape.contains_point(&part.pose, at) {
                        best = Some((*id, 0., V::Y));
                        break;
                    }
                    if let Some((t, n)) = exact::ray(part.shape.as_ref(), &part.pose, at, d, 1.)
                        && best.is_none_or(|(_, least, _)| t * length < least)
                    {
                        best = Some((*id, t * length, n));
                    }
                }
                best
            })
            .collect()
    }
    fn footing(&self, p: V, b: &Figure, stand: f32) -> Option<(f32, V, u32)> {
        let half = b.torso;
        let start = p - V::Y * (half.y * 0.8 + 0.001);
        let length = stand * 1.637 - half.y * 0.8;
        if length <= 0. {
            return None;
        }
        let ids = self.nearby(&Aabb::new(
            start - V::new(half.x + 1., length, half.x + 1.),
            start + V::new(half.x + 1., half.y * 0.8, half.x + 1.),
        ));
        // `lift` starts a ray higher up.
        let cast = |side: f32, ahead: f32, lift: f32| {
            let at = start + b.right * (side * half.x) - b.back * (ahead * half.z) + V::Y * lift;
            let mut best: Option<(f32, V, u32)> = None;
            for id in &ids {
                let part = &self.parts[id];
                // A leg that starts inside a part passes out of it, as in Studio.
                if self.ignore.borrow().contains(id)
                    || !(part.solid || self.flesh.contains(id))
                    || part.shape.contains_point(&part.pose, at)
                {
                    continue;
                }
                if let Some((t, n)) =
                    exact::ray(part.shape.as_ref(), &part.pose, at, -V::Y, length + lift)
                    && n.y > 0.
                    && best.is_none_or(|(least, ..)| t < least)
                {
                    best = Some((t, n, *id));
                }
            }
            best.map(|(t, n, id)| (at.y - t, n, id))
        };
        let middle = [cast(0., 0., 0.), cast(0., 0.8, 0.), cast(0., -0.8, 0.)];
        let hits: Vec<_> = if middle.iter().any(Option::is_some) {
            // An outer ray starts higher where the one before it stands on a slope,
            // the more so the steeper that is.
            let lift = |inner: Option<(f32, V, u32)>| {
                inner.map_or(0., |(_, n, _)| {
                    let steep = 1. - n.y;
                    (0.25 + 0.4 * steep) * (20. * steep).min(1.) * half.y
                })
            };
            let ends = [
                cast(0., 1.6, lift(middle[1])),
                cast(0., -1.6, lift(middle[2])),
            ];
            middle.into_iter().chain(ends).flatten().collect()
        } else {
            [(0.8, 0.8), (-0.8, 0.8), (0.8, -0.8), (-0.8, -0.8)]
                .into_iter()
                .filter_map(|(side, ahead)| cast(side, ahead, 0.))
                .collect()
        };
        let &(.., id) = hits.first()?;
        let n = hits.iter().map(|h| h.1).sum::<V>().normalize();
        let height = hits.iter().map(|h| h.0).sum::<f32>() / hits.len() as f32;
        Some((height, n, id))
    }
    fn motion(&self, p: V, d: V, b: &Figure) -> Option<(f32, V, u32)> {
        let mut best = None;
        for (at, turn, shape) in &b.boxes {
            let pose = Pose::from_parts(p + *at, *turn);
            let bounds = shape.compute_aabb(&pose);
            let swept = Aabb::new(
                bounds.mins.min(bounds.mins + d),
                bounds.maxs.max(bounds.maxs + d),
            );
            for id in self.nearby(&swept) {
                let part = &self.parts[&id];
                if self.blocks(id)
                    && let Some((t, n)) = sweep(part, shape.as_ref(), &pose, d)
                    && n.dot(d) < -0.000001
                    && best.is_none_or(|(prev, _, _)| t < prev)
                {
                    best = Some((t, n, id))
                }
            }
        }
        best
    }
    // Moves a character's body, stopping at walls and sliding along them. Returns
    // where it ends, what is left of its velocity, the part under it and which way that
    // faces, and the wall it
    // ran into hardest: its id, normal and the speed into it.
    fn glide(&self, mut p: V, mut v: V, dt: f32, b: &Figure, walkable: f32) -> Glide {
        // A body that starts inside solids, as after a teleport into a floor, is
        // pushed out the shortest way, deepest overlap first, as Roblox separates
        // overlapping parts; sweeps from inside a part would pass through it.
        for _ in 0..3 {
            let mut deepest: Option<(f32, V)> = None;
            for (at, turn, shape) in &b.boxes {
                let pose = Pose::from_parts(p + *at, *turn);
                for id in self.nearby(&shape.compute_aabb(&pose)) {
                    let part = &self.parts[&id];
                    if self.blocks(id)
                        && let Some((dist, n)) = depth(part, shape.as_ref(), &pose)
                        && dist < -0.02
                        && deepest.is_none_or(|(d, _)| dist < d)
                    {
                        deepest = Some((dist, n))
                    }
                }
            }
            let Some((depth, n)) = deepest else { break };
            p += n * (0.003 - depth);
        }
        let mut left = dt;
        let (mut floor, mut face) = (0, V::Y);
        let mut wall: Option<(u32, V, f32)> = None;
        for _ in 0..4 {
            let d = v * left;
            if d.length_squared() < 1e-12 {
                break;
            }
            let Some((t, n, id)) = self.motion(p, d, b) else {
                p += d;
                break;
            };
            left *= 1. - t;
            let into = -v.dot(n).min(0.);
            if n.y >= walkable.max(0.2) {
                // What lies or walks on its torso keeps its horizontal velocity,
                // rising or falling with the slope.
                p += d * t + V::Y * (0.003 / n.y);
                (floor, face) = (id, n);
                v.y = -(n.x * v.x + n.z * v.z) / n.y;
            } else {
                p += d * t + n * 0.003;
                if n.y.abs() < 0.5 && wall.is_none_or(|(.., most)| into > most) {
                    wall = Some((id, n, into));
                }
                v += n * into;
            }
        }
        (p, v, floor, face, wall)
    }
}
type Glide = (V, V, u32, V, Option<(u32, V, f32)>);
impl World {
    // Whether a body touches upright surfaces that face each other, or, with `before`,
    // still reaches into one since it did.
    fn squeezed(&self, p: V, b: &Figure, before: bool) -> bool {
        let mut found = self.brace(p, b);
        found.retain(|c| c.3 < 0.05);
        if before && found.iter().any(|c| c.3 < -0.02 && c.3 > -SQUEEZE - 0.02) {
            return true;
        }
        (found.iter().enumerate()).any(|(i, a)| found[..i].iter().any(|c| a.2.dot(c.2) < -0.25))
    }
    // The upright surfaces that a body touches: for each way they face, the part, the
    // place, the normal and the gap at both ends of the stretch where it touches them or
    // nearly does, and where it is nearest.
    fn brace(&self, p: V, b: &Figure) -> Vec<(u32, V, V, f32)> {
        let mut found: Vec<(u32, V, V, f32)> = vec![];
        for (at, turn, shape) in &b.boxes {
            let pose = Pose::from_parts(p + *at, *turn);
            for id in self.nearby(&shape.compute_aabb(&pose).loosened(BRACE)) {
                if !self.blocks(id) {
                    continue;
                }
                let part = &self.parts[&id];
                let mut manifolds: Vec<ContactManifold<(), ()>> = vec![];
                let _ = query::DefaultQueryDispatcher.contact_manifolds(
                    &part.pose.inv_mul(&pose),
                    part.shape.as_ref(),
                    shape.as_ref(),
                    BRACE,
                    &mut manifolds,
                    &mut None,
                );
                for m in &manifolds {
                    let n = part.pose.rotation * m.local_n1;
                    if n.y.abs() < 0.5 {
                        found.extend(
                            m.points
                                .iter()
                                .filter(|c| c.dist < BRACE)
                                .map(|c| (id, part.pose * c.local_p1, n, c.dist)),
                        );
                    }
                }
            }
        }
        let mut ends: Vec<(u32, V, V, f32)> = vec![];
        while let Some(&(.., n, _)) = found.first() {
            let (group, rest): (Vec<_>, Vec<_>) =
                found.into_iter().partition(|c| c.2.dot(n) > 0.98);
            found = rest;
            let along = n.cross(V::Y);
            let by = |a: &&(u32, V, V, f32), b: &&(u32, V, V, f32)| {
                along.dot(a.1).total_cmp(&along.dot(b.1))
            };
            let near = group.iter().min_by(|a, b| a.3.total_cmp(&b.3));
            for c in [group.iter().min_by(by), group.iter().max_by(by), near] {
                let c = *c.unwrap();
                if !ends
                    .iter()
                    .any(|e| e.2 == c.2 && (e.1 - c.1).with_y(0.).length() < 1e-3)
                {
                    ends.push(c);
                }
            }
        }
        ends
    }
}
// How far off what a body is about to touch when it turns may be.
const BRACE: f32 = 0.25;
// A shape, from a character's middle.
type Boxed = (V, Rot3, SharedShape);
// What of a character collides: its torso and head, turned about the vertical. Its
// limbs pass through everything. What is welded to it collides at its own shape.
// How much narrower to each side a body gets between two walls.
const SQUEEZE: f32 = 0.065;
struct Figure {
    right: V,
    back: V,
    torso: V,
    boxes: Vec<Boxed>,
}
impl Figure {
    fn new(right: V, torso: V, head: Option<(V, V)>) -> Self {
        Self::narrower(right, torso, head, 0.)
    }
    fn narrower(right: V, torso: V, head: Option<(V, V)>, less: f32) -> Self {
        let back = right.cross(V::Y);
        let turn = Rot3::from_rotation_y((-right.z).atan2(right.x));
        // A hair narrower than its parts, so that it fits openings of its own size.
        let cuboid = |half: V| {
            let h = (half - V::new(0.005 + less, 0.005, 0.005 + less / 8.)).max(V::splat(0.01));
            SharedShape::cuboid(h.x, h.y, h.z)
        };
        let mut boxes = vec![(V::ZERO, turn, cuboid(torso))];
        if let Some((at, half)) = head {
            let at = right * at.x + V::Y * at.y + back * at.z;
            boxes.push((at, turn, cuboid(half)));
        }
        Self {
            right,
            back,
            torso,
            boxes,
        }
    }
    fn wearing(mut self, worn: &RefCell<Vec<Boxed>>) -> Self {
        self.boxes.extend(worn.borrow().iter().cloned());
        self
    }
}
// The boxes of a swimmer, which turns every way: their middles and half sizes in turn.
fn lying(turn: Rot3, boxes: &[V]) -> Vec<Boxed> {
    boxes
        .chunks_exact(2)
        .map(|b| {
            let h = (b[1] - V::splat(0.005)).max(V::splat(0.01));
            (turn * b[0], turn, SharedShape::cuboid(h.x, h.y, h.z))
        })
        .collect()
}
// Where a shape that moves by `d`, and grows by `gradient` into `end`, first touches the
// front of a surface. The triangles that it starts on do not count.
fn over(
    mesh: &TriMesh,
    (shape, at): (&dyn Shape, Pose),
    end: &dyn Shape,
    d: V,
    gradient: f32,
) -> Option<(f32, V, V)> {
    let last = Pose::from_parts(at.translation + d, at.rotation);
    let bounds = shape.compute_aabb(&at).merged(&end.compute_aabb(&last));
    let mut best: Option<(f32, V, V)> = None;
    for (_, t, n) in crate::terrain::within(mesh, &bounds) {
        if n.dot(d) >= 0. && gradient <= 0. {
            continue;
        }
        let (side, place) = piece(&t);
        if query::intersection_test(&place, &side, &at, shape).is_ok_and(|h| h.intersecting) {
            continue;
        }
        let hit =
            exact::solid((&side, &place), (shape, &at), end, d, gradient).unwrap_or_else(|| {
                let opts = ShapeCastOptions {
                    stop_at_penetration: false,
                    ..ShapeCastOptions::with_max_time_of_impact(1.)
                };
                let h = query::cast_shapes(&place, V::ZERO, &side, &at, d, shape, opts).ok()??;
                Some((h.time_of_impact, h.normal1, place * h.witness1))
            });
        if let Some(hit) = hit
            && hit.1.dot(n) > 0.
            && best.is_none_or(|b| hit.0 < b.0)
        {
            best = Some(hit);
        }
    }
    best
}
// A triangle about its own middle, whose corners keep their last digits.
fn piece(t: &Triangle) -> (Triangle, Pose) {
    let m = (t.a + t.b + t.c) / 3.;
    (
        Triangle::new(t.a - m, t.b - m, t.c - m),
        Pose::from_translation(m),
    )
}
// How deep a shape is in a part and which way is out, as contact does. The sides of a
// surface push out only the way they face.
fn depth(part: &Body, shape: &dyn Shape, pose: &Pose) -> Option<(f32, V)> {
    let Some(mesh) = part.shape.as_trimesh() else {
        let c = query::contact(&part.pose, part.shape.as_ref(), pose, shape, 0.).ok()??;
        return Some((c.dist, c.normal1));
    };
    let mut deepest: Option<(f32, V)> = None;
    for (_, t, n) in crate::terrain::within(mesh, &shape.compute_aabb(pose)) {
        let (side, place) = piece(&t);
        let Ok(Some(c)) = query::contact(&place, &side, pose, shape, 0.) else {
            continue;
        };
        // The nearest way out may lead along the side; the way it faces is the one.
        let far = if c.normal1.dot(n) > 0.99 {
            c.dist
        } else {
            let low = shape.as_support_map().map(|s| s.support_point(pose, -n));
            low.map_or(c.dist, |p| (p - t.a).dot(n)).max(-2.)
        };
        if deepest.is_none_or(|(least, _)| far < least) {
            deepest = Some((far, n));
        }
    }
    deepest
}
fn sweep(b: &Body, s: &dyn Shape, at: &Pose, d: V) -> Option<(f32, V)> {
    if let Some(mesh) = b.shape.as_trimesh() {
        let mut best: Option<(f32, V)> = None;
        let from = s.compute_aabb(at);
        let bounds = Aabb::new(from.mins.min(from.mins + d), from.maxs.max(from.maxs + d));
        for (_, t, n) in crate::terrain::within(mesh, &bounds) {
            if n.dot(d) >= 0. {
                continue;
            }
            let (side, place) = piece(&t);
            let opts = ShapeCastOptions {
                stop_at_penetration: false,
                ..ShapeCastOptions::with_max_time_of_impact(1.)
            };
            if let Ok(Some(h)) = query::cast_shapes(&place, V::ZERO, &side, at, d, s, opts)
                && h.normal1.dot(n) > 0.
                && best.is_none_or(|b| h.time_of_impact < b.0)
            {
                best = Some((h.time_of_impact, h.normal1));
            }
        }
        return best;
    }
    let opts = ShapeCastOptions {
        stop_at_penetration: false,
        ..ShapeCastOptions::with_max_time_of_impact(1.)
    };
    let h = query::cast_shapes(&b.pose, V::ZERO, b.shape.as_ref(), at, d, s, opts).ok()??;
    Some((h.time_of_impact, b.pose.rotation * h.normal1))
}

// A part's number, place, size, shape, whether it is solid, the view it belongs to, and
// whether it is a living character's body. The last says whether its assembly is
// anchored, for the parts that overlap queries list in Studio's order.
type Upsert = (
    u32,
    Ref<CFrame>,
    Ref<Vector3>,
    String,
    bool,
    Option<u32>,
    Option<bool>,
    Option<bool>,
);
// A character's middle, how far it rises, its body and what to ignore.
type Rising = (
    Ref<Vector3>,
    f32,
    Ref<Vector3>,
    Ref<Vector3>,
    Option<Ref<Vector3>>,
    Option<Ref<Vector3>>,
    Option<Vec<u32>>,
);
fn bind(lua: &Lua, host: &Table) -> Result<()> {
    let w = Rc::new(RefCell::new(World::default()));
    let scene = w.clone();
    host.set(
        "upsert",
        lua.create_function(
            move |_, (id, cf, size, kind, solid, view, flesh, fixed): Upsert| {
                let b = Body::new(&cf, &size, &kind, solid)?;
                let mut world = scene.borrow_mut();
                if flesh.unwrap_or(false) {
                    world.flesh.insert(id);
                } else {
                    world.flesh.remove(&id);
                }
                if let Some(view) = view
                    && world.owners.insert(id, view) != Some(view)
                {
                    world.ground.take();
                }
                if let Some(fixed) = fixed {
                    let turn = glam::Mat3::from_mat4(cf.0);
                    let at = cf.0.w_axis.truncate();
                    (world.order.get_mut()).place(id, at, turn, size.0, fixed);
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
            let changed = if hidden {
                world.hidden.insert((view, id))
            } else {
                world.hidden.remove(&(view, id))
            };
            if changed {
                world.ground.take();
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
    // Takes a part out of the order in which queries list parts.
    let scene = w.clone();
    host.set(
        "unlist",
        lua.create_function(move |_, id: u32| {
            scene.borrow().order.borrow_mut().remove(id);
            Ok(())
        })?,
    )?;
    // Ends a batch of upserts: its new parts come after those that moved,
    // in the order of the list where one is given.
    let scene = w.clone();
    host.set(
        "entered",
        lua.create_function(move |_, list: Option<Vec<u32>>| {
            scene.borrow().order.borrow_mut().settle(list);
            Ok(())
        })?,
    )?;
    let scene = w.clone();
    host.set(
        "remove",
        lua.create_function(move |_, id: u32| {
            let mut world = scene.borrow_mut();
            world.change(id, None);
            world.owners.remove(&id);
            world.flesh.remove(&id);
            Ok(())
        })?,
    )?;
    let scene = w.clone();
    host.set(
        "cast",
        lua.create_function(move |lua, (p, d, r): (Ref<Vector3>, Ref<Vector3>, f32)| {
            let hits = scene.borrow().ray(vec(&p), vec(&d), r);
            let out = lua.create_table()?;
            for (i, (id, t, n, at)) in hits.into_iter().enumerate() {
                out.raw_set(4 * i + 1, id)?;
                out.raw_set(4 * i + 2, t)?;
                out.raw_set(4 * i + 3, lua_vec(n))?;
                out.raw_set(4 * i + 4, lua_vec(at))?;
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
                let (low, high) = (probe.bounds.mins, probe.bounds.maxs);
                let [low, high] = [low, high].map(|v| glam::Vec3::from_array(v.to_array()));
                world.order.borrow_mut().sort(&mut list, low, high);
                Ok(list)
            },
        )?,
    )?;
    // `ignore` lists parts the character passes through: its own. `right` is the
    // horizontal direction to its right, `torso` and `head` are half sizes and `at` is
    // the head's place from the torso's. `stand` is how far the root stands above its
    // feet. footing returns the ground's height, normal and part.
    let scene = w.clone();
    host.set(
        "footing",
        lua.create_function(
            move |_,
                  (p, right, torso, stand, ignore): (
                Ref<Vector3>,
                Ref<Vector3>,
                Ref<Vector3>,
                f32,
                Option<Vec<u32>>,
            )| {
                let world = scene.borrow();
                world
                    .ignore
                    .replace(ignore.unwrap_or_default().into_iter().collect());
                let figure = Figure::new(vec(&right), vec(&torso), None);
                let found = world.footing(vec(&p), &figure, stand);
                world.ignore.borrow_mut().clear();
                Ok(match found {
                    Some((y, n, id)) => (Some(y), Some(lua_vec(n)), Some(id)),
                    None => (None, None, None),
                })
            },
        )?,
    )?;
    // rungs returns a part id or 0, a distance and a normal for each ray, or nil when
    // nothing is near.
    let scene = w.clone();
    host.set(
        "rungs",
        lua.create_function(
            move |lua,
                  (from, step, count, d, ceiling, ignore): (
                Ref<Vector3>,
                f32,
                usize,
                Ref<Vector3>,
                f32,
                Option<Vec<u32>>,
            )| {
                let world = scene.borrow();
                world
                    .ignore
                    .replace(ignore.unwrap_or_default().into_iter().collect());
                let found = world.rungs(vec(&from), step, count, vec(&d), ceiling);
                world.ignore.borrow_mut().clear();
                if found.iter().all(Option::is_none) {
                    return Ok(None);
                }
                let out = lua.create_table()?;
                for (i, hit) in found.into_iter().enumerate() {
                    let (id, t, n) = hit.unwrap_or((0, 0., V::Y));
                    out.raw_set(3 * i + 1, id)?;
                    out.raw_set(3 * i + 2, t)?;
                    out.raw_set(3 * i + 3, lua_vec(n))?;
                }
                Ok(Some(out))
            },
        )?,
    )?;
    // Adds a part to what the next character to move wears, or takes all of it off.
    let scene = w.clone();
    host.set(
        "burden",
        lua.create_function(
            move |_, (cf, size, kind): (Option<Ref<CFrame>>, Option<Ref<Vector3>>, Option<String>)| {
                let world = scene.borrow();
                let mut worn = world.worn.borrow_mut();
                match (cf, size, kind) {
                    (Some(cf), Some(size), Some(kind)) => {
                        let b = Body::new(&cf, &size, &kind, true)?;
                        worn.push((b.pose.translation, b.pose.rotation, b.shape));
                    }
                    _ => worn.clear(),
                }
                Ok(())
            },
        )?,
    )?;
    // How far a character's body can rise before it touches something flat above it, which
    // it may already reach into, and what that is.
    let scene = w.clone();
    host.set(
        "above",
        lua.create_function(
            move |_, (p, rise, right, torso, at, head, ignore): Rising| {
                const SUNK: f32 = 0.4;
                let world = scene.borrow();
                world
                    .ignore
                    .replace(ignore.unwrap_or_default().into_iter().collect());
                let head = at.zip(head).map(|(a, h)| (vec(&a), vec(&h)));
                let figure = Figure::new(vec(&right), vec(&torso), head).wearing(&world.worn);
                let d = V::Y * (rise + SUNK);
                let hit = world.motion(vec(&p) - V::Y * SUNK, d, &figure);
                world.ignore.borrow_mut().clear();
                Ok(hit
                    .filter(|(_, n, _)| n.y < -0.9)
                    .map(|(t, _, id)| (t * d.y - SUNK, id))
                    .unzip())
            },
        )?,
    )?;
    // glide returns the new position and velocity, the part below or 0, and the wall
    // it ran into with its normal and the speed into it.
    let scene = w.clone();
    host.set(
        "glide",
        lua.create_function(
            move |_,
                  (p, v, dt, right, torso, at, head, walkable, ignore, turn, boxes): (
                Ref<Vector3>,
                Ref<Vector3>,
                f32,
                Ref<Vector3>,
                Ref<Vector3>,
                Option<Ref<Vector3>>,
                Option<Ref<Vector3>>,
                f32,
                Option<Vec<u32>>,
                Option<Ref<CFrame>>,
                Option<Vec<Ref<Vector3>>>,
            )| {
                let world = scene.borrow();
                world
                    .ignore
                    .replace(ignore.unwrap_or_default().into_iter().collect());
                let head = at.zip(head).map(|(a, h)| (vec(&a), vec(&h)));
                let (right, torso) = (vec(&right), vec(&torso));
                let mut figure = Figure::new(right, torso, head);
                let swims = turn.is_some();
                if let Some((turn, boxes)) = turn.zip(boxes) {
                    let list: Vec<_> = boxes.iter().map(|v| vec(v)).collect();
                    let turn =
                        Rot3::from_array(glam::Quat::from_mat4(&turn.0).normalize().to_array());
                    figure.boxes = lying(turn, &list);
                }
                let figure = figure.wearing(&world.worn);
                let (from, by) = (vec(&p), vec(&v));
                let mut moved = world.glide(from, by, dt, &figure, walkable);
                // Between two walls a body and they go some way into each other, as in
                // Studio: it gets through an opening of its own width, or a little less.
                let off = moved.0 - from - by * dt;
                if !swims && (off - V::Y * off.y).length() > 1e-3 {
                    let narrow = Figure::narrower(right, torso, head, SQUEEZE).wearing(&world.worn);
                    let through = world.glide(from, by, dt, &narrow, walkable);
                    if world.squeezed(from, &figure, true)
                        || world.squeezed(through.0, &figure, false)
                    {
                        moved = through;
                    }
                }
                let (p, v, floor, face, wall) = moved;
                world.ignore.borrow_mut().clear();
                let (id, n, into) = match wall {
                    Some((id, n, into)) => (Some(id), Some(lua_vec(n)), Some(into)),
                    None => (None, None, None),
                };
                Ok((lua_vec(p), lua_vec(v), floor, id, n, into, lua_vec(face)))
            },
        )?,
    )?;
    // brace lists the ends of what a body touches, five values each.
    let scene = w.clone();
    host.set(
        "brace",
        lua.create_function(
            move |lua,
                  (p, right, torso, at, head, ignore): (
                Ref<Vector3>,
                Ref<Vector3>,
                Ref<Vector3>,
                Option<Ref<Vector3>>,
                Option<Ref<Vector3>>,
                Option<Vec<u32>>,
            )| {
                let world = scene.borrow();
                world
                    .ignore
                    .replace(ignore.unwrap_or_default().into_iter().collect());
                let head = at.zip(head).map(|(a, h)| (vec(&a), vec(&h)));
                let figure = Figure::new(vec(&right), vec(&torso), head).wearing(&world.worn);
                let found = world.brace(vec(&p), &figure);
                world.ignore.borrow_mut().clear();
                let out = lua.create_table()?;
                for (i, (id, at, n, gap)) in found.into_iter().enumerate() {
                    out.raw_set(4 * i + 1, id)?;
                    out.raw_set(4 * i + 2, lua_vec(at))?;
                    out.raw_set(4 * i + 3, lua_vec(n))?;
                    out.raw_set(4 * i + 4, gap)?;
                }
                Ok(out)
            },
        )?,
    )?;
    // Whether an agent can still stand at a waypoint.
    let scene = w.clone();
    host.set(
        "pathStands",
        lua.create_function(
            move |_, (at, r, h, opts): (Ref<Vector3>, f32, f32, Table)| {
                let world = scene.borrow();
                let costs = Costs::from(&opts)?;
                let stands = paths::Search::new(&world, &costs, r, h, false).stands(vec(&at));
                Ok(stands)
            },
        )?,
    )?;
    // Tells what a part is made of, as a number.
    let scene = w.clone();
    host.set(
        "paint",
        lua.create_function(move |_, (id, area): (u32, u32)| {
            let world = &mut *scene.borrow_mut();
            if world.areas.insert(id, area).unwrap_or(0) != area
                && let Some(b) = world.parts.get(&id)
            {
                world.ground.get_mut().changed(id, b);
            }
            Ok(())
        })?,
    )?;
    // opts holds the search's weights: areas = {[area] = cost},
    // regions = {{cf, size, kind, area, pass}}, pass for PassThrough modifiers, and
    // links = {{a, b, cost, both}}, both for those that go back as well, trusses = {id} for
    // those that may be climbed and climb = what a stud of that costs.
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
                let costs = opts
                    .as_ref()
                    .map_or_else(|| Ok(Costs::default()), Costs::from)?;
                let world = w.borrow();
                let route =
                    paths::Search::new(&world, &costs, r, h, jump).path(vec(&p), vec(&q), spacing);
                let out = lua.create_table()?;
                for (i, paths::Way { at, kind, area }) in route.into_iter().enumerate() {
                    let wp = lua.create_table()?;
                    wp.set("Position", lua_vec(at))?;
                    wp.set("jump", kind == 1)?;
                    wp.set("area", area)?;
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
