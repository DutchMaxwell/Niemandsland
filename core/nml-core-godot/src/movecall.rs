//! The move door (one-core-move B1): `NmlCore.unit_move` solves one automatic move of a unit with the core's own executor
//! (`mv::step::MoveRules` - the chain self-play moves with), checks where it lands with the core's legality checker
//! (`mv::legal`, D-PAR1 item 4) and answers what the table lands and logs. Reads only: the table lands the positions with
//! its own writer (and broadcast). No rule is re-implemented here. The distance clause of D-PAR1 item 4 is the executor's own
//! budget (`budget_in`, the band after the Difficult cap); `legal::beyond_allowance` is not read here.
use crate::actcall::not_ok;
use crate::plain;
use godot::prelude::*;
use nml_core::mv::legal;
use nml_core::gate;
use nml_core::mv::charge_band::ChargeBand;
use nml_core::mv::step::{ChargeReach, Landing, MoveNotes, MoveRules};
use nml_core::state::State;
use nml_core::terrain::Terrain;
use nml_core::IN2M;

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
    pub band_in: &'a Variant,
    pub fast: bool,
    pub guard: i64,
    pub rules_epoch: u32,
    pub player: bool,
}

/// The distance of a charge as the table hands it over: inches for the whole unit, or `{unit key: inches}` where a joined Hero and his squad
/// go each their own (`activation_bands`' `charge_own`). The error names a distance that is no finite
/// nonnegative number, or who of `si`'s living members is missing or does not belong to them.
pub fn given(state: &State, si: usize, rules_epoch: u32, band: &Variant) -> Result<ChargeBand, String> {
    let inches = |v: &Variant| v.try_to::<f64>().or_else(|_| v.try_to::<i64>().map(|i| i as f64)).ok().filter(|x| x.is_finite() && *x >= 0.0);
    let Ok(own) = band.try_to::<VarDictionary>() else { return inches(band).map(Into::into).ok_or(NO_BAND.into()) };
    let own = own.iter_shared().map(|(unit, v)| {
        let u = state.roster.index.get(unit.to_string().as_str()).ok_or(format!("{unit} does not charge with {}", state.key(si)))?;
        Ok((*u, inches(&v).ok_or(NO_BAND)?))
    }).collect::<Result<Vec<_>, String>>()?;
    nml_core::model_allowance::charge_of_members(state, si, rules_epoch, own)
}

/// `given` for a move: members with the same distance move as one.
pub fn band_of(state: &State, si: usize, rules_epoch: u32, band: &Variant) -> Result<ChargeBand, String> {
    if let Some(v) = band.try_to::<VarDictionary>().ok().and_then(|d| d.get(-1)) {
        if !nml_core::acts::rule_on(rules_epoch, nml_core::acts::PENDING_EPOCH_SPEED_DEBUFF_MODEL) { return Err(NO_BAND.into()); }
        let limits = v.try_to::<PackedFloat64Array>().map_err(|_| NO_BAND)?;
        return ChargeBand::from_models(state, si, limits.as_slice()).ok_or(NO_BAND.into());
    }
    given(state, si, rules_epoch, band).map(|b| if b.own.is_empty() { b } else { ChargeBand::of_members(b.own) })
}

pub const NO_BAND: &str = "band_in must be a finite nonnegative number of inches";

