//! AoF: Regiments block movement on the board's XZ plane (Advanced Rules v3.6.1, pp.7-8).
//! `decompose` solves for a path between two poses; terrain and landing are separate checks. A charge (Charge Moves) is
//! `charge_end`: it hits the facing `charged_arc`, comes into base contact by `charge_reach` and closes up to `charge_pose`,
//! or the target realigns.

use crate::regiment::{arc_of, block, Arc, Block, Shapes};
use crate::{state::State, terrain::Obb, IN2M};
pub(crate) mod passage;
pub mod trace;

mod short_end;

/// Block centre in world metres and Godot facing in radians (local +Z ahead).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pose {
    pub centre: [f64; 3],
    pub facing_rad: f64,
}

impl From<&Block> for Pose {
    fn from(block: &Block) -> Self {
        Self { centre: block.centre, facing_rad: block.facing_rad }
    }
}

/// The declared action, before any Charge alignment.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    Hold,
    Advance,
    Rush,
    Charge,
}

/// Effective action band in inches, including Musician, Fast and Slow (Advanced Rules pp.15-17).
/// Pass a plain number for an unrestricted block. Immobile takes precedence over Cumbersome (p.16).
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Band {
    Normal(f64),
    Cumbersome(f64),
    /// A unit with Quick Shot: its Rush may go sideways or back too (AoF: Regiments army books 3.6.1, Quick Shot).
    Quick(f64),
    /// The rolled step a Hold keeps (`activation::rolled_hold`): the block may turn by as much as a Hold turns, 180 degrees.
    Stepping(f64),
    Immobile,
}

impl From<f64> for Band {
    fn from(inches: f64) -> Self {
        Self::Normal(inches)
    }
}

/// The centre travels from `from` to `pivot_m` (world metres), turns by `turn_rad` and travels to `to`.
/// Either leg can be empty. A straight move puts the pivot at the end.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct BlockPath {
    pub from: Pose,
    pub pivot_m: [f64; 3],
    pub to: Pose,
    pub turn_rad: f64,
    pub distance_in: f64,
}

impl BlockPath {
    /// Does the block travel ahead (its whole band), not sideways or back (half of it)? Both legs share one direction.
    pub fn ahead(&self) -> bool {
        let along = |a: [f64; 3], b: [f64; 3], (s, c): (f64, f64)| (b[0] - a[0]) * s + (b[2] - a[2]) * c;
        let run = along(self.from.centre, self.pivot_m, self.from.facing_rad.sin_cos()) + along(self.pivot_m, self.to.centre, self.to.facing_rad.sin_cos());
        run >= self.distance_in * IN2M * 0.5
    }
}

/// Why no legal path reaches the requested pose.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    InvalidInput,
    Immobile,
    Cumbersome,
    HoldTranslation,
    PivotLimit,
    AheadOnly(Mode),
    NotStraight,
    HalfMove,
    BeyondBand,
}

// AoF: Regiments Advanced Rules v3.6.1 p.8. The shortest signed turn already bounds Hold to a half-turn.
pub(crate) const MOVE_TURN_RAD: f64 = std::f64::consts::FRAC_PI_2;
const SIDE_OR_BACK: f64 = 0.5;

// Two poses can each have rounded through a Godot Vector3 (f32) at the table boundary.
const EPS_M: f64 = 2.0 * f32::EPSILON as f64;
pub(crate) const EPS_RAD: f64 = 2.0 * f32::EPSILON as f64;

/// Find a legal pair of straight legs with at most one centre pivot. Each leg uses the same
/// direction relative to the block. The band and total distance are in inches.
pub fn decompose(from: Pose, to: Pose, mode: Mode, band_in: impl Into<Band>) -> Result<BlockPath, Refusal> {
    decompose_within(from, to, mode, band_in.into(), EPS_M, EPS_RAD).map(|(path, _)| path)
}

/// The two legs `decompose` solved: the first leg's world direction (unit XZ) and both lengths in metres.
struct Legs {
    dir: [f64; 2],
    first_m: f64,
    second_m: f64,
}

/// `decompose` with its float slack as parameters: `eps_m` for a leg, `eps_rad` for the turn.
fn decompose_within(from: Pose, to: Pose, mode: Mode, band_in: Band, eps_m: f64, eps_rad: f64) -> Result<(BlockPath, Legs), Refusal> {
    use Mode::*;
    use Refusal::*;
    let eps_in = eps_m / IN2M;
    let band = match band_in {
        Band::Immobile if mode != Hold => return Err(Immobile),
        Band::Immobile => 0.0,
        Band::Cumbersome(_) if matches!(mode, Rush | Charge) => return Err(Cumbersome),
        Band::Normal(n) | Band::Cumbersome(n) | Band::Quick(n) | Band::Stepping(n) => n,
    };
    let [x, y, z] = from.centre;
    let (dx, dz) = (to.centre[0] - x, to.centre[2] - z);
    let delta = to.facing_rad - from.facing_rad;
    if ![dx, dz, y, to.centre[1], delta, band].into_iter().all(f64::is_finite) || band < 0.0 {
        return Err(InvalidInput);
    }
    let (sin, cos) = delta.sin_cos();
    let turn_rad = sin.atan2(cos);
    let path = |pivot_m, distance_in| BlockPath { from, pivot_m, to, turn_rad, distance_in };
    if mode == Hold {
        let still = Legs { dir: [0.0; 2], first_m: 0.0, second_m: 0.0 };
        return if dx.hypot(dz) <= eps_m { Ok((path(from.centre, 0.0), still)) } else { Err(HoldTranslation) };
    }
    let widest = if matches!(band_in, Band::Stepping(_)) { std::f64::consts::PI } else { MOVE_TURN_RAD };
    if turn_rad.abs() > widest + eps_rad {
        return Err(PivotLimit);
    }

    let solve = |fx: f64, fz: f64| {
        // Project displacement onto the travel direction and its left normal. The first leg
        // contributes nothing across, so across = second * sin(turn) fixes the pivot.
        let across = dx * fz - dz * fx;
        let along = dx * fx + dz * fz;
        let second = if across.abs() <= eps_m {
            0.0
        } else if sin.abs() <= eps_rad {
            return None;
        } else {
            across / sin
        };
        let first = along - second * cos;
        // second = across / sin: a small turn magnifies the rounding of a pose. A first leg behind the start that moves the
        // end less than that rounding off the way (a turn on the spot, then straight ahead) is no leg.
        let rounded = first < -eps_m && first + second >= 0.0 && (first * sin).abs() <= EPS_M;
        if (first < -eps_m && !rounded) || second < -eps_m {
            return None;
        }
        // there the split is noise and only the sum is sound, so the sum is the way
        let walked = if rounded { first + second } else { first.max(0.0) + second.max(0.0) };
        let (first, second) = (first.max(0.0), second.max(0.0).min(walked));
        let pivot = [x + first * fx, y, z + first * fz];
        Some((path(pivot, walked / IN2M), Legs { dir: [fx, fz], first_m: first, second_m: second }))
    };
    let (s, c) = from.facing_rad.sin_cos();
    if let Some(ahead) = solve(s, c) {
        return if ahead.0.distance_in <= band + eps_in { Ok(ahead) } else { Err(BeyondBand) };
    }
    if mode != Advance && !(mode == Rush && matches!(band_in, Band::Quick(_))) {
        return Err(AheadOnly(mode));
    }
    // Back, left or right for the entire Advance (or a Quick Shot Rush). Halve the effective band once for both legs.
    let other = solve(-s, -c).or_else(|| solve(c, -s)).or_else(|| solve(-c, s)).ok_or(NotStraight)?;
    if other.0.distance_in > band * SIDE_OR_BACK + eps_in {
        return Err(HalfMove);
    }
    Ok(other)
}

/// The four arcs in a fixed order, for counting.
const ARCS: [Arc; 4] = [Arc::Front, Arc::FlankLeft, Arc::FlankRight, Arc::Rear];

/// Slack (metres) for "within one base depth of the front edge".
const FRONT_ROW_EPS_M: f64 = 1e-9;

/// The base centres that vote on the charged side: unit `u`'s models in the block's front row (the one foremost row, not
/// the two that strike), read from the real positions so a model that stepped out of its slot is counted where it
/// stands, and each joined Hero once, wherever a wide base puts his centre.
pub(crate) fn voters(state: &State, u: usize, b: &Block) -> Vec<[f64; 3]> {
    let (_, rank_depth) = crate::regiment::base_m(state, u); // one base, however many ranks the frame holds
    let heroes = state.attached.get(u).into_iter().flatten().filter_map(|&h| state.positions.get(h)?.first());
    state.positions[u].iter().filter(|&&p| b.to_local(p)[1] >= b.half_extents[1] - rank_depth - FRONT_ROW_EPS_M)
        .chain(heroes).copied().collect()
}

/// The charger's front-row models and how many of them stand in each of the target's arcs (`ARCS` order).
fn votes(state: &State, charger: usize, target: usize) -> Option<(Vec<[f64; 3]>, [usize; 4])> {
    let (cb, tb) = (block(state, charger)?, block(state, target)?);
    let row = voters(state, charger, &cb);
    let mut counts = [0usize; 4];
    for &p in &row {
        counts[ARCS.iter().position(|&a| a == arc_of(&tb, p))?] += 1;
    }
    Some((row, counts))
}

/// The facing of `target` that `charger` must charge and align with: the target arc holding most of the charger's
/// `voters` at declaration; on a tie, the arc holding the middle of the charger's front edge (design L4; AoF: Regiments
/// Advanced Rules v3.6.1, Charge Moves). A centre exactly on a corner ray belongs where `arc_of` puts it (L13). `None`
/// unless both units are regiment blocks.
pub fn charged_arc(state: &State, charger: usize, target: usize) -> Option<Arc> {
    let (cb, tb) = (block(state, charger)?, block(state, target)?);
    let (_, counts) = votes(state, charger, target)?;
    let most = counts.iter().copied().max().filter(|&m| m > 0)?;
    let mut leaders = ARCS.iter().zip(counts).filter(|&(_, c)| c == most).map(|(&a, _)| a);
    match (leaders.next(), leaders.next()) {
        (Some(only), None) => Some(only),
        _ => Some(arc_of(&tb, cb.to_world([0.0, cb.half_extents[1]]))),
    }
}

/// Where `charger` ends when it charges `target`'s `arc`: turned to face that side head-on (the closing pivot), flush on
/// it, and shuffled sideways only as far as needed for the most frontage in contact (AoF: Regiments Advanced Rules
/// v3.6.1, Charge Moves). Both frames are the block frames (design L14); a joined Hero standing proud of either block
/// makes the contact. Reach, terrain and other units are not checked here. `None` unless both units are regiment blocks.
pub fn charge_pose(state: &State, charger: usize, target: usize, arc: Arc) -> Option<Pose> {
    flush_poses(state, charger, Arc::Front, &side_rect(state, target, arc)?, &[], None)?.first().copied()
}

fn rect(c: [f64; 3], he: [f64; 2], yaw: f64) -> Obb {
    Obb { c: [c[0], c[2]], he, yaw, kind: crate::terrain::NONE, slabs: Vec::new() }
}

/// Block unit `u` seen with its `arc` side as the front: the frame turned to that side (half extents along it and across
/// it), and the right, left and front edge (metres) of every base it carries, joined Heroes included.
fn seen_from(state: &State, u: usize, arc: Arc) -> Option<(Block, [f64; 3])> {
    let (b, quarter) = (block(state, u)?, std::f64::consts::FRAC_PI_2);
    let (turn, flank) = match arc { Arc::Front => (0.0, false), Arc::FlankLeft => (quarter, true), Arc::Rear => (2.0 * quarter, false), Arc::FlankRight => (-quarter, true) };
    let across = |[x, z]: [f64; 2]| if flank { [z, x] } else { [x, z] };
    let seen = Block { facing_rad: b.facing_rad + turn, half_extents: across(b.half_extents), ..b };
    let edges = moved_bases(state, u).into_iter().fold([0.0, 0.0, seen.half_extents[1]], |e, (p, he)| {
        let (l, [x, z]) = (seen.to_local(p), across(he));
        [e[0].min(l[0] - x), e[1].max(l[0] + x), e[2].max(l[1] + z)]
    });
    Some((seen, edges))
}

