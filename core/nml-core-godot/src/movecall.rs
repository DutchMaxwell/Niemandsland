//! The move door (one-core-move B1): `NmlCore.unit_move` solves one automatic move of a unit with the core's own executor
//! (`mv::step::MoveRules` - the chain self-play moves with), checks where it lands with the core's legality checker
//! (`mv::legal`, D-PAR1 item 4) and answers what the table lands and logs. Reads only: the table lands the positions with
//! its own writer (and broadcast). No rule is re-implemented here. The distance clause of D-PAR1 item 4 is the executor's own
//! budget (`budget_in`, the band after the Difficult cap); `legal::beyond_allowance` is not read here.
use crate::actcall::not_ok;
use crate::plain;
use godot::prelude::*;
use nml_core::mv::legal;
use nml_core::mv::step::{Landing, MoveNotes, MoveRules};
use nml_core::state::State;
use nml_core::terrain::Terrain;
use nml_core::{geom, IN2M};

/// Base contact (`legal`'s and `SeparationChecker`'s epsilon), inches.
const CONTACT_IN: f64 = 0.05;

/// `AiDecision.Action.CHARGE` / `CoreActivation.CAP_CHARGE`: the one kind the core solves as a charge.
pub const CHARGE: i64 = 3;
/// `CoreActivation.KIND_SEPARATION`: the charger's 1" back-off after a melee neither side lost (GF 3.6 consolidation).
pub const SEPARATION: i64 = 5;

/// One door question, as `NmlCore.unit_move` takes it.
pub struct Ask<'a> {
    pub unit: &'a str,
    pub kind: i64,
    pub dest: Vector3,
    pub target: &'a str,
    pub band_in: f64,
    pub fast: bool,
    pub guard: i64,
    pub rules_epoch: u32,
    pub player: bool,
}

/// The door's answer for `ask` on `state` (the board before the move): `charge_move` + `snap_charge` for a charge, else
/// `plain_move` (or `plain_move_player` when `ask.player` is set) toward `dest`. `ok` false with `reason` when the move
/// cannot be solved or its landing breaks a rule the start did not already break (`illegal` names each, `illegal_kept`
/// counts the ones it kept); the table then holds the unit.
pub fn unit_move_of(state: &State, t: &Terrain, ask: &Ask) -> VarDictionary {
    let Some(&si) = state.roster.index.get(ask.unit) else { return not_ok(&format!("unknown unit {}", ask.unit)) };
    if !ask.band_in.is_finite() || ask.band_in < 0.0 {
        return not_ok("band_in must be a finite nonnegative number of inches");
    }
    let rules = MoveRules { rules_epoch: ask.rules_epoch };
    let mut snap_in = None;
    let land = if ask.kind == CHARGE {
        let Some(&ti) = state.roster.index.get(ask.target) else { return not_ok(&format!("unknown target {}", ask.target)) };
        rules.charge_move(state, t, si, ti, ask.band_in, true, ask.fast, ask.guard).map(|mut l| {
            snap_in = l.snap_charge(state, ti, ask.rules_epoch);
            l
        })
    } else if ask.player {
        rules.plain_move_player(state, t, si, [ask.dest.x, ask.dest.y, ask.dest.z], ask.band_in, true, ask.fast, ask.guard)
    } else {
        rules.plain_move(state, t, si, [ask.dest.x, ask.dest.y, ask.dest.z], ask.band_in, true, ask.fast, ask.guard)
    };
    let Some(land) = land else { return not_ok("the move needs a board and live models") };
    // The door refuses what the landing ADDS: a rule the board already broke where the unit stood (a unit torn by its
    // casualties, a model left within 1" of an enemy) is not the move's - the table's invariant, a move never CREATES a
    // tear (GF p.7). Coherency matches by host unit (resolving joined heroes), overlap/enemy_within_1in by the same other unit.
    let mut units: Vec<usize> = land.movers.iter().map(|m| m.unit).collect();
    units.sort_unstable();
    units.dedup();
    let before = legal::rest_illegal(state, t, &units, ask.rules_epoch);
    let host_of = |u: usize| state.attached_to.get(u).copied().flatten().unwrap_or(u);
    let same_pre = |b: &legal::Illegal, i: &legal::Illegal| {
        b.kind == i.kind && match i.kind {
            "coherency" => host_of(b.unit) == host_of(i.unit),
            "overlap" | "enemy_within_1in" => b.unit == i.unit && b.model == i.model
                && b.other.map(|(v, _)| v) == i.other.map(|(v, _)| v),
            _ => b.unit == i.unit && b.model == i.model,
        }
    };
    // Two book clauses the checker does not read: a charge ends in coherency "or as close as possible" (the table's #183
    // note), and the separation moves back by 1" from the unit it fought, so ending a hair inside 1" of it is the book's.
    let fought = |v: usize| land.movers.iter().any(|m| (0..state.positions[v].len()).any(|j| geom::pair_gap_m(
        geom::to_f32(state.positions[m.unit][m.model]), state.radii[m.unit][m.model], state.base_shape(m.unit),
        geom::to_f32(state.positions[v][j]), state.radii[v][j], state.base_shape(v)) / IN2M <= CONTACT_IN));
    let (kept, illegal): (Vec<_>, Vec<_>) = legal::move_illegal(state, t, &land, ask.rules_epoch).into_iter().partition(|i| before.iter()
        .any(|b| same_pre(b, i))
        || (ask.kind == CHARGE && i.kind == "coherency")
        || (ask.kind == SEPARATION && i.kind == "enemy_within_1in" && i.other.is_some_and(|(v, _)| fought(v))));
    let mut d = answer(state, t, &land);
    d.set("snap_in", &snap_in.map_or(Variant::nil(), |v| v.to_variant()));
    d.set("illegal", &plain::variant_of(&legal::illegal_json(state, &illegal)));
    d.set("illegal_kept", kept.len() as i64);
    d.set("ok", illegal.is_empty());
    d.set("reason", if illegal.is_empty() { "" } else { "the landing breaks a rule" });
    d
}

