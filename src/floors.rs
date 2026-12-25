// Contacts with large blocks. The search for how two shapes overlap rounds its numbers by
// the size of the larger, so that on a floor of a thousand studs a small part may seem to
// come out through the underside. Only the piece of the block around the other shape is
// looked at instead.
use parry3d::query::{
    ClosestPoints, Contact, ContactManifold, ContactManifoldsWorkspace, DefaultQueryDispatcher,
    NonlinearRigidMotion, PersistentQueryDispatcher, QueryDispatcher, ShapeCastHit,
    ShapeCastOptions, Unsupported, details::NormalConstraints,
};
use rapier3d::prelude::*;

pub struct Floors;

// The piece of a block that lies around another shape: its middle and half its size.
fn piece(block: &dyn Shape, other: &dyn Shape, at: &Pose, reach: f32) -> Option<(Vector, Cuboid)> {
    const LARGE: f32 = 64.;
    let half = block.as_cuboid()?.half_extents;
    if half.max_element() <= LARGE || other.as_trimesh().is_some() {
        return None;
    }
    let bounds = other.compute_aabb(at);
    let (mid, own) = (bounds.center(), bounds.half_extents().length() + reach);
    // A whole number of cells, so that what lies still keeps its piece.
    let cell = (2. * own + 4.).log2().ceil().exp2();
    if cell * 2. >= half.max_element() || !mid.is_finite() {
        return None;
    }
    // Deep inside no side is near.
    if (half - mid.abs()).min_element() > cell {
        return None;
    }
    let mid = (mid / cell).round() * cell;
    let (low, high) = (
        (mid - Vector::splat(2. * cell)).max(-half),
        (mid + Vector::splat(2. * cell)).min(half),
    );
    let size = (high - low) / 2.;
    (size.min_element() > 0.).then(|| ((low + high) / 2., Cuboid::new(size)))
}
fn shift<M, C>(manifolds: &mut [ContactManifold<M, C>], first: bool, by: Vector) {
    for p in manifolds.iter_mut().flat_map(|m| m.points.iter_mut()) {
        if first {
            p.local_p1 += by;
        } else {
            p.local_p2 += by;
        }
    }
}

impl<M, C> PersistentQueryDispatcher<M, C> for Floors
where
    M: Default + Clone + Send + Sync,
    C: Default + Copy + Send + Sync,
{
    fn contact_manifolds(
        &self,
        pos12: &Pose,
        g1: &dyn Shape,
        g2: &dyn Shape,
        prediction: f32,
        manifolds: &mut Vec<ContactManifold<M, C>>,
        workspace: &mut Option<ContactManifoldsWorkspace>,
    ) -> Result<(), Unsupported> {
        let usual = DefaultQueryDispatcher;
        // Two blocks, and a ball, are met without a search.
        let plain = |g: &dyn Shape| g.as_cuboid().is_some() || g.as_ball().is_some();
        if !plain(g2)
            && let Some((mid, block)) = piece(g1, g2, pos12, prediction)
        {
            let mut at = *pos12;
            at.translation -= mid;
            shift(manifolds, true, -mid);
            let done = usual.contact_manifolds(&at, &block, g2, prediction, manifolds, workspace);
            shift(manifolds, true, mid);
            return done;
        }
        if !plain(g1)
            && let Some((mid, block)) = piece(g2, g1, &pos12.inverse(), prediction)
        {
            let mut at = *pos12;
            at.translation += at.rotation * mid;
            shift(manifolds, false, -mid);
            let done = usual.contact_manifolds(&at, g1, &block, prediction, manifolds, workspace);
            shift(manifolds, false, mid);
            return done;
        }
        usual.contact_manifolds(pos12, g1, g2, prediction, manifolds, workspace)
    }
    fn contact_manifold_convex_convex(
        &self,
        pos12: &Pose,
        g1: &dyn Shape,
        g2: &dyn Shape,
        constraints1: Option<&dyn NormalConstraints>,
        constraints2: Option<&dyn NormalConstraints>,
        prediction: f32,
        manifold: &mut ContactManifold<M, C>,
    ) -> Result<(), Unsupported> {
        DefaultQueryDispatcher.contact_manifold_convex_convex(
            pos12,
            g1,
            g2,
            constraints1,
            constraints2,
            prediction,
            manifold,
        )
    }
}
impl QueryDispatcher for Floors {
    fn intersection_test(
        &self,
        pos12: &Pose,
        g1: &dyn Shape,
        g2: &dyn Shape,
    ) -> Result<parry3d::query::ShapeIntersection, Unsupported> {
        DefaultQueryDispatcher.intersection_test(pos12, g1, g2)
    }
    fn distance(
        &self,
        pos12: &Pose,
        g1: &dyn Shape,
        g2: &dyn Shape,
    ) -> Result<parry3d::query::ShapeDistance, Unsupported> {
        DefaultQueryDispatcher.distance(pos12, g1, g2)
    }
    fn contact(
        &self,
        pos12: &Pose,
        g1: &dyn Shape,
        g2: &dyn Shape,
        prediction: f32,
    ) -> Result<Option<Contact>, Unsupported> {
        DefaultQueryDispatcher.contact(pos12, g1, g2, prediction)
    }
    fn closest_points(
        &self,
        pos12: &Pose,
        g1: &dyn Shape,
        g2: &dyn Shape,
        max_dist: f32,
    ) -> Result<ClosestPoints, Unsupported> {
        DefaultQueryDispatcher.closest_points(pos12, g1, g2, max_dist)
    }
    fn cast_shapes(
        &self,
        pos12: &Pose,
        vel12: Vector,
        g1: &dyn Shape,
        g2: &dyn Shape,
        options: ShapeCastOptions,
    ) -> Result<Option<ShapeCastHit>, Unsupported> {
        DefaultQueryDispatcher.cast_shapes(pos12, vel12, g1, g2, options)
    }
    fn cast_shapes_nonlinear(
        &self,
        motion1: &NonlinearRigidMotion,
        g1: &dyn Shape,
        motion2: &NonlinearRigidMotion,
        g2: &dyn Shape,
        start: f32,
        end: f32,
        stop: bool,
    ) -> Result<Option<ShapeCastHit>, Unsupported> {
        DefaultQueryDispatcher.cast_shapes_nonlinear(motion1, g1, motion2, g2, start, end, stop)
    }
}
