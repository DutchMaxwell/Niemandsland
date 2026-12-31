//! The charge CLOSE-IN and the book pile-in: where each model of a charging unit (or of the charged unit piling in) ends,
//! per model, on the ground and routes of `mv::close_route`, from `EPOCH_113_CHARGE_CLOSE_IN` (`mv::step`). The table
//! asks the same code through its doors (`table_charge_close_in` / `table_pile_in`), so both sides land a charge alike.
//!
//! GF / AoF 3.6 (Charge Moves): every charging model moves up to its charge distance to get into base contact with a
//! model of the target, or as close as possible, keeping unit coherency; then every target model not in base contact
//! moves up to 3" into base contact with a charging model, or as close as possible, keeping coherency. No model moves
//! through another base or a wall, or ends on one.
//!
//! The landing (`Move::execute`) moves the unit as a formation and the snap closes ONE residual; the rest of the unit
//! stood where the formation dropped it, often 2-12" short. This step re-places each model that is not yet in base
//! contact from its ORIGIN within its allowance, one model at a time, nearest first; a model in contact stays, every other
//! one is lifted (it holds no spot until it is placed again):
//!
//! * CANDIDATES: points on rings around every enemy model at edge gap 0 (base contact), then 0.25", 0.5", ... up to the
//!   model's current gap, `ANGLES` points per ring starting at the bearing toward the mover. The smallest gap level with a
//!   legal reachable point wins; on that level the shortest route.
//! * LEGAL: on the board, no overlap with any base, no wall or house within the base radius, not on a house, not into
//!   Dangerous ground or a container, and not into Difficult ground unless the unit's move is already capped at 6"
//!   or the way is there no longer than the inches rolled at its start.
//!   From `EPOCH_199_MARK_GRANTS` its whole base stays out of such ground, all the way, and out of a ruin when its whole way
//!   is over 6"; both open with the unit's one test for this charge (`Toll`, `MoveRules::close_charge`). Without a way into
//!   contact it ends as close as it can, at worst where it landed.
//! * ROUTE: from the model's ORIGIN (a charger: where it stood before the charge; a defender: where it stands), the shortest
//!   path over a visibility graph of waypoints round wall ends and bases (`Router`); its length must fit the allowance. It
//!   crosses no wall, no enemy model and no other unit unless the mover's rules say so (`Passage`); the unit's own models block
//!   only the end spot (they move too, one at a time).
//! * COHERENCY: a move may not split the unit or spread it past its chain; a unit already split may not split further.
//!
//! Three passes: two that only take base contact (a model blocked by a friend that moved later gets a second try), then one
//! that takes the closest spot for the models left, so a model that cannot touch never parks where another could.
//! All arithmetic is f64 inches; positions are written back as f32 world metres. Deterministic: fixed candidate order,
//! index tie-breaks.

use super::close_route::{dist, inch, split_count, spread_ok, Disc, Ground, Router, Seg, Toll, OVERLAP_TOL_IN};
use crate::state::State;
use crate::terrain::Terrain;
use crate::IN2M;

/// Points per ring.
pub const ANGLES: usize = 48;
/// Ring spacing above base contact, inches.
pub const GAP_STEP_IN: f64 = 0.25;
/// A contact candidate sits this far outside exact contact (inches): the contact test reads <= 0.05".
pub const CONTACT_SLACK_IN: f64 = 0.01;
/// A model counts as in base contact within this edge gap (inches) - `sim::BASE_CONTACT_EPSILON_IN`.
pub const CONTACT_IN: f64 = crate::sim::BASE_CONTACT_EPSILON_IN;
/// The move cap of Difficult ground (inches).
pub const DIFFICULT_CAP_IN: f64 = 6.0;
/// How far past its landing gap a lifted model whose landing spot was taken looks for a free spot (inches).
pub const LIFT_EXTRA_IN: f64 = 3.0;
/// The passes: contact only twice, then as close as possible three times (a model that moved up lets the one behind it
/// follow, and that one lets it move again, without splitting the unit).
const PASSES: [bool; 5] = [true, true, false, false, false];

