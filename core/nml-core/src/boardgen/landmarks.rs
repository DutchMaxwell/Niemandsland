//! Stage 4: landmarks. A few multi-cell pieces on the finished heightfield, always placed as mirrored pairs (a half turn
//! under `Point180`, one per half and of the same size under `BalancedFree`) so neither side gets the better one. Data
//! only: [`LandmarkKind::terrain_class`] names the terrain class the core already has for the piece, and this stage never
//! changes a level, a ladder or a cost. `TankCluster` and `Crane` (the base cell; the arm is visual only) are solid
//! ground-level pieces, `Sump` is a flat Dangerous pool (it stays level 0, nothing is sunk below the table) and
//! `PumpHouse` marks an ordinary raised block (walkable roof, the rules see no change). A town's market square gets its own
//! piece first ([`Square`]): the fixed centre fountain at generator version 1, a seeded pick off the middle from version 2.
use serde::{Deserialize, Serialize};
use crate::rng::GodotRng;
use crate::terrain::{CONTAINER, DANGEROUS, NONE};
use super::connect::{component_count, Connector};
use super::levels::{shuffle, Cell, LotKind};
use super::{Budgets, Symmetry, DEPLOY_DEPTH_CELLS, GRID};

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub enum LandmarkKind { TankCluster, PumpHouse, Sump, Crane, Monument }

/// What a theme's market square holds (generator version 1: `Centre`; version 2 on: `Pick`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Square {
    /// No square piece (Deepworks).
    None,
    /// The fountain, one self-mirrored 2 x 2 `TankCluster` on the four middle cells.
    Centre,
    /// One of fountain (`TankCluster` 2 x 2), statue plinth (`Crane` 1 x 1), collapsed monument (`Monument` 2 x 2) or none, a
    /// quarter each, as a half-turn pair off the four middle cells, which stay free (objectives often sit at the centre).
    Pick,
}

/// Seed-stream salt of the square pick, so the landmark pairs draw as they did before the pick existed.
const SQUARE_SALT: i64 = 0x5351_5541_5245;
/// The picks of [`Square::Pick`]: a kind and its footprint (w, h); `None` = an empty square.
const SQUARE_PICKS: [Option<(LandmarkKind, usize, usize)>; 4] = [Some((LandmarkKind::TankCluster, 2, 2)), Some((LandmarkKind::Crane, 1, 1)), Some((LandmarkKind::Monument, 2, 2)), None];

/// `x`, `z`, `w`, `h`: the footprint in cells. `turn`: quarter turns, read only by a crane's (visual) arm.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct Landmark { pub kind: LandmarkKind, pub x: usize, pub z: usize, pub w: usize, pub h: usize, pub turn: u8 }

impl LandmarkKind {
    /// The existing core terrain class of the footprint (terrain.rs): a solid sight blocker nobody may stop in (a tank
    /// cluster, a crane base; the core knows only the 2.5 in container, a solid of real height is not a class yet), the
    /// Dangerous class, or none.
    /// A collapsed monument is a solid piece like the fountain it may replace.
    pub fn terrain_class(self) -> i32 { match self { Self::TankCluster | Self::Crane | Self::Monument => CONTAINER, Self::Sump => DANGEROUS, Self::PumpHouse => NONE } }
    pub fn is_solid(self) -> bool { matches!(self, Self::TankCluster | Self::Crane | Self::Monument) }
    /// Footprint sizes (w, h) in cells; a pump house also fits a narrow strip of a raised block.
    fn shapes(self, small_pools: bool) -> &'static [(usize, usize)] {
        match self {
            Self::Sump if small_pools => &[(2, 2), (3, 2), (2, 3), (2, 1), (1, 2)], Self::Crane => &[(1, 1)], Self::PumpHouse => &[(2, 2), (3, 2), (2, 3), (2, 1), (1, 2)], _ => &[(2, 2), (3, 2), (2, 3)] }
    }
}

impl Landmark {
    /// Cell indices (`z * 16 + x`) of the footprint.
    pub fn cells(&self) -> impl Iterator<Item = usize> + '_ { (0..self.h).flat_map(move |dz| (0..self.w).map(move |dx| (self.z + dz) * GRID + self.x + dx)) }
}