/// Block unit `u`'s `arc` side as a rectangle turned outward, as deep as a joined Hero stands proud of it.
fn side_rect(state: &State, u: usize, arc: Arc) -> Option<Obb> {
    let (seen, [_, _, front]) = seen_from(state, u, arc)?;
    let line = seen.half_extents[1];
    Some(rect(seen.to_world([0.0, (line + front) / 2.0]), [seen.half_extents[0], (front - line) / 2.0], seen.facing_rad))
}

/// The poses in which block unit `u` stands flush with its `shown` side on `wall` (a `side_rect`), the best first: the most
/// frontage in contact, then the least shuffle from where it stands. Beside the unhindered pose, the ones that just stand
/// next to a corner of a unit in `beside`, or just reach an edge of `table`, and every quarter inch along the wall, for
/// ground that is in the way. `None` without a block.
fn flush_poses(state: &State, u: usize, shown: Arc, wall: &Obb, beside: &[usize], table: Option<&Obb>) -> Option<Vec<Pose>> {
    const SAME_CONTACT_M: f64 = 1e-6;
    let (b, (seen, [right, left, front])) = (block(state, u)?, seen_from(state, u, shown)?);
    let along = Block { centre: [wall.c[0], b.centre[1], wall.c[1]], facing_rad: wall.yaw, ..b };
    let (half, slack) = (seen.half_extents[0], (wall.he[0] - seen.half_extents[0]).abs());
    let best = along.to_local(b.centre)[0].clamp(-slack, slack);
    let contact = |x: f64| ((wall.he[0].min(x + half) - (x - half).max(-wall.he[0])) / SAME_CONTACT_M).round() as i64;
    // the block faces the wall, so its left edge stands on the wall's right
    let next_to = beside.iter().flat_map(|&v| corners(&crate::regiment::shapes(state, v)))
        .flat_map(|(q, r)| { let x = along.to_local([q[0], 0.0, q[1]])[0]; [x + r + left, x - r + right] });
    let turn = wall.yaw + std::f64::consts::PI - (seen.facing_rad - b.facing_rad);
    let pose = |x: f64| Pose { centre: along.to_world([x, wall.he[1] + front]), facing_rad: turn.sin().atan2(turn.cos()) };
    // the shuffle moves every corner along the wall, so each one meets each edge of the table at one place
    let on_edge = table.into_iter().flat_map(|t| {
        let (there, way) = (stood(state, u, pose(best)), Block { centre: [0.0; 3], ..along }.to_world([1.0, 0.0]));
        let bases: Vec<Obb> = there.iter().flat_map(|st| moved_bases(st, u)).map(|(p, he)| rect(p, he, pose(best).facing_rad)).collect();
        bases.iter().flat_map(|o| crate::terrain::obb_edges_m(o.c, o.he, o.yaw)).flat_map(|(q, _)| [(0, 1.0), (0, -1.0), (1, 1.0), (1, -1.0)].map(|(axis, sign)|
            best + (t.c[axis] + sign * t.he[axis] - q[axis]) / way[2 * axis])).filter(|x| x.is_finite()).collect::<Vec<_>>()
    });
    let steps = ((wall.he[0] + half) / PIVOT_STEP_M).ceil() as i32;
    let exact: Vec<f64> = std::iter::once(best).chain(next_to).chain(on_edge).chain(contact_places(state, u, shown, wall)).collect();
    // a step so close to an exact place that the overlap tolerance hides the difference is not a place of its own
    let along_it = (-steps..=steps).map(|k| f64::from(k) * PIVOT_STEP_M).filter(|x| exact.iter().all(|e| (e - x).abs() > OVERLAP_M));
    let mut at: Vec<f64> = exact.iter().copied().chain(along_it).filter(|&x| contact(x) > 0).collect();
    at.sort_by(|p, q| contact(*q).cmp(&contact(*p)).then((p - best).abs().total_cmp(&(q - best).abs())));
    Some(at.into_iter().map(pose).collect())
}

/// Every corner of a unit's outline with radius 0; a round base as its centre and radius.
fn corners(m: &Shapes) -> Vec<([f64; 2], f64)> {
    match m {
        Shapes::Bases(r) => r.iter().flat_map(|o| crate::terrain::obb_edges_m(o.c, o.he, o.yaw)).map(|(p, _)| (p, 0.0)).collect(),
        Shapes::Discs(d) => d.clone(),
    }
}

/// `state` with block unit `u` and its joined Heroes carried to `to` as one rigid frame.
pub(crate) fn stood(state: &State, u: usize, to: Pose) -> Option<State> {
    let (b, mut st) = (block(state, u)?, state.clone());
    let frame = Block { centre: to.centre, facing_rad: to.facing_rad, ..b };
    for m in std::iter::once(u).chain(state.attached[u].iter().copied()) {
        for p in &mut st.positions[m] { *p = frame.to_world(b.to_local(*p)); }
    }
    let pose = st.regiment[u].as_mut()?;
    (pose.facing_rad, pose.anchor) = (to.facing_rad, frame.to_world([0.0, b.half_extents[1]]));
    Some(st)
}

/// Does every base block unit `u` carries stay on `table` while the block turns by `turn_rad` about `centre` (world
/// metres), starting at facing `from_rad`? A turn may cross units and terrain, never the table edge (AoF: Regiments
/// Advanced Rules v3.6.1, Pivoting and General Movement). Each corner runs an arc: its two ends and every quarter of
/// the circle it passes are checked.
pub(crate) fn turns_inside(state: &State, u: usize, centre: [f64; 3], from_rad: f64, turn_rad: f64, table: &Obb) -> bool {
    let Some(b) = block(state, u) else { return false };
    let quarter = std::f64::consts::FRAC_PI_2;
    moved_bases(state, u).into_iter().all(|(p, he)| {
        let l = b.to_local(p);
        [(-1.0, -1.0), (-1.0, 1.0), (1.0, -1.0), (1.0, 1.0)].into_iter().all(|(i, j)| {
            let (x, z) = (l[0] + i * he[0], l[1] + j * he[1]);
            let (radius, start) = (x.hypot(z), from_rad + x.atan2(z));
            let (low, high) = (start.min(start + turn_rad), start.max(start + turn_rad));
            let quarters = ((low / quarter).ceil() as i64..=(high / quarter).floor() as i64).map(|k| k as f64 * quarter);
            [low, high].into_iter().chain(quarters).all(|a| crate::terrain::obb_holds_m(table.c, table.he, table.yaw, [centre[0] + radius * a.sin(), centre[2] + radius * a.cos()]))
        })
    })
}

/// The ground a block charges over, as its caller reads it (`mv::block::block_charge`): the table; whether an approach may
/// be walked (`Ok`: and whether it is already longer than Difficult terrain allows, `Err`: the player's reason); whether a
/// block may rest where a state stands it; and whether unit `u` may push its bases over `swept`, `long` as `way` answered.
pub struct Ground<'a> {
    pub table: Obb,
    pub way: &'a dyn Fn(&BlockMove) -> Result<bool, String>,
    pub stands: &'a dyn Fn(&State, usize) -> bool,
    pub sweeps: &'a dyn Fn(&[Obb], usize, bool) -> bool,
    /// The way a player already walked by hand: a Charge goes on from it (spec RG-16c). `None` searches from the start.
    pub walked: Option<BlockPath>,
}

/// How a block closes up on a side: where it ends, how many models of its front row and how much of its frontage (in
/// millionths of a metre) are in contact, and how far it slid (metres).
#[derive(Clone, Copy, Debug)]
struct Closing {
    pose: Pose,
    via: Pose,
    models: usize,
    length: i64,
    slid_m: f64,
}

impl Closing {
    /// The best closing has the lowest rank: more models in contact beat fewer, then more frontage, then the shorter way. The way counts
    /// in steps of `EPS_M`. Two ways compared with that slack are no order: of three, each a little longer than the one before, the
    /// first equals the second and the second the third, but not the first the third, and a sort may stop the program on that.
    fn rank(&self) -> (std::cmp::Reverse<(usize, i64)>, i64) {
        (std::cmp::Reverse((self.models, self.length)), (self.slid_m / EPS_M).round() as i64)
    }
}

/// The contact of block unit `u`, its `shown` side on `wall`, when its centre stands `x` along it: the models of the row
/// that faces the wall, and the frontage.
fn contact(state: &State, u: usize, shown: Arc, wall: &Obb) -> Option<impl Fn(f64) -> (usize, i64)> {
    let (seen, row) = shown_row(state, u, shown)?;
    let (half, reach) = (seen.half_extents[0], wall.he[0]);
    let shared = move |centre: f64, half: f64| ((reach.min(centre + half) - (-reach).max(centre - half)) / 1e-6).round() as i64;
    // the block faces the wall, so a place to its right lies to the wall's left
    Some(move |x: f64| (row.iter().filter(|(l, h)| shared(x - l, *h) > 0).count(), shared(x, half)))
}

/// The frame of block unit `u` seen from its `shown` side, and the row that faces out of it: how far along the side each
/// model stands and its half width there.
fn shown_row(state: &State, u: usize, shown: Arc) -> Option<(Block, Vec<(f64, f64)>)> {
    let (seen, [_, _, front]) = seen_from(state, u, shown)?;
    let flank = matches!(shown, Arc::FlankLeft | Arc::FlankRight);
    let row = moved_bases(state, u).into_iter().filter_map(|(p, he)| {
        let (l, [across, along]) = (seen.to_local(p), if flank { [he[1], he[0]] } else { he });
        (l[1] + along >= front - SNAP_M).then_some((l[0], across))
    }).collect();
    Some((seen, row))
}

/// One place from every stretch along `wall` on which another set of the row is in contact, so that the most models any
/// place brings into contact is among them, also for a row that does not stand centred (`contact`'s places).
fn contact_places(state: &State, u: usize, shown: Arc, wall: &Obb) -> Vec<f64> {
    contact_stretches(state, u, shown, wall).into_iter().map(|[a, b]| (a + b) / 2.0).collect()
}

/// The stretches of `wall` between the places where a model of the row starts or stops touching it: one set on each.
fn contact_stretches(state: &State, u: usize, shown: Arc, wall: &Obb) -> Vec<[f64; 2]> {
    let Some((_, row)) = shown_row(state, u, shown) else { return Vec::new() };
    let mut ends: Vec<f64> = row.iter().flat_map(|&(l, across)| [l - wall.he[0] - across, l + wall.he[0] + across]).collect();
    ends.sort_by(f64::total_cmp);
    ends.windows(2).map(|w| [w[0], w[1]]).collect()
}

/// The most models of the row of block unit `u` that any place along `wall` brings into contact, blocked or not.
fn most_contact(state: &State, u: usize, shown: Arc, wall: &Obb) -> Option<usize> {
    let score = contact(state, u, shown, wall)?;
    contact_places(state, u, shown, wall).into_iter().map(|x| score(x).0).max()
}

/// The living units a block unit `u` may not stand on or pass through.
fn others(state: &State, u: usize) -> Vec<usize> {
    (0..state.units()).filter(|v| *v != u && !state.attached[u].contains(v) && state.alive[*v] > 0).collect()
}