/// The door's answer for `ask` on `state` (the board before the move): `charge_move` + `snap_charge` for a charge, else
/// `plain_move` (or `plain_move_player` when `ask.player` is set) toward `dest`. `ok` false with `reason` when the move
/// cannot be solved or its landing breaks a rule the start did not already break (`illegal` names each, `illegal_kept`
/// counts the ones it kept); the table then holds the unit.
pub fn unit_move_of(state: &State, t: &Terrain, ask: &Ask) -> VarDictionary {
    let Some(&si) = state.roster.index.get(ask.unit) else { return not_ok(&format!("unknown unit {}", ask.unit)) };
    let band = match band_of(state, si, ask.rules_epoch, ask.band_in) { Ok(band) => band, Err(why) => return not_ok(&why) };
    let rules = MoveRules { rules_epoch: ask.rules_epoch };
    let (mut snap_in, mut close_in) = (None, 0);
    let land = if ask.kind == CHARGE {
        let Some(&ti) = state.roster.index.get(ask.target) else { return not_ok(&format!("unknown target {}", ask.target)) };
        charge_landing(state, t, si, ti, &band, ask.fast, ask.guard, ask.rules_epoch).map(|(l, snap, n)| {
            (snap_in, close_in) = (snap, n);
            l
        })
    } else if ask.player {
        rules.plain_move_player(state, t, si, [ask.dest.x, ask.dest.y, ask.dest.z], band.far_in, true, ask.fast, ask.guard)
    } else {
        rules.plain_move(state, t, si, [ask.dest.x, ask.dest.y, ask.dest.z], band.far_in, true, ask.fast, ask.guard)
    };
    let Some(mut land) = land else { return not_ok("the move needs a board and live models") };
    let only_turned = land.settle_block_turn(state, ask.kind, ask.rules_epoch);
    // The door refuses what the landing ADDS (`legal::move_new_illegal`): a rule the board already broke where the unit
    // stood is not the move's - the table's invariant, a move never CREATES a tear (GF p.7).
    let (kept, illegal) = legal::move_new_illegal(state, t, &land, ask.kind == CHARGE, ask.kind == SEPARATION, ask.rules_epoch);
    let mut d = answer(state, t, &land);
    d.set("only_turned", only_turned);
    d.set("snap_in", &snap_in.map_or(Variant::nil(), |v| v.to_variant()));
    d.set("close_in", close_in as i64);
    if !land.notes.models.is_empty() {
        let limits: PackedFloat64Array = land.notes.models.iter().map(|(_, b)| b.min(land.budget_in)).collect();
        d.set("model_limits", &limits);
    }
    if !land.notes.own.is_empty() {
        d.set("budget_own", &crate::actcall::own_of(state, &land.notes.own));
    }
    d.set("illegal", &plain::variant_of(&legal::illegal_json(state, &illegal)));
    d.set("illegal_kept", kept.len() as i64);
    // The Regroup's AI pick (Advance, then Rush) asks whether the landing leaves the unit out of coherency, kept or new.
    d.set("torn", kept.iter().chain(&illegal).any(|i| i.kind == "coherency"));
    d.set("ok", illegal.is_empty());
    d.set("reason", if illegal.is_empty() { "" } else { "the landing breaks a rule" });
    d
}

/// The door's answer for an Aircraft's mandatory straight run (one-core-move MV-6, GF 3.6.1 p.2 Aircraft): the core's
/// `aircraft_landing` along `heading` (XZ) for `move_in` inches inside the table's `half_m` (world metres), judged by the
/// same legality checker as `unit_move_of`, in the same answer shape. An Aircraft ignores terrain while stopping, so no
/// tier floor is answered (`heights` empty) and each trail is the model's straight start-end pair.
#[allow(clippy::too_many_arguments)]
pub fn aircraft_move_of(state: &State, t: &Terrain, unit: &str, heading: [f32; 2], move_in: f64, half_m: [f64; 2],
    rules_epoch: u32, mut bases: Vec<nml_core::combat::ContactBase>) -> VarDictionary {
    let Some(&si) = state.roster.index.get(unit) else { return not_ok(&format!("unknown unit {unit}")) };
    if !move_in.is_finite() || move_in < 0.0 {
        return not_ok("move_in must be a finite nonnegative number of inches");
    }
    let live = nml_core::acts::rule_on(rules_epoch, nml_core::acts::EPOCH_199_MARK_GRANTS);
    let land = nml_core::mv::step::aircraft_landing(state, si, heading, move_in, half_m, live.then_some(&bases));
    if live {
        for (b, p) in bases.iter_mut().zip(&land.end) { b.at = nml_core::geom::to_f64(*p); }
        if bases.len() != land.end.len() || !nml_core::mv::step::aircraft_on_board(&bases, half_m) {
            return not_ok("Aircraft base crosses the table edge");
        }
    }
    let (kept, mut illegal) = legal::move_new_illegal(state, t, &land, false, false, rules_epoch);
    // Aircraft use the exact turned bases above (legacy recordings used centres), not the generic bounding circle.
    illegal.retain(|i| !(i.kind == "off_board" && land.movers.iter().any(|m| m.unit == i.unit && m.model == i.model)));
    let mut d = answer(state, t, &land);
    let mut trails = VarArray::new();
    for (m, p) in land.movers.iter().zip(&land.end) {
        let a = state.positions[m.unit][m.model];
        let path = PackedVector3Array::from(&[Vector3::new(a[0] as f32, a[1] as f32, a[2] as f32), Vector3::new(p[0], p[1], p[2])][..]);
        trails.push(&path.to_variant());
    }
    d.set("trails", &trails);
    d.set("heights", &PackedFloat32Array::new());
    d.set("snap_in", &Variant::nil());
    d.set("close_in", 0i64);
    d.set("illegal", &plain::variant_of(&legal::illegal_json(state, &illegal)));
    d.set("illegal_kept", kept.len() as i64);
    d.set("torn", kept.iter().chain(&illegal).any(|i| i.kind == "coherency"));
    d.set("ok", illegal.is_empty());
    d.set("reason", if illegal.is_empty() { "" } else { "the landing breaks a rule" });
    d
}

