//! Tray-exact S4 — the table's casualty order over the per-model `kits` (S1a/S1b). Unused until
//! the live steps (S6+, behind `Seams::tray_exact`); pinned to the table by a shared fixture.

use std::collections::HashMap;

use crate::geom::BaseShape;
use crate::state::{Kit, State};
use crate::sim::DEFAULT_BASE_RADIUS_M;
use crate::IN2M;

/// `SoloController.casualty_order` (solo_controller.gd:9151-9204); `f32_dist` = the table's f32 distance (`EPOCH_94_PARITY_BATCH`): a unit's living slots in
/// removal order, cheapest first. Per slot the value is 2 per weapon entry and 2 per equipment
/// item, +3 once for a RARE weapon (one carried by at most max(n/2, 1) of the living models'
/// entries: rarity marks the bearer) and +8 for a Tough above the unit's lowest; the rank is
/// value x 1000 - distance to the living models' centroid - wounds already taken x 1e6, so a
/// wounded Tough body always goes first. Ascending; Rust's sort is stable where Godot's
/// `sort_custom` is not, and the shared fixture (tests/fixtures/casualty_order.json) carries no
/// exact ties.
pub fn casualty_order_of(kits: &[Kit], positions: &[[f64; 3]], wounds: &[i64], f32_dist: bool) -> Vec<usize> {
    let n = kits.len();
    if n <= 1 {
        return (0..n).collect();
    }
    let base = kits.iter().map(|k| k.wounds_max.max(1)).min().unwrap_or(1);
    let (sx, sz) = positions.iter().fold((0.0, 0.0), |(x, z), p| (x + p[0], z + p[2]));
    let (cx, cz) = (sx / n as f64, sz / n as f64);
    let mut freq: HashMap<u16, usize> = HashMap::new();
    for w in kits.iter().flat_map(|k| k.weapons.iter()) {
        *freq.entry(*w).or_insert(0) += 1;
    }
    let cap = (n / 2).max(1);
    let rank = |i: usize| -> f64 {
        let k = &kits[i];
        let mut v = (2 * k.weapons.len() + 2 * k.equipment as usize) as f64;
        if k.weapons.iter().any(|w| freq[w] <= cap) {
            v += 3.0;
        }
        if k.wounds_max > base {
            v += 8.0;
        }
        let taken = (k.wounds_max - wounds.get(i).copied().unwrap_or(k.wounds_max)).max(0) as f64;
        let (dx, dz) = (positions[i][0] - cx, positions[i][2] - cz);
        // EPOCH_94_PARITY_BATCH: the table's distance is a Godot `Vector2(dx, dz).length()`, f32 (components rounded to f32,
        // `sqrtf(x*x + y*y)` in f32). Two mirror models of a symmetric formation are equal in exact arithmetic and tie or part by
        // rounding only; the f64 hypot parted them the other way in the f64 noise (the table's own sort is then stable on a real tie).
        let d = if f32_dist { let (x, z) = (dx as f32, dz as f32); f64::from((x * x + z * z).sqrt()) } else { dx.hypot(dz) };
        v * 1000.0 - d - taken * 1_000_000.0
    };
    let mut order: Vec<usize> = (0..n).collect();
    order.sort_by(|&a, &b| rank(a).total_cmp(&rank(b)));
    order
}

/// Unit `u`'s removal order when it carries kits aligned with its slots; `None` = it carries
/// none, and the caller keeps the core's slot order.
pub fn casualty_order(state: &State, u: usize) -> Option<Vec<usize>> {
    let kits = state.kits.get(u).filter(|k| !k.is_empty() && k.len() == state.positions[u].len())?;
    Some(casualty_order_of(kits, &state.positions[u], &state.wounds[u], state.casualty_f32))
}

/// `CoherencyChecker._get_edge_distance_in_direction`: a base's edge in metres along (dx, dz),
/// the AXIS-ALIGNED ellipse of the checker (no yaw), from the recorded circumscribing radius.
fn edge_m(shape: BaseShape, r: f64, dx: f64, dz: f64) -> f64 {
    let (a, b) = shape.semis(r);
    if matches!(shape, BaseShape::Round) {
        return r;
    }
    let den = (b * b * dx * dx + a * a * dz * dz).sqrt();
    if den < 0.0001 { (a + b) / 2.0 } else { a * b / den }
}