/// The best place for block unit `u` flush with its `shown` side on `wall`, however it gets there: every base on the table,
/// none on another unit, and the ground lets it rest. `None`: there is none, or none within the looked-at places.
fn best_place(state: &State, u: usize, shown: Arc, wall: &Obb, ground: &Ground) -> Option<(usize, i64)> {
    let (others, score) = (others(state, u), contact(state, u, shown, wall)?);
    let along = Block { centre: [0.0; 3], facing_rad: wall.yaw, ..block(state, u)? }.to_world([1.0, 0.0]);
    let mut places: Vec<((usize, i64), Pose)> = flush_poses(state, u, shown, wall, &others, Some(&ground.table))?.into_iter()
        .map(|p| (score((p.centre[0] - wall.c[0]) * along[0] + (p.centre[2] - wall.c[1]) * along[2]), p)).collect();
    places.sort_by_key(|p| std::cmp::Reverse(p.0));
    places.into_iter().find(|&(_, to)| stood(state, u, to).is_some_and(|st| {
        let rects: Vec<Obb> = moved_bases(&st, u).into_iter().map(|(p, he)| rect(p, he, to.facing_rad)).collect();
        rects.iter().all(|r| crate::regiment::obb_inside(r, &ground.table)) && others.iter().all(|&v| !crate::regiment::rects_hit(&rects, &st, v, OVERLAP_M))
            && (ground.stands)(&st, u)
    })).map(|(s, _)| s)
}

/// Every base of block `u` as its offset from `centre` and its half extents (metres).
fn around(state: &State, u: usize, centre: [f64; 3]) -> Vec<([f64; 2], [f64; 2])> {
    moved_bases(state, u).into_iter().map(|(p, he)| ([p[0] - centre[0], p[2] - centre[2]], he)).collect()
}

/// Those bases, turned to `yaw`, swept from centre `a` to centre `b`, straight along one of their own axes.
fn swept(bases: &[([f64; 2], [f64; 2])], yaw: f64, a: [f64; 3], b: [f64; 3]) -> Vec<Obb> {
    let ((s, c), dx, dz) = (yaw.sin_cos(), b[0] - a[0], b[2] - a[2]);
    let by = [(dx * c - dz * s).abs(), (dx * s + dz * c).abs()];
    bases.iter().map(|&([x, z], he)| rect([a[0] + x + dx / 2.0, 0.0, a[2] + z + dz / 2.0], [he[0] + by[0] / 2.0, he[1] + by[1] / 2.0], yaw)).collect()
}

/// Every base of block `u`, turned as `to` faces, over both stretches of its closing: from `from` in to `via`, then along to `to`.
pub(crate) fn closing_rects(state: &State, u: usize, [from, via, to]: [Pose; 3]) -> Vec<Obb> {
    let Some(turned) = stood(state, u, Pose { centre: from.centre, ..to }) else { return Vec::new() };
    let bases = around(&turned, u, from.centre);
    [(from, via), (via, to)].into_iter().flat_map(|(a, b)| swept(&bases, to.facing_rad, a.centre, b.centre)).collect()
}

/// The closing turn and slide of block unit `u`, standing where its approach ended, onto `wall`, a side of unit `onto`
/// (AoF: Regiments Advanced Rules v3.6.1, Charge Moves). It turns about its centre, which may cross anything but the table
/// edge; it closes up straight ahead of the side it shows; it slides along that side. Both are moves: no unit, no wall, no
/// impassable ground, every base over its whole way, but what `passage` lets its unit pass; closing up may only leave the
/// unit faced. The slide stops at the last legal place. `seen` keeps the stretches already walked along this wall. `None`: no contact this way.
#[allow(clippy::too_many_arguments)]
fn close_up(state: &State, u: usize, shown: Arc, wall: &Obb, onto: usize, long: bool, ground: &Ground, seen: &mut Vec<(bool, f64, f64)>,
    wanted: Option<Pose>, helps: bool) -> Option<Closing> {
    let (others, from, score) = (others(state, u), block(state, u)?, contact(state, u, shown, wall)?);
    let poses = flush_poses(state, u, shown, wall, &others, Some(&ground.table))?;
    let first = *poses.first()?;
    let (s, c) = (first.facing_rad - from.facing_rad).sin_cos();
    if !turns_inside(state, u, from.centre, from.facing_rad, s.atan2(c), &ground.table) {
        return None;
    }
    let start = Pose { centre: from.centre, facing_rad: first.facing_rad };
    let turned = stood(state, u, start)?;
    let around = around(&turned, u, from.centre);
    let owners = passage::owners(state, u);
    // may the turned block be pushed from centre `a` to centre `b`, straight along one of its own axes?
    let passes = |a: Pose, b: Pose, leaving: Option<usize>| {
        let swept = swept(&around, first.facing_rad, a.centre, b.centre);
        let stopped = passage::stopped_by_units(state, &swept, &owners);
        let free = |v: &usize| leaving == Some(*v) || leaving.is_some_and(|w| state.attached[w].contains(v)) || !crate::regiment::rects_hit(&stopped, &turned, *v, OVERLAP_M);
        // `around` lists the bases member by member: the unit's own, then each joined Hero's
        let mut at = 0;
        let mut members = passage::members(state, u);
        swept.iter().all(|r| crate::regiment::obb_inside(r, &ground.table)) && others.iter().all(free) && members.all(|m| {
            let own = &swept[at..at + turned.positions[m].len()];
            at += own.len();
            (ground.sweeps)(own, m, long)
        })
    };
    let along = Block { centre: [0.0; 3], facing_rad: wall.yaw, ..from }.to_world([1.0, 0.0]);
    let x_of = |p: [f64; 3]| (p[0] - wall.c[0]) * along[0] + (p[2] - wall.c[1]) * along[2];
    let x_first = x_of(first.centre);
    let at = |x: f64| Pose { centre: [first.centre[0] + along[0] * (x - x_first), first.centre[1], first.centre[2] + along[2] * (x - x_first)], ..first };
    let x0 = x_of(from.centre);
    if !passes(start, at(x0), Some(onto)) {
        return None;
    }
    let reach = |goal: f64| {
        let mut ok = x0;
        while (goal - ok).abs() > EPS_M {
            let next = if (goal - ok).abs() <= PIVOT_STEP_M { goal } else { ok + PIVOT_STEP_M.copysign(goal - ok) };
            if !passes(at(ok), at(next), None) {
                // the last legal place: halve the step that failed
                let (mut low, mut high) = (ok, next);
                for _ in 0..8 {
                    let mid = (low + high) / 2.0;
                    if passes(at(low), at(mid), None) { low = mid } else { high = mid }
                }
                return low;
            }
            ok = next;
        }
        ok
    };
    let mut places: Vec<f64> = poses.iter().map(|p| x_of(p.centre)).collect();
    // `u` is a target turning to help `onto`: what counts is `onto`'s front row on the side `u` shows, at these places too
    if helps {
        let (side, at_onto) = (side_rect(&stood(state, u, first)?, u, shown)?, x_of(block(state, onto)?.centre));
        places.extend(contact_places(state, onto, Arc::Front, &side).into_iter().flat_map(|p| [at_onto + p, at_onto - p]));
    }
    let count = |x: f64| if helps { front_contact(state, onto, u, shown, at(x)).unwrap_or((0, 0)) } else { score(x) };
    // the stretch of the wall this start can slide on; two starts on one stretch share it
    let known = seen.iter().find(|&&(l, low, high)| l == long && (low..=high).contains(&x0)).map(|&(_, low, high)| (low, high));
    let (low, high) = known.unwrap_or_else(|| {
        let found = (reach(places.iter().copied().fold(x0, f64::min)), reach(places.iter().copied().fold(x0, f64::max)));
        seen.push((long, found.0, found.1));
        found
    });
    // the end of a stretch counts only where no exact place says the same: it reaches into its neighbour by the slack
    let ends: Vec<f64> = [low, high].into_iter().filter(|end| places.iter().all(|x| (x - end).abs() > 2.0 * OVERLAP_M)).collect();
    let close = |x: f64| { let (models, length) = count(x); Closing { pose: at(x), via: at(x0), models, length, slid_m: (x - x0).abs() } };
    // a placed pose: its own place along the wall and, of every stretch, the place nearest to it, as far as the slide reaches
    // them and they stand within the tolerance of the drop; the most models first, then the nearest
    let mut reached: Vec<Closing> = match wanted {
        Some(w) => {
            let x = x_of(w.centre);
            let edges = contact_stretches(state, u, shown, wall).into_iter().map(|[a, b]| x.clamp(a + INSIDE_M, (b - INSIDE_M).max(a + INSIDE_M)));
            // whoever passes units may slide past the last place beside one, so those places are offered by name
            let beside = places.iter().copied().filter(|_| owners.iter().any(|&m| passage::passes_units(state, m)));
            std::iter::once(x).chain(edges).chain(beside).map(|at| close(at.clamp(low, high))).filter(|c| near(state, u, c.pose, w)).collect()
        }
        None => places.into_iter().filter(|x| (low - EPS_M..=high + EPS_M).contains(x)).chain(ends).map(close).collect(),
    };
    reached.retain(|c| c.length > 0);
    match wanted.map(|w| x_of(w.centre)) {
        Some(x) => reached.sort_by(|a, b| b.models.cmp(&a.models).then((x_of(a.pose.centre) - x).abs().total_cmp(&(x_of(b.pose.centre) - x).abs()))),
        None => reached.sort_by_key(Closing::rank),
    }
    let clear = |st: &State| { let ends = standing_rects(st, u); others.iter().all(|&v| !crate::regiment::rects_hit(&ends, st, v, OVERLAP_M)) };
    reached.into_iter().find(|c| stood(state, u, c.pose).is_some_and(|st| clear(&st) && (ground.stands)(&st, u)))
}

/// The models of charger `c`'s front row, and its length, in contact with target `t`'s `arc` side once `t` stands at `to`.
fn front_contact(state: &State, c: usize, t: usize, arc: Arc, to: Pose) -> Option<(usize, i64)> {
    let turned = stood(state, t, to)?;
    let (wall, centre) = (side_rect(&turned, t, arc)?, block(&turned, c)?.centre);
    let along = Block { centre: [0.0; 3], facing_rad: wall.yaw, ..block(&turned, c)? }.to_world([1.0, 0.0]);
    Some(contact(&turned, c, Arc::Front, &wall)?((centre[0] - wall.c[0]) * along[0] + (centre[2] - wall.c[1]) * along[2]))
}

/// The models of unit `u` whose base touches a base of unit `v` where both stand.
fn touching(state: &State, u: usize, v: usize) -> usize {
    let theirs = standing_rects(state, v);
    standing_rects(state, u).iter().filter(|a| theirs.iter().any(|b| crate::regiment::obb_gap_m(a, b) <= SNAP_M)).count()
}

/// How a charge ends: the side it hit, the approach into contact, the charger's pose after it closed the gap and shuffled,
/// and the target's pose when the target had to realign instead.
#[derive(Clone, Debug, PartialEq)]
pub struct ChargeEnd {
    pub side: Option<Arc>,
    pub approach: BlockMove,
    pub charger: Pose,
    pub target: Option<Pose>,
    /// Where the closing block stands between its two legs, in to the contact line and then along it: the charger, or
    /// the target when `target` is set. The turn before the legs is walked by nobody.
    pub via: Pose,
    /// The models of the closing block's row in contact, 0 where nobody closed up.
    pub models: usize,
    /// The target would have turned and brought more models into contact, but it is Immobile (spec RG-11, RG-16d).
    pub held: bool,
}