/// A charge's landing as the search plays it: `charge_move` + `snap_charge`, then the charge close-in (GF / AoF 3.6 Charge
/// Moves, `EPOCH_113_CHARGE_CLOSE_IN`): every charging model not yet in base contact moves from where it stood into contact,
/// or as close as possible, keeping coherency. The door judges THIS landing, so a charge the snap left short inside the
/// target's 1" is finished, not refused; the close-in at the melee then finds the models in contact. A close-in whose
/// landing the judge refuses (no model reaches contact, so the rest stand inside the target's 1") is not taken: the door
/// answers the landing before it, as before. Returns the landing, the snap (inches) and the models the close-in moved.
#[allow(clippy::too_many_arguments)]
pub fn charge_landing(state: &State, t: &Terrain, si: usize, ti: usize, band: impl Into<ChargeBand>, fast: bool, guard: i64, rules_epoch: u32)
    -> Option<(Landing, Option<f64>, usize)> {
    let mut land = MoveRules { rules_epoch }.charge_move(state, t, si, ti, band, true, fast, guard)?;
    let snap = land.snap_charge_on(state, t, si, ti, rules_epoch);
    MoveRules { rules_epoch }.close_charge(state, t, &mut land, si, ti);
    let n = land.notes.closed_in;
    Some((land, snap, n))
}

/// Charge declaration gate (one-core-move MV-9b): asks `MoveRules::charge_reach` (the core menu's own predicate) whether
/// `unit`'s executable charge corridor reaches base contact with `target` within `band_in` at `rules_epoch`.
pub fn charge_reach_of(state: &State, t: &Terrain, unit: &str, target: &str, band_in: &Variant, rules_epoch: u32) -> VarDictionary {
    let Some(&si) = state.roster.index.get(unit) else { return not_ok(&format!("unknown unit {unit}")) };
    let Some(&ti) = state.roster.index.get(target) else { return not_ok(&format!("unknown target {target}")) };
    let band = match band_of(state, si, rules_epoch, band_in) { Ok(band) => band, Err(why) => return not_ok(&why) };
    let Some(r) = (MoveRules { rules_epoch }).charge_reach(state, t, si, ti, &band, true) else {
        return not_ok(NO_PROBE);
    };
    let mut d = VarDictionary::new();
    d.set("ok", true);
    d.set("reaches", r.reaches);
    d.set("band_in_used", r.band_in_used);
    d.set("arc_in", r.arc_in);
    d.set("remaining_in", r.remaining_in);
    d.set("residual_in", r.residual_in);
    d.set("failed_clauses", r.failed_clauses.as_str());
    d.set("reason", reach_reason(&r).as_str());
    d
}

const NO_PROBE: &str = "the charge probe needs a board and live models";

/// Why a charge corridor does not reach ("" when it does).
fn reach_reason(r: &ChargeReach) -> String {
    if r.reaches {
        String::new()
    } else if r.failed_clauses == "overlap" {
        "charge placement fails overlap".to_string()
    } else {
        format!("executable corridor cannot reach base contact within {:.1}\"", r.band_in_used)
    }
}

