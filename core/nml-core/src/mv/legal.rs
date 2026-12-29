//! The legality checker (docs/one_core/PARITY_RULING.md item 4): may the named units' models REST where they stand?
//! One checker for both sides - the door asks it of the core's end state before it lands, the shadow and the sweep ask it
//! of the table's.

use super::gate::{self, Disc};
use crate::{geom, state::State, terrain::Terrain, IN2M};

/// One broken rule. `kind`: `overlap` (`other` = the base it sits in), `forbidden_rest` (impassable / wall band /
/// solid cell), `off_board`, `coherency` (the first model outside the largest 1" chain, or model 0 when overspread),
/// `enemy_within_1in` (`other` = the nearest enemy base), `distance` (moved beyond the allowance). `by_in` = how far.
#[derive(Clone, Debug, PartialEq)]
pub struct Illegal { pub unit: usize, pub model: usize, pub kind: &'static str, pub other: Option<(usize, usize)>, pub by_in: f64 }

/// `SoloController.OVERLAP_EPS_M`: sub-0.5 mm is noise. Base contact: `SeparationChecker.BASE_CONTACT_EPSILON_INCHES`.
const OVERLAP_EPS_IN: f64 = 0.0005 / IN2M;
const CONTACT_IN: f64 = 0.05;
pub(super) const ENEMY_EPS_IN: f64 = 0.01;
/// `SoloController.WALL_REST_CLEARANCE_M` + `OVERLAP_EPS_M`: a base inside this of a wall or a block only touches it.
const TOUCH_IN: f64 = 0.0025 / IN2M;
/// A model this far above the table stands on something it climbed.
const RAISED_M: f64 = 0.005;

pub(crate) fn on_table(st: &State, u: usize) -> bool { st.alive[u] > 0 && !st.positions[u].is_empty() }

fn host_of(st: &State, u: usize) -> usize {
    st.attached_to.get(u).copied().flatten().unwrap_or(u)
}

fn formation_units(st: &State, host: usize) -> impl Iterator<Item = usize> + '_ {
    std::iter::once(host)
        .chain(st.attached.get(host).into_iter().flatten().copied())
        .filter(|&w| on_table(st, w))
}

fn unit_in_contact(st: &State, w: usize, rules_epoch: u32) -> bool {
    if crate::activation::aircraft_passage(st.aircraft[w], rules_epoch) {
        return false;
    }
    (0..st.positions[w].len()).any(|k| {
        (0..st.units())
            .filter(|&v| on_table(st, v) && st.player[v] != st.player[w] && !crate::activation::aircraft_passage(st.aircraft[v], rules_epoch))
            .any(|v| (0..st.positions[v].len()).any(|j| gap_in(st, w, k, v, j) <= CONTACT_IN))
    })
}

fn gap_in(st: &State, u: usize, k: usize, v: usize, j: usize) -> f64 {
    let (p, q) = (st.positions[u][k], st.positions[v][j]);
    geom::pair_gap_m([p[0] as f32, p[1] as f32, p[2] as f32], st.radii[u][k], st.shape_at(u, k),
        [q[0] as f32, q[1] as f32, q[2] as f32], st.radii[v][j], st.shape_at(v, j)) / IN2M
}