/// The cells no walker may enter: every footprint of a solid kind.
pub fn solid_mask(landmarks: &[Landmark]) -> Vec<bool> {
    let mut solid = vec![false; GRID * GRID];
    for l in landmarks.iter().filter(|l| l.kind.is_solid()) { l.cells().for_each(|i| solid[i] = true); }
    solid
}

/// The cells no walker may enter: every solid landmark and every intact (roofed) house.
pub fn solid_cells(cells: &[Cell], landmarks: &[Landmark]) -> Vec<bool> {
    let mut solid = solid_mask(landmarks);
    for (i, c) in cells.iter().enumerate() { solid[i] |= matches!(c.lot_kind, LotKind::Roofed | LotKind::Tower); }
    solid
}

/// One or two mirrored pairs of different kinds (fewer if nothing fits, so the board misses its budget and is retried).
/// Pieces stay out of the deployment bands, off ladder feet and a cell apart; a solid piece never cuts the walkable board.
pub fn place(seed: i64, sym: Symmetry, cells: &mut [Cell], conns: &[Connector], b: &Budgets) -> Vec<Landmark> {
    let mut rng = GodotRng::new(seed);
    let mut kinds = b.landmark_kinds.to_vec();
    shuffle(&mut kinds, &mut rng);
    let (lo, hi) = b.landmark_pairs;
    let (pairs, mut out, mut taken) = (lo + rng.randi_range(0, (hi - lo) as i64) as usize, Vec::<Landmark>::new(), vec![false; cells.len()]);
    match b.square {
        Square::None => {}
        Square::Centre => {
            // The fountain: one self-mirrored 2 x 2 solid piece on the market square at the board centre (a half turn maps it onto itself).
            let c = Landmark { kind: LandmarkKind::TankCluster, x: GRID / 2 - 1, z: GRID / 2 - 1, w: 2, h: 2, turn: 0 };
            claim(&c, cells, &mut taken);
            out.push(c);
        }
        Square::Pick => square_pair(seed, cells, conns, b, &mut taken, &mut out),
    }
    let square = out.len();
    for kind in kinds {
        if out.len() >= 2 * pairs + square { break; }
        let (firsts, seconds) = (rects(kind, true, b.small_pools, &mut rng), rects(kind, false, b.small_pools, &mut rng));
        'pair: for (x, z, w, h) in firsts {
            let a = Landmark { kind, x, z, w, h, turn: rng.randi_range(0, 3) as u8 };
            if !fits(&a, cells, &taken, conns) { continue; }
            let twins: Vec<Landmark> = if sym == Symmetry::Point180 { vec![Landmark { x: GRID - x - w, z: GRID - z - h, turn: (a.turn + 2) % 4, ..a }] }
                else { seconds.iter().filter(|s| s.2 * s.3 == w * h).map(|&(x, z, w, h)| Landmark { x, z, w, h, turn: rng.randi_range(0, 3) as u8, ..a }).collect() };
            for b in twins {
                let apart = b.cells().all(|i| !a.cells().any(|j| i == j));
                let all: Vec<Landmark> = out.iter().copied().chain([a, b]).collect();
                if apart && fits(&b, cells, &taken, conns) && component_count(cells, conns, &solid_cells(cells, &all)) == 1 {
                    for l in [a, b] { claim(&l, cells, &mut taken); }
                    out.extend([a, b]);
                    break 'pair;
                }
            }
        }
    }
    out
}

/// Whether all of `l` lies on the market square of budget `b` (x, z about the board centre).
pub fn on_square(l: &Landmark, b: &Budgets) -> bool {
    let (hw, hd) = (b.plaza.0 / 2, b.plaza.1 / 2);
    b.plaza.0 > 0 && l.x + hw >= GRID / 2 && l.x + l.w <= GRID / 2 + hw && l.z + hd >= GRID / 2 && l.z + l.h <= GRID / 2 + hd
}

