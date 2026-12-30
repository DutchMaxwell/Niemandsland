//! Read-only price of one drag: how much of the common stroke may stand and whose limit cuts it.
use super::{
    check_move_within, standing_member, with_heroes, Check, Drop, Seams, State, Terrain, Walk,
    PLAYER_DROP_SLACK_IN,
};
use crate::gate::INCHES_TO_METERS;
use crate::mv::step::{movers_of, Mover};
use crate::start_rolls::StartInches;
use crate::unit::UnitStatic;

/// Bisection steps after the full and zero checks: full / 2^17 (well under 0.001") with one last check at the cut.
const CUT_STEPS: usize = 17;
/// How far past the cut the refusal sentence is read (inches), as the truth test asks it.
const BEYOND_IN: f64 = 0.1;

#[derive(Debug, Clone, Default)]
pub struct DragAsk {
    pub mode: i64,
    pub anchor: [f64; 2],
    pub offsets: Vec<[f64; 2]>,
    pub models: Vec<usize>,
    pub path: Vec<[f64; 2]>,
    pub bounding_in: StartInches,
    pub exited: bool,
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct DragAnswer {
    pub keep_m: f64,
    pub member: usize,
    pub model: usize,
    pub used_in: f64,
    pub band_in: f64,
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

fn bad(si_eff: usize) -> DragAnswer { DragAnswer { member: si_eff, dry: true, why: "other", ..Default::default() } }

fn answer(
    keep_m: f64,
    walk: &Walk,
    why: &'static str,
    reason: String,
    movers: &[Mover],
    si: usize,
) -> DragAnswer {
    let mut best: Option<(f64, usize, usize, f64, f64)> = None;
    for (m, &u) in movers.iter().zip(&walk.used_in) {
        let b = walk.bands.mover(*m);
        let d = u - b;
        if best.is_none_or(|(bd, ..)| d > bd) {
            best = Some((d, m.unit, m.model, u, b));
        }
    }
    let (member, model, used_in, band_in) = match best {
        Some((_, member, model, used_in, band_in)) => (member, model, used_in, band_in),
        None => (si, 0, 0.0, 0.0),
    };
    DragAnswer {
        keep_m,
        member,
        model,
        used_in,
        band_in,
        dry: !why.is_empty() || used_in >= band_in - 0.05,
        why,
        reason,
    }
}

/// The chain model the full refusal names: the one whose walk stopped first, else the one furthest past its band.
fn refused(walk: &Walk, movers: &[Mover]) -> Option<usize> {
    if walk.used_in.len() < movers.len() {
        return Some(walk.used_in.len());
    }
    (0..movers.len()).max_by(|&a, &b| (walk.used_in[a] - walk.bands.mover(movers[a])).total_cmp(&(walk.used_in[b] - walk.bands.mover(movers[b]))))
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
    let eval = |max_m: f64, only: Option<usize>| {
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
        let drop = Drop {
            mode: ask.mode,
            placed,
            trails,
            bounding_in: ask.bounding_in.clone(),
            exited: ask.exited,
            ..Default::default()
        };
        let mut walk = Walk { only, ledges: Some(ledges.clone()), ..Default::default() };
        let check = check_move_within(
            statics,
            state,
            measured,
            si,
            seams,
            terrain,
            &drop,
            true,
            PLAYER_DROP_SLACK_IN,
            &mut walk,
        );
        match check {
            Check::Refused { reason } => (false, reason, walk),
            Check::Ok { .. } => (true, String::new(), walk),
        }
    };
    let (ok, _, fail) = eval(full, None);
    if ok {
        return answer(full, &fail, "", String::new(), &movers, si_eff);
    }
    let (ok0, reason0, walk0) = eval(0.0, None);
    if !ok0 {
        return answer(0.0, &walk0, refused_why(&walk0), reason0, &movers, si_eff);
    }
    let (mut bound, mut fail) = (full, fail);
    for _ in 0..n {
        let Some(m) = refused(&fail, &movers) else { break; };
        if eval(bound, Some(m)).0 {
            break;
        }
        let (mut lo, mut hi) = (0.0, full);
        for _ in 0..CUT_STEPS {
            let mid = (lo + hi) / 2.0;
            if eval(mid, Some(m)).0 {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        if lo >= bound {
            break;
        }
        let (ok_cut, _, walk_cut) = eval(lo, None);
        if ok_cut {
            let beyond = (lo + BEYOND_IN * INCHES_TO_METERS).min(full);
            let (_, reason_beyond, walk_beyond) = eval(beyond, None);
            return answer(lo, &walk_cut, refused_why(&walk_beyond), reason_beyond, &movers, si_eff);
        }
        (bound, fail) = (lo, walk_cut);
    }
    let (mut lo, mut hi, mut good) = (0.0, full, walk0);
    for _ in 0..CUT_STEPS {
        let mid = (lo + hi) / 2.0;
        let (ok, _, walk) = eval(mid, None);
        if ok {
            lo = mid;
            good = walk;
        } else {
            hi = mid;
        }
    }
    let beyond = (lo + BEYOND_IN * INCHES_TO_METERS).min(full);
    let (_, reason_cut, walk_cut) = eval(beyond, None);
    answer(lo, &good, refused_why(&walk_cut), reason_cut, &movers, si_eff)
}
