//! An AoF: Regiments block's facing and its four arcs.
//!
//! AoF: Regiments Advanced Rules v3.6.1, Unit Facing (and the p.5 diagram): every unit has a clear front, flank and
//! rear; "each of their front, flank and rear arcs extend at a 45° angle, forming four 90° quadrants". The diagram draws
//! the 45° lines from the block's CORNERS, not from its centre: the front arc is bounded by the front edge and the two
//! rays leaving the front corners at 45°, the rear arc likewise from the rear corners, and the flanks lie between.
//!
//! Conventions (one place, so the table and the core cannot mirror each other):
//! - Positions are the board's world coordinates in METRES, `[x, y, z]` like `State::positions`; `y` is ignored.
//! - `facing_rad` is Godot's `rotation.y` of the tray: the front is the tray's local +Z, so a block at yaw 0 faces
//!   world +Z, and its own RIGHT is local -X (world -X at yaw 0).
//! - A point exactly on a corner ray belongs to the FRONT when it is a front ray and to the FLANK when it is a rear ray
//!   (front, then flank, then rear).
//!
//! The block frame (design L14): full start frontage wide, back to the rear of the last occupied rank, its front edge on the
//! pose's anchor. The frame is only the move and pivot frame; distances are measured from real bases (later steps).
//!
//! Nothing reads this module yet: the callers come with the change's later tasks.
//!
//! Rectangles (`terrain::Obb`, world XZ metres: centre, half extents along the local x and z axes, yaw as Godot's
//! `rotation.y`) are measured by their closest points: the book measures between two models from the closest point of
//! their bases (AoF: Regiments Advanced Rules v3.6.1, Measuring Distances). Touching edges are 0 apart.

use crate::state::State;
use crate::terrain::{obb_edges_m, obb_holds_m, Obb};

/// One of the four 90° quadrants around a block, named from the block's own point of view.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Arc {
    Front,
    FlankLeft,
    FlankRight,
    Rear,
}

/// A regiment block on the table: the frame's centre and the tray's yaw, its models per full rank, the width it started
/// with in files (`min(frontage, starting models)`), and its half width (along its own left-right axis) and half depth
/// (along its own front-back axis), all in metres.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Block {
    pub centre: [f64; 3],
    pub facing_rad: f64,
    pub frontage: u8,
    pub start_frontage: u8,
    pub half_extents: [f64; 2],
}

/// The AoF: Regiments game system key (`Profile::game_system`).
pub(crate) const REGIMENTS: &str = "aofr";

/// Unit `u`'s block, the only way a rule reaches block logic: `Some` for an AoF: Regiments unit with a pose and a model
/// on the table, `None` for every other unit (AoF: Regiments Advanced Rules v3.6.1, Unit Facing and Formation, pp.5-6).
pub fn block(state: &State, u: usize) -> Option<Block> {
    let pose = state.regiment.get(u).copied().flatten()?;
    let alive = state.positions.get(u).map_or(0, Vec::len);
    if alive == 0 || pose.frontage == 0 || state.profile(u).game_system != REGIMENTS {
        return None;
    }
    let files = usize::from(pose.frontage);
    let start_files = files.min(usize::from(pose.start_models).max(1));
    let ranks = alive.div_ceil(files);
    let (w, d) = base_m(state, u);
    let half_extents = [start_files as f64 * w / 2.0, ranks as f64 * d / 2.0];
    let (s, c) = pose.facing_rad.sin_cos();
    // the front edge's centre is the anchor; the frame's centre lies half its depth behind it (local -Z)
    let centre = [pose.anchor[0] - s * half_extents[1], pose.anchor[1], pose.anchor[2] - c * half_extents[1]];
    Some(Block { centre, facing_rad: pose.facing_rad, frontage: pose.frontage, start_frontage: start_files as u8, half_extents })
}

/// One model's base of unit `u`, `(width, depth)` in metres: the profile's base in millimetres, else the first model's
/// disc (its diameter both ways).
fn base_m(state: &State, u: usize) -> (f64, f64) {
    let p = state.profile(u);
    let disc = 2.0 * state.radii.get(u).and_then(|r| r.first()).copied().unwrap_or(p.base_radius);
    let w = if p.base_w_mm > 0.0 { p.base_w_mm / 1000.0 } else { disc };
    let d = if p.base_d_mm > 0.0 { p.base_d_mm / 1000.0 } else { w };
    (w, d)
}

/// Floating-point slack (metres) for "exactly on a corner ray".
const ON_RAY_EPS_M: f64 = 1e-9;