/// What a mover's way may cross. It never ENDS on a wall, a house or a base.
#[derive(Clone, Copy, Debug, Default)]
pub struct Passage {
    /// Flying: walls and terrain do not stop the route.
    pub flying: bool,
    /// Flying or Traversal: other units do not stop it either.
    pub units: bool,
    /// So many inches from its start may lead through Difficult ground: all where the mover ignores it or the unit's move is already held
    /// to its cap, else those he rolled at the start of the activation.
    pub difficult_in: f64,
}

/// What one close-in call moves and against what.
pub struct CloseIn<'a> {
    pub t: &'a Terrain,
    /// The moving unit's models `(unit, model)`, in mover order.
    pub movers: Vec<(usize, usize)>,
    /// The enemy models they close on.
    pub foes: Vec<(usize, usize)>,
    /// Where each mover's move is measured from, WORLD metres (mover order): the charger's position before the charge (its
    /// whole move is re-planned from there), the defender's position before the pile-in.
    pub origin: Vec<[f64; 3]>,
    /// Each mover's allowance from its origin, inches (mover order): the charge band, or 3" for the pile-in.
    pub budget: Vec<f64>,
    /// The unit's coherency chain, inches.
    pub chain_in: f64,
    /// What each mover's way crosses (mover order).
    pub ways: Vec<Passage>,
    /// The ground is read with the whole base (`Ground::whole_base`).
    pub whole_base: bool,
    /// The Dangerous test the unit takes on this move (`Ground::toll`).
    pub toll: Toll,
}