/// Do block `u`'s frames at `a` and `b` agree within `PLACED_TOL_IN` at every corner?
fn near(state: &State, u: usize, a: Pose, b: Pose) -> bool {
    let Some(frame) = block(state, u) else { return false };
    let corner = |p: Pose, x: f64, z: f64| Block { centre: p.centre, facing_rad: p.facing_rad, ..frame }.to_world([x * frame.half_extents[0], z * frame.half_extents[1]]);
    [(-1.0, -1.0), (-1.0, 1.0), (1.0, -1.0), (1.0, 1.0)].iter().all(|&(x, z)| {
        let (p, q) = (corner(a, x, z), corner(b, x, z));
        (p[0] - q[0]).hypot(p[2] - q[2]) <= PLACED_TOL_IN * IN2M + EPS_M
    })
}

/// Our player tolerance for a placed charge (spec RG-16c): each corner of the block's frame within 0.1" of a legal end.
const PLACED_TOL_IN: f64 = 0.1;
/// How far inside a stretch of contact its nearest place lies (metres): past the rounding of `contact`.
const INSIDE_M: f64 = 1e-5;

/// Our search for a closing: the ways onto `side` in `charge_reach`'s order, each closed up by `close`, until one has the
/// contact `enough`; else the best closing of all. Without `enough` the first way is all that is asked. Also the first way
/// at all; `Err` is the player's reason when there is none.
#[allow(clippy::too_many_arguments, clippy::type_complexity)]
fn closing_ways(state: &State, charger: usize, target: usize, side: Option<Arc>, name: &str, band: Band, ground: &Ground,
    toward: Option<Pose>, enough: Option<(usize, i64)>, close: &dyn Fn(&State, bool) -> Option<Closing>) -> Result<(BlockMove, Option<(BlockMove, Closing)>), String> {
    let (first, best) = (std::cell::RefCell::new(None), std::cell::RefCell::new(None::<(BlockMove, Closing)>));
    let toward = toward.map(|p| [p.centre[0], p.centre[2]]);
    let taken = reach_from(state, charger, target, side, name, band, toward, ground.walked, &|mv| {
        let long = (ground.way)(mv).map_err(Some)?;
        first.borrow_mut().get_or_insert_with(|| mv.clone());
        let Some(enough) = enough else { return Ok(()) };
        if let Some(found) = stood(state, charger, mv.path.to).and_then(|there| close(&there, long)) {
            let mut best = best.borrow_mut();
            if best.as_ref().is_none_or(|(_, b)| found.rank() < b.rank()) {
                *best = Some((mv.clone(), found));
            }
            if (found.models, found.length) >= enough {
                return Ok(());
            }
        }
        Err(None)
    });
    match (first.into_inner(), taken) {
        (Some(first), _) => Ok((first, best.into_inner())),
        (None, why) => Err(why.err().unwrap_or_default()),
    }
}

/// The sides of `target` in the order a charge looks at them: the charged side, then the others, most votes first.
fn charge_sides(state: &State, charger: usize, target: usize) -> Vec<Option<Arc>> {
    let first = charged_arc(state, charger, target);
    let mut sides = vec![first];
    if let Some((_, counts)) = votes(state, charger, target) {
        let mut rest: Vec<(Arc, usize)> = ARCS.into_iter().zip(counts).filter(|&(a, _)| Some(a) != first).collect();
        rest.sort_by_key(|r| std::cmp::Reverse(r.1));
        sides.extend(rest.into_iter().map(|(a, _)| Some(a)));
    }
    sides
}

/// The whole charge of block unit `charger` on `target` (AoF: Regiments Advanced Rules v3.6.1, Charge Moves; spec RG-15,
/// RG-16): the approach, then flush. One order of answers: on the charged side every way for the charger alone; then the
/// target realigns too (design L8), unless `target_holds` (Immobile, L9), when the charger alone gets no flush contact or
/// its slide is blocked and the target brings more models into contact; then the other sides, most votes first; and with
/// no flush pair anywhere the charger stays as it came into contact. `Err` when no side can be reached: not offered.
pub fn charge_end(state: &State, charger: usize, target: usize, name: &str, band: impl Into<Band>, target_holds: bool, ground: &Ground) -> Result<ChargeEnd, String> {
    let band = band.into();
    let (mut touched, mut why, mut held) = (None, None, false);
    for side in charge_sides(state, charger, target) {
        let wall = side.and_then(|arc| side_rect(state, target, arc));
        // alone first: stop at a closing as good as the best place along this side
        let enough = wall.as_ref().and_then(|wall| best_place(state, charger, Arc::Front, wall, ground));
        let stretches = std::cell::RefCell::new(Vec::new());
        let alone = closing_ways(state, charger, target, side, name, band, ground, None, enough, &|there, long| {
            close_up(there, charger, Arc::Front, wall.as_ref()?, target, long, ground, &mut stretches.borrow_mut(), None, false)
        });
        let (way, alone) = match alone {
            Ok(found) => found,
            Err(e) => { why.get_or_insert(e); continue }
        };
        // every place along the side, blocked or not: fewer models than that and the target may have to turn
        let all = wall.as_ref().and_then(|wall| most_contact(state, charger, Arc::Front, wall));
        let short = alone.as_ref().is_none_or(|(_, c)| all.is_some_and(|all| c.models < all));
        let turned = side.filter(|_| short).and_then(|arc| {
            // what counts is how many of the charger's front models touch, in this end as in the one alone
            let enough = all.map(|models| (models, 0));
            let found = closing_ways(state, charger, target, side, name, band, ground, None, enough, &|there, _| {
                close_up(there, target, arc, &side_rect(there, charger, Arc::Front)?, charger, false, ground, &mut Vec::new(), None, true)
            });
            found.ok()?.1
        });
        // the help is taken only when the charger's number grows; alone it stands closed up, or else as it came in
        let without = alone.as_ref().map_or_else(|| stood(state, charger, way.path.to).map_or(0, |st| touching(&st, charger, target)), |(_, a)| a.models);
        let fewer = |c: &Closing| c.models > without;
        let turned = turned.filter(|(_, c)| fewer(c));
        held |= target_holds && turned.is_some();
        if let Some((approach, c)) = turned.filter(|_| !target_holds) {
            return Ok(ChargeEnd { side, charger: approach.path.to, target: Some(c.pose), via: c.via, models: c.models, held, approach });
        }
        if let Some((approach, c)) = alone {
            return Ok(ChargeEnd { side, charger: c.pose, target: None, via: c.via, models: c.models, held, approach });
        }
        touched.get_or_insert(ChargeEnd { side, charger: way.path.to, target: None, via: way.path.to, models: 0, held, approach: way });
    }
    touched.map(|end| ChargeEnd { held, ..end }).ok_or(why.unwrap_or_default())
}

/// A player's charge that ends where `charger` was `placed` (spec RG-16c; AoF: Regiments Advanced Rules v3.6.1, Charge
/// Moves): the answer of `charge_end`, or any end as good, on the same side with as many models in contact, the target
/// turning only where the answer turns it. Within the tolerance the block stands in the exact pose. `Err`: the reason.
#[allow(clippy::too_many_arguments)]
pub fn charge_placed(state: &State, charger: usize, target: usize, name: &str, band: impl Into<Band>, target_holds: bool,
    ground: &Ground, placed: Pose) -> Result<ChargeEnd, String> {
    let band = band.into();
    // After a walk by hand the free search still says what counts as contact; the way the block went is the walked one.
    if ground.walked.is_some() {
        let free = Ground { table: ground.table.clone(), walked: None, ..*ground };
        let end = charge_placed(state, charger, target, name, band, target_holds, &free, placed)?;
        let own = charge_end(state, charger, target, name, band, target_holds, ground).ok();
        return Ok(own.filter(|own| own.models >= end.models && near(state, charger, own.charger, placed)).unwrap_or(end));
    }
    let answer = charge_end(state, charger, target, name, band, target_holds, ground);
    if answer.as_ref().is_ok_and(|a| near(state, charger, a.charger, placed)) {
        return answer;
    }
    // no contact from the search, which samples its ways: the dropped place is one more, with its own approach and slide
    if answer.as_ref().map_or(true, |a| a.models == 0) {
        if let Some(own) = own_end(state, charger, target, name, band, ground, placed) {
            return own.map(|end| ChargeEnd { held: answer.as_ref().is_ok_and(|a| a.held), ..end });
        }
    }
    // no way into contact at all (spec RG-15d): a valid charge still ends as close as the block can come
    if answer.is_err() {
        if let Some(short) = short_end::short_end(state, charger, target, name, band, ground, placed) {
            return short;
        }
    }
    let answer = answer?;
    let lone = block(state, target).is_none();
    let wall = answer.side.and_then(|arc| side_rect(state, target, arc))
        .or_else(|| lone.then(|| model_side(state, target, answer.charger)).flatten());
    let models = if lone { 1 } else { answer.models };
    let stretches = std::cell::RefCell::new(Vec::new());
    let found = closing_ways(state, charger, target, answer.side, name, band, ground, Some(placed), Some((models, 0)), &|there, long| {
        if answer.target.is_none() && models > 0 {
            return close_up(there, charger, Arc::Front, wall.as_ref()?, target, long, ground, &mut stretches.borrow_mut(), Some(placed), false)
                .filter(|c| c.models >= models);
        }
        // the charger stops where it came into contact; the target turns, or nobody closes up
        let stop = Pose::from(&block(there, charger)?);
        if !near(state, charger, stop, placed) {
            return None;
        }
        if answer.target.is_none() {
            return Some(Closing { pose: stop, via: stop, models: 0, length: 0, slid_m: 0.0 });
        }
        close_up(there, target, answer.side?, &side_rect(there, charger, Arc::Front)?, charger, false, ground, &mut Vec::new(), None, true)
            .filter(|c| c.models >= answer.models)
    })?;
    let (approach, c) = found.1.ok_or_else(|| too_few(state, charger, target, placed, models, name))?;
    Ok(match answer.target {
        Some(_) => ChargeEnd { side: answer.side, charger: approach.path.to, target: Some(c.pose), via: c.via, models: c.models, held: answer.held, approach },
        None => ChargeEnd { side: answer.side, charger: c.pose, target: None, via: c.via, models: if lone { answer.models } else { c.models }, held: answer.held, approach },
    })
}

/// The one model of a unit that is no block, as the side a player's drop may close on (RG-15c: such a charge counts as a
/// front charge): its base, squared to the searched end.
fn model_side(state: &State, u: usize, end: Pose) -> Option<Obb> {
    let (p, (w, d)) = (*state.positions.get(u)?.first()?, crate::regiment::base_m(state, u));
    Some(rect(p, [w / 2.0, d / 2.0], end.facing_rad + std::f64::consts::PI))
}

/// The end a player placed, judged by itself: an approach that aims at it (or any other of the search's), the closing turn
/// and slide onto the side it lies on, one model in contact at least, and no more anywhere on that stretch of the slide.
/// `None`: no way ends there.
fn own_end(state: &State, charger: usize, target: usize, name: &str, band: Band, ground: &Ground, placed: Pose) -> Option<Result<ChargeEnd, String>> {
    let more = std::cell::Cell::new(0);
    for side in charge_sides(state, charger, target) {
        let Some(wall) = side.and_then(|arc| side_rect(state, target, arc)).filter(|wall| lies_on(state, charger, wall, placed)) else { continue };
        let stretches = std::cell::RefCell::new(Vec::new());
        let found = closing_ways(state, charger, target, side, name, band, ground, Some(placed), Some((1, 0)), &|there, long| {
            let mut seen = stretches.borrow_mut();
            let own = close_up(there, charger, Arc::Front, &wall, target, long, ground, &mut seen, Some(placed), false)?;
            let best = close_up(there, charger, Arc::Front, &wall, target, long, ground, &mut seen, None, false)?;
            if best.models > own.models { more.set(best.models.max(more.get())); }
            (own.models > 0 && best.models <= own.models).then_some(own)
        });
        if let Ok((_, Some((approach, c)))) = found {
            return Some(Ok(ChargeEnd { side, charger: c.pose, target: None, via: c.via, models: c.models, held: false, approach }));
        }
    }
    let best = more.get();
    (best > 0).then(|| Err(too_few(state, charger, target, placed, best, name)))
}