impl Block {
    /// `p` in the block's own frame: `[x, z]` with +z its front and +x its LEFT (local +X), metres from the centre.
    pub fn to_local(&self, p: [f64; 3]) -> [f64; 2] {
        let (dx, dz) = (p[0] - self.centre[0], p[2] - self.centre[2]);
        let (s, c) = self.facing_rad.sin_cos();
        // Godot's rotation about +Y: local +X = (cos, -sin), local +Z = (sin, cos) in world (x, z).
        [dx * c - dz * s, dx * s + dz * c]
    }
}

/// The arc of `block` that the point `p` lies in, by the corner rays. `p` is a world position in metres.
pub fn arc_of(block: &Block, p: [f64; 3]) -> Arc {
    let [lx, lz] = block.to_local(p);
    let [hx, hz] = block.half_extents;
    let side = (lx.abs() - hx).max(0.0); // how far past the block's side edge, sideways (0 within its width)
    if lz - hz >= side - ON_RAY_EPS_M {
        return Arc::Front;
    }
    if -lz - hz > side + ON_RAY_EPS_M {
        return Arc::Rear;
    }
    if lx > 0.0 {
        Arc::FlankLeft
    } else {
        Arc::FlankRight
    }
}

/// The block's frame as a rectangle (design L14): the move, pivot and arc frame, never a distance.
pub fn footprint(b: &Block) -> Obb {
    Obb { c: [b.centre[0], b.centre[2]], he: b.half_extents, yaw: b.facing_rad, kind: crate::terrain::NONE, slabs: Vec::new() }
}

/// Every model base of block unit `u` at its real position, turned with the tray: distances and collisions read the real
/// bases, so a short last row's empty slots are not part of the unit.
fn model_bases(state: &State, u: usize, b: &Block) -> Vec<Obb> {
    let (w, d) = base_m(state, u);
    state.positions[u].iter()
        .map(|p| Obb { c: [p[0], p[2]], he: [w / 2.0, d / 2.0], yaw: b.facing_rad, kind: crate::terrain::NONE, slabs: Vec::new() })
        .collect()
}

/// A unit's models as the rules measure them: the real square bases of a block, else round bases.
enum Shapes {
    Bases(Vec<Obb>),
    Discs(Vec<([f64; 2], f64)>),
}

fn shapes(state: &State, u: usize) -> Shapes {
    match block(state, u) {
        Some(b) => Shapes::Bases(model_bases(state, u, &b)),
        None => {
            let r = |i: usize| state.radii.get(u).and_then(|r| r.get(i).or(r.first())).copied().unwrap_or(state.profile(u).base_radius);
            Shapes::Discs(state.positions[u].iter().enumerate().map(|(i, p)| ([p[0], p[2]], r(i))).collect())
        }
    }
}

/// The closest-point gap in inches between units `u` and `v`, from the closest model in each (AoF: Regiments Advanced
/// Rules v3.6.1, Measuring Distances). `None` when neither is a regiment block: loose units keep their disc measure.
pub fn gap_in(state: &State, u: usize, v: usize) -> Option<f64> {
    let m = match (shapes(state, u), shapes(state, v)) {
        (Shapes::Discs(_), Shapes::Discs(_)) => return None,
        (Shapes::Bases(a), Shapes::Bases(b)) => a.iter().flat_map(|x| b.iter().map(move |y| obb_gap_m(x, y))).fold(f64::INFINITY, f64::min),
        (Shapes::Bases(a), Shapes::Discs(d)) | (Shapes::Discs(d), Shapes::Bases(a)) =>
            a.iter().flat_map(|x| d.iter().map(move |&(c, r)| obb_disc_gap_m(x, c, r))).fold(f64::INFINITY, f64::min),
    };
    Some(m / crate::IN2M)
}

/// Whether a base of unit `u` overlaps a base of unit `v` by more than `tol_m` metres (touching bases do not overlap).
/// `None` when neither is a regiment block.
pub fn overlaps(state: &State, u: usize, v: usize, tol_m: f64) -> Option<bool> {
    let hit = match (shapes(state, u), shapes(state, v)) {
        (Shapes::Discs(_), Shapes::Discs(_)) => return None,
        (Shapes::Bases(a), Shapes::Bases(b)) => a.iter().any(|x| b.iter().any(|y| obbs_overlap(x, y, tol_m))),
        (Shapes::Bases(a), Shapes::Discs(d)) | (Shapes::Discs(d), Shapes::Bases(a)) =>
            a.iter().any(|x| d.iter().any(|&(c, r)| obb_disc_gap_m(x, c, 0.0) < r - tol_m)),
    };
    Some(hit)
}

