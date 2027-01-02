//! Read-only price of one drag: how much of the common stroke may stand and whose limit cuts it.
use super::{
    check_move_within, standing_member, with_heroes, Check, Drop, Seams, State, Terrain, Walk,
    PLAYER_DROP_SLACK_IN,
};
use crate::gate::INCHES_TO_METERS;
use crate::mv::charge_band::ChargeBand;
use crate::mv::step::{aircraft_bases_at, aircraft_on_board, movers_of, Mover};
use crate::start_rolls::StartInches;
use crate::unit::UnitStatic;

/// How far past the cut the refusal sentence is read (inches), as the truth test asks it.
const BEYOND_IN: f64 = 0.1;
/// Halving floor along the stroke (inches).
const BACK_IN: f64 = 0.01;
/// Float noise of a drag's path (f32 points), inches: far below the player's 0.01" drop slack.
const DRAG_PRICE_NOISE_IN: f64 = 1e-5;

#[derive(Debug, Clone, Default)]
pub struct DragAsk {
    pub mode: i64,
    pub anchor: [f64; 2],
    pub offsets: Vec<[f64; 2]>,
    pub models: Vec<usize>,
    pub path: Vec<[f64; 2]>,
    pub bounding_in: StartInches,
    pub exited: bool,
    /// The table half-extents in metres, the same bounds the release check gets for an Aircraft.
    pub half: Option<[f64; 2]>,
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct DragAnswer {
    pub keep_m: f64,
    pub member: usize,
    pub model: usize,
    pub used_in: f64,
    /// The allowance of the kept beginning for the named model (inches).
    pub band_in: f64,
    /// The allowance of the kept beginning for the named model (inches); the hand's cap.
    pub limit_in: f64,
    /// The allowance the refused probe's sentence names (inches), for the ruler's words only.
    pub reason_limit_in: f64,
    /// The part of `used_in` that is a climb.
    pub climb_in: f64,
    /// The named model's own walk before this drag (inches), and its climb part: `used_in`/`climb_in` include it.
    pub prior_in: f64,
    pub prior_climb_in: f64,
    /// The ask could not be priced (its model set did not fit the chain); the table falls back to its own path.
    pub invalid: bool,
    pub dry: bool,
    pub why: &'static str,
    pub reason: String,
}

fn joined(legs: &[Vec<[f64; 2]>]) -> Vec<[f64; 2]> {
    let tol = PLAYER_DROP_SLACK_IN * INCHES_TO_METERS;
    let mut out: Vec<[f64; 2]> = Vec::new();
    for leg in legs {
        for p in leg {
            if out
                .last()
                .is_none_or(|q| (q[0] - p[0]).hypot(q[1] - p[1]) > tol)
            {
                out.push(*p);
            }
        }
    }
    out
}

fn prefix(path: &[[f64; 2]], max_m: f64) -> Vec<[f64; 2]> {
    if path.len() < 2 || max_m <= 0.0 {
        return Vec::new();
    }
    let mut out = vec![path[0]];
    let mut left = max_m;
    for (a, b) in path.iter().zip(&path[1..]) {
        if left <= 0.0 {
            break;
        }
        let d = (b[0] - a[0]).hypot(b[1] - a[1]);
        if d <= 1e-12 {
            continue;
        }
        let f = (left / d).min(1.0);
        out.push([a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f]);
        left -= d;
    }
    out
}

/// The refusal kind the walk knows; a refusal the walk did not classify is `"other"`.
fn refused_why(walk: &Walk) -> &'static str {
    if walk.why.is_empty() { "other" } else { walk.why }
}

fn bad(si_eff: usize) -> DragAnswer { DragAnswer { member: si_eff, invalid: true, dry: false, why: "other", ..Default::default() } }

