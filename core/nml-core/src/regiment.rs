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

use crate::state::State;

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