impl CloseIn<'_> {
    /// Moves the models; returns how many moved.
    pub fn run(self, state: &mut State) -> usize {
        let n = self.movers.len();
        if n == 0 || self.ways.len() != n || self.foes.is_empty() || !self.t.is_valid() { return 0; }
        let segs = |w: &[[[f32; 2]; 2]]| -> Vec<Seg> { w.iter().map(|s| s.map(|q| [q[0] as f64 / IN2M, q[1] as f64 / IN2M])).collect() };
        let houses = segs(&self.t.solid_walls_world_m());
        // A flier's route crosses walls; no model ENDS on one.
        let rest_walls = [segs(self.t.walls_world_m()), houses.clone()].concat();
        let half = self.t.board_in().map(|b| b * 0.5);
        let disc = |m: &(usize, usize)| Disc { c: inch(state.positions[m.0][m.1]), r: state.radii[m.0].get(m.1).copied().unwrap_or(0.016) / IN2M };
        let foes: Vec<Disc> = self.foes.iter().map(disc).collect();
        let radii: Vec<f64> = self.movers.iter().map(|m| disc(m).r).collect();
        let mut pos: Vec<[f64; 2]> = self.movers.iter().map(|m| disc(m).c).collect();
        let origin: Vec<[f64; 2]> = (0..n).map(|i| self.origin.get(i).map_or(pos[i], |o| inch(*o))).collect();
        // Every base of a THIRD unit (the movers and the foes are kept apart).
        let others: Vec<Disc> = (0..state.units()).filter(|&u| !state.dormant[u])
            .flat_map(|u| (0..state.positions[u].len()).map(move |k| (u, k)))
            .filter(|m| !self.movers.contains(m) && !self.foes.contains(m)).map(|m| disc(&m)).collect();
        let route_discs: Vec<Disc> = others.iter().chain(&foes).copied().collect();
        let gap_of = |p: [f64; 2], r: f64| foes.iter().map(|f| dist(p, f.c) - f.r - r).fold(f64::INFINITY, f64::min);
        let landing_gap: Vec<f64> = (0..n).map(|i| gap_of(pos[i], radii[i])).collect();
        let mut order: Vec<usize> = (0..n).collect();
        order.sort_by(|&a, &b| landing_gap[a].total_cmp(&landing_gap[b]).then(a.cmp(&b)));
        let ground = |w: &Passage| Ground { t: self.t, flying: w.flying, difficult_in: w.difficult_in, whole_base: self.whole_base, toll: self.toll, wide_in: 0.0 };
        let grounds: Vec<Ground> = self.ways.iter().map(ground).collect();
        let (landing, mut routers) = (pos.clone(), (0..n).map(|_| [None, None]).collect::<Vec<[Option<Router>; 2]>>());
        // A model already in base contact stays; every other one is LIFTED: it blocks no spot until it is placed again (a
        // model 0.5" off the ring must not hold the ring against the friend behind it).
        // In contact = touching, not inside: a model the landing or the snap left overlapping a foe is lifted and re-placed.
        let touching = |g: f64| (-OVERLAP_TOL_IN..=CONTACT_IN).contains(&g);
        // `whole_base`: nor does it stay where it came to touch on a wall or in a house (a flier's way crosses both).
        let barred = |i: usize| self.whole_base && dist(pos[i], origin[i]) > 1e-9 && {
            let p = state.positions[self.movers[i].0][self.movers[i].1];
            super::legal::rest_barred(self.t, p, radii[i])
        };
        let mut placed: Vec<bool> = (0..n).map(|i| touching(landing_gap[i]) && !barred(i)).collect();
        // Contacts first (twice: a model placed earlier may open a route), then the closest spot for the rest (a placed model
        // off the ring may move up again), so a model that cannot touch never parks where another could have touched.
        for contact_only in PASSES {
            for &i in &order {
                let now = gap_of(pos[i], radii[i]);
                if placed[i] && (contact_only || touching(now)) { continue; }
                let way = self.ways[i];
                let at = Spot { g: &grounds[i], pos: &pos, placed: &placed, radii: &radii, foes: &foes, others: &others,
                    route_discs: if way.units { &[] } else { &route_discs }, walls: if way.flying { &[] } else { &rest_walls },
                    rest_walls: &rest_walls, houses: &houses, half };
                match (self.budget[i] > 0.01).then(|| self.best_spot(&at, i, origin[i], &mut routers[i], now, contact_only)).flatten() {
                    Some(c) => (pos[i], placed[i]) = (c, true),
                    None => placed[i] |= !contact_only, // a closest pass: it stays where it stands
                }
            }
        }
        let moved: Vec<usize> = (0..n).filter(|&i| dist(pos[i], landing[i]) > 1e-9).collect();
        for &i in &moved {
            let (u, k) = self.movers[i];
            // f32 world metres, the precision every other mover writes.
            state.positions[u][k] = [(pos[i][0] * IN2M) as f32 as f64, state.positions[u][k][1], (pos[i][1] * IN2M) as f32 as f64];
        }
        moved.len()
    }

    /// The closest legal spot model `i` can reach from its origin `p`: the smallest ring level that has one, the shortest route
    /// on it. `cur` = its landing gap: a contact-only pass takes level 0 alone; the last pass takes any level closer than the
    /// landing, then the landing spot itself while it is free, then up to `LIFT_EXTRA_IN` past it (a placed friend took it).
    fn best_spot(&self, at: &Spot, i: usize, p: [f64; 2], router: &mut [Option<Router>; 2], cur: f64, contact_only: bool) -> Option<[f64; 2]> {
        let (r, budget, pos) = (at.radii[i], self.budget[i], at.pos);
        // Blockers of the end spot: every third-unit base, every PLACED model of the unit, the foes.
        let mut blockers: Vec<Disc> = at.others.to_vec();
        blockers.extend((0..pos.len()).filter(|&j| j != i && at.placed[j]).map(|j| Disc { c: pos[j], r: at.radii[j] }));
        blockers.extend_from_slice(at.foes);
        let coherent_before = split_count(pos, at.radii);
        let step = std::f64::consts::TAU / ANGLES as f64;
        for level in 0.. {
            let d = level as f64 * GAP_STEP_IN;
            if contact_only && level > 0 { return None; }
            if !contact_only && d >= cur - CONTACT_IN {
                if !blockers.iter().any(|o| dist(pos[i], o.c) - o.r - r < -OVERLAP_TOL_IN) { return Some(pos[i]); }
                if d > cur + LIFT_EXTRA_IN { return None; }
            }
            let rr = |f: &Disc| f.r + r + if level == 0 { CONTACT_SLACK_IN } else { d };
            // Per foe, 0, +s, -s, +2s, -2s, ... from its bearing toward the mover; sorted by the straight distance (stable).
            let mut cands: Vec<([f64; 2], f64)> = at.foes.iter().filter(|f| dist(p, f.c) - rr(f) <= budget).flat_map(|f| {
                let base = (p[1] - f.c[1]).atan2(p[0] - f.c[0]);
                (0..ANGLES).map(move |k| {
                    let a = base + if k % 2 == 1 { step * k.div_ceil(2) as f64 } else { -step * (k / 2) as f64 };
                    [f.c[0] + rr(f) * a.cos(), f.c[1] + rr(f) * a.sin()]
                })
            }).map(|c| (c, dist(p, c))).filter(|c| c.1 <= budget).collect();
            cands.sort_by(|a, b| a.1.total_cmp(&b.1));
            let mut best: Option<([f64; 2], f64)> = None;
            for (c, straight) in cands {
                if best.is_some_and(|b| straight >= b.1) { break; }
                // The route crosses no enemy, no other unit and no wall; the unit's own models move too (one at a time, out of
                // each other's way), so they block the END spot only.
                let Some(len) = g_route(at, router, p, c, r, budget, &blockers) else { continue };
                let mut trial = pos.to_vec();
                trial[i] = c;
                if best.is_none_or(|b| len < b.1) && split_count(&trial, at.radii) <= coherent_before.max(1)
                    && (coherent_before > 1 || spread_ok(self.chain_in, &trial, at.radii, pos)) {
                    best = Some((c, len));
                }
            }
            if let Some(b) = best { return Some(b.0); }
        }
        None
    }
}