/// Charge declaration gate (one-core-move MV-9b): asks `MoveRules::charge_reach` (the core menu's own predicate) whether
/// `unit`'s executable charge corridor reaches base contact with `target` within `band_in` at `rules_epoch`.
pub fn charge_reach_of(state: &State, t: &Terrain, unit: &str, target: &str, band_in: f64, rules_epoch: u32) -> VarDictionary {
    let Some(&si) = state.roster.index.get(unit) else { return not_ok(&format!("unknown unit {unit}")) };
    let Some(&ti) = state.roster.index.get(target) else { return not_ok(&format!("unknown target {target}")) };
    if !band_in.is_finite() || band_in < 0.0 {
        return not_ok("band_in must be a finite nonnegative number of inches");
    }
    let Some(r) = (MoveRules { rules_epoch }).charge_reach(state, t, si, ti, band_in, true) else {
        return not_ok("the charge probe needs a board and live models");
    };
    let reason = if r.reaches {
        String::new()
    } else if r.failed_clauses == "overlap" {
        "charge placement fails overlap".to_string()
    } else {
        format!("executable corridor cannot reach base contact within {:.1}\"", r.band_in_used)
    };
    let mut d = VarDictionary::new();
    d.set("ok", true);
    d.set("reaches", r.reaches);
    d.set("band_in_used", r.band_in_used);
    d.set("arc_in", r.arc_in);
    d.set("remaining_in", r.remaining_in);
    d.set("residual_in", r.residual_in);
    d.set("failed_clauses", r.failed_clauses.as_str());
    d.set("reason", reason.as_str());
    d
}

/// Positions per unit key (the mover and its joined heroes, alive order), the published trails (world metres, mover
/// order, ending where each model lands), the move's numbers and the table's notes (`Landing::notes`).
fn answer(state: &State, t: &Terrain, land: &Landing) -> VarDictionary {
    let mut units = VarDictionary::new();
    let mut trails = VarArray::new();
    let mut ids = VarArray::new();
    let mut heights = PackedFloat32Array::new();
    for (i, (m, p)) in land.movers.iter().zip(&land.end).enumerate() {
        let key = state.key(m.unit);
        let end = Vector3::new(p[0], p[1], p[2]);
        let mut list = units.get(key).map(|v| v.to::<VarArray>()).unwrap_or_default();
        list.push(&end.to_variant());
        units.set(key, &list);
        let y = state.positions[m.unit][m.model][1] as f32;
        let mut path = PackedVector3Array::new();
        for q in land.trails.get(i).map_or(&[][..], |l| l.as_slice()) {
            let w = t.from_inch(*q, y);
            path.push(Vector3::new(w[0], w[1], w[2]));
        }
        if path.as_slice().last().is_none_or(|q| q.distance_to(end) > 1e-6) {
            path.push(end);
        }
        trails.push(&path.to_variant());
        ids.push(&GString::from(&format!("{key}:{}", m.model)).to_variant());
        // The tier a model climbed onto (a generated board's heights live in the core's terrain, not the overlay's).
        heights.push((t.tier_in_at(f64::from(p[0]) / IN2M, f64::from(p[2]) / IN2M) * IN2M) as f32);
    }
    let mut d = VarDictionary::new();
    d.set("units", &units);
    d.set("trails", &trails);
    d.set("model_ids", &ids);
    d.set("heights", &heights);
    d.set("budget_in", land.budget_in);
    d.set("arc_in", land.arc_in);
    d.set("climb_in", land.climb_in);
    d.set("sidestep_spent", land.sidestep_spent);
    d.set("notes", &notes_of(&land.notes));
    d
}

fn notes_of(n: &MoveNotes) -> VarDictionary {
    let mut d = VarDictionary::new();
    d.set("flier_cut", n.flier_cut as i64);
    d.set("wall_kept", n.wall_kept as i64);
    d.set("container_cut", n.container_cut as i64);
    d.set("charge_cut", n.charge_cut as i64);
    d.set("charge_torn", n.charge_torn);
    d.set("stall_through", n.stall_through);
    if let Some((toll, cap)) = n.stall_toll {
        d.set("stall_toll", toll);
        d.set("stall_cap", cap);
    }
    if let Some(det) = n.detour {
        let mut x = VarDictionary::new();
        x.set("shift_in", det.shift_in);
        x.set("reach_in", det.reach_in);
        x.set("of_in", det.of_in);
        x.set("toll", det.toll);
        x.set("ruins", det.ruins);
        d.set("detour", &x);
    }
    d.set("goal_in_danger", n.goal_in_danger);
    d.set("goal_in_unstable", n.goal_in_unstable);
    d.set("dangerous_models", n.dangerous_models as i64);
    d.set("stood", n.stood as i64);
    d.set("debuff", n.debuff);
    d.set("dangerous_dice", n.dangerous_dice);
    d.set("unstable", n.unstable);
    d
}