/// Whether `placed` stands flush on `wall`, at whatever place along it, within the tolerance: a side it does not lie on
/// needs no search.
fn lies_on(state: &State, u: usize, wall: &Obb, placed: Pose) -> bool {
    let (Some(b), Some(flush)) = (block(state, u), flush_poses(state, u, Arc::Front, wall, &[], None).and_then(|p| p.first().copied())) else { return false };
    let along = Block { centre: [0.0; 3], facing_rad: wall.yaw, ..b }.to_world([1.0, 0.0]);
    let d = (placed.centre[0] - flush.centre[0]) * along[0] + (placed.centre[2] - flush.centre[2]) * along[2];
    near(state, u, Pose { centre: [flush.centre[0] + along[0] * d, flush.centre[1], flush.centre[2] + along[2] * d], ..flush }, placed)
}

/// What `too_few` says to a hand that can still move the block along the edge.
pub(crate) const SLIDE_HINT: &str = "Slide along the edge to reach more models.";

/// Why a placed end is refused when the block can bring more models into contact than it does there.
fn too_few(state: &State, u: usize, target: usize, placed: Pose, best: usize, name: &str) -> String {
    let reason = format!("{name}: a charge ends in contact.");
    let Some(here) = stood(state, u, placed) else { return reason };
    let gap = crate::regiment::rects_gap_m(&standing_rects(&here, u), &here, target);
    let count = charge_sides(state, u, target).into_iter().flatten().find_map(|arc| {
        let wall = side_rect(state, target, arc)?;
        if !lies_on(state, u, &wall, placed) { return None; }
        front_contact(&here, u, target, arc, Pose::from(&block(state, target)?))
    }).map_or(0, |(models, _)| models);
    let next = if gap > SNAP_M {
        format!("Move {:.1}\" closer.", (gap / IN2M).max(0.1))
    } else {
        SLIDE_HINT.to_owned()
    };
    format!("{reason} {count} of {best} models in contact. {next}")
}

/// Our snap for a dragged end pose: the door's player slack, 0.01" (metres), for a leg and for the arc a corner turns.
const SNAP_M: f64 = 0.01 * IN2M;
/// Our overlap slack between two bases (metres), the move gates' own: a base that only touches is no overlap.
const OVERLAP_M: f64 = 0.0005;
/// AoF: Regiments Advanced Rules v3.6.1, General Movement: never within 1" of another unit's models unless charging.
const KEEP_OFF_IN: f64 = 1.0;

/// A dragged end pose snapped onto the nearest pose `decompose` reads exactly: legs and a turn within 0.01" of a legal
/// path (`corner_m`: the block's centre-to-corner distance, so no corner moves more than that) become exact, a turn
/// past the limit by that much becomes the limit. A pose with no path that close is returned unchanged.
pub fn snap(from: Pose, to: Pose, mode: Mode, corner_m: f64) -> Pose {
    snap_as(from, to, mode, corner_m, Band::Normal(f64::MAX))
}

/// `snap` read with `any`, the kind of band the move has: a stepping one turns as wide as a Hold.
fn snap_as(from: Pose, to: Pose, mode: Mode, corner_m: f64, any: Band) -> Pose {
    let eps_rad = SNAP_M / corner_m.max(SNAP_M);
    let Ok((path, legs)) = decompose_within(from, to, mode, any, SNAP_M, eps_rad) else { return to };
    let limit = if mode == Mode::Hold || matches!(any, Band::Stepping(_)) { std::f64::consts::PI } else { MOVE_TURN_RAD };
    let turn = if path.turn_rad.abs() <= eps_rad { 0.0 } else { path.turn_rad.clamp(-limit, limit) };
    let ([ax, az], (s, c)) = (legs.dir, turn.sin_cos());
    let (after, f, (a, b)) = ([ax * c + az * s, az * c - ax * s], from.centre, (legs.first_m, legs.second_m));
    Pose { centre: [f[0] + a * ax + b * after[0], f[1], f[2] + a * az + b * after[1]], facing_rad: from.facing_rad + turn }
}

/// The path of a drop and the pose it ends in: the drop is first put onto a legal pose right next to it (`snap`). A snap
/// that turns a legal drop into a refused one is not taken.
fn snapped_path(from: Pose, to: Pose, mode: Mode, band: Band, corner_m: f64) -> Result<(Pose, BlockPath), Refusal> {
    // a Quick Shot Rush moves as an Advance may, so its end snaps to the same directions
    let snap_mode = if mode == Mode::Rush && matches!(band, Band::Quick(_)) { Mode::Advance } else { mode };
    let any = if matches!(band, Band::Stepping(_)) { Band::Stepping(f64::MAX) } else { Band::Normal(f64::MAX) };
    let snapped = snap_as(from, to, snap_mode, corner_m, any);
    match decompose(from, snapped, mode, band) {
        Ok(path) => Ok((snapped, path)),
        Err(refusal) => decompose(from, to, mode, band).map(|path| (to, path)).map_err(|_| refusal),
    }
}

/// A checked block move: the path, every moved model's end (the host's models, then its joined Heroes'), each one's
/// straight legs in world XZ metres (the pivot between them is walked by nobody), and the lines the move logs.
/// `stages`: the same models after the first leg and after the pivot. `rects`: every base swept along a leg and every
/// base at the end (the table edge reads them; the pivot is not among them). `of`: the unit each of `rects` belongs to.
#[derive(Clone, Debug, PartialEq)]
pub struct BlockMove {
    pub path: BlockPath,
    pub placed: Vec<[f64; 3]>,
    pub legs: Vec<Vec<[[f64; 2]; 2]>>,
    pub lines: Vec<String>,
    pub stages: [Vec<[f64; 3]>; 2],
    pub rects: Vec<Obb>,
    pub of: Vec<usize>,
}

/// The player's reason for a refused path.
fn refusal_text(name: &str, mode: Mode, r: Refusal) -> String {
    match r {
        Refusal::InvalidInput => format!("{name}: the end pose is not a valid place"),
        Refusal::Immobile => format!("{name}: Immobile - may only Hold"),
        Refusal::Cumbersome => format!("{name}: Cumbersome - may only Hold or Advance"),
        Refusal::HoldTranslation => format!("{name}: Hold - the block may only turn in place"),
        Refusal::PivotLimit => format!("{name}: one pivot of up to 90 degrees ({mode:?})"),
        Refusal::AheadOnly(Mode::Charge) => format!("{name}: Charge moves ahead only. Turn with R first, or choose Fight and click the enemy."),
        Refusal::AheadOnly(m) => format!("{name}: {m:?} moves ahead only"),
        Refusal::NotStraight => format!("{name}: a block moves in straight legs with at most one pivot"),
        Refusal::HalfMove => format!("{name}: sideways or back - up to half the move"),
        Refusal::BeyondBand => format!("{name}: beyond the {mode:?} move"),
    }
}

/// Every base a block move of `u` carries: the model's position and the base's half extents in the tray's frame, each
/// member on its printed base, a joined Hero too (a round one as the square around it, turned with the tray).
fn moved_bases(state: &State, u: usize) -> Vec<([f64; 3], [f64; 2])> {
    std::iter::once(u).chain(state.attached[u].iter().copied()).flat_map(|m| {
        let (w, d) = crate::regiment::base_m(state, m);
        state.positions[m].iter().map(move |&p| (p, [w / 2.0, d / 2.0]))
    }).collect()
}

/// Block `u` where its models stand: every base of the unit and its joined Heroes, turned with the tray.
pub(crate) fn standing_rects(state: &State, u: usize) -> Vec<Obb> {
    let Some(yaw) = block(state, u).map(|b| b.facing_rad) else { return Vec::new() };
    moved_bases(state, u).into_iter().map(|(p, he)| Obb { c: [p[0], p[2]], he, yaw, kind: crate::terrain::NONE, slabs: Vec::new() }).collect()
}

/// The gap in inches between the units of `u` and `v`, their joined Heroes too, from the closest real bases (AoF: Regiments Advanced Rules
/// v3.6.1, Measuring Distances). `None` when neither is a block.
pub(crate) fn units_gap_in(state: &State, u: usize, v: usize) -> Option<f64> {
    let [u, v] = [u, v].map(|x| state.attached_to[x].unwrap_or(x));
    let (own, theirs) = (standing_rects(state, u), standing_rects(state, v));
    let loose = |rects: &[Obb], x: usize| std::iter::once(x).chain(state.attached[x].iter().copied())
        .map(|w| crate::regiment::rects_gap_m(rects, state, w)).fold(f64::INFINITY, f64::min);
    let gap_m = match (own.is_empty(), theirs.is_empty()) {
        (true, true) => return None,
        (false, true) => loose(&own, v),
        (true, false) => loose(&theirs, u),
        (false, false) => own.iter().flat_map(|a| theirs.iter().map(move |b| crate::regiment::obb_gap_m(a, b))).fold(f64::INFINITY, f64::min),
    };
    Some(gap_m / IN2M)
}

/// Does block `u` at `ends`, within 1" of `v`'s unit (its joined Heroes are part of it), come closer than 1" or closer than
/// it stands? One that stands that close already may stay, turn or step away (General Movement, as `mv::legal::crowded`).
fn closer(state: &State, u: usize, v: usize, ends: &[Obb]) -> bool {
    let unit = state.attached_to[v].unwrap_or(v);
    let gap_m = |rects: &[Obb]| std::iter::once(unit).chain(state.attached[unit].iter().copied())
        .map(|w| crate::regiment::rects_gap_m(rects, state, w)).fold(f64::INFINITY, f64::min);
    let (now, stood) = (gap_m(ends), gap_m(&standing_rects(state, u)));
    now < KEEP_OFF_IN * IN2M - SNAP_M && (stood >= KEEP_OFF_IN * IN2M - SNAP_M || now < stood - SNAP_M)
}

/// Why a block may not end at `ends` beside unit `v`: on one of its models.
fn ends_on(state: &State, v: usize, ends: &[Obb]) -> Option<String> {
    crate::regiment::rects_hit(ends, state, v, OVERLAP_M).then(|| format!("the block would end on {}", state.profile(v).name))
}

/// The same for the inch it keeps from `v` when it does not charge it.
fn ends_near(state: &State, u: usize, v: usize, ends: &[Obb]) -> Option<String> {
    let gap_in = crate::regiment::rects_gap_m(ends, state, v) / IN2M;
    (gap_in < KEEP_OFF_IN - SNAP_M / IN2M && closer(state, u, v, ends))
        .then(|| format!("ends {gap_in:.2}\" from {} - never within 1\" of another unit unless charging", state.profile(v).name))
}

/// Why block `u` of `state` may not be set down as `end` stands it (army books v3.6.1: Teleport, Ethereal): what a walk's end is refused for
/// (`check`, `regiment_terrain::block_terrain`). The unit it has `charged` may be touched, never stood upon. `None` for a unit without a block.
pub(crate) fn set_down(state: &State, end: &State, u: usize, charged: Option<usize>, board: Option<&crate::terrain::Terrain>, rules_epoch: u32) -> Option<String> {
    block(state, u)?;
    let (ends, unit) = (crate::regiment::joined(&standing_rects(end, u)), |v: usize| state.attached_to[v].unwrap_or(v));
    let foe = charged.map(unit);
    if let Some(why) = others(state, u).into_iter().find_map(|v| ends_on(state, v, &ends).or_else(|| ends_near(state, u, v, &ends).filter(|_| foe != Some(unit(v))))) {
        return Some(why);
    }
    let t = board.filter(|t| t.is_valid())?;
    let table = Obb { c: [0.0; 2], he: t.board_in().map(|v| v * t.in2m() / 2.0 + 1e-6), yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() };
    if !ends.iter().all(|r| crate::regiment::obb_inside(r, &table)) { return Some(crate::placement::OFF_TABLE.into()); }
    let seams = crate::io::Seams { rules_epoch, ..Default::default() };
    (!crate::regiment_terrain::may_stand(end, u, seams, t)).then(|| "a model would stand on impassable terrain or on a wall".into())
}