/// Whether every base of block unit `u` stands within the rectangle `zone`; `None` when `u` is no regiment block.
pub fn inside_rect(state: &State, u: usize, zone: &Obb) -> Option<bool> {
    let b = block(state, u)?;
    Some(model_bases(state, u, &b).iter().all(|x| obb_inside(x, zone)))
}

/// The distance (metres) from `p` to the segment `a`-`b`.
fn point_seg_m(p: [f64; 2], a: [f64; 2], b: [f64; 2]) -> f64 {
    let (ab, ap) = ([b[0] - a[0], b[1] - a[1]], [p[0] - a[0], p[1] - a[1]]);
    let l2 = ab[0] * ab[0] + ab[1] * ab[1];
    let t = if l2 > 0.0 { ((ap[0] * ab[0] + ap[1] * ab[1]) / l2).clamp(0.0, 1.0) } else { 0.0 };
    (ap[0] - ab[0] * t).hypot(ap[1] - ab[1] * t)
}

fn edges(o: &Obb) -> [([f64; 2], [f64; 2]); 4] {
    obb_edges_m(o.c, o.he, o.yaw)
}

/// How far `a` and `b` overlap along their own four axes (metres): the smallest penetration, negative when a gap
/// separates them on some axis (separating axes of two rectangles).
fn penetration_m(a: &Obb, b: &Obb) -> f64 {
    let axes = [a.yaw, b.yaw].map(|y| { let (s, c) = y.sin_cos(); [[c, -s], [s, c]] });
    let reach = |o: &Obb, n: [f64; 2]| {
        let (s, c) = o.yaw.sin_cos();
        o.he[0] * (c * n[0] - s * n[1]).abs() + o.he[1] * (s * n[0] + c * n[1]).abs()
    };
    let d = [b.c[0] - a.c[0], b.c[1] - a.c[1]];
    axes.iter().flatten().map(|n| reach(a, *n) + reach(b, *n) - (d[0] * n[0] + d[1] * n[1]).abs())
        .fold(f64::INFINITY, f64::min)
}

/// The closest-point gap between two rectangles in metres; 0 when they touch or overlap.
pub fn obb_gap_m(a: &Obb, b: &Obb) -> f64 {
    if penetration_m(a, b) >= 0.0 {
        return 0.0;
    }
    let (ea, eb) = (edges(a), edges(b));
    let mut best = f64::INFINITY;
    for (p, q) in ea {
        for (r, t) in eb {
            best = best.min(point_seg_m(p, r, t)).min(point_seg_m(r, p, q));
        }
    }
    best
}

/// The closest-point gap (metres) between a rectangle and a round base of radius `r_m` centred on `c`; 0 when they touch
/// or overlap.
pub fn obb_disc_gap_m(a: &Obb, c: [f64; 2], r_m: f64) -> f64 {
    let d = if obb_holds_m(a.c, a.he, a.yaw, c) { 0.0 } else { edges(a).iter().map(|&(p, q)| point_seg_m(c, p, q)).fold(f64::INFINITY, f64::min) };
    (d - r_m).max(0.0)
}

/// Whether two rectangles overlap by more than `tol_m` metres; rectangles that only touch (or overlap by less) do not.
pub fn obbs_overlap(a: &Obb, b: &Obb, tol_m: f64) -> bool {
    penetration_m(a, b) > tol_m
}

