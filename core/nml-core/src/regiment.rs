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
//! The shooting arc (`shooting_arc`) is read by the shooting callers alone (the volley's die count and sight, the menu's
//! shot offers); the rest waits for the change's later tasks. Slots, rows and striking rows below follow
//! AoF: Regiments Advanced Rules v3.6.1, Unit Formations, Heroes & Units with Mixed Base Sizes and Melee Resolution.
//!
//! Rectangles (`terrain::Obb`, world XZ metres: centre, half extents along the local x and z axes, yaw as Godot's
//! `rotation.y`) are measured by their closest points: the book measures between two models from the closest point of
//! their bases (AoF: Regiments Advanced Rules v3.6.1, Measuring Distances). Touching edges are 0 apart.

use crate::acts::{rule_on, PENDING_EPOCH_AOFR_FRONT_ARC_SHOOTING, PENDING_EPOCH_HERO_OWN_BASE};
use crate::state::{RegimentPose, State};
use std::borrow::Cow;
use crate::terrain::{obb_edges_m, obb_holds_m, Obb};

/// One of the four 90° quadrants around a block, named from the block's own point of view.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Arc {
    Front,
    FlankLeft,
    FlankRight,
    Rear,
}

impl Arc {
    /// The facing as the battle log names it.
    pub fn label(self) -> &'static str {
        match self {
            Arc::Front => "FRONT",
            Arc::FlankLeft => "LEFT FLANK",
            Arc::FlankRight => "RIGHT FLANK",
            Arc::Rear => "REAR",
        }
    }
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

/// Our slack (metres) for the last digits of a comparison; no measure reads it.
const ROUNDING_M: f64 = 1e-9;

/// The AoF: Regiments game system key (`Profile::game_system`).
pub(crate) const REGIMENTS: &str = "aofr";

/// The pose of `u`'s tray, `None` where `block` is `None`.
fn tray(state: &State, u: usize) -> Option<RegimentPose> {
    let pose = state.regiment.get(u).copied().flatten()?;
    (state.positions.get(u).is_some_and(|p| !p.is_empty()) && pose.frontage != 0 && state.profile(u).game_system == REGIMENTS).then_some(pose)
}

/// Unit `u`'s block, the only way a rule reaches block logic: `Some` for an AoF: Regiments unit with a pose and a model
/// on the table, `None` for every other unit (AoF: Regiments Advanced Rules v3.6.1, Unit Facing and Formation, pp.5-6).
pub fn block(state: &State, u: usize) -> Option<Block> {
    let pose = tray(state, u)?;
    let alive = state.positions[u].len();
    let files = usize::from(pose.frontage);
    let start_files = files.min(usize::from(pose.start_models).max(1));
    // a Hero in the front row pushes models back, so the last occupied rank is the one of all of them together
    let now = if living_heroes(state, u).next().is_none() { alive.div_ceil(files) } else { seats_at(state, u, start_files, files).0.ranks() };
    // a walk keeps the depth it was judged with (`walked`): at least what stands now, at most the full block
    let ranks = state.walk_ranks.filter(|&(i, _)| i == u)
        .map_or(now, |(_, r)| usize::from(r).clamp(now, full_ranks(state, u, start_files, files).max(now)));
    let (w, d) = base_m(state, u);
    let half_extents = [start_files as f64 * w / 2.0, ranks as f64 * d / 2.0];
    let (s, c) = pose.facing_rad.sin_cos();
    // the front edge's centre is the anchor; the frame's centre lies half its depth behind it (local -Z)
    let centre = [pose.anchor[0] - s * half_extents[1], pose.anchor[1], pose.anchor[2] - c * half_extents[1]];
    Some(Block { centre, facing_rad: pose.facing_rad, frontage: pose.frontage, start_frontage: start_files as u8, half_extents })
}

/// The ranks of the full block: everybody who started, every joined Hero who stands in the row seated too, dead or alive.
fn full_ranks(state: &State, u: usize, start_files: usize, files: usize) -> usize {
    let heroes: Vec<[f64; 2]> = state.attached.get(u).into_iter().flatten().map(|&h| base_m(state, h).into()).collect();
    let started = state.regiment.get(u).copied().flatten().map_or(0, |p| usize::from(p.start_models));
    Seats::new(base_m(state, u).into(), started, &heroes, start_files, files).ranks()
}

/// Whether a block that ends facing `facing_rad` has turned since the start `state` holds: the walk's own decision.
pub fn turns(state: &State, u: usize, facing_rad: f64) -> bool {
    state.regiment.get(u).copied().flatten().is_some_and(|start| {
        let off = (facing_rad - start.facing_rad).rem_euclid(std::f64::consts::TAU);
        off.min(std::f64::consts::TAU - off) > crate::regiment_move::EPS_RAD
    })
}

/// Whether the drop to `pose` turns the block: `turns` after the snap the move check makes (`regiment_move::snap`), so a
/// wobble that is walked as a straight line is no turn. `hold`: a turn in place, which may pass 90 degrees.
pub fn drop_turns(state: &State, u: usize, pose: crate::activation::BlockPose, hold: bool) -> bool {
    use crate::regiment_move::{snap, Mode, Pose};
    block(state, u).is_some_and(|b| {
        let ((s, c), d, [x, y, z]) = (pose.facing_rad.sin_cos(), b.half_extents[1], pose.anchor);
        let to = Pose { centre: [x - s * d, y, z - c * d], facing_rad: pose.facing_rad };
        let mode = if hold { Mode::Hold } else { Mode::Advance };
        turns(state, u, snap(Pose::from(&b), to, mode, b.half_extents[0].hypot(d)).facing_rad)
    })
}

/// The pose of a walk's `trace` whose depth the whole walk is read with: the last one that turns and names its ranks. A
/// straight walk reads the same at every depth. A turn is what `drop_turns` calls one: the start may have been read
/// from the table again since a row was noted, a wobble away from it.
pub fn turned_with(state: &State, u: usize, trace: &[crate::activation::BlockPose]) -> Option<crate::activation::BlockPose> {
    trace.iter().rev().copied().find(|p| p.ranks.is_some() && drop_turns(state, u, *p, false))
}

/// `state` with block unit `u` read at the depth its walk was judged with, when the drop's pose names one: a rank lost to
/// the walk's own Dangerous test changes neither its path nor its length (AoF: Regiments Advanced Rules v3.6.1).
pub fn walked(state: &State, u: usize, pose: Option<crate::activation::BlockPose>) -> Cow<'_, State> {
    pose.and_then(|p| p.ranks).map_or(Cow::Borrowed(state), |r| Cow::Owned(State { walk_ranks: Some((u, r)), ..state.clone() }))
}

/// The ranks unit `u`'s block is read with, to name in an accepted walk's pose; `None` without a block.
pub fn ranks(state: &State, u: usize) -> Option<u8> {
    block(state, u).map(|b| (b.half_extents[1] * 2.0 / base_m(state, u).1).round() as u8)
}