/// `CoherencyChecker._distance_between_models`: edge-to-edge inches, never below 0; the
/// centre distance in f32 like the checker's Vector2.
fn gap_in(pa: [f64; 3], sa: BaseShape, ra: f64, pb: [f64; 3], sb: BaseShape, rb: f64) -> f64 {
    let (dx, dz) = ((pb[0] - pa[0]) as f32, (pb[2] - pa[2]) as f32);
    let d = dx.hypot(dz) as f64;
    if d < 0.001 {
        return 0.0;
    }
    let (ux, uz) = (dx as f64 / d, dz as f64 / d);
    (d - edge_m(sa, ra, ux, uz) - edge_m(sb, rb, -ux, -uz)).max(0.0) / IN2M
}

/// `EPOCH_131_REGIMENT_BACK_ROW` (AoF: Regiments 3.5.1 p.9, "remove one model as a casualty from the back row"): the table
/// forms a regiment for every `aofr` unit (`regiment_mode`, equipment_distributor.gd), and its wound pool kills the rearmost
/// model first (`Regiment.alive_mask_for_wounds`, the highest model index). So from 131 such a unit's casualty order is its
/// capture slots from the highest down; the landing lets each soak until it dies.
pub fn regiment_back_row(state: &State, u: usize, rules_epoch: u32) -> bool {
    crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_131_REGIMENT_BACK_ROW)
        && state.roster.profile.get(u).and_then(|&p| state.profiles.list.get(p)).is_some_and(|p| p.game_system == "aofr")
}

/// Tray-exact S5 — `SoloController.chain_casualty_order` (solo_controller.gd:9222-9258): the
/// value order with the survivors' chain kept. One removal at a time over the host's group (its
/// models, then each attached hero's — `get_alive_models_with_attached`): a wounded Tough lead is
/// always taken; otherwise the first slot whose removal leaves the group coherent
/// (`CoherencyChecker.LinkTable` with MEASURING_SLACK 0.01": one 1" chain, 3" across a height step
/// over 1", every pair within 9" or 6" Skirmish), else the value order's lead. `max_picks`: how
/// many leading picks the caller uses; the tail keeps the value order. `None` = no kits.
pub fn chain_casualty_order(state: &State, u: usize, max_picks: Option<usize>, rules_epoch: u32) -> Option<Vec<usize>> {
    if regiment_back_row(state, u, rules_epoch) {
        return Some((0..state.positions[u].len()).rev().collect());
    }
    let order = casualty_order(state, u)?;
    if order.len() <= 2 {
        return Some(order);
    }
    let host = state.attached_to[u].unwrap_or(u);
    let mut group: Vec<(usize, usize)> = (0..state.positions[host].len()).map(|m| (host, m)).collect();
    for &h in state.attached[host].iter() {
        group.extend((0..state.positions[h].len()).map(|m| (h, m)));
    }
    // The unit's chain at this epoch (`Book::chain_in_at`): the Firefight 9 in from its own placeholder on, so records
    // stamped before it keep the 6 in they played with.
    let max_chain = if crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_102_CASUALTY_CHAIN) { state.book(host).chain_in_at(rules_epoch) } else { state.book(host).chain_in };
    let r = |uu: usize, mm: usize| state.radii[uu].get(mm).copied().unwrap_or(DEFAULT_BASE_RADIUS_M);
    let bases: Vec<ChainBase> =
        group.iter().map(|&(uu, mm)| ChainBase { p: state.positions[uu][mm], shape: state.base_shape(uu), r: r(uu, mm) }).collect();
    let slot = |m: usize| group.iter().position(|&g| g == (u, m)).unwrap_or(0);
    let mut forced = vec![false; group.len()];
    for (m, k) in state.kits[u].iter().enumerate() {
        forced[slot(m)] = k.wounds_max > 1 && state.wounds[u][m] < k.wounds_max;
    }
    let picked = chain_order_over(&bases, order.iter().map(|&m| slot(m)).collect(), &forced, max_chain, max_picks);
    Some(picked.into_iter().map(|s| group[s].1).collect())
}

/// One body of the group a casualty order keeps coherent: centre `[x, y, z]` in metres, its base and recorded radius.
#[derive(Clone, Copy, Debug)]
pub struct ChainBase {
    pub p: [f64; 3],
    pub shape: BaseShape,
    pub r: f64,
}

