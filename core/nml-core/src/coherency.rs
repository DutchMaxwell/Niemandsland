//! The unit-coherency report the table reads (`CoherencyChecker.check_unit_coherency`, coherency_checker.gd:85).
//!
//! GF/AoF v3.6.0 p.11 UNIT COHERENCY: "All models in a unit must always stay within 1" of at least one other model,
//! and must stay within 9" of all other models (or as close as possible), forming an uninterrupted chain of models in
//! 1" coherency with each other." p.12 CLIMBABLE TERRAIN: "a coherency of 3" is allowed to models at different
//! elevations". A pair whose standing heights differ by more than 1" (short terrain up to 1" is ignored, p.12) links
//! at 3". The book grants the 3" when "not all models in a unit can fit at the top"; that fit is not modelled, so
//! any pair at a different elevation links at 3", as the table has always read it.
//!
//! Distances are edge to edge in inches through the shared footprint measure (`geom::pair_gap_m`). An overlap reads
//! as 0. The chain cap (`max_chain_in`) comes from the caller: `rules::Book::chain_in_at` for a skirmish book, 9"
//! otherwise.

use crate::geom::{self, BaseShape};
use crate::IN2M;

/// Two models LINK when their bases are within 1" edge to edge (p.11).
pub const LINK_IN: f64 = 1.0;
/// The link across a different elevation (p.12).
pub const ELEVATED_LINK_IN: f64 = 3.0;
/// Heights that differ by more than this are a different elevation (p.12: short terrain up to 1" tall is ignored).
pub const ELEVATION_IN: f64 = 1.0;

/// One model as the report sees it: centre (inches, table frame), standing height (inches), radius (inches) and
/// footprint.
#[derive(Clone, Copy, Debug, Default)]
pub struct Base {
    pub c: [f64; 2],
    pub y_in: f64,
    pub r: f64,
    pub shape: BaseShape,
}

/// A model outside the largest chain, with the nearest model of that chain and the gap to it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Isolated {
    pub i: usize,
    pub nearest: Option<usize>,
    pub gap_in: f64,
}

/// The widest pair of the unit, reported only when it exceeds the chain cap.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Spread {
    pub a: usize,
    pub b: usize,
    pub gap_in: f64,
    pub max_in: f64,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Report {
    pub valid: bool,
    pub isolated: Vec<Isolated>,
    pub spread: Option<Spread>,
    /// Why the chain the others are measured against was picked: "largest" or "tie_first_model".
    pub main_pick: &'static str,
}

/// Edge-to-edge gap in inches, 0 when the bases overlap.
pub fn gap_in(a: &Base, b: &Base) -> f64 {
    let pos = |c: [f64; 2]| [(c[0] * IN2M) as f32, 0.0, (c[1] * IN2M) as f32];
    (geom::pair_gap_m(pos(a.c), a.r * IN2M, a.shape, pos(b.c), b.r * IN2M, b.shape) / IN2M).max(0.0)
}

/// The link limit between two standing heights (inches): 1", or 3" across a different elevation. The move gate
/// (`mv::gate`) reads this door too.
pub fn link_limit_at(a_y_in: f64, b_y_in: f64) -> f64 {
    if (a_y_in - b_y_in).abs() > ELEVATION_IN {
        ELEVATED_LINK_IN
    } else {
        LINK_IN
    }
}

/// The link limit of a pair: 1", or 3" across a different elevation.
pub fn link_limit_in(a: &Base, b: &Base) -> f64 {
    link_limit_at(a.y_in, b.y_in)
}

pub fn linked(a: &Base, b: &Base, slack_in: f64) -> bool {
    gap_in(a, b) <= link_limit_in(a, b) + slack_in
}

/// The connected link groups, each in discovery order; group k starts at the lowest index not in groups 0..k, so
/// group 0 always holds model 0.
pub fn components(bases: &[Base], slack_in: f64) -> Vec<Vec<usize>> {
    let n = bases.len();
    let mut seen = vec![false; n];
    let mut out = Vec::new();
    for start in 0..n {
        if seen[start] {
            continue;
        }
        seen[start] = true;
        let (mut comp, mut queue) = (Vec::new(), vec![start]);
        while let Some(cur) = queue.pop() {
            comp.push(cur);
            for o in 0..n {
                if !seen[o] && linked(&bases[cur], &bases[o], slack_in) {
                    seen[o] = true;
                    queue.push(o);
                }
            }
        }
        out.push(comp);
    }
    out
}

/// The coherency report of one unit (joined heroes included by the caller). The chain the others are measured
/// against is the LARGEST link group; on a tie, the group holding the unit's first model (lead ruling 2026-12-09).
pub fn unit_report(bases: &[Base], max_chain_in: f64, slack_in: f64) -> Report {
    let mut rep = Report {
        valid: true,
        main_pick: "largest",
        ..Default::default()
    };
    if bases.len() <= 1 {
        return rep;
    }
    let comps = components(bases, slack_in);
    if comps.len() > 1 {
        let best = comps.iter().map(Vec::len).max().unwrap_or(0);
        let main = comps.iter().position(|c| c.len() == best).unwrap_or(0);
        if comps.iter().filter(|c| c.len() == best).count() > 1 {
            rep.main_pick = "tie_first_model";
        }
        for (k, comp) in comps.iter().enumerate() {
            if k == main {
                continue;
            }
            for &i in comp {
                let mut near: Option<(usize, f64)> = None;
                for &j in &comps[main] {
                    let g = gap_in(&bases[i], &bases[j]);
                    if near.is_none_or(|(_, d)| g < d) {
                        near = Some((j, g));
                    }
                }
                rep.isolated.push(Isolated {
                    i,
                    nearest: near.map(|(j, _)| j),
                    gap_in: near.map_or(f64::INFINITY, |(_, d)| d),
                });
            }
        }
    }
    let mut wide: Option<(usize, usize, f64)> = None;
    for i in 0..bases.len() {
        for j in i + 1..bases.len() {
            let g = gap_in(&bases[i], &bases[j]);
            if g > wide.map_or(0.0, |w| w.2) {
                wide = Some((i, j, g));
            }
        }
    }
    if let Some((a, b, g)) = wide {
        if g > max_chain_in + slack_in {
            rep.spread = Some(Spread {
                a,
                b,
                gap_in: g,
                max_in: max_chain_in,
            });
        }
    }
    rep.valid = rep.isolated.is_empty() && rep.spread.is_none();
    rep
}

/// GF Advanced 3.6.0 p.7, Unit Coherency. The activation checks the moving chain before choosing an action, from
/// `PENDING_EPOCH_ELEVATION_COHERENCY` with the p.12 3" link across a different elevation at the bases' standing
/// heights; earlier recordings check it in the table plane. Rigid regiments keep their block move.
pub fn regroup_required(bases: &[Base], system: &str, rules_epoch: u32, regiment: bool) -> bool {
    if regiment {
        return false;
    }
    let chain = crate::rules::book(system).chain_in_at(rules_epoch);
    if crate::acts::rule_on(rules_epoch, crate::acts::PENDING_EPOCH_ELEVATION_COHERENCY) {
        return !unit_report(bases, chain, 0.0).valid;
    }
    let flat: Vec<Base> = bases.iter().map(|b| Base { y_in: 0.0, ..*b }).collect();
    !unit_report(&flat, chain, 0.0).valid
}

#[cfg(test)]
#[path = "tests/coherency_report.rs"]
mod tests;