/// One model's base of unit `u`, `(width, depth)` in metres: the profile's base in millimetres, else the first model's
/// disc (its diameter both ways).
pub(crate) fn base_m(state: &State, u: usize) -> (f64, f64) {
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

    /// The point `l` (`[x, z]` metres in the block's own frame, as `to_local` gives it) in world coordinates, at the
    /// centre's height.
    pub fn to_world(&self, l: [f64; 2]) -> [f64; 3] {
        let (s, c) = self.facing_rad.sin_cos();
        [self.centre[0] + l[0] * c + l[1] * s, self.centre[1], self.centre[2] - l[0] * s + l[1] * c]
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

/// A shooting model's own front arc (lead reading L3): bounded by its base's front edge and the 45-degree rays out of
/// its two front corners, the unit's facing (AoF: Regiments Advanced Rules v3.6.1, Line of Sight; Who Can Shoot).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ModelArc {
    facing_rad: f64,
    half: [f64; 2],
}

/// How far a front-arc corner ray is followed (metres): past any table.
const ARC_RAY_M: f64 = 1.0e3;

impl ModelArc {
    /// Does a target base (a disc of `r_m` metres at `tp`) reach into the front arc of the model standing at `sp`? Any
    /// point of the base counts, the boundary included.
    pub fn holds(&self, sp: [f64; 3], tp: [f64; 3], r_m: f64) -> bool {
        let own = Block { centre: sp, facing_rad: self.facing_rad, frontage: 1, start_frontage: 1, half_extents: self.half };
        let (p, [hx, hz]) = (own.to_local(tp), self.half);
        if p[1] - hz >= (p[0].abs() - hx).max(0.0) - ON_RAY_EPS_M {
            return true;
        }
        let (fl, fr) = ([hx, hz], [-hx, hz]);
        let gap = point_seg_m(p, fr, fl)
            .min(point_seg_m(p, fl, [hx + ARC_RAY_M, hz + ARC_RAY_M]))
            .min(point_seg_m(p, fr, [-hx - ARC_RAY_M, hz + ARC_RAY_M]));
        gap <= r_m + ON_RAY_EPS_M
    }
}

/// Unit `u`'s per-model shooting arc from `PENDING_EPOCH_AOFR_FRONT_ARC_SHOOTING`: `None` before it and for every unit
/// without a block (any other game system), whose models shoot all round as before. A Hero joined to a block is one of
/// its models: the block's facing, its own base's corners (a round base: the square around it, as the block move reads
/// it). Shooting alone asks this: a rule that needs line of sight only (a spell, a Mark, a buff) has no arc.
pub fn shooting_arc(state: &State, u: usize, rules_epoch: u32) -> Option<ModelArc> {
    if !rule_on(rules_epoch, PENDING_EPOCH_AOFR_FRONT_ARC_SHOOTING) {
        return None;
    }
    let b = block(state, state.attached_to.get(u).copied().flatten().unwrap_or(u))?;
    let (w, d) = base_m(state, u);
    Some(ModelArc { facing_rad: b.facing_rad, half: [w / 2.0, d / 2.0] })
}

/// `(n, m)`: how many of unit `u`'s `m` models hold a model of target `t` (or of its joined heroes) in their front arc
/// (`shooting_arc`), sight and range aside; `None` where no arc applies. The volley's "Front arc" line reads it.
pub fn front_arc_count(state: &State, u: usize, t: usize, rules_epoch: u32) -> Option<(usize, usize)> {
    let arc = shooting_arc(state, u, rules_epoch)?;
    let targets: Vec<([f64; 3], f64)> = std::iter::once(t)
        .chain(state.attached[t].iter().copied())
        .flat_map(|v| state.positions[v].iter().enumerate().map(move |(k, &p)| (p, state.radii[v].get(k).copied().unwrap_or(0.0))))
        .collect();
    let own = &state.positions[u];
    Some((own.iter().filter(|&&sp| targets.iter().any(|&(tp, r)| arc.holds(sp, tp, r))).count(), own.len()))
}

/// Does any model of `u`, its joined Heroes included, have target `t` in its front arc (`front_arc_count`)? True where no
/// arc applies.
pub fn front_arc_open(state: &State, u: usize, t: usize, rules_epoch: u32) -> bool {
    std::iter::once(u).chain(state.attached.get(u).into_iter().flatten().copied())
        .any(|m| front_arc_count(state, m, t, rules_epoch).is_none_or(|(n, _)| n > 0))
}

/// Models per row in a unit of five or ten, and in a unit of three or six (AoF: Regiments Advanced Rules v3.6.1, Unit
/// Formations); the widest row any other unit forms.
const ROW_OF_FIVE: u8 = 5;
const ROW_OF_THREE: u8 = 3;

/// How far (in files) a short last rank shifts toward the unit's left when its centre falls between two files (spec RG-01c).
const HALF_FILE: f64 = 0.5;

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
/// +z, files from -x (the unit's right), every cell the size of the unit's largest base, bases touching. `footprints` are
/// `[width, depth]` in metres. A short last rank stands in the files of the full ranks, centred on the frontage and half a
/// file toward the unit's own left (+x) when that centre falls between two files (spec RG-01c; AoF: Regiments Advanced
/// Rules v3.6.1, Unit Formations: edge to edge and corner to corner). Full ranks are a port of the table's
/// `RegimentFormation.local_offsets` with its f32 seams (Godot's vectors are single precision), so both place the same
/// bits; the table still centres a short rank on its own models until its layout follows this rule.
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
            let toward_left = if (f - in_rank) % 2 == 1 { HALF_FILE } else { 0.0 };
            let x = (file as f64 - (in_rank as f64 - 1.0) / 2.0 + toward_left) * cell_w;
            let z = ((ranks as f64 - 1.0) / 2.0 - rank as f64) * cell_d;
            [f32_seam(x), f32_seam(z)]
        })
        .collect()
}

/// `(files, ranks)`: how many host bases (`[width, depth]`, metres) a `hero` base spans when both are whole numbers of
/// them and it is no wider than `start_frontage` files, else `None`.
fn cells_of(host: [f64; 2], hero: [f64; 2], start_frontage: usize) -> Option<(usize, usize)> {
    let whole = |v: f64, cell: f64| {
        let k = (v / cell).round();
        (k >= 1.0 && (v - k * cell).abs() <= FIT_SLACK_M).then_some(k as usize)
    };
    let (files, ranks) = (whole(hero[0], host[0])?, whole(hero[1], host[1])?);
    (files <= start_frontage).then_some((files, ranks))
}

/// A joined hero's cells in its block (row-major indices of the block's grid), `None` = it stands beside.
type HeroCells = Option<Vec<usize>>;

/// Where everybody in a block stands: the files of its grid, every joined hero's cells and every host model's cell.
struct Seats {
    files: usize,
    heroes: Vec<HeroCells>,
    hosts: Vec<usize>,
}

impl Seats {
    /// The one fit test for joined heroes (AoF: Regiments Advanced Rules v3.6.1, Heroes & Units with Mixed Base Sizes:
    /// a footprint that fits into formation stands first in the front row, one that does not stands next to the unit;
    /// spec RG-29). `n` host models on `host` bases at `frontage` files with the `heroes`' bases in join order. A base fits
    /// by `cells_of` at `start_frontage`, side by side from the unit's right while files are left. That asks the bases and
    /// the start alone, so no loss moves a hero in or out of the row. The models take the free cells in their own order.
    fn new(host: [f64; 2], n: usize, heroes: &[[f64; 2]], start_frontage: usize, frontage: usize) -> Seats {
        let mut used = 0;
        let spans: Vec<Option<(usize, usize, usize)>> = heroes.iter().map(|&h| {
            let (w, d) = cells_of(host, h, start_frontage).filter(|(w, _)| used + w <= start_frontage)?;
            used += w;
            Some((used - w, w, d))
        }).collect();
        let files = frontage.clamp(1, (n + used).max(1));
        let heroes: Vec<HeroCells> = spans.into_iter().map(|s| s.map(|(at, w, d)| (0..d).flat_map(|r| (at..at + w).map(move |k| r * files + k)).collect())).collect();
        let hosts = (0..).filter(|k| !heroes.iter().flatten().any(|ids| ids.contains(k))).take(n).collect();
        Seats { files, heroes, hosts }
    }

    fn ranks(&self) -> usize {
        self.heroes.iter().flatten().flatten().chain(&self.hosts).max().map_or(0, |k| k / self.files + 1)
    }