/// The chain-keeping pick over one group (`chain_casualty_order` and the table's `NmlCore.casualty_chain_order` door):
/// `order` = the value order of the casualty unit's slots into `bases`, `forced[s]` = slot `s` is a wounded Tough body
/// (taken whenever it leads), `max_chain` = the unit's spread cap in inches. Links are the checker's axis-aligned ellipse
/// gap within 1" (3" across a height step over 1") plus the 0.01" tape slack. Returns slots in removal order.
pub fn chain_order_over(bases: &[ChainBase], order: Vec<usize>, forced: &[bool], max_chain: f64, max_picks: Option<usize>) -> Vec<usize> {
    if order.len() <= 2 {
        return order;
    }
    let n = bases.len();
    let (slack, mut gap, mut linked) = (0.01, vec![0.0; n * n], vec![false; n * n]);
    for i in 0..n {
        for j in i + 1..n {
            let (a, b) = (bases[i], bases[j]);
            let d = gap_in(a.p, a.shape, a.r, b.p, b.shape, b.r);
            let limit = if (a.p[1] - b.p[1]).abs() > IN2M { 3.0 } else { 1.0 };
            (gap[i * n + j], gap[j * n + i]) = (d, d);
            (linked[i * n + j], linked[j * n + i]) = (d <= limit + slack, d <= limit + slack);
        }
    }
    let coherent_without = |gone: &[bool]| -> bool {
        let alive: Vec<usize> = (0..n).filter(|&i| !gone[i]).collect();
        if alive.len() <= 1 {
            return true;
        }
        let (mut seen, mut queue) = (vec![false; n], vec![alive[0]]);
        seen[alive[0]] = true;
        while let Some(cur) = queue.pop() {
            for &o in &alive {
                if !seen[o] && linked[cur * n + o] {
                    seen[o] = true;
                    queue.push(o);
                }
            }
        }
        alive.iter().all(|&i| seen[i])
            && alive.iter().all(|&a| alive.iter().all(|&b| gap[a * n + b] <= max_chain + slack))
    };
    let picks = max_picks.map_or(order.len(), |k| k.min(order.len()));
    let (mut gone, mut out, mut todo) = (vec![false; n], Vec::new(), order);
    while out.len() < picks && !todo.is_empty() {
        let mut at = 0;
        if !forced.get(todo[0]).copied().unwrap_or(false) {
            for (k, &s) in todo.iter().enumerate() {
                gone[s] = true;
                let keeps = coherent_without(&gone);
                gone[s] = false;
                if keeps {
                    at = k;
                    break;
                }
            }
        }
        let pick = todo.remove(at);
        gone[pick] = true;
        out.push(pick);
    }
    out.extend(todo);
    out
}

/// One living model slot in a target unit chain (host models first, then joined heroes),
/// passed by the wound-allocation prompt to ask the rules core which next slots are legal
/// after partial choices (`NmlCore.wound_alloc_options`).
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub struct WoundAllocModel {
    /// Current remaining wounds on this model (`>= 0`).
    pub wounds: i64,
    /// Printed maximum wounds (`> 1` = Tough(X)).
    pub wounds_max: i64,
    /// `true` for a joined hero model, `false` for the host unit's own models.
    pub hero: bool,
}

/// Core answer for the next wound-allocation slot after `picks` partial choices
/// (GF/AoF Advanced Rulebook v3.6.0 p. 14 Heroes last; p. 15 Tough wound continuation).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WoundAllocOptions {
    /// Remaining wounds per model slot after replaying valid prior `picks`.
    pub remaining: Vec<i64>,
    /// Sum of remaining wounds across all slots (the open-prompt wound budget).
    pub total_remaining: i64,
    /// Slots currently legal for the next click (`remaining > 0`, excluding joined heroes
    /// while any host model still has `remaining > 0`).
    pub legal: Vec<usize>,
    /// Living joined-hero slots (`hero && remaining > 0`) currently blocked because at least
    /// one host model still stands (p. 14 Heroes last).
    pub hero_blocked: Vec<usize>,
    /// Legal slots whose next wound reduces their remaining wounds to 0 (kill preview pip).
    pub kills: Vec<usize>,
    /// Index of the wounded Tough host model (`!hero && wounds_max > 1 && 0 < remaining < wounds_max`)
    /// that p. 15 Tough continuation requires finishing before starting another Tough model
    /// (`EPOCH_137_TOUGH_OWNER_PICKS`; `None` below epoch 137).
    pub tough_lead: Option<usize>,
    /// Other living Tough host slots blocked by `tough_lead` under `EPOCH_137_TOUGH_OWNER_PICKS`.
    pub tough_blocked: Vec<usize>,
}

