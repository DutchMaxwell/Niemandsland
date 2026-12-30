//! Read-only price of one drag: how much of the common stroke may stand and whose limit cuts it.
use super::{check_models, standing_member, with_heroes, Check, Drop, Seams, State, Terrain, Walk, PLAYER_DROP_SLACK_IN};
use crate::gate::INCHES_TO_METERS;
use crate::mv::step::{movers_of, Mover};
use crate::start_rolls::StartInches;
use crate::unit::UnitStatic;

#[derive(Debug, Clone, Default)]
pub struct DragAsk {
    pub mode: i64,
    pub anchor: [f64; 2],
    pub offsets: Vec<[f64; 2]>,
    pub models: Vec<usize>,
    pub path: Vec<[f64; 2]>,
    pub bounding_in: StartInches,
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
}

#[rustfmt::skip]
fn joined(legs: &[Vec<[f64; 2]>]) -> Vec<[f64; 2]> {
    let tol = PLAYER_DROP_SLACK_IN * INCHES_TO_METERS;
    let mut out: Vec<[f64; 2]> = legs.iter().flatten().copied().collect();
    out.dedup_by(|a, b| (a[0] - b[0]).hypot(a[1] - b[1]) <= tol);
    out
}

#[rustfmt::skip]
fn prefix(path: &[[f64; 2]], max_m: f64) -> Vec<[f64; 2]> {
    if path.len() < 2 || max_m <= 0.0 { return Vec::new(); }
    let (mut out, mut left) = (vec![path[0]], max_m);
    for (a, b) in path.iter().zip(&path[1..]) {
        if left <= 0.0 { break; }
        let d = (b[0] - a[0]).hypot(b[1] - a[1]);
        if d <= 1e-12 { continue; }
        let f = (left / d).min(1.0);
        out.push([a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f]);
        left -= d;
    }
    out
}

#[rustfmt::skip]
fn why_of(reason: &str) -> &'static str {
    if reason.contains("Difficult terrain") { "difficult" }
    else if reason.contains("allowance is") { "over budget" }
    else if reason.is_empty() { "" }
    else { "climb" }
}

#[rustfmt::skip]
fn answer(keep_m: f64, walk: &Walk, why: &'static str, movers: &[Mover], si: usize) -> DragAnswer {
    let pick = movers.iter().zip(&walk.used_in).map(|(m, &u)| { let b = walk.bands.mover(*m); (u - b, *m, u, b) })
        .max_by(|p, q| p.0.total_cmp(&q.0));
    let (member, model, used_in, band_in) = pick.map_or((si, 0, 0.0, 0.0), |(_, m, u, b)| (m.unit, m.model, u, b));
    DragAnswer { keep_m, member, model, used_in, band_in, dry: !why.is_empty() || used_in >= band_in - 0.05, why }
}

/// Price the common `path` of a drag of `si`: the longest prefix whose drop `check_move` accepts, and the model whose
/// own limit decides it. `prior` holds the accepted earlier legs per chain model (host models, then attached Heroes);
/// `ask.models` names the dragged chain indices (empty = every model), aligned with `ask.offsets`.
#[rustfmt::skip]
pub fn drag_price(statics: &[UnitStatic], state: &State, si: usize, terrain: &Terrain, seams: Seams, ask: &DragAsk, prior: &[Vec<Vec<[f64; 2]>>]) -> DragAnswer {
    let si_eff = standing_member(state, si, seams).unwrap_or(si);
    let movers = movers_of(state, si_eff);
    let n = movers.len();
    let bad = || DragAnswer { member: si_eff, dry: true, why: "over budget", ..Default::default() };
    let all = ask.models.is_empty();
    if n == 0 || (all && ask.offsets.len() != n) || (!all && ask.models.len() != ask.offsets.len()) { return bad(); }
    let mut offsets: Vec<Option<[f64; 2]>> = vec![None; n];
    for (k, o) in ask.offsets.iter().copied().enumerate() {
        let i = if all { k } else { ask.models[k] };
        let Some(slot) = offsets.get_mut(i) else { return bad(); };
        *slot = Some(o);
    }
    let priors: Vec<Vec<[f64; 2]>> = (0..n).map(|i| joined(prior.get(i).map_or(&[][..], Vec::as_slice))).collect();
    let whole = with_heroes(state, si, n, seams.rules_epoch);
    let measured = whole.as_ref().unwrap_or(state);
    let full: f64 = ask.path.windows(2).map(|w| (w[1][0] - w[0][0]).hypot(w[1][1] - w[0][1])).sum();
    let eval = |max_m: f64| {
        let stroke = prefix(&ask.path, max_m);
        let (placed, trails): (Vec<_>, Vec<_>) = movers.iter().enumerate().map(|(i, m)| {
            let p = state.positions[m.unit][m.model];
            let mut trail = priors[i].clone();
            let mut end = offsets[i].map_or_else(|| priors[i].last().copied().unwrap_or([p[0], p[2]]), |o| [ask.anchor[0] + o[0], ask.anchor[1] + o[1]]);
            if let Some(o) = offsets[i] {
                let moved: Vec<[f64; 2]> = stroke.iter().map(|q| [q[0] + o[0], q[1] + o[1]]).collect();
                if let Some(&last) = moved.last() {
                    if trail.is_empty() { trail.push([p[0], p[2]]); }
                    trail.extend_from_slice(&moved[1..]);
                    end = last;
                }
            }
            ([end[0], p[1], end[1]], trail)
        }).unzip();
        let drop = Drop { mode: ask.mode, placed, trails, bounding_in: ask.bounding_in.clone(), ..Default::default() };
        let mut walk = Walk::default();
        let refusal = match check_models(statics, state, measured, si_eff, seams, terrain, &drop, true, PLAYER_DROP_SLACK_IN, &mut walk) {
            Check::Refused { reason } => Some(reason),
            Check::Ok { .. } => None,
        };
        (refusal.is_none(), refusal.unwrap_or_default(), walk)
    };
    let (ok, reason, walk) = eval(full);
    if ok { return answer(full, &walk, "", &movers, si_eff); }
    let (ok0, reason0, walk0) = eval(0.0);
    if !ok0 { return answer(0.0, &walk0, why_of(&reason0), &movers, si_eff); }
    let (mut lo, mut hi, mut good, mut bad_reason) = (0.0, full, walk0, reason);
    for _ in 0..18 {
        let mid = (lo + hi) / 2.0;
        let (ok, reason, walk) = eval(mid);
        if ok { (lo, good) = (mid, walk); } else { (hi, bad_reason) = (mid, reason); }
    }
    answer(lo, &good, why_of(&bad_reason), &movers, si_eff)
}
