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
//! Nothing reads this module yet: the callers come with the change's later tasks. Slots, rows and front rows below follow
//! AoF: Regiments Advanced Rules v3.6.1, Unit Formations, Heroes & Units with Mixed Base Sizes and Melee Resolution.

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
const REGIMENTS: &str = "aofr";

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

/// Models per row in a unit of five or ten, and in a unit of three or six (AoF: Regiments Advanced Rules v3.6.1, Unit
/// Formations); the widest row any other unit forms.
const ROW_OF_FIVE: u8 = 5;
const ROW_OF_THREE: u8 = 3;

/// Our slack (metres) for "a whole number of the host's bases": half a millimetre.
const FIT_SLACK_M: f64 = 0.0005;

/// Models per row of a unit of `models` (AoF: Regiments Advanced Rules v3.6.1, Unit Formations: 5 for 5 / 10, 3 for
/// 3 / 6). Our reading for the rest: a lone model stands alone, a multiple of five forms rows of five first (15 -> 5),
/// any other unit the widest row up to five. Equal to the table's `RegimentFormation.default_frontage`.
pub fn book_frontage(models: usize) -> u8 {
    if models <= 1 {
        1
    } else if models.is_multiple_of(usize::from(ROW_OF_FIVE)) {
        ROW_OF_FIVE
    } else if models.is_multiple_of(usize::from(ROW_OF_THREE)) {
        ROW_OF_THREE
    } else {
        models.min(usize::from(ROW_OF_FIVE)) as u8
    }
}

/// Each model's slot `[x, z]` in metres in a block of `frontage` files, centred on the origin: rank 0 (the front) toward
/// +z, files from -x, a short last rank centred on its own models, every cell the size of the unit's largest base,
/// bases touching. `footprints` are `[width, depth]` in metres. A port of the table's `RegimentFormation.local_offsets`
/// with its f32 seams (Godot's vectors are single precision), so both sides place the same bits.
pub fn slot_offsets(footprints: &[[f64; 2]], frontage: usize) -> Vec<[f64; 2]> {
    let n = footprints.len();
    if n == 0 {
        return Vec::new();
    }
    let f = frontage.clamp(1, n);
    let f32_seam = |v: f64| f64::from(v as f32);
    let (cell_w, cell_d) = footprints.iter().fold((0.0_f64, 0.0_f64), |(w, d), fp| (w.max(f32_seam(fp[0])), d.max(f32_seam(fp[1]))));
    let ranks = n.div_ceil(f);
    (0..n)
        .map(|i| {
            let (rank, file) = (i / f, i % f);
            let in_rank = f.min(n - rank * f);
            let x = (file as f64 - (in_rank as f64 - 1.0) / 2.0) * cell_w;
            let z = ((ranks as f64 - 1.0) / 2.0 - rank as f64) * cell_d;
            [f32_seam(x), f32_seam(z)]
        })
        .collect()
}

/// The `(files, ranks)` of host cells joined Hero `hero` covers when its base fits into host `host`'s formation, else
/// `None` (AoF: Regiments Advanced Rules v3.6.1, Heroes & Units with Mixed Base Sizes: a fitting footprint stands first
/// in the front row). Our reading of "fits": its width and depth are whole numbers of the host's base and it is no wider
/// than the host's start frontage.
fn hero_cells(state: &State, host: usize, hero: usize) -> Option<(usize, usize)> {
    let b = block(state, host)?;
    let ((w, d), (hw, hd)) = (base_m(state, host), base_m(state, hero));
    let whole = |v: f64, cell: f64| {
        let k = (v / cell).round();
        (k >= 1.0 && (v - k * cell).abs() <= FIT_SLACK_M).then_some(k as usize)
    };
    let (files, ranks) = (whole(hw, w)?, whole(hd, d)?);
    (files <= usize::from(b.start_frontage)).then_some((files, ranks))
}

/// Does joined Hero `hero`'s base fit into host `host`'s formation (see `hero_cells`)?
pub fn hero_fits(state: &State, host: usize, hero: usize) -> bool {
    hero_cells(state, host, hero).is_some()
}

/// Unit `u`'s living joined Heroes, in join order.
fn living_heroes(state: &State, u: usize) -> impl Iterator<Item = usize> + '_ {
    state.attached.get(u).into_iter().flatten().copied().filter(|&h| state.positions.get(h).is_some_and(|p| !p.is_empty()))
}