/// Every rule the models of `units` break where they stand. A pair of named units is read once; a unit in base contact
/// with an enemy (melee) skips the 1" enemy test (from `EPOCH_163_JOINED_ENGAGED`, across the whole joined
/// formation `host` + attached heroes; below it, per single unit index); coherency reads the host with its joined
/// heroes, at the host's rules book chain from `EPOCH_120_REST_BOOK_CHAIN` (9" for every unit below it) and with the
/// 3" link across a different elevation from `EPOCH_162_ELEVATION_COHERENCY` (flat 1" links below it).
pub fn rest_illegal(st: &State, t: &Terrain, units: &[usize], rules_epoch: u32) -> Vec<Illegal> {
    let (mut out, mut hosts) = (Vec::new(), Vec::new());
    let named = |v: usize| units.iter().position(|&w| w == v);
    for (ui, &u) in units.iter().enumerate().filter(|&(_, &u)| on_table(st, u)) {
        let airborne = crate::activation::aircraft_passage(st.aircraft[u], rules_epoch);
        let mut engaged = false;
        let mut near: Vec<Option<(f64, usize, usize)>> = vec![None; st.positions[u].len()];
        for (k, p) in st.positions[u].iter().enumerate() {
            let r = st.radii[u][k];
            for v in (0..st.units()).filter(|&v| on_table(st, v)) {
                if u != v && (airborne || crate::activation::aircraft_passage(st.aircraft[v], rules_epoch)) { continue; }
                for j in 0..st.positions[v].len() {
                    let g = gap_in(st, u, k, v, j);
                    let read_here = if v == u { j > k } else { named(v).is_none_or(|vi| vi > ui) };
                    if read_here && (v, j) != (u, k) && g < -OVERLAP_EPS_IN {
                        out.push(Illegal { unit: u, model: k, kind: "overlap", other: Some((v, j)), by_in: -g });
                    }
                    if st.player[v] != st.player[u] {
                        engaged |= g <= CONTACT_IN;
                        if near[k].is_none_or(|n| g < n.0) { near[k] = Some((g, v, j)); }
                    }
                }
            }
            if t.is_valid() {
                if !airborne && rest_barred(t, *p, r / IN2M) {
                    out.push(Illegal { unit: u, model: k, kind: "forbidden_rest", other: None, by_in: 0.0 });
                }
                let over = (p[0].abs() + r - t.board_in()[0] * t.in2m() * 0.5).max(p[2].abs() + r - t.board_in()[1] * t.in2m() * 0.5);
                if over > 1e-6 { out.push(Illegal { unit: u, model: k, kind: "off_board", other: None, by_in: over / IN2M }); }
            }
        }
        let host = host_of(st, u);
        if !engaged && crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_163_JOINED_ENGAGED) {
            engaged = formation_units(st, host).any(|w| w != u && unit_in_contact(st, w, rules_epoch));
        }
        for (k, n) in near.iter().enumerate().filter(|_| !engaged) {
            if let Some((g, v, j)) = *n { if g < 1.0 - ENEMY_EPS_IN {
                out.push(Illegal { unit: u, model: k, kind: "enemy_within_1in", other: Some((v, j)), by_in: 1.0 - g });
            } }
        }
        if hosts.contains(&host) { continue; }
        hosts.push(host);
        let members: Vec<(usize, usize)> = formation_units(st, host)
            .flat_map(|w| (0..st.positions[w].len()).map(move |k| (w, k))).collect();
        let cfg: Vec<Disc> = members.iter().map(|&(w, k)| Disc { c: [st.positions[w][k][0] / IN2M, st.positions[w][k][2] / IN2M],
            r: st.radii[w][k] / IN2M, shape: st.shape_at(w, k) }).collect();
        let chain = if crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_120_REST_BOOK_CHAIN) {
            st.book(host).chain_in_at(rules_epoch)
        } else {
            super::MAX_CHAIN_IN
        };
        // GF/AoF Advanced Rulebook v3.6.0 p.12: from the elevation epoch a pair at a different elevation links at 3".
        let heights_in: Vec<f64> = if crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_162_ELEVATION_COHERENCY) {
            members.iter().map(|&(w, k)| st.positions[w][k][1] / IN2M).collect()
        } else {
            Vec::new()
        };
        if !gate::config_coherent_elevated(&cfg, &heights_in, chain) {
            let big = gate::largest_component_elevated(&cfg, &heights_in);
            let stray = (0..cfg.len()).find(|i| !big.contains(i)).map_or((host, 0), |i| members[i]);
            out.push(Illegal { unit: stray.0, model: stray.1, kind: "coherency", other: None, by_in: 0.0 });
        }
    }
    out
}

/// GF and AoF Core Rules v3.6.1, General Movement: a unit comes within 1" of another unit only when it charges. The
/// nearest other unit, friend or enemy, that a model of `si` or its joined Heroes stands within 1" of at `after`, unless
/// it stood that close to it at `before` and came no closer. The unit it has `charged` may be touched, never stood upon.
/// Aircraft and Regiments blocks are not measured.
pub(crate) fn crowded(before: &State, after: &State, si: usize, charged: Option<usize>, rules_epoch: u32) -> Option<usize> {
    let loose = |u| crate::activation::aircraft_passage(before.aircraft[u], rules_epoch) || crate::regiment::block(before, u).is_some();
    let me = host_of(before, si);
    let gap = |st: &State, v: usize| formation_units(st, me)
        .flat_map(|u| (0..st.positions[u].len()).map(move |k| (u, k)))
        .flat_map(|(u, k)| formation_units(st, v).flat_map(move |w| (0..st.positions[w].len()).map(move |j| gap_in(st, u, k, w, j))))
        .fold(f64::INFINITY, f64::min);
    let foe = charged.map(|c| host_of(before, c));
    let near = |v: usize| if foe == Some(v) { -OVERLAP_EPS_IN } else { 1.0 - ENEMY_EPS_IN };
    (0..after.units()).filter(|&v| !loose(me) && v != me && host_of(after, v) == v && !loose(v))
        .map(|v| (gap(after, v), gap(before, v), v))
        .filter(|&(now, was, v)| now < near(v) && (was >= near(v) || now < was - ENEMY_EPS_IN))
        .min_by(|a, b| a.0.total_cmp(&b.0))
        .map(|(_, _, v)| v)
}