    /// Every cell of the whole rectangle, `[x, z]` in metres in the block's frame (as `slot_offsets`).
    fn grid(&self, host: [f64; 2]) -> Vec<[f64; 2]> {
        slot_offsets(&vec![host; self.ranks() * self.files], self.files)
    }
}

/// The places of block `u` with its living joined heroes, and who they are in join order; `None` without a block.
fn seats(state: &State, u: usize) -> Option<(Seats, Vec<usize>)> {
    block(state, u).map(|b| seats_at(state, u, usize::from(b.start_frontage), usize::from(b.frontage)))
}

fn seats_at(state: &State, u: usize, start_frontage: usize, frontage: usize) -> (Seats, Vec<usize>) {
    let base = |m: usize| -> [f64; 2] { base_m(state, m).into() };
    let heroes: Vec<usize> = living_heroes(state, u).collect();
    let bases: Vec<[f64; 2]> = heroes.iter().map(|&h| base(h)).collect();
    (Seats::new(base(u), state.positions[u].len(), &bases, start_frontage, frontage), heroes)
}

/// The slots of block `u`'s own models, now `b`, as they stand with its living joined heroes: the places its frame reads.
/// A move keeps each model where it stands.
pub(crate) fn own_slots(state: &State, u: usize, b: &Block) -> Vec<[f64; 2]> {
    let (seats, heroes) = seats_at(state, u, usize::from(b.start_frontage), usize::from(b.frontage));
    let bases: Vec<[f64; 2]> = heroes.iter().map(|&h| base_m(state, h).into()).collect();
    slots_of(base_m(state, u).into(), &bases, &seats)[..seats.hosts.len()].to_vec()
}

/// Where a block with no models on the table puts `n` of them, set down in its formation: offsets from its middle, world
/// XZ metres, turned as its pose faces, its living joined Heroes seated. `None` without a pose or below the block moves' epoch.
pub(crate) fn arrival_places(state: &State, u: usize, n: usize, rules_epoch: u32) -> Option<Vec<(f64, f64)>> {
    let pose = state.regiment.get(u).copied().flatten().filter(|_| crate::acts::rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE))?;
    if state.profile(u).game_system != REGIMENTS {
        return None;
    }
    let heroes: Vec<[f64; 2]> = living_heroes(state, u).map(|h| base_m(state, h).into()).collect();
    let (slots, _) = hero_block_seats(base_m(state, u).into(), n, usize::from(pose.start_models), &heroes, usize::from(pose.frontage));
    let (s, c) = pose.facing_rad.sin_cos();
    Some(slots.iter().take(n).map(|l| (l[0] * c + l[1] * s, -l[0] * s + l[1] * c)).collect())
}

/// The frame of block `u` stands at the height of its highest model, after its models were settled on the ground.
pub(crate) fn rest_on_models(state: &mut State, u: usize, rules_epoch: u32) {
    if !crate::acts::rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE) {
        return;
    }
    let top = state.positions[u].iter().map(|p| p[1]).reduce(f64::max);
    if let (Some(y), Some(pose)) = (top, state.regiment.get_mut(u).and_then(Option::as_mut)) {
        pose.anchor[1] = y;
    }
}

/// Every host cell of a block's whole rectangle, `[x, z]` in metres in the block's frame, the empty files of a short last
/// rank among them: the ground a block with these joined Heroes takes (`hero_block_slots`; a Hero beside it aside).
pub fn block_cells(host: [f64; 2], n: usize, heroes: &[[f64; 2]], frontage: usize) -> Vec<[f64; 2]> {
    Seats::new(host, n, heroes, frontage.max(1), frontage.max(1)).grid(host)
}

/// A block's slots with its joined Heroes, `[x, z]` in metres in the block's frame (as `slot_offsets`): the `n` host
/// models first, then one slot per hero (the centre of its base). A hero that fits (`Seats`) stands first in the
/// front row on its cells and pushes the host models back; they fill the free cells in their own order. A short last
/// rank stands as `slot_offsets` centres it, or next to the hero whose base reaches into it. A hero that
/// does not fit stands next to the front row on the unit's left, front edges flush (our reading of "next to the
/// unit"), and leaves the models on `slot_offsets` of the block without it. AoF: Regiments Advanced Rules v3.6.1,
/// Heroes & Units with Mixed Base Sizes.
pub fn hero_block_slots(host: [f64; 2], n: usize, heroes: &[[f64; 2]], frontage: usize) -> Vec<[f64; 2]> {
    hero_block_seats(host, n, frontage, heroes, frontage).0
}

/// `hero_block_slots` with how deep (metres) the block stands on them: every occupied rank, those a fitting hero covers or
/// pushes the models into among them, as `block`'s frame counts them. The slots' origin is the middle of that depth, so the
/// front edge lies half of it ahead (+z); a hero beside the block adds nothing. `n` models are left of `start_models`, and
/// the start decides which hero fits: the files of its front row then, at most `frontage`, as `block` reads its pose.
pub fn hero_block_seats(host: [f64; 2], n: usize, start_models: usize, heroes: &[[f64; 2]], frontage: usize) -> (Vec<[f64; 2]>, f64) {
    let files = frontage.max(1);
    let seats = Seats::new(host, n, heroes, files.min(start_models.max(1)), files);
    (slots_of(host, heroes, &seats), seats.ranks() as f64 * host[1])
}

fn slots_of(host: [f64; 2], heroes: &[[f64; 2]], seats: &Seats) -> Vec<[f64; 2]> {
    let (grid, last) = (seats.grid(host), seats.ranks().saturating_sub(1) * seats.files);
    let in_last = seats.hosts.iter().filter(|&&k| k >= last).count();
    let centred = seats.heroes.iter().flatten().flatten().all(|&k| k < last);
    let short = if centred { slot_offsets(&vec![host; last + in_last], seats.files) } else { grid.clone() };
    let mut out: Vec<[f64; 2]> = seats.hosts.iter().map(|&k| if k < last { grid[k] } else { short[k] }).collect();
    let mean = |ids: &[usize]| ids.iter().fold([0.0, 0.0], |a, &k| [a[0] + grid[k][0], a[1] + grid[k][1]]).map(|v| v / ids.len() as f64);
    let front_edge = grid.first().map_or(host[1] / 2.0, |s| s[1] + host[1] / 2.0);
    let mut flank = grid.iter().map(|s| s[0] + host[0] / 2.0).fold(0.0, f64::max);
    for (h, cells) in heroes.iter().zip(&seats.heroes) {
        out.push(match cells {
            Some(ids) => mean(ids),
            None => {
                flank += h[0];
                [flank - h[0] / 2.0, front_edge - h[1] / 2.0]
            }
        });
    }
    out
}

/// Does joined Hero `hero`'s base fit into host `host`'s formation (`Seats`)?
pub fn hero_fits(state: &State, host: usize, hero: usize) -> bool {
    seats(state, host).is_some_and(|(s, hs)| hs.iter().zip(&s.heroes).any(|(&h, cells)| h == hero && cells.is_some()))
}

/// Unit `u`'s living joined Heroes, in join order.
fn living_heroes(state: &State, u: usize) -> impl Iterator<Item = usize> + '_ {
    state.attached.get(u).into_iter().flatten().copied().filter(|&h| state.positions.get(h).is_some_and(|p| !p.is_empty()))
}

