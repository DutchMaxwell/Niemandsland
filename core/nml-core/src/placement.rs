//! Who a placement before the attack moves (army books v3.6.1: Teleport, Ethereal). A squad takes its joined Heroes along; from
//! `PENDING_EPOCH_JOINED_EXTRA_MOVES`, where the members move by their own rules (GF / AoF Core Rules v3.6.1 p. 2, Hero), only the members
//! that have the rule are placed, each inside the reach of its own, and whoever does not have it stays where he is.
use crate::acts::{rule_on, EPOCH_66_DISTANCE_TRUTH, PENDING_EPOCH_JOINED_EXTRA_MOVES};
use crate::io::{Seams, TracedRoll};
use crate::model_allowance::members;
use crate::mv::step::MoveRules;
use crate::sim::{standing_member, HOLD, REPOSITION, RUSH};
use crate::start_rolls::asks_each;
use crate::state::State;
use crate::terrain::Terrain;
use crate::unit::{teleport_cap_in, UnitStatic};

/// The members of `si`'s unit that place themselves in an activation of `kind`, with their reach in inches; one entry, the member the unit
/// acts by, where it is placed as a whole. Teleport names the moves it belongs to, so a unit that holds has none.
pub(crate) fn bearers(statics: &[UnitStatic], state: &State, si: usize, kind: i64, seams: Seams) -> Vec<(usize, f64)> {
    let each = asks_each(state, si, seams.rules_epoch);
    let own = if each { members(state, si, seams.rules_epoch) } else { standing_member(state, si, seams).into_iter().collect() };
    let named = rule_on(seams.rules_epoch, EPOCH_66_DISTANCE_TRUTH);
    own.into_iter().filter(|&u| !each || !state.positions[u].is_empty()).filter_map(|u| {
        let spec = statics[state.roster.profile[u]].teleport.as_ref()?;
        let held = named && spec.name == "Teleport" && kind == HOLD || each && kind == REPOSITION && !spec.standalone_reposition;
        (!held).then(|| (u, teleport_cap_in(&spec.name, named && kind == RUSH)))
    }).collect()
}

/// The units whose models a placement of those `bearers` moves.
pub(crate) fn moved_with(state: &State, si: usize, bearers: &[(usize, f64)], hero_attach: bool, rules_epoch: u32) -> Vec<usize> {
    if asks_each(state, si, rules_epoch) { return bearers.iter().map(|b| b.0).collect(); }
    std::iter::once(si).chain(state.attached[si].iter().copied().filter(|_| hero_attach)).collect()
}

/// The tag of a member who goes, in the list a recorded act carries for its members (`Action::traced`): what the player named, and from
/// `PENDING_EPOCH_JOINED_EXTRA_MOVES` whoever was set down, so that a replay moves the same ones. Without it everybody goes who may.
pub(crate) const CHOSEN: &str = "placed";
pub(crate) fn chosen(key: &str) -> TracedRoll { TracedRoll { tag: CHOSEN.into(), faces: Vec::new(), plus: 0, unit: Some(key.into()) } }

/// A model stays on the table, whatever moves it (AoF: Regiments Advanced Rules v3.6.1, General Movement; the table's own clamp of a walk).
pub(crate) const OFF_TABLE: &str = "no part of a model may ever leave the table";

/// Why the `movers` of `si`'s unit may not be set down `d` further; `None` = they may. An inch from other units (GF / AoF Core Rules v3.6.1
/// p. 1, General Movement; the unit it has `charged` may be touched), on nobody's base, and the unit together at the end. A regiment's
/// block is asked what a walk of it is asked at its end (`regiment_move::set_down`).
pub(crate) fn barred(state: &State, si: usize, movers: &[usize], d: [f32; 2], charged: Option<usize>, board: Option<&Terrain>, rules_epoch: u32) -> Option<String> {
    if !rule_on(rules_epoch, PENDING_EPOCH_JOINED_EXTRA_MOVES) { return None; }
    let mut end = state.clone();
    for &u in movers { shift(&mut end, u, d, rules_epoch); }
    if let Some(why) = crate::regiment_move::set_down(state, &end, si, charged, board, rules_epoch) { return Some(why); }
    if crate::mv::legal::crowded(state, &end, si, charged, rules_epoch).is_some() { return Some("another unit stands too close there".into()); }
    let bases = |of: &[usize]| -> Vec<([f64; 3], f64)> {
        let radius = |u: usize, m: usize| end.radii[u].get(m).copied().unwrap_or(crate::sim::DEFAULT_BASE_RADIUS_M);
        of.iter().flat_map(|&u| end.positions[u].iter().enumerate().map(move |(m, p)| (*p, radius(u, m)))).collect()
    };
    let placed = bases(movers);
    // the clamp of a walk leaves a base within half a millimetre of the edge
    let half = board.filter(|t| t.is_valid()).map(|t| t.board_in().map(|side| side * t.in2m() / 2.0 + 0.0005));
    if half.is_some_and(|h| placed.iter().any(|(p, r)| p[0].abs() + r > h[0] || p[2].abs() + r > h[1])) { return Some(OFF_TABLE.into()); }
    let stay: Vec<usize> = members(state, si, rules_epoch).into_iter().filter(|u| !movers.contains(u)).collect();
    if stay.is_empty() || !asks_each(state, si, rules_epoch) { return None; }
    let fixed = bases(&stay);
    let together = placed.iter().all(|(a, r)| fixed.iter().all(|(b, s)| (a[0] - b[0]).hypot(a[2] - b[2]) + 1e-6 >= r + s))
        && board.is_none_or(|t| MoveRules { rules_epoch }.unit_coherent_now(&end, t, si, true));
    (!together).then(|| "the unit would not stand together there".into())
}

/// Every model of `u` moves by `d` (world XZ metres), and the front of its block with them.
pub(crate) fn shift(state: &mut State, u: usize, d: [f32; 2], rules_epoch: u32) {
    for p in state.positions[u].iter_mut() { *p = [p[0] + f64::from(d[0]), p[1], p[2] + f64::from(d[1])]; }
    front(state, u, f64::from(d[0]), f64::from(d[1]), rules_epoch);
}

/// AoF: Regiments: the front of `u`'s block moves by `(dx, dz)` metres with its models (`PENDING_EPOCH_AOFR_BLOCK_MOVE`), else
/// the next walk would start where the block stood and take them back.
pub(crate) fn front(state: &mut State, u: usize, dx: f64, dz: f64, rules_epoch: u32) {
    let block = state.regiment.get_mut(u).and_then(Option::as_mut)
        .filter(|_| crate::acts::rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE));
    if let Some(p) = block { (p.anchor[0], p.anchor[2]) = (p.anchor[0] + dx, p.anchor[2] + dz); }
}