/// Evaluates legal next wound-allocation slots after replaying partial slot `picks` over `models`.
///
/// Replays each valid pick in order (ignoring out-of-range, already-depleted, and hero-while-host-stands
/// picks), then derives the remaining wounds, open-prompt budget, legal next slots, hero-blocked slots,
/// single-wound kill slots, and epoch-137 Tough continuation lead/blocked slots.
pub fn wound_alloc_options(models: &[WoundAllocModel], picks: &[usize], rules_epoch: u32) -> WoundAllocOptions {
    let mut remaining: Vec<i64> = models.iter().map(|m| m.wounds.max(0)).collect();
    for &slot in picks {
        let Some(m) = models.get(slot) else { continue };
        if remaining[slot] <= 0 {
            continue;
        }
        let host_standing = models.iter().enumerate().any(|(i, x)| !x.hero && remaining[i] > 0);
        if m.hero && host_standing {
            continue;
        }
        remaining[slot] -= 1;
    }
    let host_standing = models.iter().enumerate().any(|(i, x)| !x.hero && remaining[i] > 0);
    let mut legal = Vec::new();
    let mut hero_blocked = Vec::new();
    let mut kills = Vec::new();
    for (i, m) in models.iter().enumerate() {
        if remaining[i] <= 0 {
            continue;
        }
        if m.hero && host_standing {
            hero_blocked.push(i);
        } else {
            legal.push(i);
            if remaining[i] == 1 {
                kills.push(i);
            }
        }
    }
    let tough_lead = if crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_137_TOUGH_OWNER_PICKS) {
        models.iter().enumerate()
            .filter(|&(i, m)| !m.hero && m.wounds_max > 1 && remaining[i] > 0 && remaining[i] < m.wounds_max)
            .max_by(|&(ia, ma), &(ib, mb)| {
                let ta = ma.wounds_max - remaining[ia];
                let tb = mb.wounds_max - remaining[ib];
                ta.cmp(&tb).then_with(|| ib.cmp(&ia))
            })
            .map(|(i, _)| i)
    } else {
        None
    };
    let tough_blocked = match tough_lead {
        Some(lead) => models.iter().enumerate()
            .filter(|&(i, m)| i != lead && !m.hero && m.wounds_max > 1 && remaining[i] > 0)
            .map(|(i, _)| i)
            .collect(),
        None => Vec::new(),
    };
    let total_remaining = remaining.iter().sum();
    WoundAllocOptions { remaining, total_remaining, legal, hero_blocked, kills, tough_lead, tough_blocked }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The core half of the parity pin: test/casualty_order_parity_test.gd holds the table's
    /// `SoloController.casualty_order` to the same file.
    #[test]
    fn the_cores_casualty_order_matches_the_tables_on_the_shared_fixture() {
        let fx: serde_json::Value =
            serde_json::from_str(include_str!("../tests/fixtures/casualty_order.json")).unwrap();
        for u in fx["units"].as_array().unwrap() {
            let mut names: Vec<String> = Vec::new();
            let (mut kits, mut pos, mut wounds) = (Vec::new(), Vec::new(), Vec::new());
            for m in u["models"].as_array().unwrap() {
                let mut weapons = Vec::new();
                for w in m["weapons"].as_array().unwrap() {
                    let w = w.as_str().unwrap().to_string();
                    let i = names.iter().position(|n| *n == w).unwrap_or(names.len());
                    if i == names.len() {
                        names.push(w);
                    }
                    weapons.push(i as u16);
                }
                let (e, x) = (m["equipment"].as_u64().unwrap() as u16, m["wounds_max"].as_i64().unwrap());
                kits.push(Kit { weapons, equipment: e, wounds_max: x });
                let p = m["pos"].as_array().unwrap();
                pos.push([p[0].as_f64().unwrap(), p[1].as_f64().unwrap(), p[2].as_f64().unwrap()]);
                wounds.push(m["wounds"].as_i64().unwrap());
            }
            let want: Vec<usize> =
                u["expected"].as_array().unwrap().iter().map(|x| x.as_u64().unwrap() as usize).collect();
            assert_eq!(casualty_order_of(&kits, &pos, &wounds, false), want, "{}", u["name"]);
        }
    }

    /// `EPOCH_94_PARITY_BATCH`: symmetric formations (lines, grids) where mirror models tie or part by rounding only
    /// (`ties` of the shared fixture: the Godot board's f32 positions, `expected` = the table's order). The table measures the
    /// distance to the centroid as a Godot `Vector2.length()` (f32) and sorts stably; the f64 hypot of the core parted the mirror
    /// pairs the other way (a six-line: 0 5 1 4 3 2 against the table's 0 5 4 1 2 3), so a spell killing five of six models left
    /// slot 2 standing where the table leaves 3 (cast door probe, 20.11.). With `f32_dist` the core returns the table's order on
    /// every entry; below the epoch the old reading is unchanged (pinned on the six-line). RED: the f64 reading on every
    /// entry that differs; planted: `f32_dist` ignored.
    #[test]
    fn symmetric_formations_part_their_mirror_pairs_as_the_tables_f32_distance_does() {
        let fx: serde_json::Value = serde_json::from_str(include_str!("../tests/fixtures/casualty_order.json")).unwrap();
        let (mut differing, mut names) = (0, Vec::new());
        for u in fx["ties"].as_array().unwrap() {
            let (mut kits, mut pos, mut wounds) = (Vec::new(), Vec::new(), Vec::new());
            for m in u["models"].as_array().unwrap() {
                kits.push(Kit { weapons: vec![0], equipment: 0, wounds_max: m["wounds_max"].as_i64().unwrap() });
                let p = m["pos"].as_array().unwrap();
                pos.push([p[0].as_f64().unwrap() as f32 as f64, p[1].as_f64().unwrap() as f32 as f64, p[2].as_f64().unwrap() as f32 as f64]);
                wounds.push(m["wounds"].as_i64().unwrap());
            }
            let want: Vec<usize> = u["expected"].as_array().unwrap().iter().map(|x| x.as_u64().unwrap() as usize).collect();
            assert_eq!(casualty_order_of(&kits, &pos, &wounds, true), want, "{}: the table's order", u["name"]);
            if casualty_order_of(&kits, &pos, &wounds, false) != want {
                differing += 1;
                names.push(u["name"].to_string());
            }
        }
        assert!(differing > 0, "the fixture must hold shapes where the f64 reading differs, or it proves nothing");
        assert!(names.iter().any(|n| n.contains("line 6")), "the six-line (the probe's case) is one of them: {names:?}");
    }

    /// Round 1" bases at (x in, height in) - the group the table's door hands `chain_order_over`.
    fn bodies(at: &[(f64, f64)]) -> Vec<ChainBase> {
        at.iter().map(|&(x, y)| ChainBase { p: [x * IN2M, y * IN2M, 0.0], shape: BaseShape::Round, r: 0.5 * IN2M }).collect()
    }

    /// Ported from coherency_checker_test.gd (LinkTable what-if): the middle body of a 0.9" chain is the bridge, so the
    /// value order's first pick moves to an end; a wounded Tough lead is taken anyway (p.14, no choice).
    #[test]
    fn the_chain_pick_keeps_the_bridge_and_still_finishes_a_wounded_tough() {
        let line = bodies(&[(0.0, 0.0), (1.9, 0.0), (3.8, 0.0)]);
        assert_eq!(chain_order_over(&line, vec![1, 0, 2], &[false; 3], 9.0, None), vec![0, 1, 2]);
        assert_eq!(chain_order_over(&line, vec![1, 0, 2], &[false, true, false], 9.0, None), vec![1, 0, 2]);
        assert_eq!(chain_order_over(&line, vec![1, 0, 2], &[false; 3], 9.0, Some(0)), vec![1, 0, 2], "no picks: value order");
    }

    /// Ported from coherency_checker_test.gd: the 0.01" tape slack absorbs a 1.004" hair but not a 1.05" gap, and a
    /// height step over 1" links at 3".
    #[test]
    fn the_chain_pick_reads_the_tape_slack_and_the_elevated_link() {
        assert_eq!(chain_order_over(&bodies(&[(0.0, 0.0), (2.004, 0.0), (4.0, 0.0)]), vec![2, 0, 1], &[false; 3], 9.0, None)[0], 2);
        assert_eq!(chain_order_over(&bodies(&[(0.0, 0.0), (2.05, 0.0), (4.05, 0.0)]), vec![2, 0, 1], &[false; 3], 9.0, None)[0], 0);
        assert_eq!(chain_order_over(&bodies(&[(0.0, 0.0), (3.5, 1.5), (5.4, 1.5)]), vec![2, 0, 1], &[false; 3], 9.0, None)[0], 2);
        assert_eq!(chain_order_over(&bodies(&[(0.0, 0.0), (3.5, 0.0), (5.4, 0.0)]), vec![2, 0, 1], &[false; 3], 9.0, None)[0], 0);
    }

    /// Firefight step 5: `chain_casualty_order` reads `rules::book(..).chain_in`.
    /// Removing the cheap side-branch leaves a 6.6 in line: coherent at gf 9 in, incoherent at gff 6 in.
    #[test]
    fn chain_casualty_order_reads_book_chain() {
        use crate::state::{ProfileCache, Profiles};
        use std::rc::Rc;
        let run = |sys: &str| {
            let p: crate::state::Profile = serde_json::from_value(serde_json::json!({
                "unit_id": "u0", "name": "u0", "quality": 4, "defense": 4,
                "model_count": 6, "game_system": sys,
            })).unwrap();
            let mut idx = HashMap::new();
            idx.insert("u0".to_string(), 0);
            let mut cache = ProfileCache::new(Rc::new(Profiles { list: vec![p], index: idx }));
            let mut st = crate::io::state_from_json(&serde_json::json!({
                "round": 1, "rounds_total": 4,
                "units": { "u0": {
                    "player": 1, "alive": 6,
                    "positions": [
                        [0.0, 0.0, 0.0],
                        [1.9 * IN2M, 0.0, 0.0],
                        [3.8 * IN2M, 0.0, 0.0],
                        [5.7 * IN2M, 0.0, 0.0],
                        [7.6 * IN2M, 0.0, 0.0],
                        [3.8 * IN2M, 0.0, 1.5 * IN2M],
                    ],
                    "radii": vec![0.5 * IN2M; 6],
                    "wounds": vec![1; 6],
                }}
            }).to_string(), &mut cache, &mut None).unwrap();
            st.kits = vec![Rc::new(vec![
                Kit { weapons: vec![0], equipment: 0, wounds_max: 1 },
                Kit { weapons: vec![0], equipment: 0, wounds_max: 1 },
                Kit { weapons: vec![0], equipment: 0, wounds_max: 1 },
                Kit { weapons: vec![0], equipment: 0, wounds_max: 1 },
                Kit { weapons: vec![0], equipment: 0, wounds_max: 1 },
                Kit { weapons: vec![], equipment: 0, wounds_max: 1 },
            ])];
            chain_casualty_order(&st, 0, Some(1), 0).unwrap()
        };
        assert_eq!(run("gf")[0], 5, "gf 9 in chain keeps the 6.6 in line coherent, picking cheap slot 5");
        assert_ne!(run("gff")[0], 5, "gff 6 in chain rejects slot 5 because the 6.6 in line exceeds 6 in");
    }

    /// A line of `kits.len()` models of `sys` 1" apart (each at full wounds), `wounds` landed through `land_wounds_with`
    /// (tray-exact) at `epoch`. Returns each survivor as (its x in inches = its capture slot, its wounds left).
    fn line_after(sys: &str, kits: Vec<Kit>, wounds: i64, epoch: u32) -> Vec<(i64, i64)> {
        use crate::state::{ProfileCache, Profiles};
        use std::rc::Rc;
        let n = kits.len();
        let p: crate::state::Profile = serde_json::from_value(serde_json::json!({
            "unit_id": "u0", "name": "u0", "quality": 4, "defense": 4, "model_count": n, "game_system": sys,
        })).unwrap();
        let mut cache = ProfileCache::new(Rc::new(Profiles { list: vec![p], index: HashMap::from([("u0".to_string(), 0)]) }));
        let mut st = crate::io::state_from_json(&serde_json::json!({
            "round": 1, "rounds_total": 4,
            "units": { "u0": {
                "player": 1, "alive": n,
                "positions": (0..n).map(|i| [i as f64 * IN2M, 0.0, 0.0]).collect::<Vec<_>>(),
                "radii": vec![0.5 * IN2M; n],
                "wounds": kits.iter().map(|k| k.wounds_max).collect::<Vec<_>>(),
            }}
        }).to_string(), &mut cache, &mut None).unwrap();
        st.kits = vec![Rc::new(kits)];
        crate::sim::land_wounds_with(&mut st, 0, wounds, true, epoch);
        st.positions[0].iter().zip(&st.wounds[0]).map(|(p, &w)| ((p[0] / IN2M).round() as i64, w)).collect()
    }

    /// Five Tough(1) models; slot 2 carries the banner (two equipment items: the most valuable).
    fn banner_line() -> Vec<Kit> {
        (0..5).map(|i| Kit { weapons: vec![0], equipment: if i == 2 { 2 } else { 0 }, wounds_max: 1 }).collect()
    }

    fn slots(v: &[(i64, i64)]) -> Vec<i64> {
        v.iter().map(|&(x, _)| x).collect()
    }

    /// EPOCH_131_REGIMENT_BACK_ROW, AoF: Regiments 3.5.1 p.9 "remove one model as a casualty from the back row": an `aofr`
    /// unit (a regiment on the table) loses its highest capture slots first, the table's `Regiment.alive_mask_for_wounds`
    /// order. Below 131 the casualty rank took the line's cheap ends (slots 0 and 4) and kept the banner; other systems
    /// keep the rank at every epoch.
    #[test]
    fn a_regiment_loses_its_back_row_first_from_epoch_131() {
        use crate::acts::{EPOCH_130_SPEED_FEAT_FAMILY as OLD, EPOCH_131_REGIMENT_BACK_ROW as NEW};
        assert_eq!(slots(&line_after("aofr", banner_line(), 2, OLD)), vec![1, 2, 3], "old leg: the rank's cheap ends");
        assert_eq!(slots(&line_after("aofr", banner_line(), 2, NEW)), vec![0, 1, 2], "131: the back row (slots 4, 3) goes first");
        assert_eq!(slots(&line_after("aofr", banner_line(), 4, NEW)), vec![0], "131: the banner goes when its turn comes");
        assert_eq!(slots(&line_after("aof", banner_line(), 2, NEW)), vec![1, 2, 3], "aof is no regiment: the rank stays");
    }

    /// EPOCH_131_REGIMENT_BACK_ROW: a lone `aofr` model (a Hero alone is a regiment of one on the table) soaks its wounds
    /// and dies at its Tough; a mixed-weapon regiment (a Tough(3) champion on slot 0, a rare weapon at the back on slot 3)
    /// still loses its back row first, the rare weapon included (the casualty rank would keep it and take a plain model),
    /// the rearmost model soaking until it dies, as the table's pool does (`Regiment.wounds_on_model`).
    #[test]
    fn a_lone_regiment_model_and_a_mixed_weapon_regiment_land_back_row_first_at_131() {
        use crate::acts::EPOCH_131_REGIMENT_BACK_ROW as NEW;
        let hero = || vec![Kit { weapons: vec![0], equipment: 1, wounds_max: 3 }];
        assert_eq!(line_after("aofr", hero(), 2, NEW), vec![(0, 1)], "the lone hero keeps 1 of 3 wounds");
        assert_eq!(line_after("aofr", hero(), 3, NEW), vec![], "the lone hero dies at its Tough");
        let mixed = || vec![
            Kit { weapons: vec![0], equipment: 1, wounds_max: 3 },
            Kit { weapons: vec![0], equipment: 0, wounds_max: 1 },
            Kit { weapons: vec![0], equipment: 0, wounds_max: 1 },
            Kit { weapons: vec![1], equipment: 0, wounds_max: 1 },
        ];
        assert_eq!(line_after("aofr", mixed(), 1, NEW), vec![(0, 3), (1, 1), (2, 1)], "the rare weapon at the back dies first");
        assert_eq!(line_after("aofr", mixed(), 4, NEW), vec![(0, 2)], "the champion, last, soaks the rest");
    }

    #[test]
    fn wound_alloc_options_blocks_joined_hero_until_host_depleted_and_tracks_kills() {
        use crate::acts::EPOCH_137_TOUGH_OWNER_PICKS as E137;
        let models = vec![
            WoundAllocModel { wounds: 1, wounds_max: 1, hero: false },
            WoundAllocModel { wounds: 1, wounds_max: 1, hero: false },
            WoundAllocModel { wounds: 3, wounds_max: 3, hero: true },
        ];
        let o0 = wound_alloc_options(&models, &[], E137);
        assert_eq!(o0.legal, vec![0, 1]);
        assert_eq!(o0.hero_blocked, vec![2]);
        assert_eq!(o0.kills, vec![0, 1]);
        assert_eq!(o0.total_remaining, 5);
        assert_eq!(o0.tough_lead, None);

        // An invalid hero pick while a host model stands is ignored.
        let o1 = wound_alloc_options(&models, &[0, 2], E137);
        assert_eq!(o1.remaining, vec![0, 1, 3]);
        assert_eq!(o1.legal, vec![1]);
        assert_eq!(o1.hero_blocked, vec![2]);
        assert_eq!(o1.kills, vec![1]);

        // Once both host models are depleted by partial picks, the hero unlocks immediately.
        let o2 = wound_alloc_options(&models, &[0, 1], E137);
        assert_eq!(o2.remaining, vec![0, 0, 3]);
        assert_eq!(o2.legal, vec![2]);
        assert!(o2.hero_blocked.is_empty());
        assert!(o2.kills.is_empty());
        assert_eq!(o2.total_remaining, 3);

        // Two wounds on the Tough(3) hero leave 1 wound (next click kills); third depletes all slots.
        let o3 = wound_alloc_options(&models, &[0, 1, 2, 2], E137);
        assert_eq!(o3.remaining, vec![0, 0, 1]);
        assert_eq!(o3.legal, vec![2]);
        assert_eq!(o3.kills, vec![2]);
        let o4 = wound_alloc_options(&models, &[0, 1, 2, 2, 2], E137);
        assert!(o4.legal.is_empty());
        assert_eq!(o4.total_remaining, 0);
    }

    #[test]
    fn wound_alloc_options_tracks_tough_priority_and_dead_skip() {
        use crate::acts::EPOCH_137_TOUGH_OWNER_PICKS as E137;
        let tough_wall = vec![
            WoundAllocModel { wounds: 3, wounds_max: 3, hero: false },
            WoundAllocModel { wounds: 3, wounds_max: 3, hero: false },
            WoundAllocModel { wounds: 3, wounds_max: 3, hero: false },
        ];
        let fresh = wound_alloc_options(&tough_wall, &[], E137);
        assert_eq!(fresh.tough_lead, None);
        assert!(fresh.tough_blocked.is_empty());
        assert_eq!(fresh.total_remaining, 9);

        let after_one = wound_alloc_options(&tough_wall, &[2], E137);
        assert_eq!(after_one.remaining, vec![3, 3, 2]);
        assert_eq!(after_one.tough_lead, Some(2));
        assert_eq!(after_one.tough_blocked, vec![0, 1]);
        assert!(after_one.kills.is_empty());

        let pre_137 = wound_alloc_options(&tough_wall, &[2], E137 - 1);
        assert_eq!(pre_137.tough_lead, None);
        assert!(pre_137.tough_blocked.is_empty());

        // Depleting slot 2 removes it from legal (extra clicks on 2 or out-of-range 99 are skipped)
        // and clears Tough continuation until another Tough model is wounded.
        let depleted = wound_alloc_options(&tough_wall, &[2, 2, 2, 2, 99], E137);
        assert_eq!(depleted.remaining, vec![3, 3, 0]);
        assert_eq!(depleted.legal, vec![0, 1]);
        assert_eq!(depleted.tough_lead, None);
        assert!(depleted.tough_blocked.is_empty());

        // Mixed Tough(3) + non-Tough(1) host + already-wounded Tough(3) hero:
        // wounded Tough(3) host blocks only the OTHER Tough(3) host, not the 1W non-Tough model;
        // a wounded joined hero never becomes tough_lead.
        let mixed = vec![
            WoundAllocModel { wounds: 3, wounds_max: 3, hero: false },
            WoundAllocModel { wounds: 3, wounds_max: 3, hero: false },
            WoundAllocModel { wounds: 1, wounds_max: 1, hero: false },
            WoundAllocModel { wounds: 2, wounds_max: 3, hero: true },
        ];
        let om0 = wound_alloc_options(&mixed, &[], E137);
        assert_eq!(om0.tough_lead, None);
        assert_eq!(om0.hero_blocked, vec![3]);
        let om1 = wound_alloc_options(&mixed, &[0], E137);
        assert_eq!(om1.tough_lead, Some(0));
        assert_eq!(om1.tough_blocked, vec![1]);
    }
}