/// The charge declaration gate (`NmlCore.charge_gate`): the rule clauses of `gate::charge_clauses` (Aircraft, the band, the
/// p.11 difficult cap), each judged on its own, then - only when all three pass and `probe` is set - the executable
/// corridor (`MoveRules::charge_reach`, the `charge_reach` door's predicate). `band_in` carries the caller's Melee Shrouding
/// and attackers-side Rapid Charge Mark, `gap_in` its nearest base-to-base gap, `from` / `to` the two unit centres (world
/// metres). `clause` names the first that fails ("aircraft", "band", "difficult", "corridor"; "" = legal); the corridor
/// reads as the table's probe (`reachable`, `effective_band_in`, `arc_in`, `remaining_in`, `residual_in`, `failed_clauses`,
/// `reason`; `probed` false = not run, `reachable` true).
#[allow(clippy::too_many_arguments)]
pub fn charge_gate_of(state: &State, t: &Terrain, unit: &str, target: &str, band_in: &Variant, gap_in: f64, from: Vector3,
    to: Vector3, probe: bool, rules_epoch: u32) -> VarDictionary {
    let Some(&si) = state.roster.index.get(unit) else { return not_ok(&format!("unknown unit {unit}")) };
    let Some(&ti) = state.roster.index.get(target) else { return not_ok(&format!("unknown target {target}")) };
    let band = match band_of(state, si, rules_epoch, band_in) { Ok(band) => band, Err(why) => return not_ok(&why) };
    let c = gate::charge_clauses(state, t, si, ti, &band, gap_in, [from.x, from.y, from.z], [to.x, to.y, to.z], rules_epoch);
    let mut d = VarDictionary::new();
    d.set("ok", true);
    d.set("aircraft", c.aircraft);
    d.set("out_of_band", c.out_of_band);
    d.set("difficult", c.difficult);
    let (mut reachable, mut used, mut arc, mut remaining, mut residual) = (true, band.far_in, -1.0, -1.0, -1.0);
    let (mut failed, mut reason) = (String::new(), String::new());
    let probed = probe && !c.aircraft && !c.out_of_band && !c.difficult;
    if probed {
        match (MoveRules { rules_epoch }).charge_reach(state, t, si, ti, &band, true) {
            Some(r) => {
                reason = reach_reason(&r);
                (reachable, used, arc, remaining, residual) = (r.reaches, r.band_in_used, r.arc_in, r.remaining_in, r.residual_in);
                failed = r.failed_clauses;
            }
            None => (reachable, reason) = (false, NO_PROBE.to_string()),
        }
    }
    let clause = if c.aircraft {
        "aircraft"
    } else if c.out_of_band {
        "band"
    } else if c.difficult {
        "difficult"
    } else if !reachable {
        "corridor"
    } else {
        ""
    };
    d.set("probed", probed);
    d.set("reachable", reachable);
    d.set("effective_band_in", used);
    d.set("arc_in", arc);
    d.set("remaining_in", remaining);
    d.set("residual_in", residual);
    d.set("failed_clauses", failed.as_str());
    d.set("reason", reason.as_str());
    d.set("clause", clause);
    d
}

/// The move-to-point difficult cap (`NmlCore.reach_capped`, `gate::reach_capped`): is `unit`'s move of `dist_in` from
/// `from` to `to` (world metres) held to 6" and its rolled inches because every corridor crosses difficult ground? `held_in` = to how many.
pub fn reach_capped_of(state: &State, t: &Terrain, unit: &str, dist_in: f64, from: Vector3, to: Vector3, rules_epoch: u32) -> VarDictionary {
    let Some(&si) = state.roster.index.get(unit) else { return not_ok(&format!("unknown unit {unit}")) };
    let mut d = VarDictionary::new();
    d.set("ok", true);
    let held = gate::reach_held_in(state, t, si, dist_in, [from.x, from.y, from.z], [to.x, to.y, to.z], rules_epoch);
    d.set("capped", held.is_some());
    d.set("held_in", held.unwrap_or(0.0));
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
    let danger = land.landed_dangerous(state);
    d.set("moved", danger.is_some());
    d.set("dangerous", danger.unwrap_or_default() as i64);
    d.set("units", &units);
    d.set("trails", &trails);
    d.set("model_ids", &ids);
    d.set("heights", &heights);
    d.set("budget_in", land.budget_in);
    d.set("arc_in", land.arc_in);
    d.set("climb_in", land.climb_in);
    d.set("sidestep_spent", land.sidestep_spent);
    d.set("notes", &notes_of(&land.notes));
    // AoF: Regiments: the block's pose after the move (from the block-move epoch), for the table's tray.
    if let Some((u, pose)) = land.pose {
        // A volley may replay this walk after dangerous terrain has taken a whole rank.
        let mut placed = pose_dict(state, u, &pose);
        if let Some(n) = nml_core::regiment::ranks(state, u) {
            placed.set("ranks", i64::from(n));
        }
        d.set("pose", &placed);
    }
    d
}