/// [`Square::Pick`]: the seed's pick as a half-turn pair on the square's rows north of the four middle cells (and their
/// twins south of them); the first spot whose pair fits, on level-0 ground off every ladder foot with the board still one
/// walkable area, is taken. No spot that fits (or the pick "none") leaves the square empty.
fn square_pair(seed: i64, cells: &mut [Cell], conns: &[Connector], b: &Budgets, taken: &mut [bool], out: &mut Vec<Landmark>) {
    let mut rng = GodotRng::new(seed ^ SQUARE_SALT);
    let Some((kind, w, h)) = SQUARE_PICKS[rng.randi_range(0, 3) as usize] else { return };
    let (x0, z0) = (GRID / 2 - b.plaza.0 / 2, GRID / 2 - b.plaza.1 / 2);
    let mut spots: Vec<(usize, usize)> = (z0..=GRID / 2 - 1 - h).flat_map(|z| (x0..=x0 + b.plaza.0 - w).map(move |x| (x, z))).collect();
    shuffle(&mut spots, &mut rng);
    for (x, z) in spots {
        let a = Landmark { kind, x, z, w, h, turn: rng.randi_range(0, 3) as u8 };
        let t = Landmark { x: GRID - x - w, z: GRID - z - h, turn: (a.turn + 2) % 4, ..a };
        let free = |l: &Landmark| l.cells().all(|i| !taken[i] && cells[i].level == 0 && !conns.iter().any(|k| usize::from(k.low) == i || usize::from(k.high) == i));
        let all: Vec<Landmark> = out.iter().copied().chain([a, t]).collect();
        if free(&a) && free(&t) && component_count(cells, conns, &solid_cells(cells, &all)) == 1 {
            for l in [a, t] { claim(&l, cells, taken); }
            out.extend([a, t]);
            return;
        }
    }
}

/// Every footprint of `kind` inside one half of the board and outside the deployment bands, shuffled.
fn rects(kind: LandmarkKind, top: bool, small_pools: bool, rng: &mut GodotRng) -> Vec<(usize, usize, usize, usize)> {
    let mut v: Vec<_> = kind.shapes(small_pools).iter().flat_map(|&(w, h)| (DEPLOY_DEPTH_CELLS..=GRID - DEPLOY_DEPTH_CELLS - h)
        .filter(move |&z| (z + h <= GRID / 2) == top).flat_map(move |z| (0..=GRID - w).map(move |x| (x, z, w, h)))).collect();
    shuffle(&mut v, rng);
    v
}

/// Free of earlier pieces, outside the bands, off ladder feet, and the right ground: a pump house needs one raised level
/// (1 or 2) under all of it, every other kind needs open level-0 ground that is no street and no hazard.
fn fits(l: &Landmark, cells: &[Cell], taken: &[bool], conns: &[Connector]) -> bool {
    let level = cells[l.z * GRID + l.x].level;
    l.cells().all(|i| { let c = &cells[i]; !taken[i] && c.deploy == 0 && !conns.iter().any(|k| usize::from(k.low) == i || usize::from(k.high) == i)
        && if l.kind == LandmarkKind::PumpHouse { (1..=2).contains(&level) && c.level == level } else { c.level == 0 && !c.street && c.lot_kind != LotKind::Hazard && (c.lot_kind != LotKind::Rough || l.kind == LandmarkKind::Sump) && !matches!(c.lot_kind, LotKind::Wall | LotKind::Roofed | LotKind::Tower) } })
}

/// Keep later pieces a cell away; a sump turns its ground into hazard ground.
fn claim(l: &Landmark, cells: &mut [Cell], taken: &mut [bool]) {
    for i in l.cells() {
        if l.kind == LandmarkKind::Sump { cells[i].lot_kind = LotKind::Hazard; }
        let (x, z) = (i % GRID, i / GRID);
        for j in (z.saturating_sub(1)..=(z + 1).min(GRID - 1)).flat_map(|zz| (x.saturating_sub(1)..=(x + 1).min(GRID - 1)).map(move |xx| zz * GRID + xx)) { taken[j] = true; }
    }
}