/// `distance`: every model of `u` that ended more than `allowance_in` from its spot in `from` (a move "up to X").
pub fn beyond_allowance(st: &State, u: usize, from: &[[f64; 3]], allowance_in: f64) -> Vec<Illegal> {
    st.positions[u].iter().zip(from).enumerate().filter_map(|(k, (p, a))| {
        let d = (p[0] - a[0]).hypot(p[2] - a[2]) / IN2M - allowance_in;
        (d > ENEMY_EPS_IN).then_some(Illegal { unit: u, model: k, kind: "distance", other: None, by_in: d })
    }).collect()
}

/// The door-only `illegal` field of a `done` step: `rest_illegal` over every unit whose surviving models `after` moved
/// against `before` (a casualty alone moves nobody; a returned model counts as moved).
pub fn landing_illegal(before: &State, after: &State, t: &Terrain, rules_epoch: u32) -> Vec<Illegal> {
    let moved: Vec<usize> = (0..after.units()).filter(|&u| {
        let mut was = before.positions[u].iter();
        !after.positions[u].iter().all(|p| was.any(|q| q == p))
    }).collect();
    rest_illegal(after, t, &moved, rules_epoch)
}

/// The move door's check of a solved move before it lands: `landing_illegal` with every mover of `land` standing at its
/// `end` (the solver's own answer, never re-solved). `[]` = the door may land it.
pub fn move_illegal(before: &State, t: &Terrain, land: &super::step::Landing, rules_epoch: u32) -> Vec<Illegal> {
    let mut after = before.clone();
    land.place(&mut after);
    landing_illegal(before, &after, t, rules_epoch)
}

/// May a base of `r_in` inches not rest at `p` (world metres): in a house, on a wall or in a container? `gate::overlaps_block`'s
/// reading (a base that only touches is left), but its roof exemption holds only for a model that stands raised (it climbed);
/// a ground model with its centre over a container is inside it.
pub(crate) fn rest_barred(t: &Terrain, p: [f64; 3], r_in: f64) -> bool {
    let (c, w) = (t.to_inch([p[0] as f32, 0.0, p[2] as f32]), [p[0] as f32, 0.0, p[2] as f32]);
    let roof = p[1] > RAISED_M && t.type_at(w) == crate::terrain::CONTAINER;
    t.solid_at(p[0] / t.in2m(), p[2] / t.in2m()) || !roof && gate::rest_forbidden([f64::from(c[0]), f64::from(c[1])], r_in - TOUCH_IN, t)
}

/// What a solved move ADDS, as the move door judges it: `(kept, illegal)`. `kept` = breaks the board already carried where
/// the unit stood (a move never has to repair them; coherency matches by host, overlap and the 1" zone by the same other
/// unit) and the two book clauses the checker does not read (`charge`: a charge ends in coherency "or as close as possible";
/// `separation`: ending a hair inside 1" of the unit just fought). `illegal` empty = the door lands the move.
pub fn move_new_illegal(state: &State, t: &Terrain, land: &super::step::Landing, charge: bool, separation: bool, rules_epoch: u32) -> (Vec<Illegal>, Vec<Illegal>) {
    let mut units: Vec<usize> = land.movers.iter().map(|m| m.unit).collect();
    units.sort_unstable();
    units.dedup();
    let before = rest_illegal(state, t, &units, rules_epoch);
    let host_of = |u: usize| state.attached_to.get(u).copied().flatten().unwrap_or(u);
    let same_pre = |b: &Illegal, i: &Illegal| {
        b.kind == i.kind && match i.kind {
            "coherency" => host_of(b.unit) == host_of(i.unit),
            "overlap" | "enemy_within_1in" => b.unit == i.unit && b.model == i.model
                && b.other.map(|(v, _)| v) == i.other.map(|(v, _)| v),
            _ => b.unit == i.unit && b.model == i.model,
        }
    };
    let fought = |v: usize| land.movers.iter().any(|m| (0..state.positions[v].len()).any(|j| gap_in(state, m.unit, m.model, v, j) <= CONTACT_IN));
    move_illegal(state, t, land, rules_epoch).into_iter().partition(|i| before.iter().any(|b| same_pre(b, i))
        || (charge && i.kind == "coherency")
        || (separation && i.kind == "enemy_within_1in" && i.other.is_some_and(|(v, _)| fought(v))))
}

/// The bindings' shape of one list: `[{unit, model, kind, other, other_model, by_in}]`, units by roster key
/// (`other` "" and `other_model` -1 when no other base is involved).
pub fn illegal_json(st: &State, found: &[Illegal]) -> serde_json::Value {
    serde_json::Value::Array(found.iter().map(|i| serde_json::json!({"unit": st.key(i.unit), "model": i.model, "kind": i.kind,
        "other": i.other.map_or("", |o| st.key(o.0)), "other_model": i.other.map_or(-1, |o| o.1 as i64), "by_in": i.by_in})).collect())
}