/// Unit `u`'s full rows for melee resolution, `None` without a block (AoF: Regiments Advanced Rules v3.6.1, Melee
/// Resolution; Heroes & Units with Mixed Base Sizes). Rows are whole multiples of the front row at the start, before
/// Heroes; a fitting joined Hero counts as the models its base covers; one that does not fit counts as one model once
/// only the last row remains; a unit that started with one model always has one full row.
pub fn full_rows(state: &State, u: usize) -> Option<usize> {
    let b = block(state, u)?;
    if state.regiment[u]?.start_models <= 1 {
        return Some(1);
    }
    let own = state.positions[u].len();
    let last_row_only = own <= usize::from(b.frontage);
    let heroes: usize = living_heroes(state, u)
        .map(|h| match hero_cells(state, u, h) {
            Some((files, ranks)) => files * ranks,
            None => usize::from(last_row_only),
        })
        .sum();
    Some((own + heroes) / usize::from(b.start_frontage))
}

/// The members in unit `u`'s two front rows once its ranks are closed, `(unit, model)` pairs; empty without a block
/// (AoF: Regiments Advanced Rules v3.6.1, Heroes & Units with Mixed Base Sizes). Fitting joined Heroes stand first in
/// the front row, side by side in join order, and push the unit's models back; the unit's models fill the free slots of
/// both rows in their own order.
pub fn front_rows_models(state: &State, u: usize) -> Vec<(usize, usize)> {
    let Some(b) = block(state, u) else {
        return Vec::new();
    };
    let files = usize::from(b.frontage);
    let (mut out, mut used_files, mut taken) = (Vec::new(), 0, 0);
    for h in living_heroes(state, u) {
        if let Some((w, d)) = hero_cells(state, u, h).filter(|&(w, _)| used_files + w <= files) {
            out.push((h, 0));
            used_files += w;
            taken += w * d.min(2);
        }
    }
    let free = (2 * files).saturating_sub(taken);
    out.extend((0..state.positions[u].len().min(free)).map(|m| (u, m)));
    out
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

    /// The table's `RegimentFormation.local_offsets` for n = 1, 3, 5, 6, 10, 20 models at the book frontage, 25 mm bases
    /// except a 25 x 32 mm second model (its depth sets every rank's depth), as the f32 bits of each `[x, z]` (captured
    /// from a headless Godot run of the table script).
    const TABLE_LAYOUT: &[(usize, &[[u32; 2]])] = &[
        (1, &[[0x00000000, 0x00000000]]),
        (3, &[[0xbccccccd, 0x00000000], [0x00000000, 0x00000000], [0x3ccccccd, 0x00000000]]),
        (5, &[
            [0xbd4ccccd, 0x00000000], [0xbccccccd, 0x00000000], [0x00000000, 0x00000000], [0x3ccccccd, 0x00000000],
            [0x3d4ccccd, 0x00000000],
        ]),
        (6, &[
            [0xbccccccd, 0x3c83126f], [0x00000000, 0x3c83126f], [0x3ccccccd, 0x3c83126f], [0xbccccccd, 0xbc83126f],
            [0x00000000, 0xbc83126f], [0x3ccccccd, 0xbc83126f],
        ]),
        (10, &[
            [0xbd4ccccd, 0x3c83126f], [0xbccccccd, 0x3c83126f], [0x00000000, 0x3c83126f], [0x3ccccccd, 0x3c83126f],
            [0x3d4ccccd, 0x3c83126f], [0xbd4ccccd, 0xbc83126f], [0xbccccccd, 0xbc83126f], [0x00000000, 0xbc83126f],
            [0x3ccccccd, 0xbc83126f], [0x3d4ccccd, 0xbc83126f],
        ]),
        (20, &[
            [0xbd4ccccd, 0x3d449ba6], [0xbccccccd, 0x3d449ba6], [0x00000000, 0x3d449ba6], [0x3ccccccd, 0x3d449ba6],
            [0x3d4ccccd, 0x3d449ba6], [0xbd4ccccd, 0x3c83126f], [0xbccccccd, 0x3c83126f], [0x00000000, 0x3c83126f],
            [0x3ccccccd, 0x3c83126f], [0x3d4ccccd, 0x3c83126f], [0xbd4ccccd, 0xbc83126f], [0xbccccccd, 0xbc83126f],
            [0x00000000, 0xbc83126f], [0x3ccccccd, 0xbc83126f], [0x3d4ccccd, 0xbc83126f], [0xbd4ccccd, 0xbd449ba6],
            [0xbccccccd, 0xbd449ba6], [0x00000000, 0xbd449ba6], [0x3ccccccd, 0xbd449ba6], [0x3d4ccccd, 0xbd449ba6],
        ]),
    ];

    #[test]
    fn slot_offsets_place_the_same_bits_as_the_table_layout() {
        for &(n, want) in TABLE_LAYOUT {
            let fps: Vec<[f64; 2]> = (0..n).map(|i| if i == 1 { [0.025, 0.032] } else { [0.025, 0.025] }).collect();
            // compared as the exact f64 values: a slot off the f32 grid (no seam) differs from the table's
            let want: Vec<[f64; 2]> = want.iter().map(|w| [f64::from(f32::from_bits(w[0])), f64::from(f32::from_bits(w[1]))]).collect();
            assert_eq!(slot_offsets(&fps, usize::from(book_frontage(n))), want, "n = {n}");
        }
        assert!(slot_offsets(&[], 5).is_empty());
    }

    #[test]
    fn the_book_frontage_is_five_for_five_and_ten_three_for_three_and_six() {
        let got: Vec<u8> = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 15, 20].iter().map(|&n| book_frontage(n)).collect();
        assert_eq!(got, [1, 2, 3, 4, 5, 3, 5, 5, 3, 5, 3, 5, 5]);
        assert_eq!(book_frontage(0), 1);
    }

    /// `posed` with its joined Hero "ah" (unit 1) on a base of `hero_mm` (`[0, 0]` = no Hero on the table).
    fn with_hero(alive: usize, start_models: u16, hero_mm: [f64; 2]) -> crate::state::State {
        let mut st = posed(REGIMENTS, alive, pose(0.0, 5, start_models));
        let mut list = st.profiles.list.clone();
        list.push(list[0].clone());
        (list[1].base_w_mm, list[1].base_d_mm) = (hero_mm[0], hero_mm[1]);
        st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
        let r = &*st.roster;
        st.roster = std::rc::Rc::new(crate::state::Roster { keys: r.keys.clone(), index: r.index.clone(), profile: vec![0, 1, 0, 0] });
        st.positions[1] = if hero_mm == [0.0, 0.0] { Vec::new() } else { vec![[0.0, 0.0, 0.0]] };
        st
    }

    /// The book's example: ten models in rows of five have two full rows, eight have one; a unit that started with one
    /// model always has one; a unit without a block has none.
    #[test]
    fn full_rows_follow_the_book_example() {
        assert_eq!(full_rows(&with_hero(10, 10, [0.0, 0.0]), 0), Some(2));
        assert_eq!(full_rows(&with_hero(8, 8, [0.0, 0.0]), 0), Some(1));
        assert_eq!(full_rows(&with_hero(1, 1, [0.0, 0.0]), 0), Some(1));
        assert_eq!(full_rows(&with_hero(1, 1, [25.0, 25.0]), 0), Some(1), "a lone model with a Hero still has one");
        assert_eq!(full_rows(&posed("aof", 10, pose(0.0, 5, 10)), 0), None);
    }

    /// A fitting Hero counts as the models its base covers (2 x 2 = 4: nine models become two rows); one that does not fit
    /// counts nothing until only the last row remains, then one model. RED: drop the Hero term -> 9 stays one row.
    #[test]
    fn a_fitting_hero_counts_its_cells_and_a_misfit_counts_one_in_the_last_row() {
        assert_eq!(full_rows(&with_hero(9, 10, [50.0, 50.0]), 0), Some(2));
        assert_eq!(full_rows(&with_hero(9, 10, [32.0, 32.0]), 0), Some(1));
        assert_eq!(full_rows(&with_hero(4, 10, [32.0, 32.0]), 0), Some(1), "last row: the misfit counts one model");
        assert_eq!(full_rows(&with_hero(3, 10, [32.0, 32.0]), 0), Some(0));
    }

    #[test]
    fn a_hero_fits_on_whole_bases_no_wider_than_the_start_frontage() {
        assert!(hero_fits(&with_hero(10, 10, [50.0, 50.0]), 0, 1));
        assert!(hero_fits(&with_hero(10, 10, [50.0, 25.0]), 0, 1));
        assert!(hero_fits(&with_hero(10, 10, [25.0, 25.0]), 0, 1));
        assert!(!hero_fits(&with_hero(10, 10, [32.0, 32.0]), 0, 1), "not a whole number of bases");
        assert!(!hero_fits(&with_hero(10, 10, [150.0, 25.0]), 0, 1), "six files are wider than five");
        assert!(!hero_fits(&posed("aof", 10, pose(0.0, 5, 10)), 0, 1), "no block");
    }

    /// Two rows of five: twelve models put ten in front; a fitting 2 x 2 Hero stands first and takes four slots, so six
    /// of the unit's models stay in front; a misfit stands beside the unit and takes none.
    #[test]
    fn the_front_rows_hold_two_ranks_and_a_fitting_hero_first() {
        let ids = |v: Vec<(usize, usize)>| v.into_iter().map(|(u, m)| u * 100 + m).collect::<Vec<_>>();
        assert_eq!(ids(front_rows_models(&with_hero(12, 12, [0.0, 0.0]), 0)), (0..10).collect::<Vec<_>>());
        assert_eq!(ids(front_rows_models(&with_hero(12, 12, [50.0, 50.0]), 0)), [100, 0, 1, 2, 3, 4, 5]);
        assert_eq!(ids(front_rows_models(&with_hero(3, 10, [32.0, 32.0]), 0)), [0, 1, 2]);
        assert!(front_rows_models(&posed("aof", 10, pose(0.0, 5, 10)), 0).is_empty());
    }
}