// The answer spans the accepted walk, the refused probe, the hand flags and the fallback member; a bundle would only move the argument list.
#[allow(clippy::too_many_arguments)]
fn answer(
    keep_m: f64,
    walk: &Walk,
    named: Option<&Walk>,
    why: &'static str,
    reason: String,
    movers: &[Mover],
    in_hand: &[bool],
    prior: &[(f64, f64)],
    si: usize,
) -> DragAnswer {
    let named_walk = named.unwrap_or(walk);
    let picked = if why == "over budget" || why == "difficult" {
        refused(named_walk, movers)
    } else {
        in_hand_least_left(walk, named_walk, movers, in_hand)
    };
    let (member, model, used_in, band_in, limit_in, reason_limit_in, climb_in, prior_in, prior_climb_in) = picked
        .and_then(|i| {
            let m = *movers.get(i)?;
            // Every number belongs to the kept beginning: the refused probe only gives the reason.
            let band = walk.bands.mover(m);
            let reason_limit = if named_walk.bands.has_limits() { named_walk.bands.mover(m) } else { band };
            let (prior_in, prior_climb_in) = prior.get(i).copied().unwrap_or((0.0, 0.0));
            Some((m.unit, m.model, *walk.used_in.get(i)?, band, band, reason_limit, *walk.climb_in.get(i)?, prior_in, prior_climb_in))
        })
        .unwrap_or((si, 0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0));
    DragAnswer { keep_m, member, model, used_in, band_in, limit_in, reason_limit_in, climb_in, prior_in, prior_climb_in,
        invalid: false, dry: band_in - used_in < 0.01, why, reason }
}

/// Everything that is not a budget or Difficult refusal names the model in the hand with the least left; a walk that
/// stopped on its way keeps the model it stopped at when that model is in the hand.
fn in_hand_least_left(walk: &Walk, named_walk: &Walk, movers: &[Mover], in_hand: &[bool]) -> Option<usize> {
    let stopped = (named_walk.used_in.len() < movers.len()).then_some(named_walk.used_in.len());
    let mut best: Option<(f64, usize)> = None;
    for (i, m) in movers.iter().enumerate() {
        if !in_hand.get(i).copied().unwrap_or(false) {
            continue;
        }
        let Some(&used) = walk.used_in.get(i) else { continue; };
        let left = walk.bands.mover(*m) - used;
        if best.is_none_or(|(least, _)| left < least) {
            best = Some((left, i));
        }
    }
    if let Some(t) = stopped.filter(|&t| in_hand.get(t).copied().unwrap_or(false)) {
        if let Some(&used) = walk.used_in.get(t) {
            let left = walk.bands.mover(movers[t]) - used;
            if best.is_none_or(|(least, _)| left <= least + 1e-9) {
                return Some(t);
            }
        } else if walk.used_in.is_empty() {
            return Some(t);
        }
    }
    best.map(|(_, i)| i).or_else(|| refused(named_walk, movers))
}

/// The chain model a refusal names: the one whose walk stopped first (a truncated walk), else the one furthest past its band.
fn refused(walk: &Walk, movers: &[Mover]) -> Option<usize> {
    if walk.used_in.len() < movers.len() {
        return Some(walk.used_in.len());
    }
    let mut best: Option<(f64, usize)> = None;
    for (i, &u) in walk.used_in.iter().enumerate() {
        if walk.refused_by.is_some_and(|w| movers[i].unit != w) {
            continue;
        }
        let d = u - walk.bands.mover(movers[i]);
        if best.is_none_or(|(bd, _)| d > bd) {
            best = Some((d, i));
        }
    }
    best.map(|(_, i)| i)
}