/// The pose block `u` stands in: `{unit, facing, anchor}`, the anchor the middle of its front edge (world metres).
pub(crate) fn pose_dict(state: &State, u: usize, pose: &nml_core::state::RegimentPose) -> VarDictionary {
    let mut block = VarDictionary::new();
    block.set("unit", &GString::from(state.key(u)));
    block.set("facing", pose.facing_rad);
    block.set("anchor", Vector3::new(pose.anchor[0] as f32, pose.anchor[1] as f32, pose.anchor[2] as f32));
    block
}

fn notes_of(n: &MoveNotes) -> VarDictionary {
    let mut d = VarDictionary::new();
    d.set("flier_cut", n.flier_cut as i64);
    d.set("wall_kept", n.wall_kept as i64);
    d.set("container_cut", n.container_cut as i64);
    d.set("charge_cut", n.charge_cut as i64);
    d.set("charge_torn", n.charge_torn);
    d.set("stall_through", n.stall_through);
    if let Some(band) = n.marker_band_in {
        d.set("marker_band_in", band);
    }
    if let Some(band) = n.shortened_from {
        d.set("shortened_from", band);
    }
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
    d.set("way_through_danger", n.way_through_danger);
    d.set("goal_in_unstable", n.goal_in_unstable);
    d.set("dangerous_models", n.dangerous_models as i64);
    d.set("stood", n.stood as i64);
    d.set("debuff", n.debuff);
    d.set("dangerous_dice", n.dangerous_dice);
    d.set("unstable", n.unstable);
    // the mover's own rule lines (a block's Pivot), for the table's battle log
    d.set("lines", &n.lines.iter().map(|(_, text)| GString::from(text)).collect::<PackedStringArray>());
    d
}

#[cfg(test)]
mod tests {
    use super::*;
    use nml_core::acts::{read_act_header, CURRENT_RULES_EPOCH};
    use nml_core::state::ProfileCache;
    use serde_json::{json, Value};

    fn profile(id: &str, models: usize) -> String {
        format!(
            r#""{id}":{{"unit_id":"{id}","name":"{id}","quality":4,"defense":4,"tough":1,"wounds_max":{w},
            "model_count":{models},"caster_value":0,"base_radius":0.0,"game_system":"gf","faction_folder":"robot_legions",
            "special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{{"advance":6.0,"rush":12.0}},"weapons":[]}}"#,
            w = json!(vec![1; models]),
        )
    }

    fn unit(player: i64, pos_in: &[[f64; 2]], r_in: f64) -> Value {
        let pos: Vec<[f64; 3]> = pos_in.iter().map(|p| [p[0] * IN2M, 0.0, p[1] * IN2M]).collect();
        let n = pos.len();
        json!({"player": player, "alive": n, "wounds": vec![1; n], "radii": vec![r_in * IN2M; n], "positions": pos,
            "in_cover": false, "shaken": false, "fatigued": false, "activated": false, "casts": 0, "morale_bonus": 0,
            "aircraft": false, "dormant": false, "ambush_arrived_round": -1, "earliest_arrival_round": -1,
            "wound_frac": 0.0, "mods": {}, "mods_base": {}, "bands": {"advance": 6.0, "rush": 12.0}, "ledger": {},
            "attached": [], "attached_to": ""})
    }