/// Unit `u`'s full rows for melee resolution, `None` without a block (AoF: Regiments Advanced Rules v3.6.1, Melee
/// Resolution; Heroes & Units with Mixed Base Sizes). Rows are whole multiples of the front row at the start, before
/// Heroes; a fitting joined Hero (`Seats`) counts as the models its base covers; one that does not fit counts as one
/// model once only the last row remains; a unit that started with one model always has one full row.
pub fn full_rows(state: &State, u: usize) -> Option<usize> {
    let b = block(state, u)?;
    if state.regiment[u]?.start_models <= 1 {
        return Some(1);
    }
    let own = state.positions[u].len();
    let last_row_only = own <= usize::from(b.frontage);
    let heroes: usize = seats(state, u)?.0.heroes.iter().map(|cells| cells.as_ref().map_or(usize::from(last_row_only), Vec::len)).sum();
    Some((own + heroes) / usize::from(b.start_frontage))
}

/// The enemy rows unit `u` adds to its opponent's melee total (AoF: Regiments Advanced Rules v3.6.1, Melee Resolution:
/// "plus the number of full rows the enemy unit has"): its `full_rows` from `PENDING_EPOCH_AOFR_FULL_ROWS`, 0 below it
/// and for a unit without a block, so every other system keeps the plain wound count.
pub fn melee_rows(state: &State, u: usize, rules_epoch: u32) -> i64 {
    if !crate::acts::rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_FULL_ROWS) {
        return 0;
    }
    full_rows(state, u).map_or(0, |r| r as i64)
}

/// May a unit whose `side` a charge hit strike in that melee (AoF: Regiments Advanced Rules v3.6.1 pp. 10-11, Who Can Strike)?
/// Its models strike only at what stands in their front facing, so from `PENDING_EPOCH_AOFR_NO_SIDE_STRIKE_BACK` not after a
/// charge into a flank or the rear; `None` (no block, no side named) counts as the front.
pub fn strikes_back(side: Option<Arc>, rules_epoch: u32) -> bool {
    matches!(side, Some(Arc::Front) | None) || !crate::acts::rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_NO_SIDE_STRIKE_BACK)
}

/// AoF: Regiments Advanced Rules v3.6.1 p. 12, Flanking: the morale roll of a unit charged in its flank, and in its rear.
const FLANKED_MORALE_MOD: i64 = -1;
const REAR_MORALE_MOD: i64 = -2;

/// What a charge into its `side` does to a block's morale roll after that melee: `FLANKED_MORALE_MOD` or `REAR_MORALE_MOD`
/// from `PENDING_EPOCH_AOFR_FLANK_MORALE`; 0 below it, for the front, and for a charge that hit no block's side (`None`).
pub fn flanking_morale(side: Option<Arc>, rules_epoch: u32) -> i64 {
    match side.filter(|_| crate::acts::rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_FLANK_MORALE)) {
        Some(Arc::FlankLeft | Arc::FlankRight) => FLANKED_MORALE_MOD,
        Some(Arc::Rear) => REAR_MORALE_MOD,
        Some(Arc::Front) | None => 0,
    }
}

/// The members in unit `u`'s striking rows, the first two once its ranks are closed, `(unit, model)` pairs; empty without
/// a block (AoF: Regiments Advanced Rules v3.6.1, Heroes & Units with Mixed Base Sizes; spec RG-05). Fitting joined Heroes
/// stand first in the front row, side by side in join order, one member each however many cells they cover, and push the
/// unit's models back; those fill the free cells of both rows in their own order (`Seats`).
pub fn striking_rows_models(state: &State, u: usize) -> Vec<(usize, usize)> {
    let Some((seats, heroes)) = seats(state, u) else {
        return Vec::new();
    };
    let fitting = heroes.iter().zip(&seats.heroes).filter(|(_, cells)| cells.is_some()).map(|(&h, _)| (h, 0));
    let models = seats.hosts.iter().take_while(|&&k| k < 2 * seats.files).enumerate().map(|(m, _)| (u, m));
    fitting.chain(models).collect()
}

/// The unit whose block `m` belongs to: its own, or the one it joined. `None` for a member of no block.
pub(crate) fn block_of(state: &State, m: usize) -> Option<usize> {
    let host = state.attached_to.get(m).copied().flatten().unwrap_or(m);
    block(state, host).map(|_| host)
}

/// How many of unit `m`'s models strike: those in the striking rows of its regiment
/// (`striking_rows_models`: its own block, or the one it joined), and a joined Hero standing beside the block (its base does
/// not fit) as one, since only the melee result count leaves it out (Heroes & Units with Mixed Base Sizes). `None` for a
/// member of no block.
pub fn striking_rows_count(state: &State, m: usize) -> Option<i64> {
    let host = block_of(state, m)?;
    let listed = striking_rows_models(state, host).iter().filter(|&&(u, _)| u == m).count() as i64;
    let beside = m != host && listed == 0 && !state.positions[m].is_empty();
    Some(if beside { 1 } else { listed })
}

/// The block's frame as a rectangle (design L14): the move, pivot and arc frame, never a distance.
pub fn footprint(b: &Block) -> Obb {
    Obb { c: [b.centre[0], b.centre[2]], he: b.half_extents, yaw: b.facing_rad, kind: crate::terrain::NONE, slabs: Vec::new() }
}

/// Every model base of block unit `u` at its real position, turned with the tray: distances and collisions read the real
/// bases, so a short last row's empty slots are not part of the unit.
fn model_bases(state: &State, u: usize, positions: &[[f64; 3]], yaw: f64) -> Vec<Obb> {
    let (w, d) = base_m(state, u);
    positions.iter()
        .map(|p| Obb { c: [p[0], p[2]], he: [w / 2.0, d / 2.0], yaw, kind: crate::terrain::NONE, slabs: Vec::new() })
        .collect()
}

/// A unit's models as the rules measure them: the real square bases of a block and of a Hero in one, else round bases.
pub(crate) enum Shapes {
    Bases(Vec<Obb>),
    Discs(Vec<([f64; 2], f64)>),
}

pub(crate) fn shapes(state: &State, u: usize) -> Shapes {
    shapes_at(state, u, &state.positions[u], base_yaw(state, u, state.command_epoch))
}

fn base_yaw(state: &State, u: usize, epoch: u32) -> Option<f64> {
    // A Hero in a block has no tray of his own. His base is turned with the block's.
    let host = || state.attached_to.get(u).copied().flatten().filter(|_| rule_on(epoch, PENDING_EPOCH_HERO_OWN_BASE));
    tray(state, u).or_else(|| tray(state, host()?)).map(|t| t.facing_rad)
}

fn shapes_at(state: &State, u: usize, positions: &[[f64; 3]], yaw: Option<f64>) -> Shapes {
    match yaw {
        Some(y) => Shapes::Bases(model_bases(state, u, positions, y)),
        None => {
            let r = |i: usize| state.radii.get(u).and_then(|r| r.get(i).or(r.first())).copied().unwrap_or(state.profile(u).base_radius);
            Shapes::Discs(positions.iter().enumerate().map(|(i, p)| ([p[0], p[2]], r(i))).collect())
        }
    }
}

/// Borrow positions from this decision only. A disc has zero rectangle extents.
struct Member<'a> {
    pos: &'a [[f64; 3]],
    radii: &'a [f64],
    fallback: f64,
    half: [f64; 2],
    axis: [f64; 2],
    outer: f64,
}

impl<'a> Member<'a> {
    fn new(state: &'a State, u: usize, pos: &'a [[f64; 3]], yaw: Option<f64>) -> Self {
        let (w, d) = yaw.map_or((0.0, 0.0), |_| base_m(state, u));
        let (s, c) = yaw.unwrap_or_default().sin_cos();
        let radii = state.radii.get(u).map_or(&[][..], Vec::as_slice);
        Self { pos, radii, fallback: radii.first().copied().unwrap_or_else(|| state.profile(u).base_radius),
            half: [w * 0.5, d * 0.5], axis: [c, s], outer: (w*w + d*d).sqrt() * 0.5 }
    }