/// Price the common `path` of a drag of `si`: the longest prefix whose drop `check_move` accepts, and the model whose
/// own limit decides it. `prior` holds the accepted earlier legs per chain model (host models, then attached Heroes);
/// `ask.models` names the dragged chain indices (empty = every model), aligned with `ask.offsets`.
pub fn drag_price(
    statics: &[UnitStatic],
    state: &State,
    si: usize,
    terrain: &Terrain,
    seams: Seams,
    ask: &DragAsk,
    prior: &[Vec<Vec<[f64; 2]>>],
) -> DragAnswer {
    let si_eff = standing_member(state, si, seams).unwrap_or(si);
    let movers = movers_of(state, si_eff);
    let n = movers.len();
    let all = ask.models.is_empty();
    if n == 0 || (all && ask.offsets.len() != n) || (!all && ask.models.len() != ask.offsets.len()) {
        return bad(si_eff);
    }
    let mut offsets: Vec<Option<[f64; 2]>> = vec![None; n];
    for (k, o) in ask.offsets.iter().copied().enumerate() {
        let i = if all { k } else { ask.models[k] };
        let Some(slot) = offsets.get_mut(i) else {
            return bad(si_eff);
        };
        *slot = Some(o);
    }
    let in_hand: Vec<bool> = offsets.iter().map(Option::is_some).collect();
    let mut priors: Vec<Vec<[f64; 2]>> = Vec::with_capacity(n);
    for i in 0..n {
        priors.push(joined(prior.get(i).map_or(&[][..], Vec::as_slice)));
    }
    let whole = with_heroes(state, si, n, seams.rules_epoch);
    let measured = whole.as_ref().unwrap_or(state);
    let full: f64 = ask
        .path
        .windows(2)
        .map(|w| (w[1][0] - w[0][0]).hypot(w[1][1] - w[0][1]))
        .sum();
    let flies: Vec<bool> = movers.iter().map(|m| state.aircraft[si_eff] || state.profile(m.unit).special_rules.iter().any(|r| r == "Flying")).collect();
    let ledges = crate::mv::step::ledges_by_flight(terrain, &flies, seams.rules_epoch);
    // The accepted earlier legs are priced by the same walk as the whole: aircraft, a cliff drop, ladder tiers and
    // Difficult ground all read the same way, so this drag is exactly the whole minus what was spent before.
    let prior_walk: Vec<(f64, f64)> = {
        let mut prior_state = state.clone();
        let mut placed = Vec::with_capacity(n);
        let mut trails = Vec::with_capacity(n);
        for (i, m) in movers.iter().enumerate() {
            let p = state.positions[m.unit][m.model];
            let start = priors[i].first().copied().unwrap_or([p[0], p[2]]);
            if let Some(pos) = prior_state.positions[m.unit].get_mut(m.model) {
                pos[0] = start[0];
                pos[2] = start[1];
            }
            let end = priors[i].last().copied().unwrap_or([p[0], p[2]]);
            placed.push([end[0], p[1], end[1]]);
            trails.push(priors[i].clone());
        }
        let drop = Drop {
            mode: ask.mode,
            placed,
            trails,
            bounding_in: ask.bounding_in.clone(),
            exited: ask.exited,
            ..Default::default()
        };
        let prior_measured = with_heroes(&prior_state, si, n, seams.rules_epoch);
        let prior_moved = prior_measured.as_ref().unwrap_or(&prior_state);
        let mut walk = Walk { ledges: Some(ledges.clone()), passing: true, ..Default::default() };
        let _ = check_move_within(statics, &prior_state, prior_moved, si, seams, terrain, &drop, false, 0.0, &mut walk);
        (0..n).map(|i| (
            walk.used_in.get(i).copied().unwrap_or(0.0),
            walk.climb_in.get(i).copied().unwrap_or(0.0),
        )).collect()
    };
    let eval = |max_m: f64, only: Option<usize>, landing: bool| {
        let stroke = prefix(&ask.path, max_m);
        let mut placed = Vec::with_capacity(n);
        let mut trails = Vec::with_capacity(n);
        for (i, m) in movers.iter().enumerate() {
            let p = state.positions[m.unit][m.model];
            if only.is_some_and(|o| o != i) && ask.mode != crate::sim::CHARGE {
                placed.push(p);
                trails.push(Vec::new());
                continue;
            }
            let mut trail = priors[i].clone();
            let mut end = offsets[i].map_or_else(
                || priors[i].last().copied().unwrap_or([p[0], p[2]]),
                |o| [ask.anchor[0] + o[0], ask.anchor[1] + o[1]],
            );
            if let Some(o) = offsets[i] {
                let moved: Vec<[f64; 2]> = stroke.iter().map(|q| [q[0] + o[0], q[1] + o[1]]).collect();
                if let Some(&last) = moved.last() {
                    if trail.is_empty() {
                        trail.push([p[0], p[2]]);
                    }
                    trail.extend_from_slice(&moved[1..]);
                    end = last;
                }
            }
            placed.push([end[0], p[1], end[1]]);
            trails.push(trail);
        }
        let off_board = state.aircraft[si] && crate::acts::rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
            && ask.half.is_some_and(|half| {
                let bases = aircraft_bases_at(state, &movers, &placed);
                !aircraft_on_board(&bases, half)
            });
        let drop = Drop {
            mode: ask.mode,
            placed,
            trails,
            bounding_in: ask.bounding_in.clone(),
            exited: ask.exited,
            ..Default::default()
        };
        let mut walk = Walk { only, ledges: Some(ledges.clone()), passing: !landing, ..Default::default() };
        let check = check_move_within(
            statics,
            state,
            measured,
            si,
            seams,
            terrain,
            &drop,
            true,
            DRAG_PRICE_NOISE_IN,
            &mut walk,
        );
        match check {
            Check::Refused { reason } => (false, reason, walk),
            Check::Ok { .. } => {
                if off_board { (false, "Aircraft base crosses the table edge".to_string(), walk) }
                else { (true, String::new(), walk) }
            }
        }
    };
    let (ok, _, walk) = eval(full, None, true);
    if ok {
        return answer(full, &walk, None, "", String::new(), &movers, &in_hand, &prior_walk, si_eff);
    }
    let (ok0, reason0, walk0) = eval(0.0, None, false);
    if !ok0 {
        return answer(0.0, &walk0, None, refused_why(&walk0), reason0, &movers, &in_hand, &prior_walk, si_eff);
    }
    let rem = |band: &ChargeBand| {
        let left = movers.iter().enumerate().map(|(i, m)| band.mover(*m) - walk0.used_in.get(i).copied().unwrap_or(0.0)).fold(f64::INFINITY, f64::min);
        left.max(0.0) * INCHES_TO_METERS
    };
    let mut ends = vec![rem(&walk0.bands), rem(&walk0.plain)];
    let mut along = 0.0;
    for w in ask.path.windows(2) {
        along += (w[1][0] - w[0][0]).hypot(w[1][1] - w[0][1]);
        ends.push(along.min(full));
    }
    let step = BACK_IN * INCHES_TO_METERS;
    ends.retain(|&x| x > 0.0 && x <= full);
    ends.sort_by(|a, b| b.total_cmp(a));
    ends.dedup();
    let mut above = full;
    let mut found = None;
    for &x in &ends {
        let (ok, _, walk) = eval(x, None, true);
        if ok {
            found = Some((x, walk, above));
            break;
        }
        above = x;
    }
    let (mut lo, upper, mut good) = if let Some((x, walk, upper)) = found {
        (x, upper, walk)
    } else {
        let (ok, reason, walk) = eval(0.0, None, true);
        if !ok {
            return answer(0.0, &walk, None, refused_why(&walk), reason, &movers, &in_hand, &prior_walk, si_eff);
        }
        (0.0, above, walk)
    };
    let mut hi = upper;
    while hi - lo > step {
        let mid = (lo + hi) / 2.0;
        let (ok, _, walk) = eval(mid, None, true);
        if ok {
            lo = mid;
            good = walk;
        } else {
            hi = mid;
        }
    }
    let beyond = (lo + BEYOND_IN * INCHES_TO_METERS).min(full);
    let (_, reason, walk_beyond) = eval(beyond, None, true);
    answer(lo, &good, Some(&walk_beyond), refused_why(&walk_beyond), reason, &movers, &in_hand, &prior_walk, si_eff)
}