    /// The charger `a` (unit 0, player 1) and the target `b` (unit 1, player 2), table-centred inches, base radii in inches.
    fn board(a: &[[f64; 2]], ra: f64, b: &[[f64; 2]], rb: f64) -> (State, Terrain) {
        let head = format!(r#"{{"kind":"header","knobs":{{}},"profiles":{{{},{}}}}}"#, profile("p1_0_a", a.len()), profile("p2_0_b", b.len()));
        let mut units = serde_json::Map::new();
        units.insert("p1_0_a".into(), unit(1, a, ra));
        units.insert("p2_0_b".into(), unit(2, b, rb));
        let plain = json!({"round": 1, "rounds_total": 4, "scoring": "end", "units": units});
        let mut cache = ProfileCache::new(read_act_header(&head).expect("header").profiles);
        let st = nml_core::io::state_from_json(&plain.to_string(), &mut cache, &mut None).expect("state");
        let t = Terrain::build(&nml_core::terrain::PlainTerrain {
            cell_params: nml_core::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0, inches_to_meters: IN2M },
            ..Default::default()
        });
        (st, t)
    }

    fn kinds(st: &State, t: &Terrain, land: &Landing) -> Vec<String> {
        legal::move_new_illegal(st, t, land, true, false, CURRENT_RULES_EPOCH).1.iter().map(|i| i.kind.to_string()).collect()
    }

    const GUARD: i64 = nml_core::mv::FAST_PLANNER_GUARD;
    const ABREAST: [[f64; 2]; 3] = [[-2.6, 0.0], [-1.3, 0.0], [0.0, 0.0]];

    /// The landing before this door's close-in: `charge_move` + `snap_charge` (what the door judged until now).
    fn snapped(st: &State, t: &Terrain, epoch: u32) -> Landing {
        let mut l = MoveRules { rules_epoch: epoch }.charge_move(st, t, 0, 1, 12.0, true, true, GUARD).expect("a board");
        l.snap_charge(st, 1, epoch);
        l
    }

    /// Edge gap (inches) of each charger to the one target model.
    fn gaps(st: &State, land: &Landing) -> Vec<f64> {
        let tp = st.positions[1][0];
        land.end.iter().map(|p| {
            let (dx, dz) = (f64::from(p[0]) - tp[0], f64::from(p[2]) - tp[2]);
            ((dx * dx + dz * dz).sqrt() - 2.0 * 0.63 * IN2M) / IN2M
        }).collect()
    }

    /// GF / AoF 3.6 Charge Moves: three models abreast charge one model 13" ahead with a 12" band. The charge move + snap
    /// stop them inside the target's 1" without contact (the door refused that as `enemy_within_1in`); the close-in moves
    /// all three into base contact or as close as possible, and the landing is legal.
    #[test]
    fn a_charge_left_short_closes_in_to_contact_and_is_legal() {
        let (st, t) = board(&ABREAST, 0.63, &[[0.0, 13.0]], 0.63);
        // From `EPOCH_199_MARK_GRANTS` the core's landing is finished already; below it the door finishes it.
        let before = snapped(&st, &t, nml_core::acts::EPOCH_199_MARK_GRANTS - 1);
        assert!(kinds(&st, &t, &before).iter().any(|k| k == "enemy_within_1in"), "the snap alone leaves it short: {:?}", gaps(&st, &before));
        assert!(kinds(&st, &t, &snapped(&st, &t, CURRENT_RULES_EPOCH)).is_empty());
        let (land, _, n) = charge_landing(&st, &t, 0, 1, 12.0, true, GUARD, CURRENT_RULES_EPOCH).expect("a board");
        assert_eq!(n, 3);
        assert!(kinds(&st, &t, &land).is_empty(), "{:?}", kinds(&st, &t, &land));
        let g = gaps(&st, &land);
        assert!(g.iter().any(|g| *g < 0.06), "a charger in base contact: {g:?}");
    }

    /// 13.9" ahead no model reaches contact within 12": the close-in would leave them inside the target's 1" without contact,
    /// so it is not taken and the landing is the snap's, as before.
    #[test]
    fn a_close_in_that_cannot_reach_contact_keeps_the_snapped_landing() {
        let (st, t) = board(&ABREAST, 0.63, &[[0.0, 13.9]], 0.63);
        let before = snapped(&st, &t, CURRENT_RULES_EPOCH);
        let (land, _, n) = charge_landing(&st, &t, 0, 1, 12.0, true, GUARD, CURRENT_RULES_EPOCH).expect("a board");
        assert_eq!((n, &land.end), (0, &before.end));
        assert!(kinds(&st, &t, &land).is_empty());
    }