    fn radius(&self, centre: [f64; 3]) -> f64 {
        self.pos.iter().enumerate().map(|(i, p)| {
            ((p[0] - centre[0]).powi(2) + (p[2] - centre[2]).powi(2)).sqrt() + self.outer + self.disc(i)
        }).fold(0.0, f64::max)
    }

    fn disc(&self, i: usize) -> f64 {
        if self.outer > 0.0 { 0.0 } else { self.radii.get(i).copied().unwrap_or(self.fallback) }
    }
}

/// Inclusive bounds on all model gaps between two members, in inches.
pub(crate) struct GapBounds(f64, f64);

impl GapBounds {
    pub(crate) fn verdict(&self, limit: f64) -> Option<bool> {
        if limit < self.0 { Some(false) } else if limit > self.1 { Some(true) } else { None }
    }
}

pub(crate) struct RangePair<'a>(Member<'a>, Member<'a>);

pub(crate) fn base_ranges(state: &State, a: usize, b: usize, epoch: u32) -> bool {
    rule_on(epoch, crate::acts::PENDING_EPOCH_REGIMENT_BASE_RANGE)
        && (base_yaw(state, a, epoch).is_some() || base_yaw(state, b, epoch).is_some())
}

impl<'a> RangePair<'a> {
    pub(crate) fn new(state: &'a State, a: usize, b: usize, epoch: u32) -> Option<Self> {
        Self::at(state, a, &state.positions[a], None, b, epoch)
    }

    pub(crate) fn at(state: &'a State, a: usize, positions: &'a [[f64; 3]], yaw: Option<f64>, b: usize, epoch: u32) -> Option<Self> {
        if !rule_on(epoch, crate::acts::PENDING_EPOCH_REGIMENT_BASE_RANGE) { return None; }
        let (x, y) = (base_yaw(state, a, epoch), base_yaw(state, b, epoch));
        if x.is_none() && y.is_none() { return None; }
        Some(Self(Member::new(state, a, positions, x.map(|angle| yaw.unwrap_or(angle))),
            Member::new(state, b, &state.positions[b], y)))
    }

    /// The difference of two rectangles is a convex polygon with the four base normals
    /// (and their negatives). The largest positive separation picks its nearest face or
    /// a face incident on the nearest vertex. Clamp the projection to that segment.
    fn rect_gap(&self, dx: f64, dz: f64) -> f64 {
        let ([c, s], [u, v]) = (self.0.axis, self.1.axis);
        let ([w, h], [p, q]) = (self.0.half, self.1.half);
        let (x, z) = (dx*c - dz*s, dx*s + dz*c);
        let (a, b) = (c*u + s*v, c*v - s*u); // cosine and sine of the relative turn
        let (ca, sa) = (a.abs(), b.abs());
        let length = |x: f64, z: f64| (x.max(0.0).powi(2) + z.max(0.0).powi(2)).sqrt();
        let (ex, ez) = (x.abs() - w - ca*p - sa*q, z.abs() - h - sa*p - ca*q);
        // Exactly parallel faces combine into one segment.
        if ca.min(sa) == 0.0 || self.1.outer == 0.0 { return length(ex, ez); }
        let (r, t) = (dx*u - dz*v, dx*v + dz*u);
        if self.0.outer == 0.0 { return length(r.abs() - p, t.abs() - q); }
        let (er, et) = (r.abs() - p - ca*w - sa*h, t.abs() - q - sa*w - ca*h);
        let far = ex.max(ez).max(er).max(et);
        if far <= 0.0 { return 0.0; }
        // Almost parallel normals can tie after rounding even when their segments
        // end millimetres apart. Clamp to every tied face and keep the least overhang.
        let cutoff = far - 16.0 * f64::EPSILON * (1.0 + far);
        let sign = (a*b).signum();
        let mut side = f64::INFINITY;
        if ex >= cutoff { side = side.min((z - x.signum()*sign*(ca*q - sa*p)).abs() - h); }
        if ez >= cutoff { side = side.min((x - z.signum()*sign*(sa*q - ca*p)).abs() - w); }
        if er >= cutoff { side = side.min((t + r.signum()*sign*(ca*h - sa*w)).abs() - q); }
        if et >= cutoff { side = side.min((r + t.signum()*sign*(sa*h - ca*w)).abs() - p); }
        length(far, side)
    }

    // A circle about each first occupied base encloses even a broken last rank.
    pub(crate) fn bounds(&self) -> GapBounds {
        let (Some(&a), Some(&b)) = (self.0.pos.first(), self.1.pos.first()) else { return GapBounds(f64::INFINITY, f64::INFINITY); };
        let d = ((b[0] - a[0]).powi(2) + (b[2] - a[2]).powi(2)).sqrt();
        let r = self.0.radius(a) + self.1.radius(b) + ROUNDING_M;
        GapBounds((d - r).max(0.0) / crate::IN2M, (d + r) / crate::IN2M)
    }

    pub(crate) fn within(&self, limit: f64) -> bool {
        self.bounds().verdict(limit).unwrap_or_else(|| (0..self.0.pos.len()).any(|i| self.reaches(i, limit, |_| true)))
    }

    pub(crate) fn gap_in(&self, mut eligible: impl FnMut(usize, usize) -> bool) -> f64 {
        (0..self.0.pos.len()).fold(f64::INFINITY, |best, i| {
            best.min(self.gap_from_in(i, best, |j| eligible(i, j)))
        })
    }

    pub(crate) fn gap_from_in(&self, i: usize, limit: f64, eligible: impl FnMut(usize) -> bool) -> f64 {
        self.search(i, limit, false, eligible)
    }

    pub(crate) fn reaches(&self, i: usize, limit: f64, eligible: impl FnMut(usize) -> bool) -> bool {
        self.search(i, limit, true, eligible).is_finite()
    }

    // For a yes/no question the inscribed circles also give a sufficient test.
    // Even a certain hit still has to satisfy the caller's sight and arc checks.
    fn search(&self, i: usize, limit: f64, any: bool, mut eligible: impl FnMut(usize) -> bool) -> f64 {
        if limit < 0.0 { return f64::INFINITY; }
        let mut best = f64::INFINITY;
        let bound = limit * crate::IN2M;
        let a = self.0.pos[i];
        let source_disc = self.0.disc(i);
        let outer = self.0.outer + self.1.outer;
        let inner = |m: &Member| m.half[0].min(m.half[1]);
        for (j, b) in self.1.pos.iter().enumerate() {
            let (dx, dz) = (b[0] - a[0], b[2] - a[2]);
            let disc = source_disc + self.1.disc(j);
            let d2 = dx*dx + dz*dz;
            if d2 > (best.min(bound) + outer + disc + ROUNDING_M).powi(2) { continue; }
            if any && d2 < (bound + inner(&self.0) + inner(&self.1) + disc - ROUNDING_M).max(0.0).powi(2) {
                if eligible(j) { return 0.0; }
                continue;
            }
            let d = (self.rect_gap(dx, dz) - disc).max(0.0);
            if d < best && d <= bound + 1e-12 && (!any || inches(d) <= limit) && eligible(j) {
                if any || d == 0.0 { return 0.0; }
                best = d;
            }
        }
        inches(best)
    }
}

/// What a marker measures to in a block and in a Hero of one from `PENDING_EPOCH_REGIMENT_MARKER_CONTROL`: the facing, width and depth
/// (metres) of the unit's real bases. `None`: round bases.
pub(crate) fn marker_bases(state: &State, u: usize, epoch: u32) -> Option<[f64; 3]> {
    if !rule_on(epoch, crate::acts::PENDING_EPOCH_REGIMENT_MARKER_CONTROL) { return None; }
    let (yaw, (w, d)) = (base_yaw(state, u, epoch)?, base_m(state, u));
    Some([yaw, w, d])
}