/// The block move of regiment unit `u` (named `name`) to the end pose `to`, by `mode` within `band`: the path through
/// `snap` and `decompose`, every model moved as one rigid frame, no base swept THROUGH another unit's models on a leg
/// (Charge too; the pivot ignores units and terrain, and `passage` names the models that pass units), and the end clear of
/// every other unit, at least 1" away unless charging (AoF: Regiments Advanced Rules v3.6.1, pp.7-8, General Movement).
/// Terrain is the caller's: `legs`.
pub fn check(state: &State, u: usize, name: &str, to: Pose, mode: Mode, band: impl Into<Band>) -> Result<BlockMove, String> {
    let b = crate::regiment::block(state, u).ok_or_else(|| format!("{name}: not a regiment block"))?;
    let from = Pose::from(&b);
    let band = band.into();
    let (to, path) = snapped_path(from, to, mode, band, b.half_extents[0].hypot(b.half_extents[1])).map_err(|r| refusal_text(name, mode, r))?;
    let frames = [from.facing_rad, from.facing_rad, to.facing_rad, to.facing_rad];
    let centres = [from.centre, path.pivot_m, path.pivot_m, to.centre];
    let at = |k: usize| Block { centre: centres[k], facing_rad: frames[k], ..b };
    let members: Vec<usize> = std::iter::once(u).chain(state.attached[u].iter().copied()).collect();
    let (mut placed, mut legs, mut swept, mut ends, mut stages) = (Vec::new(), Vec::new(), Vec::new(), Vec::new(), [Vec::new(), Vec::new()]);
    let (owners, mut of) = (passage::owners(state, u), Vec::new());
    for ((p, he), &m) in moved_bases(state, u).into_iter().zip(&owners) {
        let l = b.to_local(p);
        let w4: Vec<[f64; 3]> = (0..4).map(|k| at(k).to_world(l)).collect();
        let mut own = Vec::new();
        for (k, (a, z)) in [(0, 1), (2, 3)].into_iter().enumerate() {
            let (s, e) = ([w4[a][0], w4[a][2]], [w4[z][0], w4[z][2]]);
            let len = (e[0] - s[0]).hypot(e[1] - s[1]);
            if len > 0.0 {
                own.push([s, e]);
                // each leg runs along one of its own frame's axes: lengthen the base along that one
                let along = usize::from((at(2 * k).to_local(w4[z])[0] - at(2 * k).to_local(w4[a])[0]).abs() <= len / 2.0);
                let mut h = he;
                h[along] += len / 2.0;
                swept.push(Obb { c: [(s[0] + e[0]) / 2.0, (s[1] + e[1]) / 2.0], he: h, yaw: frames[2 * k], kind: crate::terrain::NONE, slabs: Vec::new() });
                of.push(m);
            }
        }
        placed.push([w4[3][0], p[1], w4[3][2]]);
        (0..2).for_each(|k| stages[k].push([w4[k + 1][0], p[1], w4[k + 1][2]]));
        ends.push(Obb { c: [w4[3][0], w4[3][2]], he, yaw: to.facing_rad, kind: crate::terrain::NONE, slabs: Vec::new() });
        legs.push(own);
    }
    for v in (0..state.units()).filter(|v| !members.contains(v) && state.alive[*v] > 0 && !state.positions[*v].is_empty()) {
        let other = &state.profile(v).name;
        if let Some(why) = ends_on(state, v, &ends) { return Err(format!("{name}: {why}")); }
        if let Some(m) = passage::stopped_at(state, u, v, &swept, &of) {
            return Err(if m == u { format!("{name}: a block may never move through another unit ({other})") } else { format!("{name}: {} cannot move through {other}", state.profile(m).name) });
        }
        if let Some(why) = ends_near(state, u, v, &ends).filter(|_| mode != Mode::Charge) { return Err(format!("{name}: {why}")); }
    }
    let (mode, limit) = if mode == Mode::Hold || matches!(band, Band::Stepping(_)) { (Mode::Hold, 180) } else { (mode, 90) };
    let lines = (path.turn_rad != 0.0).then(|| format!("Pivot: {name} turns {:.0} degrees ({mode:?}: up to {limit})", path.turn_rad.abs().to_degrees()));
    swept.extend(ends);
    of.extend(owners);
    Ok(BlockMove { path, placed, legs, lines: lines.into_iter().collect(), stages, rects: swept, of })
}

/// Our search for a charge's approach: the pivot may stand at every quarter inch of the leg ahead, and the move after it
/// aims at these shares of the widest aim that still touches the charged side, its middle first.
const PIVOT_STEP_M: f64 = 0.25 * IN2M;
const AIMS: [f64; 7] = [0.0, -0.25, 0.25, -0.5, 0.5, -0.75, 0.75];

/// The approach of block unit `charger` (named `name`) into base contact with `target` or a Hero joined to it: ahead, with
/// at most one pivot of up to 90 degrees at any point, no unit crossed but by the models that pass units, within `band` (AoF: Regiments Advanced Rules
/// v3.6.1, Charge and Charge Moves). The closing pivot and the shuffle come after it and are not part of this move. With
/// `side`, the contact is on that side of the target's block (a corner belongs to both its sides); without it, or against
/// a unit without a block, any contact counts. The simplest path wins: straight ahead, then a pivot on the spot, then a
/// pivot further on; each pivot tries the aims, then every way that just passes a corner (a gap opens at one). `Err` is
/// the player's reason, of the path that came furthest. Terrain is the caller's, as for `check`: a path `take` refuses
/// (`Some`: the ground's reason) or passes over (`None`) is skipped and the search goes on. It tries quarter inches and the
/// angles named, not every angle: a way through narrow gaps may stay unfound, so the reason says only that none was found.
/// `toward`: a place each pivot aims at first (where a player dropped the block).
#[allow(clippy::too_many_arguments)] // the search's inputs, each its own kind; a struct would only rename them
pub fn charge_reach(state: &State, charger: usize, target: usize, side: Option<Arc>, name: &str, band: impl Into<Band>, toward: Option<[f64; 2]>, take: &dyn Fn(&BlockMove) -> Result<(), Option<String>>) -> Result<BlockMove, String> {
    reach_from(state, charger, target, side, name, band, toward, None, take)
}

/// `charge_reach` after a way walked by hand: with a pivot in it there is one way on, that pivot and then straight ahead;
/// a straight leg goes on from its end, which is one more place to pivot.
#[allow(clippy::too_many_arguments)]
fn reach_from(state: &State, charger: usize, target: usize, side: Option<Arc>, name: &str, band: impl Into<Band>, toward: Option<[f64; 2]>, walked: Option<BlockPath>, take: &dyn Fn(&BlockMove) -> Result<(), Option<String>>) -> Result<BlockMove, String> {
    use crate::regiment::{joined, obb_gap_m, rects_ahead_m, rects_gap_m, shapes};
    let band = band.into();
    let refuse = |r: Refusal| refusal_text(name, Mode::Charge, r);
    let facing = |p: [f64; 3], q: [f64; 2]| (q[0] - p[0]).atan2(q[1] - p[2]);
    let ahead = |p: Pose, m: f64| { let (s, c) = p.facing_rad.sin_cos(); Pose { centre: [p.centre[0] + s * m, p.centre[1], p.centre[2] + c * m], ..p } };
    let least = |it: &mut dyn Iterator<Item = f64>| it.fold(f64::INFINITY, f64::min);
    let b = block(state, charger).ok_or_else(|| format!("{name}: not a regiment block"))?;
    let from = Pose::from(&b);
    decompose(from, from, Mode::Charge, band).map_err(refuse)?; // a unit that may not Charge at all
    let reach_m = match band { Band::Normal(n) | Band::Cumbersome(n) | Band::Quick(n) | Band::Stepping(n) => n * IN2M, Band::Immobile => 0.0 };

    // the charger's outline in its tray's frame, and at any pose
    let bases: Vec<Obb> = moved_bases(state, charger).into_iter().map(|(p, he)| { let l = b.to_local(p); rect([l[0], 0.0, l[1]], he, 0.0) }).collect();
    let own = joined(&bases);
    let stopped = joined(&passage::stopped_by_units(state, &bases, &passage::owners(state, charger)));
    let stand = |outline: &[Obb], p: Pose| -> Vec<Obb> {
        let frame = Block { centre: p.centre, facing_rad: p.facing_rad, ..b };
        outline.iter().map(|o| rect(frame.to_world(o.c), o.he, p.facing_rad)).collect()
    };
    let at = |p: Pose| stand(&own, p);
    let start = at(from);
    let whole: Vec<usize> = std::iter::once(target).chain(state.attached[target].iter().copied()).collect();
    if least(&mut whole.iter().map(|&v| rects_gap_m(&start, state, v))) > reach_m + EPS_M { return Err(refuse(Refusal::BeyondBand)); }
    // the target with its joined Heroes, every other unit in reach, and each corner (a round base: centre and radius) a way
    // can just pass, or just touch on the target
    let outline = |v: usize| match shapes(state, v) { Shapes::Bases(r) => Shapes::Bases(joined(&r)), discs => discs };
    let goal: Vec<Shapes> = whole.iter().map(|&v| outline(v)).collect();
    let around_m = reach_m + 2.0 * b.half_extents[0].hypot(b.half_extents[1]);
    let others: Vec<Shapes> = (0..state.units())
        .filter(|v| *v != charger && !state.attached[charger].contains(v) && !whole.contains(v) && state.alive[*v] > 0 && rects_gap_m(&start, state, *v) <= around_m)
        .map(outline).collect();
    let corners: Vec<([f64; 2], f64)> = others.iter().map(|m| (m, 0.0)).chain(goal.iter().map(|m| (m, -SNAP_M)))
        .flat_map(|(m, by)| corners(m).into_iter().map(move |(p, r)| (p, r + by))).collect();
    let (right, left) = own.iter().fold((0.0_f64, 0.0_f64), |m, o| (m.0.min(o.c[0] - o.he[0]), m.1.max(o.c[0] + o.he[0])));

    // the charged side; without one, the first model seen square on
    let edge = side.and_then(|arc| side_rect(state, target, arc));
    let model = whole.iter().flat_map(|&v| &state.positions[v]).next().copied().unwrap_or(b.centre);
    let aim = edge.clone().unwrap_or_else(|| rect(model, [state.radii[target].first().copied().unwrap_or(0.0), 0.0], facing(b.centre, [model[0], model[2]])));
    let (s, c) = aim.yaw.sin_cos();

    let (mut turned_in, mut blocked, mut ground_says) = (false, None, None);
    let ahead_of = |rects: &[Obb], met: &[Shapes]| least(&mut met.iter().map(|m| rects_ahead_m(rects, m)));
    let open_m = ahead_of(&stand(&stopped, from), &others).min(ahead_of(&start, &goal)).min(reach_m);
    let made = walked.filter(|w| w.turn_rad.abs() > EPS_RAD);
    let gone_m = walked.map(|w| { let p = made.map_or(w.to.centre, |m| m.pivot_m); (p[0] - from.centre[0]).hypot(p[2] - from.centre[2]) });
    let grid = (0..).map(|k| f64::from(k) * PIVOT_STEP_M).skip_while(|&m| gone_m.is_some_and(|g| m <= g + EPS_M));
    for (first_m, pivot) in gone_m.into_iter().chain(grid.take_while(|&m| made.is_none() && m <= open_m)).map(|m| (m, ahead(from, m))) {
        let p = pivot.centre;
        let aims = AIMS.iter().map(|k| k * (aim.he[0] + b.half_extents[0])).map(|m| facing(p, [aim.c[0] + m * c, aim.c[1] - m * s]));
        let past = corners.iter().flat_map(|&(q, r)| [left + r, right - r].map(|x| facing(p, q) - (x / (q[0] - p[0]).hypot(q[1] - p[2])).asin()));
        let free = toward.map(|q| facing(p, q)).into_iter().chain((first_m <= gone_m.unwrap_or(0.0)).then_some(from.facing_rad)).chain(aims).chain(past);
        for yaw in made.map(|w| from.facing_rad + w.turn_rad).into_iter().chain(free.take_while(|_| made.is_none())) {
            let turn = (yaw - from.facing_rad).sin().atan2((yaw - from.facing_rad).cos());
            // no such way past the corner (NaN), or more than the one pivot allows
            if turn.is_nan() || turn.abs() > MOVE_TURN_RAD + EPS_RAD { continue; }
            let turned = Pose { facing_rad: from.facing_rad + turn, ..pivot };
            let rects = at(turned);
            let second_m = ahead_of(&rects, &goal);
            let to = ahead(turned, second_m);
            turned_in |= second_m.is_finite();
            if first_m + second_m > reach_m + EPS_M || edge.as_ref().is_some_and(|e| at(to).iter().all(|o| obb_gap_m(o, e) > SNAP_M)) { continue; }
            let clear = ahead_of(&stand(&stopped, turned), &others) + OVERLAP_M >= second_m;
            if let Some(found) = clear.then(|| check(state, charger, name, to, Mode::Charge, band).ok()).flatten() {
                match take(&found) {
                    Ok(()) => return Ok(found),
                    Err(why) => { if let Some(why) = why { ground_says.get_or_insert(why); } }
                }
            }
            blocked.get_or_insert(to);
        }
    }
    let other = &state.profile(target).name;
    let no_way = if made.is_some() { format!("{name}: straight on from the turn it does not reach {other} within the Charge move") }
        else if turned_in { format!("{name}: found no way onto the charged side of {other} within the Charge move") }
        else { refuse(Refusal::PivotLimit) };
    let why = ground_says.or_else(|| blocked.and_then(|to| check(state, charger, name, to, Mode::Charge, band).err())).unwrap_or(no_way);
    Err(if made.is_some() { format!("{why} - take the turn back") } else { why })
}