    /// The board of `board` with one painted 3" cell.
    fn with_cell(cell: [f64; 2], kind: i32) -> Terrain {
        Terrain::build(&nml_core::terrain::PlainTerrain {
            cells: vec![[cell[0], cell[1], f64::from(kind)]],
            cell_params: nml_core::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0, inches_to_meters: IN2M },
            ..Default::default()
        })
    }

    /// From `EPOCH_199_MARK_GRANTS` a model closing in keeps its whole base out of Dangerous ground (a player's charge and the
    /// AI's ask this one door): the third model goes round it. Below, only its centre did.
    #[test]
    fn a_close_in_keeps_the_whole_base_out_of_dangerous_ground() {
        let live = nml_core::acts::EPOCH_199_MARK_GRANTS;
        // the cell runs from x 0" to 3", z 3" to 6"; the third model starts 0.6" beside it and passes its corner
        let (st, _) = board(&ABREAST.map(|p| [p[0] - 0.6, p[1]]), 0.63, &[[-0.6, 12.6]], 0.63);
        let t = with_cell([15.0, 16.0], nml_core::terrain::DANGEROUS);
        let grazing = |epoch: u32| {
            let (land, _, n) = charge_landing(&st, &t, 0, 1, 12.0, true, GUARD, epoch).expect("a board");
            assert_eq!(n, 3, "{epoch}: all three close in");
            land.movers.iter().zip(&land.end).filter(|(m, end)| t.way_crosses(st.positions[m.unit][m.model].map(|v| v as f32), **end,
                0.63 * IN2M, nml_core::terrain::is_dangerous)).count()
        };
        assert_eq!([live - 1, live].map(grazing), [1, 0]);
    }

    /// GF / AoF 3.6.1, Dangerous Terrain: a unit may charge across it and takes one test. Three models charge 13" ahead, the
    /// snap of the nearest is blocked by a friend that stays, and one cell (x -3" to 0", z 3" to 6") lies in the other ways.
    /// What may be declared is carried out: across Dangerous ground with the unit's one test (three wounds, three dice), on
    /// open ground without one, and a container leaves no way, so that charge is not declared (asked all the same, the unit
    /// only moves up). Below, the centre of a closing model alone was asked, so both were declared.
    #[test]
    fn a_declared_charge_is_carried_out_and_tests_once_for_dangerous_ground() {
        use nml_core::terrain::{CONTAINER, DANGEROUS, NONE};
        let live = nml_core::acts::EPOCH_199_MARK_GRANTS;
        let (st, _) = board(&ABREAST.map(|p| [p[0] + 0.6, p[1]]), 0.63, &[[0.6, 13.0]], 0.63);
        let ask = |kind: i32, epoch: u32| {
            let t = with_cell([14.0, 16.0], kind);
            let declared = MoveRules { rules_epoch: epoch }.charge_reach(&st, &t, 0, 1, 12.0, true).expect("a board").reaches;
            let (land, _, _) = charge_landing(&st, &t, 0, 1, 12.0, true, GUARD, epoch).expect("a board");
            (declared, legal::move_new_illegal(&st, &t, &land, true, false, epoch).1.is_empty(), land.notes.dangerous_dice)
        };
        assert_eq!([DANGEROUS, NONE, CONTAINER].map(|k| ask(k, live)), [(true, true, 3), (true, true, 0), (false, true, 0)]);
        assert_eq!([DANGEROUS, CONTAINER].map(|k| ask(k, live - 1)), [(true, true, 3), (true, true, 0)]);
    }

    /// Below `EPOCH_113_CHARGE_CLOSE_IN` there is no close-in: the landing is the snap's.
    #[test]
    fn no_close_in_below_its_epoch() {
        let e = nml_core::mv::step::EPOCH_113_CHARGE_CLOSE_IN - 1;
        let (st, t) = board(&ABREAST, 0.63, &[[0.0, 13.0]], 0.63);
        let (land, _, n) = charge_landing(&st, &t, 0, 1, 12.0, true, GUARD, e).expect("a board");
        assert_eq!((n, &land.end), (0, &snapped(&st, &t, e).end));
    }
}