/// The gap in inches from a marker's centre `at` to the nearest of unit `u`'s `marker_bases`, `None` where it has round ones.
pub(crate) fn marker_gap_in(state: &State, u: usize, at: [f64; 3], epoch: u32) -> Option<f64> {
    let [yaw, ..] = marker_bases(state, u, epoch)?;
    let point = Member { pos: &[at], radii: &[], fallback: 0.0, half: [0.0; 2], axis: [1.0, 0.0], outer: 0.0 };
    Some(RangePair(Member::new(state, u, &state.positions[u], Some(yaw)), point).gap_in(|_, _| true))
}

/// The middle and the half extents along x and z (metres) of all the `marker_bases` in the block unit `u` stands in, a joined Hero's with
/// them: a marker is carried by the whole unit. `None` where it has round ones.
pub(crate) fn marker_span(state: &State, u: usize, epoch: u32) -> Option<([f64; 2], [f64; 2])> {
    let host = state.attached_to.get(u).copied().flatten().unwrap_or(u);
    let (mut lo, mut hi) = ([f64::INFINITY; 2], [f64::NEG_INFINITY; 2]);
    for m in std::iter::once(host).chain(state.attached.get(host).into_iter().flatten().copied()) {
        let [yaw, w, d] = marker_bases(state, m, epoch)?;
        let (s, c) = (yaw.sin().abs(), yaw.cos().abs());
        let half = [(w * c + d * s) / 2.0, (w * s + d * c) / 2.0];
        for p in &state.positions[m] {
            for (a, at) in [p[0], p[2]].into_iter().enumerate() {
                (lo[a], hi[a]) = (lo[a].min(at - half[a]), hi[a].max(at + half[a]));
            }
        }
    }
    Some(([0, 1].map(|a| (lo[a] + hi[a]) / 2.0), [0, 1].map(|a| (hi[a] - lo[a]) / 2.0)))
}

pub(crate) fn inches(m: f64) -> f64 {
    let n = m / crate::IN2M;
    if (n - n.round()).abs() < 1e-12 { n.round() } else { n }
}