#[cfg(test)]
mod tests {
    use super::{decompose, snapped_path, Band, Block, BlockPath, Mode::*, Pose, Refusal::*, IN2M};
    use crate::activation::{registry_move_bands, simulation_bands, PrintedMovement};

    fn pose(x_in: f64, z_in: f64, facing_deg: f64) -> Pose {
        Pose { centre: [x_in * IN2M, 0.0, z_in * IN2M], facing_rad: facing_deg.to_radians() }
    }

    fn check_path(path: BlockPath, from: Pose, to: Pose, pivot_in: [f64; 2], turn_deg: f64, distance_in: f64) {
        let [x, z] = pivot_in;
        assert_eq!((path.from, path.to), (from, to));
        for (actual, expected) in path.pivot_m.into_iter().zip([x * IN2M, from.centre[1], z * IN2M]) {
            assert!((actual - expected).abs() < 1e-9, "pivot {path:?}, expected {pivot_in:?} inches");
        }
        assert!((path.turn_rad.to_degrees() - turn_deg).abs() < 1e-9, "{path:?}");
        assert!((path.distance_in - distance_in).abs() < 1e-9, "{path:?}");
    }

    // AoF: Regiments Advanced Rules v3.6.1 pp.7-8, 15-17. Use the same effective bands as the table.
    #[test]
    fn mode_table() {
        let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
        let rules = reg.rules_for("aofr");
        let entry = |name: &str| rules.lookup("goblins", name).unwrap().clone();
        let bands = |name: &str| {
            registry_move_bands(
                PrintedMovement::default(),
                [(name.to_string(), entry(name))],
                0,
                0,
                crate::acts::CURRENT_RULES_EPOCH,
                [0, 0],
                |_| None,
            )
            .bands
            .map(|v| v as f64)
        };
        let [fast, fast_rush, _] = bands("Fast");
        let [slow, _, slow_charge] = bands("Slow");
        let bonus = crate::unit::musician_move_bonus_in(&["Musician".into()], false, &entry("Musician"));
        let [musician, _, _] = simulation_bands(crate::state::Bands::default(), bonus).unwrap();

        let start = pose(0.0, 0.0, 0.0);
        // Mode, effective inches, end pose, then either (pivot in inches, total inches) or the refusal.
        let cases = [
            (Hold, 0.0, pose(0.0, 0.0, 150.0), Ok(([0.0, 0.0], 0.0))),
            (Hold, 0.0, pose(0.0, 1.0, 0.0), Err(HoldTranslation)),
            (Advance, 6.0, pose(1.5 * 3f64.sqrt(), 4.5, 60.0), Ok(([0.0, 3.0], 6.0))),
            (Advance, 6.0, pose(4.0, 0.0, 0.0), Err(HalfMove)),
            (Advance, musician, pose(-3.5, 0.0, 0.0), Ok(([-3.5, 0.0], 3.5))),
            (Advance, fast, pose(0.0, -4.0, 0.0), Ok(([0.0, -4.0], 4.0))),
            (Advance, slow, pose(0.0, -2.01, 0.0), Err(HalfMove)),
            (Rush, 12.0, pose(2.0, 0.0, 0.0), Err(AheadOnly(Rush))),
            (Rush, fast_rush, pose(-16.0, 0.0, -90.0), Ok(([0.0, 0.0], 16.0))),
            (Charge, 12.0, pose(0.0, -1.0, 0.0), Err(AheadOnly(Charge))),
            (Charge, slow_charge, pose(0.0, 8.0, 90.0), Ok(([0.0, 8.0], 8.0))),
            (Charge, slow_charge, pose(0.0, 8.01, 0.0), Err(BeyondBand)),
        ];
        for (mode, band, to, expected) in cases {
            let result = decompose(start, to, mode, band);
            match expected {
                Ok((pivot, distance)) => {
                    check_path(result.unwrap(), start, to, pivot, to.facing_rad.to_degrees(), distance)
                }
                Err(why) => assert_eq!(result, Err(why), "{mode:?} to {to:?}"),
            }
        }
    }

    #[test]
    fn advance_cannot_pivot_out_and_back() {
        // A diagonal displacement with the original facing needs at least two pivots.
        assert_eq!(decompose(pose(0.0, 0.0, 0.0), pose(1.0, 2.0, 0.0), Advance, 6.0), Err(NotStraight));
    }

    #[test]
    fn a_small_turn_does_not_make_a_leg_out_of_rounding() {
        // A game's numbers: the computer turned 0.2 degrees on the spot and advanced 6". The pose came back from the table a
        // few nanometres off, and that divided by the sine of the turn put the first leg 2 micrometres behind the start.
        let at = |x, z, facing_rad| Pose { centre: [x, 0.0, z], facing_rad };
        let (x, z, turn) = (0.40931323170661926, -0.12588679939508438, -0.003406569);
        let start = at(x, z, 0.0);
        let path = decompose(start, at(0.40879406426727727, 0.026512315641752555, turn), Advance, 6.0).unwrap();
        assert_eq!(path.pivot_m, start.centre);
        assert!((path.distance_in - 6.0).abs() < 1e-5, "{}", path.distance_in);
        // another game, facing the other way and turning to the other side
        let (from, to) = (at(0.4032777008413281, 0.11887767016887622, -3.141592503), at(0.40302278558242094, -0.03352211595035742, -3.139920025));
        assert!(decompose(from, to, Advance, 6.0).is_ok());
        // a first leg the rounding cannot explain is still refused: a millimetre behind the start
        let (s, c) = f64::sin_cos(turn);
        assert_eq!(decompose(start, at(x + 6.0 * IN2M * s, z - 0.001 + 6.0 * IN2M * c, turn), Advance, 6.0), Err(NotStraight));
    }

    #[test]
    fn the_snap_of_a_drop_does_not_turn_a_legal_way_down() {
        // A turn just over the snap's angle slack: the snap puts the rounded leg back and keeps the longer one, past the band.
        let (turn, far) = (0.0045_f64, 6.0 * IN2M);
        let (s, c) = turn.sin_cos();
        let (from, to) = (Pose { centre: [0.0; 3], facing_rad: 0.0 }, Pose { centre: [far * s + 9e-9, 0.0, far * c], facing_rad: turn });
        assert!(snapped_path(from, to, Advance, 6.0.into(), 0.07).is_ok());
    }

    #[test]
    fn both_legs_count_and_the_moving_pivot_is_limited() {
        let start = pose(0.0, 0.0, 0.0);
        // The chord fits 6 inches, the two legs total 7.
        assert_eq!(decompose(start, pose(4.0, 3.0, 90.0), Advance, 6.0), Err(BeyondBand));
        for mode in [Advance, Rush, Charge] {
            assert_eq!(decompose(start, pose(0.0, 1.0, -91.0), mode, 12.0), Err(PivotLimit));
        }
    }

    #[test]
    fn sideways_pivot_keeps_the_same_side_and_shares_the_half_band() {
        let start = pose(0.0, 0.0, 0.0);
        let end = pose(1.0, 2.0, -90.0);
        check_path(decompose(start, end, Advance, 6.0).unwrap(), start, end, [1.0, 0.0], -90.0, 3.0);
        assert_eq!(decompose(start, end, Advance, 5.0), Err(HalfMove));
    }

    #[test]
    fn pivot_uses_the_block_centre_and_crosses_the_yaw_seam() {
        let block = Block {
            centre: [8.0 * IN2M, 0.1, -4.0 * IN2M],
            facing_rad: 135f64.to_radians(),
            frontage: 5,
            start_frontage: 5,
            half_extents: [0.0625, 0.025],
        };
        let start = Pose::from(&block);
        let mut end = pose(7.0, -7.0, -135.0);
        end.centre[1] = 0.1;
        let path = decompose(start, end, Charge, 12.0).unwrap();
        check_path(path, start, end, [9.0, -5.0], 90.0, 3.0 * 2f64.sqrt());
    }

    // AoF: Regiments Advanced Rules v3.6.1 p.16.
    #[test]
    fn immobile_only_holds_and_cumbersome_can_still_advance() {
        let start = pose(0.0, 0.0, 0.0);
        let turn = pose(0.0, 0.0, 180.0);
        let step = pose(0.0, 1.0, 0.0);
        for band in [Band::Immobile, Band::Cumbersome(6.0)] {
            check_path(decompose(start, turn, Hold, band).unwrap(), start, turn, [0.0, 0.0], 180.0, 0.0);
        }
        assert_eq!(decompose(start, step, Hold, Band::Immobile), Err(HoldTranslation));
        for mode in [Advance, Rush, Charge] {
            assert_eq!(decompose(start, start, mode, Band::Immobile), Err(Immobile));
        }
        let path = decompose(start, step, Advance, Band::Cumbersome(6.0)).unwrap();
        check_path(path, start, step, [0.0, 1.0], 0.0, 1.0);
        for mode in [Rush, Charge] {
            assert_eq!(decompose(start, step, mode, Band::Cumbersome(12.0)), Err(Cumbersome));
        }
    }