/// Whether every corner of `a` lies within `zone` (a border corner is inside).
pub fn obb_inside(a: &Obb, zone: &Obb) -> bool {
    edges(a).iter().all(|&(p, _)| obb_holds_m(zone.c, zone.he, zone.yaw, p))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::IN2M;

    const BASE_M: f64 = 0.025; // a 25 mm square base

    /// A `files` x `ranks` block of 25 mm bases centred on `centre` (metres) at yaw `facing_rad`.
    fn make_block(files: u8, ranks: u8, centre: [f64; 3], facing_rad: f64) -> Block {
        Block { centre, facing_rad, frontage: files, start_frontage: files,
            half_extents: [f64::from(files) * BASE_M / 2.0, f64::from(ranks) * BASE_M / 2.0] }
    }

    /// The point `(lx, lz)` metres in the block's own frame (+x its left, +z its front), in world coordinates.
    fn at(b: &Block, lx: f64, lz: f64) -> [f64; 3] {
        let (s, c) = b.facing_rad.sin_cos();
        [b.centre[0] + lx * c + lz * s, 0.0, b.centre[2] - lx * s + lz * c]
    }

    /// The centre-apex reading both planners had (45° rays out of the block's CENTRE), kept to show the corner rays
    /// are not it.
    fn centre_apex_arc(b: &Block, p: [f64; 3]) -> Arc {
        let [lx, lz] = b.to_local(p);
        if lz >= lx.abs() {
            Arc::Front
        } else if -lz > lx.abs() {
            Arc::Rear
        } else if lx > 0.0 {
            Arc::FlankLeft
        } else {
            Arc::FlankRight
        }
    }

    /// The thirteen boundary points on a 5x2 and a 1x1 block (yaw 0, front = world +Z, own right = world -X), and the
    /// same 5x2 block turned to face world +X, where its own right is world +Z.
    fn cases() -> Vec<(&'static str, Block, [f64; 3], Arc)> {
        let wide = make_block(5, 2, [0.3, 0.0, 0.4], 0.0);
        let one = make_block(1, 1, [-0.2, 0.0, 0.1], 0.0);
        let turned = make_block(5, 2, [0.0, 0.0, 0.0], std::f64::consts::FRAC_PI_2);
        let [hx, hz] = wide.half_extents;
        let [ox, oz] = one.half_extents;
        let inch = IN2M;
        let eps = 1e-4; // 0.1 mm past a ray
        vec![
            ("straight ahead of an end file", wide, at(&wide, 2.0 * BASE_M, hz + 0.25 * inch), Arc::Front),
            ("on the front-left corner ray", wide, at(&wide, hx + inch, hz + inch), Arc::Front),
            ("just past the front-left ray", wide, at(&wide, hx + inch + eps, hz + inch), Arc::FlankLeft),
            ("on the front-right corner ray", wide, at(&wide, -(hx + inch), hz + inch), Arc::Front),
            ("just past the front-right ray", wide, at(&wide, -(hx + inch + eps), hz + inch), Arc::FlankRight),
            ("abeam on the left", wide, at(&wide, hx + 3.0 * inch, 0.0), Arc::FlankLeft),
            ("on the rear-left corner ray", wide, at(&wide, hx + inch, -(hz + inch)), Arc::FlankLeft),
            ("just inside the rear-left ray", wide, at(&wide, hx + inch - eps, -(hz + inch)), Arc::Rear),
            ("right behind the middle of a wide block", wide, at(&wide, 0.0, -(hz + 0.25 * inch)), Arc::Rear),
            ("behind an end file", wide, at(&wide, -2.0 * BASE_M, -(hz + 0.25 * inch)), Arc::Rear),
            ("on the 1x1 front-right ray", one, at(&one, -(ox + inch), oz + inch), Arc::Front),
            ("on the 1x1 rear-right ray", one, at(&one, -(ox + inch), -(oz + inch)), Arc::FlankRight),
            ("world +Z of a block facing world +X is its right", turned, [0.0, 0.0, 3.0 * inch], Arc::FlankRight),
        ]
    }

    #[test]
    fn the_boundary_points_fall_in_their_corner_ray_arcs() {
        for (name, b, p, want) in cases() {
            assert_eq!(arc_of(&b, p), want, "{name}: local {:?}", b.to_local(p));
        }
    }

    /// The reason for the corner rays: from the centre, the point straight ahead of a 5x2 block's end file lies at
    /// about 58°, past the 45° line, so a centre apex calls it a flank. The book's diagram calls it the front.
    #[test]
    fn a_centre_apex_would_call_the_end_files_front_a_flank() {
        let (name, b, p, want) = cases()[0];
        assert_eq!(want, Arc::Front, "{name}");
        assert_eq!(centre_apex_arc(&b, p), Arc::FlankLeft, "{name}");
        // On a 1x1 block the centre's diagonals ARE the corner rays, so there only rounding on the ray separates the two
        // readings; on the wider blocks a centre apex gets 5 cases wrong.
        let wrong: Vec<&str> = cases().into_iter().filter(|&(_, b, p, want)| b.frontage > 1 && centre_apex_arc(&b, p) != want)
            .map(|c| c.0).collect();
        assert_eq!(wrong.len(), 5, "a centre apex gets 5 of the wider blocks' boundary cases wrong: {wrong:?}");
    }

    #[test]
    fn to_local_turns_with_godots_rotation_y() {
        let b = make_block(5, 2, [0.0, 0.0, 0.0], std::f64::consts::FRAC_PI_2);
        let [lx, lz] = b.to_local([1.0, 0.0, 0.0]);
        assert!(lx.abs() < 1e-12 && (lz - 1.0).abs() < 1e-12, "world +X is the front of a block at yaw 90°: {lx} {lz}");
        let [lx, lz] = b.to_local(at(&b, 0.3, -0.2));
        assert!((lx - 0.3).abs() < 1e-12 && (lz + 0.2).abs() < 1e-12);
    }

    /// A regiment of `alive` models on 25 mm square bases at the four-unit line's unit 0, posed with `pose`.
    fn posed(system: &str, alive: usize, pose: Option<crate::state::RegimentPose>) -> crate::state::State {
        let mut st = crate::sim::tests::four_unit_line();
        let mut list = st.profiles.list.clone();
        list[0].game_system = system.into();
        list[0].base_w_mm = 25.0;
        list[0].base_d_mm = 25.0;
        st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
        st.positions[0] = vec![[0.0, 0.0, 0.0]; alive];
        st.regiment = vec![pose, None, None, None];
        st
    }

    fn pose(facing_rad: f64, frontage: u8, start_models: u16) -> Option<crate::state::RegimentPose> {
        Some(crate::state::RegimentPose { facing_rad, anchor: [1.0, 0.0, 2.0], frontage, start_models })
    }

    /// Design L14: the frame is the start frontage wide and reaches back to the last occupied rank; the anchor is its front
    /// edge's centre, so the centre lies half the depth behind it, turned with the tray.
    #[test]
    fn a_posed_regiment_block_stands_behind_its_front_edge_anchor() {
        let b = block(&posed(REGIMENTS, 7, pose(0.0, 5, 10)), 0).expect("an aofr unit with a pose has a block");
        assert_eq!((b.frontage, b.start_frontage), (5, 5));
        assert!((b.half_extents[0] - 0.0625).abs() < 1e-12 && (b.half_extents[1] - 0.025).abs() < 1e-12, "{b:?}");
        assert!((b.centre[0] - 1.0).abs() < 1e-12 && (b.centre[2] - 1.975).abs() < 1e-12, "yaw 0: behind = world -Z: {b:?}");
        let turned = block(&posed(REGIMENTS, 7, pose(std::f64::consts::FRAC_PI_2, 5, 10)), 0).unwrap();
        assert!((turned.centre[0] - 0.975).abs() < 1e-12 && (turned.centre[2] - 2.0).abs() < 1e-12, "yaw 90: behind = world -X");
        assert_eq!(arc_of(&turned, [2.0, 0.0, 2.0]), Arc::Front, "the anchor's own side is the front");
    }

    /// The frame keeps the width it started with when casualties thin the last rank, and loses an emptied rank; a unit
    /// that started narrower than its frontage is only that wide.
    #[test]
    fn the_frame_keeps_its_start_width_and_drops_an_emptied_rank() {
        let thin = block(&posed(REGIMENTS, 3, pose(0.0, 5, 10)), 0).unwrap();
        assert!((thin.half_extents[0] - 0.0625).abs() < 1e-12 && (thin.half_extents[1] - 0.0125).abs() < 1e-12, "{thin:?}");
        let narrow = block(&posed(REGIMENTS, 3, pose(0.0, 5, 3)), 0).unwrap();
        assert_eq!(narrow.start_frontage, 3);
        assert!((narrow.half_extents[0] - 0.0375).abs() < 1e-12, "{narrow:?}");
    }

    fn rect(c: [f64; 2], he: [f64; 2], yaw: f64) -> Obb {
        Obb { c, he, yaw, kind: crate::terrain::NONE, slabs: Vec::new() }
    }

    /// `(x, z)` metres in `o`'s own frame (+x its local x, +z its local z), in world XZ.
    fn world(o: &Obb, lx: f64, lz: f64) -> [f64; 2] {
        let (s, c) = o.yaw.sin_cos();
        [o.c[0] + lx * c + lz * s, o.c[1] - lx * s + lz * c]
    }

    /// Two 5-wide, 2-deep blocks of 25 mm bases side by side, edge to edge, at any yaw: 0 apart, not overlapping; pulled
    /// 1" apart along their shared axis they are exactly 1" apart.
    #[test]
    fn flush_blocks_are_zero_apart_and_do_not_overlap() {
        let he = [0.0625, 0.025];
        for yaw in [0.0, 0.7, std::f64::consts::FRAC_PI_2, -2.3] {
            let a = rect([0.4, -0.1], he, yaw);
            let flush = rect(world(&a, 2.0 * he[0], 0.0), he, yaw);
            assert!(obb_gap_m(&a, &flush) < 1e-9, "yaw {yaw}: flush gap {}", obb_gap_m(&a, &flush));
            assert!(!obbs_overlap(&a, &flush, 1e-6), "yaw {yaw}: touching is no overlap");
            let apart = rect(world(&a, 2.0 * he[0] + IN2M, 0.0), he, yaw);
            assert!((obb_gap_m(&a, &apart) - IN2M).abs() < 1e-9, "yaw {yaw}: 1in apart reads {}", obb_gap_m(&a, &apart) / IN2M);
            let behind = rect(world(&a, 0.0, -(2.0 * he[1] + IN2M)), he, yaw);
            assert!((obb_gap_m(&a, &behind) - IN2M).abs() < 1e-9, "yaw {yaw}: 1in behind");
        }
    }

    /// A block turned 45° with its corner 1" from another block's front edge is 1" away, though their centres are far
    /// closer than their half diagonals suggest; turned the other way it touches with its edge.
    #[test]
    fn a_turned_blocks_corner_is_measured_to_the_edge() {
        let a = rect([0.0, 0.0], [0.0625, 0.025], 0.0);
        let h = 0.0125;
        let corner_reach = h * std::f64::consts::SQRT_2;
        let b = rect([0.0, 0.025 + IN2M + corner_reach], [h, h], std::f64::consts::FRAC_PI_4);
        assert!((obb_gap_m(&a, &b) - IN2M).abs() < 1e-9, "corner to edge: {}", obb_gap_m(&a, &b) / IN2M);
        let edge_on = rect([0.0, 0.025 + h], [h, h], 0.0);
        assert!(obb_gap_m(&a, &edge_on) < 1e-9);
        // two corners pointing at each other along the x axis
        let (l, r) = (rect([-corner_reach - IN2M / 2.0, 0.0], [h, h], std::f64::consts::FRAC_PI_4), rect([corner_reach + IN2M / 2.0, 0.0], [h, h], std::f64::consts::FRAC_PI_4));
        assert!((obb_gap_m(&l, &r) - IN2M).abs() < 1e-9, "corner to corner: {}", obb_gap_m(&l, &r) / IN2M);
    }

    /// Moving both rectangles by the same offset changes nothing, and the gap reads the same both ways.
    #[test]
    fn the_gap_is_translation_invariant_and_symmetric() {
        let mut seed: u64 = 7;
        let mut next = || { seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407); (seed >> 11) as f64 / (1u64 << 53) as f64 };
        for _ in 0..200 {
            let a = rect([next() - 0.5, next() - 0.5], [0.01 + next() * 0.1, 0.01 + next() * 0.1], next() * 6.3);
            let b = rect([next() - 0.5, next() - 0.5], [0.01 + next() * 0.1, 0.01 + next() * 0.1], next() * 6.3);
            let (dx, dz) = (next() * 3.0 - 1.5, next() * 3.0 - 1.5);
            let (ma, mb) = (rect([a.c[0] + dx, a.c[1] + dz], a.he, a.yaw), rect([b.c[0] + dx, b.c[1] + dz], b.he, b.yaw));
            let g = obb_gap_m(&a, &b);
            assert!((g - obb_gap_m(&ma, &mb)).abs() < 1e-12 && (g - obb_gap_m(&b, &a)).abs() < 1e-12, "{a:?} {b:?}");
            assert_eq!(obbs_overlap(&a, &b, 0.0), obbs_overlap(&ma, &mb, 0.0));
            assert!(obbs_overlap(&a, &b, 0.0) <= (g == 0.0), "an overlap has gap 0");
        }
    }

    /// Just under and just over 1", and just under and over a 0.5 mm overlap tolerance.
    #[test]
    fn the_boundaries_hold_to_a_tenth_of_a_micrometre() {
        let he = [0.0625, 0.025];
        let a = rect([0.0, 0.0], he, 0.3);
        let at = |d: f64| rect(world(&a, 2.0 * he[0] + d, 0.0), he, 0.3);
        assert!(obb_gap_m(&a, &at(IN2M - 1e-7)) < IN2M && obb_gap_m(&a, &at(IN2M + 1e-7)) > IN2M);
        let tol = 0.0005;
        assert!(!obbs_overlap(&a, &at(-tol + 1e-7), tol), "0.5 mm less a hair is within the tolerance");
        assert!(obbs_overlap(&a, &at(-tol - 1e-7), tol), "past 0.5 mm overlaps");
        assert_eq!(obb_gap_m(&a, &at(-tol - 1e-7)), 0.0);
    }

    /// A round base: touching an edge is 0 apart, 1" off a corner along its diagonal is 1", inside is 0.
    #[test]
    fn a_disc_is_measured_to_the_closest_edge_or_corner() {
        let a = rect([0.2, 0.1], [0.0625, 0.025], 1.1);
        let r = 0.0125;
        assert!(obb_disc_gap_m(&a, world(&a, 0.0, 0.025 + r), r) < 1e-9, "touching the front edge");
        let diag = [0.0625f64, 0.025f64];
        let n = diag[0].hypot(diag[1]);
        let off = world(&a, diag[0] * (1.0 + (IN2M + r) / n), diag[1] * (1.0 + (IN2M + r) / n));
        assert!((obb_disc_gap_m(&a, off, r) - IN2M).abs() < 1e-9, "1in off the corner: {}", obb_disc_gap_m(&a, off, r) / IN2M);
        assert_eq!(obb_disc_gap_m(&a, a.c, r), 0.0, "centre inside");
    }

    /// A block stands inside a zone when every corner does; a border corner counts as inside, 0.1 mm out does not.
    #[test]
    fn a_block_is_inside_a_zone_only_with_every_corner() {
        let zone = rect([0.0, 0.0], [0.3, 0.15], 0.0);
        let he = [0.0625, 0.025];
        assert!(obb_inside(&rect([0.3 - he[0], 0.0], he, 0.0), &zone), "flush with the zone's edge");
        assert!(!obb_inside(&rect([0.3 - he[0] + 1e-4, 0.0], he, 0.0), &zone), "0.1 mm out");
        assert!(!obb_inside(&rect([0.3 - he[0], 0.0], he, 0.2), &zone), "turned, a corner pokes out");
    }

    /// Units 0 and 1 of the four-unit line as AoF: Regiments blocks of `alive` models on 25 mm bases at `frontage`, posed
    /// at `anchors` with `yaw`, each model standing in its book slot: full rows first, the short last row filled from the
    /// block's left (`left` = its local +x side). Unit 2 is a loose 1"-radius disc.
    fn two_blocks(alive: [usize; 2], frontage: u8, anchors: [[f64; 3]; 2], yaw: f64) -> State {
        let mut st = crate::sim::tests::four_unit_line();
        let mut list = st.profiles.list.clone();
        for p in list.iter_mut().take(2) {
            (p.game_system, p.base_w_mm, p.base_d_mm) = (REGIMENTS.into(), 25.0, 25.0);
        }
        st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
        st.regiment = vec![None; 4];
        for u in 0..2 {
            st.positions[u] = vec![[0.0; 3]; alive[u]];
            st.regiment[u] = Some(crate::state::RegimentPose { facing_rad: yaw, anchor: anchors[u], frontage, start_models: alive[u] as u16 });
            let b = block(&st, u).unwrap();
            let files = usize::from(frontage);
            st.positions[u] = (0..alive[u])
                .map(|i| at(&b, b.half_extents[0] - BASE_M * ((i % files) as f64 + 0.5), b.half_extents[1] - BASE_M * ((i / files) as f64 + 0.5)))
                .collect();
        }
        st
    }

    fn put_disc(st: &mut State, u: usize, p: [f64; 3], r: f64) {
        st.positions[u] = vec![p];
        let mut radii = (*st.radii).clone();
        radii[u] = vec![r];
        st.radii = std::rc::Rc::new(radii);
    }

    const FAR: [f64; 3] = [5.0, 0.0, 5.0];

    /// The book measures from the closest model (Measuring Distances; a short last row is real): 7 models at frontage 5
    /// leave three empty rear slots. A round base 0.5" behind the frame at an empty slot is 0.5" from the frame but 1.48"
    /// from the closest real base (the front row's base, one base depth further) - outside the 1" a frame would forbid.
    #[test]
    fn a_short_last_row_is_measured_from_its_real_bases_not_the_frame() {
        let mut st = two_blocks([7, 5], 5, [[1.0, 0.0, 2.0], FAR], 0.4);
        let b = block(&st, 0).unwrap();
        let r = 0.0125;
        let empty_slot_x = b.half_extents[0] - BASE_M * 4.5;
        let behind = at(&b, empty_slot_x, -b.half_extents[1] - 0.5 * IN2M - r);
        put_disc(&mut st, 2, behind, r);
        let frame = obb_disc_gap_m(&footprint(&b), [behind[0], behind[2]], r) / IN2M;
        assert!((frame - 0.5).abs() < 1e-9, "the frame reads 0.5in: {frame}");
        let real = gap_in(&st, 0, 2).unwrap();
        assert!((real - (0.5 + BASE_M / IN2M)).abs() < 1e-9, "the real bases read 0.5in + one base depth: {real}");
        assert_eq!(gap_in(&st, 2, 0), Some(real), "both ways");
        // A zone whose edge cuts diagonally across the empty rear-right slots: every real base is inside, the frame's
        // rear-right corner is not. The edge's normal is the block's own (-x, -z) diagonal, 0.075/sqrt 2 m from its
        // centre: the real bases reach 0.0625/sqrt 2 along it, the frame corner 0.0875/sqrt 2.
        let (o, n) = (at(&b, 0.0, 0.0), { let q = at(&b, -1.0, -1.0); let c = at(&b, 0.0, 0.0); [(q[0] - c[0]) / 2f64.sqrt(), (q[2] - c[2]) / 2f64.sqrt()] });
        let (t, h) = (0.075 / 2f64.sqrt(), 1.0);
        let zone = Obb { c: [o[0] + n[0] * (t - h), o[2] + n[1] * (t - h)], he: [1.0, h], yaw: n[0].atan2(n[1]), kind: crate::terrain::NONE, slabs: Vec::new() };
        assert!(!obb_inside(&footprint(&b), &zone), "the frame pokes out at the empty corner");
        assert_eq!(inside_rect(&st, 0, &zone), Some(true), "every real base stands inside");
    }

    /// Two blocks edge to edge are 0 apart and do not overlap at any yaw; 1" apart they are 1" apart; moving the whole
    /// table changes nothing; a base pushed 1 mm into the other overlaps.
    #[test]
    fn flush_blocks_on_the_table_touch_and_measure_from_their_bases() {
        for yaw in [0.0, 0.6, -1.9] {
            let a0 = [1.0, 0.0, 2.0];
            let probe = two_blocks([5, 5], 5, [a0, FAR], yaw);
            let b = block(&probe, 0).unwrap();
            let side = |d: f64| { let p = at(&b, 2.0 * b.half_extents[0] + d, b.half_extents[1]); [p[0], 0.0, p[2]] };
            let flush = two_blocks([5, 5], 5, [a0, side(0.0)], yaw);
            assert!(gap_in(&flush, 0, 1).unwrap() < 1e-9, "yaw {yaw}: flush");
            assert_eq!(overlaps(&flush, 0, 1, 0.0005), Some(false), "yaw {yaw}: touching");
            let apart = two_blocks([5, 5], 5, [a0, side(IN2M)], yaw);
            assert!((gap_in(&apart, 0, 1).unwrap() - 1.0).abs() < 1e-9, "yaw {yaw}: 1in apart");
            let into = two_blocks([5, 5], 5, [a0, side(-0.001)], yaw);
            assert_eq!(overlaps(&into, 0, 1, 0.0005), Some(true), "yaw {yaw}: 1 mm in");
            let moved = two_blocks([5, 5], 5, [[a0[0] + 0.7, 0.0, a0[2] - 1.3], { let s = side(IN2M); [s[0] + 0.7, 0.0, s[2] - 1.3] }], yaw);
            assert!((gap_in(&moved, 0, 1).unwrap() - gap_in(&apart, 0, 1).unwrap()).abs() < 1e-9, "yaw {yaw}: translation");
        }
    }

    /// A round base touching a block's base is 0 apart and no overlap; 1 mm into it overlaps; two loose units are not
    /// this module's to measure.
    #[test]
    fn a_round_base_against_a_block_and_two_loose_units() {
        let mut st = two_blocks([5, 5], 5, [[1.0, 0.0, 2.0], FAR], 0.0);
        let b = block(&st, 0).unwrap();
        let r = 0.0125;
        put_disc(&mut st, 2, at(&b, 0.0, b.half_extents[1] + r), r);
        assert!(gap_in(&st, 0, 2).unwrap() < 1e-9);
        assert_eq!(overlaps(&st, 2, 0, 0.0005), Some(false));
        put_disc(&mut st, 2, at(&b, 0.0, b.half_extents[1] + r - 0.0004), r);
        assert_eq!(overlaps(&st, 0, 2, 0.0005), Some(false), "0.4 mm in is within the 0.5 mm tolerance");
        put_disc(&mut st, 2, at(&b, 0.0, b.half_extents[1] + r - 0.001), r);
        assert_eq!(overlaps(&st, 0, 2, 0.0005), Some(true));
        assert_eq!(gap_in(&st, 2, 3), None);
        assert_eq!(overlaps(&st, 2, 3, 0.0), None);
        assert_eq!(inside_rect(&st, 2, &footprint(&b)), None);
    }

    #[test]
    fn only_a_posed_regiments_unit_on_the_table_has_a_block() {
        assert!(block(&posed("aof", 7, pose(0.0, 5, 10)), 0).is_none(), "another game system");
        assert!(block(&posed(REGIMENTS, 7, None), 0).is_none(), "no pose");
        assert!(block(&posed(REGIMENTS, 0, pose(0.0, 5, 10)), 0).is_none(), "no model on the table");
        assert!(block(&posed(REGIMENTS, 7, pose(0.0, 5, 10)), 1).is_none(), "another unit");
        let mut st = posed(REGIMENTS, 7, pose(0.0, 5, 10));
        st.regiment.clear();
        assert!(block(&st, 0).is_none(), "a state without any pose");
    }
}