/// The closest-point gap in inches between units `u` and `v`, from the closest model in each (AoF: Regiments Advanced
/// Rules v3.6.1, Measuring Distances). `None` when neither stands in a regiment block: loose units keep their disc measure.
pub fn gap_in(state: &State, u: usize, v: usize) -> Option<f64> {
    let m = match (shapes(state, u), shapes(state, v)) {
        (Shapes::Discs(_), Shapes::Discs(_)) => return None,
        (Shapes::Bases(a), Shapes::Bases(b)) => least_gap_m(&a, &b),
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

/// The closest-point gap (metres) from the rectangles `rects` to unit `v`'s models: its block bases, else its round
/// bases. Infinite for a unit with no model on the table.
pub(crate) fn rects_gap_m(rects: &[Obb], state: &State, v: usize) -> f64 {
    match shapes(state, v) {
        Shapes::Bases(b) => least_gap_m(rects, &b),
        Shapes::Discs(d) => rects.iter().flat_map(|x| d.iter().map(move |&(c, r)| obb_disc_gap_m(x, c, r))).fold(f64::INFINITY, f64::min),
    }
}

/// The least `obb_gap_m` of a pair; one whose circles stand further apart than the least so far is not measured.
fn least_gap_m(a: &[Obb], b: &[Obb]) -> f64 {
    a.iter().flat_map(|x| b.iter().map(move |y| (x, y)))
        .fold(f64::INFINITY, |least, (x, y)| if circles_apart_m(x, y) < least + ROUNDING_M { least.min(obb_gap_m(x, y)) } else { least })
}

/// The gap (metres) between the circles round two rectangles: the rectangles are never nearer. Negative where the circles overlap.
fn circles_apart_m(a: &Obb, b: &Obb) -> f64 {
    let long = |v: [f64; 2]| (v[0] * v[0] + v[1] * v[1]).sqrt();
    long([b.c[0] - a.c[0], b.c[1] - a.c[1]]) - long(a.he) - long(b.he)
}

/// Whether one of `rects` overlaps a model of unit `v` by more than `tol_m` metres (touching is no overlap).
pub(crate) fn rects_hit(rects: &[Obb], state: &State, v: usize, tol_m: f64) -> bool {
    match shapes(state, v) {
        Shapes::Bases(b) => rects.iter().any(|x| b.iter().any(|y| circles_apart_m(x, y) < ROUNDING_M && obbs_overlap(x, y, tol_m))),
        Shapes::Discs(d) => rects.iter().any(|x| d.iter().any(|&(c, r)| obb_disc_gap_m(x, c, 0.0) < r - tol_m)),
    }
}

/// How deep (metres) `rects` stand in unit `v`'s models at the worst place: the measure of `rects_hit`, negative when clear.
pub(crate) fn rects_depth_m(rects: &[Obb], state: &State, v: usize) -> f64 {
    let max = |it: &mut dyn Iterator<Item = f64>| it.fold(f64::NEG_INFINITY, f64::max);
    match shapes(state, v) {
        Shapes::Bases(b) => max(&mut rects.iter().flat_map(|x| b.iter().map(move |y| penetration_m(x, y)))),
        Shapes::Discs(d) => max(&mut rects.iter().flat_map(|x| d.iter().map(move |&(c, r)| r - obb_disc_gap_m(x, c, 0.0)))),
    }
}

/// Our slack (metres) for two bases that only touch, side by side or in passing: positions round through a Godot
/// Vector3 (f32).
const TOUCH_M: f64 = 1e-6;

/// The same outline in fewer pieces: equal bases standing side by side in one rank, in slot order, become one rectangle.
pub(crate) fn joined(rects: &[Obb]) -> Vec<Obb> {
    let side_by_side = |a: &Obb, b: &Obb| {
        let ((s, c), x, z) = (a.yaw.sin_cos(), b.c[0] - a.c[0], b.c[1] - a.c[1]);
        a.yaw == b.yaw && a.he == b.he && (x * s + z * c).abs() <= TOUCH_M && (x * c - z * s - 2.0 * a.he[0]).abs() <= TOUCH_M
    };
    rects.chunk_by(side_by_side).map(|rank| {
        let (a, z) = (&rank[0], &rank[rank.len() - 1]);
        Obb { c: [(a.c[0] + z.c[0]) / 2.0, (a.c[1] + z.c[1]) / 2.0], he: [a.he[0] * rank.len() as f64, a.he[1]], ..a.clone() }
    }).collect()
}

/// How far (metres) `rects` can travel along their own front (local +Z) before one of them touches one of `models`: 0
/// when one touches already, infinite when no model lies ahead. Exact for square and round bases.
pub(crate) fn rects_ahead_m(rects: &[Obb], models: &Shapes) -> f64 {
    let mut nearest = f64::INFINITY;
    for a in rects {
        let (s, c) = a.yaw.sin_cos();
        let local = |p: [f64; 2]| { let (x, z) = (p[0] - a.c[0], p[1] - a.c[1]); [x * c - z * s, x * s + z * c] };
        // a model that fills the way from `near` to `far` (local z) is met unless it ends behind the front edge
        let mut meet = |near: f64, far: f64| if far > a.he[1] { nearest = nearest.min((near - a.he[1]).max(0.0)) };
        match models {
            Shapes::Bases(bases) => for o in bases {
                let (near, far) = edges(o).iter().fold((f64::INFINITY, f64::NEG_INFINITY), |m, &(p, q)| {
                    let (p, q) = (local(p), local(q));
                    let (lo, hi) = if p[0] <= q[0] { (p, q) } else { (q, p) };
                    let (x0, x1) = (lo[0].max(-a.he[0]), hi[0].min(a.he[0]));
                    if x1 - x0 <= TOUCH_M { return m; } // beside the way, or an edge along it (its neighbours hold its ends)
                    let z = |x: f64| lo[1] + (hi[1] - lo[1]) * (x - lo[0]) / (hi[0] - lo[0]);
                    (m.0.min(z(x0)).min(z(x1)), m.1.max(z(x0)).max(z(x1)))
                });
                meet(near, far);
            },
            Shapes::Discs(discs) => for &(p, r) in discs {
                let l = local(p);
                let beside = (l[0].abs() - a.he[0]).max(0.0); // then the rectangle's corner meets it, further on
                let half = (r * r - beside * beside).max(0.0).sqrt();
                if r - beside > TOUCH_M { meet(l[1] - half, l[1] + half); }
            },
        }
    }
    nearest
}

/// Whether every base of block unit `u` stands within the rectangle `zone`; `None` when `u` is no regiment block.
pub fn inside_rect(state: &State, u: usize, zone: &Obb) -> Option<bool> {
    let b = block(state, u)?;
    Some(model_bases(state, u, &state.positions[u], b.facing_rad).iter().all(|x| obb_inside(x, zone)))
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

/// The signed edge gap between two rectangles in metres: negative by the overlap depth when they overlap.
pub fn obb_signed_gap_m(a: &Obb, b: &Obb) -> f64 {
    let penetration = penetration_m(a, b);
    if penetration >= 0.0 { -penetration } else { obb_gap_m(a, b) }
}

/// The closest-point gap (metres) between a rectangle and a round base of radius `r_m` centred on `c`; 0 when they touch
/// or overlap.
pub fn obb_disc_gap_m(a: &Obb, c: [f64; 2], r_m: f64) -> f64 {
    let d = if obb_holds_m(a.c, a.he, a.yaw, c) { 0.0 } else { edges(a).iter().map(|&(p, q)| point_seg_m(c, p, q)).fold(f64::INFINITY, f64::min) };
    (d - r_m).max(0.0)
}

/// The signed edge gap (metres) between a rectangle and a round base of radius `r_m` centred on `c`; negative when the
/// base overlaps the rectangle.
pub fn obb_signed_disc_gap_m(a: &Obb, c: [f64; 2], r_m: f64) -> f64 {
    let (dx, dz) = (c[0] - a.c[0], c[1] - a.c[1]);
    let (s, co) = a.yaw.sin_cos();
    let (lx, lz) = ((dx * co - dz * s).abs() - a.he[0], (dx * s + dz * co).abs() - a.he[1]);
    let d = if lx > 0.0 || lz > 0.0 {
        lx.max(0.0).hypot(lz.max(0.0))
    } else {
        lx.max(lz)
    };
    d - r_m
}

/// The closest-point gap (metres) between a rectangle and an oval base centred on `c` with the half-axes `semi` along its
/// own x and z, turned by `yaw` (Godot's `rotation.y`); 0 when they touch or overlap. It is the widest strip that fits
/// between the two over all directions: 64 of them, the best one refined.
pub fn obb_oval_gap_m(a: &Obb, c: [f64; 2], semi: [f64; 2], yaw: f64) -> f64 {
    let (corners, (s, co)) = (edges(a).map(|e| e.0), yaw.sin_cos());
    let strip = |k: f64| {
        let (uz, ux) = (k * std::f64::consts::TAU / 64.0).sin_cos();
        let oval = (semi[0] * (ux * co - uz * s)).hypot(semi[1] * (ux * s + uz * co));
        corners.iter().map(|p| (p[0] - c[0]) * ux + (p[1] - c[1]) * uz).fold(f64::INFINITY, f64::min) - oval
    };
    let mut k = (0..64).map(f64::from).max_by(|&i, &j| strip(i).total_cmp(&strip(j))).unwrap_or(0.0);
    let mut step = 0.5;
    for _ in 0..40 {
        k = [k - step, k, k + step].into_iter().max_by(|&i, &j| strip(i).total_cmp(&strip(j))).unwrap_or(k);
        step *= 0.6;
    }
    strip(k).max(0.0)
}

/// The signed strip (metres) between a rectangle and an oval base; negative when the oval overlaps the rectangle.
pub fn obb_signed_oval_gap_m(a: &Obb, c: [f64; 2], semi: [f64; 2], yaw: f64) -> f64 {
    let (corners, (s, co)) = (edges(a).map(|e| e.0), yaw.sin_cos());
    let strip = |k: f64| {
        let (uz, ux) = (k * std::f64::consts::TAU / 64.0).sin_cos();
        let oval = (semi[0] * (ux * co - uz * s)).hypot(semi[1] * (ux * s + uz * co));
        corners.iter().map(|p| (p[0] - c[0]) * ux + (p[1] - c[1]) * uz).fold(f64::INFINITY, f64::min) - oval
    };
    let mut k = (0..64).map(f64::from).max_by(|&i, &j| strip(i).total_cmp(&strip(j))).unwrap_or(0.0);
    let mut step = 0.5;
    for _ in 0..40 {
        k = [k - step, k, k + step].into_iter().max_by(|&i, &j| strip(i).total_cmp(&strip(j))).unwrap_or(k);
        step *= 0.6;
    }
    strip(k)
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

    const ARC: u32 = PENDING_EPOCH_AOFR_FRONT_ARC_SHOOTING;

    /// Five models of `system` on 25 mm bases in one rank along x, facing +z (yaw 0), and an enemy model of 25 mm at `at`.
    fn rank_and_target(system: &str, at: [f64; 3]) -> crate::state::State {
        let mut st = posed(system, 5, pose(0.0, 5, 5));
        st.positions[0] = (0..5).map(|i| [-0.05 + 0.025 * i as f64, 0.0, 0.0]).collect();
        std::rc::Rc::make_mut(&mut st.radii)[0] = vec![0.0125; 5];
        st.positions[2] = vec![at];
        std::rc::Rc::make_mut(&mut st.radii)[2] = vec![0.0125];
        st.positions[3] = Vec::new();
        st
    }

    fn sighted(st: &crate::state::State, epoch: u32) -> i64 {
        crate::sight::sighted_count(st, &[], &[], 0, 2, 24.0, false, true, shooting_arc(st, 0, epoch), epoch)
    }

    /// L3: a model's front arc runs from its base's front edge along the 45-degree rays out of its front corners; a
    /// target base counts with any point inside, the ray itself included.
    #[test]
    fn a_models_front_arc_holds_a_base_ahead_or_touching_a_corner_ray() {
        let arc = ModelArc { facing_rad: 0.0, half: [0.0125, 0.0125] };
        let at = |p: [f64; 3], r: f64| arc.holds([0.0; 3], p, r);
        assert!(at([0.0, 0.0, 0.5], 0.0) && at([0.3, 0.0, 0.3], 0.0), "ahead, and the point on the left corner ray");
        assert!(!at([0.0, 0.0, -0.5], 0.0125) && !at([0.4, 0.0, 0.3], 0.0), "behind, and past the ray");
        let off = 0.1 / std::f64::consts::SQRT_2; // the point (0.4, 0.3) lies this far from the ray
        assert!(at([0.4, 0.0, 0.3], off + 1e-12) && !at([0.4, 0.0, 0.3], off - 1e-6), "a base reaching the ray counts");
        let turned = ModelArc { facing_rad: std::f64::consts::PI, half: [0.0125, 0.0125] };
        assert!(turned.holds([0.0; 3], [0.0, 0.0, -0.5], 0.0) && !turned.holds([0.0; 3], [0.0, 0.0, 0.5], 0.0));
    }

    /// From the epoch a target fully behind the rank has no shooter, though the unit still sees it; a target
    /// off to the front-left is in the arc of only the two models nearest it; before the epoch every model sees both.
    #[test]
    fn only_models_with_the_target_in_their_front_arc_shoot_from_the_epoch() {
        let behind = rank_and_target(REGIMENTS, [0.0, 0.0, -0.3]);
        assert_eq!((sighted(&behind, ARC - 1), sighted(&behind, ARC)), (5, 0));
        assert!(crate::sight::unit_can_shoot(&behind, &[], 0, 2, ARC - 1) && !crate::sight::unit_can_shoot(&behind, &[], 0, 2, ARC));
        assert!(crate::sight::unit_sees(&behind, &[], 0, 2, ARC), "sight itself knows no arc");
        assert!(front_arc_open(&behind, 0, 2, ARC - 1) && !front_arc_open(&behind, 0, 2, ARC));
        assert_eq!(front_arc_count(&behind, 0, 2, ARC), Some((0, 5)));
        let aside = rank_and_target(REGIMENTS, [0.13, 0.0, 0.1]);
        assert_eq!((sighted(&aside, ARC - 1), sighted(&aside, ARC)), (5, 2));
        assert_eq!(front_arc_count(&aside, 0, 2, ARC), Some((2, 5)));
        assert_eq!(front_arc_count(&aside, 0, 2, ARC - 1), None);
        assert_eq!(sighted(&aside, ARC), crate::sight::sighted_count(&aside, &[], &[], 0, 2, 24.0, true, true, shooting_arc(&aside, 0, ARC), ARC) - 3,
            "Indirect waives the arc with the sight");
    }

    /// A Grimdark Future unit with the same geometry and pose has no block: its models see all round at every epoch.
    #[test]
    fn a_unit_of_another_system_with_the_same_geometry_keeps_its_all_round_sight() {
        for at in [[0.0, 0.0, -0.3], [0.13, 0.0, 0.1]] {
            let gf = rank_and_target("gf", at);
            assert_eq!((sighted(&gf, ARC - 1), sighted(&gf, ARC)), (5, 5));
            assert_eq!(front_arc_count(&gf, 0, 2, ARC), None);
        }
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

    /// Spec RG-01c: a short last rank stands in the files of the full ranks, centred on the frontage, half a file toward
    /// the unit's left (+x at yaw 0) when the centre falls between files. Seven at five: the second and third files from
    /// the left (x = +1 and 0 cells); eight: the second to fourth; six: the middle file. RED on centring on its own models.
    #[test]
    fn a_short_last_rank_stands_in_the_files_of_the_full_ranks() {
        let cell = f64::from(0.025_f32);
        let last_rank_files = |n: usize| -> Vec<f64> {
            let got = slot_offsets(&vec![[0.025, 0.025]; n], 5);
            got[5..].iter().map(|o| o[0] / cell).collect()
        };
        assert_eq!(last_rank_files(7), [0.0, 1.0]);
        assert_eq!(last_rank_files(8), [-1.0, 0.0, 1.0]);
        assert_eq!(last_rank_files(6), [0.0]);
        let front: Vec<f64> = slot_offsets(&[[0.025, 0.025]; 7], 5)[..5].iter().map(|o| o[0] / cell).collect();
        assert_eq!(front, [-2.0, -1.0, 0.0, 1.0, 2.0], "the full rank keeps its files");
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
    fn the_striking_rows_hold_two_ranks_and_a_fitting_hero_first() {
        let ids = |v: Vec<(usize, usize)>| v.into_iter().map(|(u, m)| u * 100 + m).collect::<Vec<_>>();
        assert_eq!(ids(striking_rows_models(&with_hero(12, 12, [0.0, 0.0]), 0)), (0..10).collect::<Vec<_>>());
        assert_eq!(ids(striking_rows_models(&with_hero(12, 12, [50.0, 50.0]), 0)), [100, 0, 1, 2, 3, 4, 5]);
        assert_eq!(ids(striking_rows_models(&with_hero(3, 10, [32.0, 32.0]), 0)), [0, 1, 2]);
        assert!(striking_rows_models(&posed("aof", 10, pose(0.0, 5, 10)), 0).is_empty());
    }

    /// Whether a hero fits is decided by the bases and the frontage at the start alone (RG-29): a 25 x 50 mm hero keeps
    /// the first place of the front row however few models are left, for every reader alike.
    #[test]
    fn no_loss_moves_a_hero_out_of_the_front_row() {
        for (n, rows) in [(10, 2), (7, 1), (5, 1), (3, 1), (2, 0), (1, 0)] {
            let st = with_hero(n, 10, [25.0, 50.0]);
            assert!(hero_fits(&st, 0, 1), "{n} models left");
            assert_eq!(full_rows(&st, 0), Some(rows), "{n} models and two cells in rows of five");
            assert_eq!(striking_rows_models(&st, 0), std::iter::once((1, 0)).chain((0..n.min(8)).map(|m| (0, m))).collect::<Vec<_>>());
        }
    }

    /// The grid under a deep hero: its base stays on its own files, no model stands on it, and the models of a short last
    /// rank close up beside it; behind it a short rank is centred as in any block (RG-01c).
    #[test]
    fn a_deep_hero_keeps_its_files_in_a_short_block() {
        let (b, deep) = (0.025, [0.05, 0.05]);
        let file = |k: f64, files: f64| (k - (files - 1.0) / 2.0) * b;
        // six models: three beside the hero in the first rank, three in the second
        let full = hero_block_slots([b, b], 6, &[deep], 5);
        assert!((full[6][0] - file(0.5, 5.0)).abs() < 1e-6 && full[6][1].abs() < 1e-6, "{full:?}");
        // four: three in the first rank, the fourth beside the hero in the second
        let short = hero_block_slots([b, b], 4, &[deep], 5);
        assert_eq!((short[..4].to_vec(), short[4]), (full[..4].to_vec(), full[6]), "the same places, two of them empty");
        // two: the rank ends with the last model, four files in all
        let few = hero_block_slots([b, b], 2, &[deep], 5);
        assert!((few[0][0] - file(2.0, 4.0)).abs() < 1e-6 && (few[2][0] - file(0.5, 4.0)).abs() < 1e-6, "{few:?}");
        // seven: one model behind the hero's two ranks stands in the middle file
        let behind = hero_block_slots([b, b], 7, &[deep], 5);
        assert!(behind[6][0].abs() < 1e-6 && behind[6][1] < behind[7][1], "{behind:?}");
        for (n, slots) in [(6, &full), (4, &short), (2, &few), (7, &behind)] {
            let clear = |s: &[f64; 2]| (s[0] - slots[n][0]).abs() > 1.4 * b || (s[1] - slots[n][1]).abs() > 1.4 * b;
            assert!(slots[..n].iter().all(clear), "{n}: a model stands on the hero");
        }
    }

    /// A second hero that finds no front-rank files left stands beside and gives its cells back: the models fill the
    /// block of the first hero only.
    #[test]
    fn a_hero_without_files_left_gives_its_cells_back() {
        let (base, wide) = ([0.025, 0.025], [0.075, 0.025]);
        let got = hero_block_slots(base, 5, &[wide, wide], 5);
        let with_one = slot_offsets(&[base; 8], 5);
        assert_eq!(got[..5], with_one[3..], "the models fill the cells the first hero leaves");
        assert_eq!(got[5], [(with_one[0][0] + with_one[1][0] + with_one[2][0]) / 3.0, with_one[0][1]]);
    }
}