    #[test]
    fn invalid_inputs_cannot_bypass_limits() {
        let start = pose(0.0, 0.0, 0.0);
        for band in [-1.0, f64::NAN, f64::INFINITY] {
            assert_eq!(decompose(start, start, Advance, band), Err(InvalidInput));
        }
        assert_eq!(decompose(start, pose(f64::NAN, 0.0, 0.0), Hold, 0.0), Err(InvalidInput));
        assert_eq!(decompose(start, pose(0.0, 0.0, f64::INFINITY), Rush, 12.0), Err(InvalidInput));
    }

    #[test]
    fn exact_rush_at_table_precision() {
        // Godot Vector3 stores the world position and yaw as f32.
        let mut start = pose(0.0, 0.0, 90.0);
        let mut end = pose(12.0, 0.0, 180.0);
        start.facing_rad = start.facing_rad as f32 as f64;
        end.facing_rad = end.facing_rad as f32 as f64;
        end.centre[0] = end.centre[0] as f32 as f64;
        assert!(decompose(start, end, Rush, 12.0).is_ok());
    }

    // ---- the block check: AoF: Regiments Advanced Rules v3.6.1 pp.7-8 (RG-06 to RG-10) ----

    const BASE: f64 = 0.025;

    /// Unit "a" (0) as a regiment block of `models` on 25 mm bases, five wide, its frame centre at `(x, z)` inches
    /// facing `deg`, each model in its slot; units 1-3 are 1"-radius discs parked far away (`put` moves one).
    pub(super) fn table(models: usize, x_in: f64, z_in: f64, deg: f64) -> crate::state::State {
        let mut st = crate::sim::tests::four_unit_line();
        let mut list = st.profiles.list.clone();
        (list[0].game_system, list[0].base_w_mm, list[0].base_d_mm) = ("aofr".into(), 25.0, 25.0);
        st.profiles = std::rc::Rc::new(crate::state::Profiles { list, index: Default::default() });
        (st.attached, st.attached_to) = (std::rc::Rc::new(vec![Vec::new(); 4]), std::rc::Rc::new(vec![None; 4]));
        let ranks = models.div_ceil(5) as f64;
        let (s, c) = deg.to_radians().sin_cos();
        let anchor = [x_in * IN2M + s * ranks * BASE / 2.0, 0.0, z_in * IN2M + c * ranks * BASE / 2.0];
        st.regiment = vec![Some(crate::state::RegimentPose { facing_rad: deg.to_radians(), anchor, frontage: 5, start_models: models as u16 }), None, None, None];
        st.positions[0] = vec![[0.0; 3]; models];
        let b = crate::regiment::block(&st, 0).unwrap();
        st.positions[0] = (0..models).map(|i| b.to_world([b.half_extents[0] - BASE * ((i % 5) as f64 + 0.5), b.half_extents[1] - BASE * ((i / 5) as f64 + 0.5)])).collect();
        st.alive[0] = models as i64;
        for v in 1..4 {
            put(&mut st, v, 100.0 + 10.0 * v as f64, 100.0);
        }
        st
    }

    fn put(st: &mut crate::state::State, v: usize, x_in: f64, z_in: f64) {
        st.positions[v] = vec![[x_in * IN2M, 0.0, z_in * IN2M]];
    }

    fn go(st: &crate::state::State, x_in: f64, z_in: f64, deg: f64, mode: super::Mode, band: f64) -> Result<super::BlockMove, String> {
        super::check(st, 0, "A", pose(x_in, z_in, deg), mode, band)
    }

    #[test]
    fn hold_turns_in_place_and_logs_its_degrees_but_may_not_step() {
        let st = table(10, 0.0, 0.0, 0.0);
        let m = go(&st, 0.0, 0.0, 150.0, Hold, 0.0).unwrap();
        assert_eq!(m.lines, vec!["Pivot: A turns 150 degrees (Hold: up to 180)".to_string()]);
        assert!(m.legs.iter().all(Vec::is_empty), "a pivot is walked by nobody");
        assert!(go(&st, 0.0, 1.0, 0.0, Hold, 0.0).unwrap_err().contains("Hold - the block may only turn in place"));
    }

    /// Ahead 3", pivot 60 degrees, ahead 3": every model ends in its slot of the new pose (one rigid frame), with two
    /// straight legs and nothing walked for the turn.
    #[test]
    fn an_advance_moves_ahead_pivots_and_moves_ahead_as_one_frame() {
        let st = table(7, 0.0, 0.0, 0.0);
        let (s, c) = 60f64.to_radians().sin_cos();
        let m = go(&st, 3.0 * s, 3.0 + 3.0 * c, 60.0, Advance, 6.0).unwrap();
        assert!((m.path.distance_in - 6.0).abs() < 1e-9);
        assert_eq!(m.lines, vec!["Pivot: A turns 60 degrees (Advance: up to 90)".to_string()]);
        let mut end = st.clone();
        end.regiment[0] = Some(crate::state::RegimentPose { facing_rad: 60f64.to_radians(), ..end.regiment[0].unwrap() });
        let (from, to) = (crate::regiment::block(&st, 0).unwrap(), Block { centre: m.path.to.centre, facing_rad: m.path.to.facing_rad, ..crate::regiment::block(&st, 0).unwrap() });
        for (p, q) in st.positions[0].iter().zip(&m.placed) {
            let want = to.to_world(from.to_local(*p));
            assert!((want[0] - q[0]).abs() < 1e-12 && (want[2] - q[2]).abs() < 1e-12, "{want:?} {q:?}");
        }
        for legs in &m.legs {
            assert_eq!(legs.len(), 2);
            for [a, b] in legs {
                assert!(((b[0] - a[0]).hypot(b[1] - a[1]) - 3.0 * IN2M).abs() < 1e-9, "each leg 3in");
            }
        }
    }

    /// A joined Hero beside the block (its 2" base is no whole number of 25 mm bases) moves with its host as part of the one
    /// frame and is placed after the host's models.
    #[test]
    fn a_joined_hero_moves_with_the_block() {
        let mut st = table(5, 0.0, 0.0, 0.0);
        put(&mut st, 1, -3.5, 0.0);
        st.attached = std::rc::Rc::new(vec![vec![1], vec![], vec![], vec![]]);
        crate::sim::tests::regiment::own_base(&mut st, &[1], 2.0 * IN2M);
        let m = go(&st, 0.0, 4.0, 0.0, Advance, 6.0).unwrap();
        assert_eq!(m.placed.len(), 6);
        assert!((m.placed[5][0] + 3.5 * IN2M).abs() < 1e-12 && (m.placed[5][2] - 4.0 * IN2M).abs() < 1e-12, "{:?}", m.placed[5]);
    }

    #[test]
    fn the_mode_limits_name_themselves() {
        let st = table(10, 0.0, 0.0, 0.0);
        assert!(go(&st, 4.0, 0.0, 0.0, Advance, 6.0).unwrap_err().contains("sideways or back - up to half the move"));
        assert!(go(&st, 3.0, 0.0, 0.0, Advance, 6.0).is_ok(), "3in sideways is half of 6");
        assert!(go(&st, 2.0, 0.0, 0.0, Rush, 12.0).unwrap_err().contains("Rush moves ahead only"));
        assert!(go(&st, 0.0, 0.0, 120.0, Advance, 6.0).unwrap_err().contains("one pivot of up to 90 degrees"));
        assert!(go(&st, 0.0, 7.0, 0.0, Advance, 6.0).unwrap_err().contains("beyond the Advance move"));
        assert!(super::check(&st, 0, "A", pose(0.0, 1.0, 0.0), Advance, Band::Immobile).unwrap_err().contains("Immobile - may only Hold"));
    }

    /// A turn ignores units while turning, but ends on a legal place: a model of another unit where the turned block
    /// stands refuses it; the same unit clear of the turned block lets it.
    #[test]
    fn a_pivot_may_not_end_on_a_unit() {
        let mut st = table(10, 0.0, 0.0, 0.0);
        // the block is 5 bases (4.9in) wide and 2 deep (1.97in): turned 90, it reaches 2.46in ahead of its centre
        put(&mut st, 2, 0.0, 2.2);
        assert!(go(&st, 0.0, 0.0, 90.0, Advance, 6.0).unwrap_err().contains(&format!("would end on {}", st.profile(1).name)));
        put(&mut st, 2, 2.0, 4.6);
        assert!(go(&st, 0.0, 0.0, 90.0, Advance, 6.0).is_ok());
    }

    /// Never through a unit, Charge too: a model in the way of the legs refuses the move though the end is clear.
    #[test]
    fn a_block_never_moves_through_a_unit() {
        let mut st = table(10, 0.0, 0.0, 0.0);
        // the block is 2 bases deep (-0.98in to 0.98in): a 1in disc at 3in ahead stands 1in clear of start and end
        put(&mut st, 2, 0.0, 3.0);
        for (mode, to) in [(Advance, 6.0), (Charge, 9.0)] {
            assert!(go(&st, 0.0, to, 0.0, mode, 12.0).unwrap_err().contains(&format!("never move through another unit ({})", st.profile(1).name)), "{mode:?}");
        }
        // beside the path: the block's side is 2.46in out, the disc's edge 1.04in past it
        put(&mut st, 2, 4.5, 3.0);
        assert!(go(&st, 0.0, 6.0, 0.0, Advance, 6.0).is_ok());
        // a sideways leg sweeps sideways only: a disc 1.2in ahead of the front edge is not in its way
        put(&mut st, 2, 0.0, BASE / IN2M + 1.0 + 1.2);
        assert!(go(&st, 3.0, 0.0, 0.0, Advance, 6.0).is_ok());
    }

    /// The end keeps 1" from other units unless charging; a charge may end flush, never overlapping.
    #[test]
    fn the_end_keeps_one_inch_unless_charging() {
        let mut st = table(5, 0.0, 0.0, 0.0);
        let front = 6.0 + BASE / 2.0 / IN2M; // the front edge after 6in ahead
        put(&mut st, 2, 0.0, front + 0.5 + 1.0);
        let near = go(&st, 0.0, 6.0, 0.0, Advance, 6.0).unwrap_err();
        assert!(near.contains(&format!("ends 0.50\" from {} - never within 1\" of another unit unless charging", st.profile(1).name)), "{near}");
        assert!(go(&st, 0.0, 6.0, 0.0, Charge, 12.0).is_ok());
        put(&mut st, 2, 0.0, front + 1.0 + 1.0);
        assert!(go(&st, 0.0, 6.0, 0.0, Advance, 6.0).is_ok(), "exactly 1in");
        put(&mut st, 2, 0.0, front + 1.0);
        assert!(go(&st, 0.0, 6.0, 0.0, Charge, 12.0).is_ok(), "a charge ends flush");
        put(&mut st, 2, 0.0, front + 1.0 - 0.05);
        assert!(go(&st, 0.0, 6.0, 0.0, Charge, 12.0).unwrap_err().contains(&format!("would end on {}", st.profile(1).name)));
    }

    /// A drag 0.005in off the ahead line or 0.1 degree past the limit snaps onto the legal pose; 0.02in off does not.
    #[test]
    fn a_dragged_pose_snaps_onto_the_legal_path_within_a_hundredth_inch() {
        let st = table(10, 0.0, 0.0, 0.0);
        let m = go(&st, 0.005, 10.0, 0.0, Rush, 12.0).unwrap();
        assert_eq!(m.path.to.centre[0], 0.0, "snapped onto the ahead line");
        assert!(go(&st, 0.02, 10.0, 0.0, Rush, 12.0).unwrap_err().contains("Rush moves ahead only"));
        let turned = go(&st, 0.0, 0.0, 90.1, Advance, 6.0).unwrap();
        assert_eq!(turned.path.turn_rad, std::f64::consts::FRAC_PI_2);
        assert!(go(&st, 0.0, 0.0, 90.5, Advance, 6.0).is_err());
    }
}