/// The spot legality first (cheap), then the route (`Ground::route_len`).
fn g_route(at: &Spot, router: &mut [Option<Router>; 2], p: [f64; 2], c: [f64; 2], r: f64, budget: f64, blockers: &[Disc]) -> Option<f64> {
    if !at.g.spot_legal(c, r, blockers, at.rest_walls, at.houses, at.half) { return None; }
    at.g.route_len(router, p, c, r, budget, at.route_discs, at.walls, at.half)
}

/// The board as one model's search sees it: the ground, the unit's current spots and which are placed, the foes, the third
/// units, the route's discs, the walls and houses, half the table.
struct Spot<'a> {
    g: &'a Ground<'a>,
    pos: &'a [[f64; 2]],
    placed: &'a [bool],
    radii: &'a [f64],
    foes: &'a [Disc],
    others: &'a [Disc],
    route_discs: &'a [Disc],
    walls: &'a [Seg],
    rest_walls: &'a [Seg],
    houses: &'a [Seg],
    half: [f64; 2],
}

/// The table's door to the charge close-in (`NmlCore.charge_close_in`): `charger` is re-placed on a copy of `state` from
/// `origins` (WORLD metres, the charger's models then its joined heroes', where they stood before the charge) within `band`
/// each, joined heroes moving with it. `None` when the origins do not line up with the models. Returns the models moved and
/// the copy.
#[allow(clippy::too_many_arguments)]
pub fn table_charge_close_in(state: &State, t: &Terrain, charger: usize, target: usize, origins: &[[f64; 3]],
    band: impl Into<super::charge_band::ChargeBand>, toll: Toll, rules_epoch: u32) -> Option<(usize, State)> {
    let band = band.into();
    if band.models.is_empty() && crate::model_allowance::individual(state, charger, rules_epoch) { return None; }
    let budget = band.each(state, charger);
    if origins.len() != budget.len() { return None; }
    let mut out = state.clone();
    let n = super::step::MoveRules { rules_epoch }.charge_close_in_from(&mut out, t, charger, target, origins.to_vec(),
        budget, &band, true, toll);
    Some((n, out))
}

/// The table's door to the pile-in (`NmlCore.pile_in`): `defender` piles in on a copy of `state` against `charger`, joined
/// heroes on both sides, at `rules_epoch` (the book pile-in from `EPOCH_113_CHARGE_CLOSE_IN`). Returns the models moved
/// and the copy.
pub fn table_pile_in(state: &State, t: &Terrain, defender: usize, charger: usize, rules_epoch: u32) -> (usize, State) {
    let mut out = state.clone();
    let n = super::step::MoveRules { rules_epoch }.pile_in_state(&mut out, t, charger, defender, true);
    (n, out)
}
