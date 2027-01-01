//! Marshalling for the AI deployment doors (`NmlCore.deploy_fill`, `deploy_order`, `deploy_place`): the table's
//! deployment queue asks the core for its draws and for each unit's spot. Every query is JSON and fails closed: a
//! malformed or incomplete query is an error, never a default placement.
use godot::prelude::*;
use nml_core::deployment::{
    self, deploy_base_radius_of, deploy_footprint_offsets, deploy_turn_for_enemies, DeployEnemyBase, Gates, ModelShape,
    Occupied, Placement, Rect, SideDeploy, UnitSpec,
};
use nml_core::objectives::zones_of_list;
use nml_core::rng::GodotRng;
use nml_core::terrain::Terrain;
use serde::Deserialize;

/// The caller's `RandomNumberGenerator` stream (its `state`, default increment), as the roll-off door reads it.
fn stream(state: i64) -> GodotRng {
    GodotRng { state: state as u64, inc: (nml_core::rng::PCG_DEFAULT_INC_64 << 1) | 1 }
}

fn parse<T: serde::de::DeserializeOwned>(json: &str) -> Result<T, String> {
    serde_json::from_str(json).map_err(|e| format!("malformed deployment query: {e}"))
}

/// `deployment::transport_fill_spaces` on the caller's stream: `capacities` = the fill candidates in list order (cargo
/// capacity, 0 = a unit that may ride), `needs` = each candidate's spaces. Returns `{"fills": [t, c, ...], "state"}`.
pub fn fill(capacities: &[i64], needs: &[i64], state: i64) -> VarDictionary {
    let mut rng = stream(state);
    let pairs = deployment::transport_fill_spaces(capacities, needs, &mut rng);
    let mut d = VarDictionary::new();
    d.set("fills", &pairs.iter().flat_map(|&(t, c)| [t as i64, c as i64]).collect::<PackedInt64Array>());
    d.set("state", rng.state_i64());
    d
}

/// `deployment::can_embark` over the caller's dictionary query: `{capacity, destroyed, same_unit, friendly,
/// unit_riding, transport_riding, unit_spaces, used_spaces}`. Returns `{ok, code, need, free, capacity}` (plus
/// `free_after` when `ok` is true).
pub fn can_embark(query: &VarDictionary) -> VarDictionary {
    let int = |k: &str| query.get(k).map_or(0, |v| crate::plain::int(&v));
    let flag = |k: &str| query.get(k).is_some_and(|v| crate::plain::flag(&v));
    let check = deployment::EmbarkCheck {
        transport_capacity: int("capacity"),
        transport_destroyed: flag("destroyed"),
        same_unit: flag("same_unit"),
        friendly: flag("friendly"),
        unit_riding: flag("unit_riding"),
        transport_riding: flag("transport_riding"),
        unit_spaces: int("unit_spaces"),
        transport_used_spaces: int("used_spaces"),
    };
    let free = check.transport_capacity - check.transport_used_spaces;
    let mut d = VarDictionary::new();
    match deployment::can_embark(&check) {
        Ok(free_after) => {
            d.set("ok", true);
            d.set("code", "");
            d.set("need", check.unit_spaces);
            d.set("free", free);
            d.set("free_after", free_after);
            d.set("capacity", check.transport_capacity);
        }
        Err(why) => {
            d.set("ok", false);
            d.set("code", why.code());
            d.set("need", check.unit_spaces);
            d.set("free", free);
            d.set("capacity", check.transport_capacity);
        }
    }
    d
}

/// One `deploy_side_units` row: the six deployment columns, optionally followed by the Ambush set-aside pair
/// `[ambush, deployed]` (absent = no reserve claim).
#[derive(Deserialize)]
#[serde(untagged)]
enum SideRow {
    SetAside((bool, bool, bool, i64, bool, bool, bool, bool)),
    Deploy((bool, bool, bool, i64, bool, bool)),
}

/// `deployment::fill_candidates`, `deployment::own_drops`, `deployment::scouts_set_aside` and
/// `deployment::ambush_set_aside` for one side: `units_json` = one `[alive, attached, riding, capacity, scout, reserved]`
/// row per game unit in list order, optionally with `[ambush, deployed]` appended. Returns `{"fill", "drops",
/// "scouts_aside", "main", "ambush_aside"}` (indices into the rows); the AI side asks before the fill (`fill`) and again
/// after the cargo embarked (`drops`), the player's side for the units the Scout stage holds back (`scouts_aside`), either
/// side for its main-stage units (`main`: `deployment::main_stage_units`) and its Ambush set-aside (`ambush_aside`).
pub fn side_units(units_json: &str) -> Result<VarDictionary, String> {
    let rows: Vec<SideRow> = parse(units_json)?;
    let units: Vec<deployment::SideUnit> = rows.iter()
        .map(|r| match *r {
            SideRow::SetAside((alive, attached, riding, capacity, scout, reserved, ambush, deployed)) => deployment::SideUnit {
                alive, attached, riding, capacity, scout, reserved, ambush, deployed,
            },
            SideRow::Deploy((alive, attached, riding, capacity, scout, reserved)) => deployment::SideUnit {
                alive, attached, riding, capacity, scout, reserved, ..Default::default()
            },
        })
        .collect();
    let ids = |v: Vec<usize>| v.into_iter().map(|i| i as i64).collect::<PackedInt64Array>();
    let mut d = VarDictionary::new();
    d.set("fill", &ids(deployment::fill_candidates(&units)));
    d.set("drops", &ids(deployment::own_drops(&units)));
    d.set("scouts_aside", &ids(deployment::scouts_set_aside(&units)));
    d.set("main", &ids(deployment::main_stage_units(&units)));
    d.set("ambush_aside", &ids(deployment::ambush_set_aside(&units)));
    Ok(d)
}

/// `deployment::deploy_next` for the table's deployment FSM: the stage as its snake-case name, the slot 0 when done.
pub fn turn(query_json: &str) -> Result<VarDictionary, String> {
    let step = deployment::deploy_next(&parse::<deployment::TurnState>(query_json)?);
    let stage = serde_json::to_value(step.stage).map_err(|e| e.to_string())?;
    let mut d = VarDictionary::new();
    d.set("stage", stage.as_str().unwrap_or("done"));
    d.set("slot", i64::from(step.slot.unwrap_or(0)));
    d.set("owed", step.owed as i64);
    d.set("phase_i", step.phase_i as i64);
    d.set("reserved_1", step.reserved[0] as i64);
    d.set("reserved_2", step.reserved[1] as i64);
    d.set("alone", step.alone);
    d.set("opens", step.opens);
    d.set("skipped", &step.skipped.iter().map(|&i| i as i64).collect::<PackedInt64Array>());
    Ok(d)
}

/// D7 — the round-start arrival hand-over (`deployment::arrival_next`): `{"slot" (0 = done), "ready" (the keys that
/// side may land now), "alone"}`.
pub fn arrival(query_json: &str) -> Result<VarDictionary, String> {
    let turn = parse::<deployment::ArrivalTurn>(query_json)?;
    let step = deployment::arrival_next(&turn);
    let mut d = VarDictionary::new();
    if turn.solo_epoch.is_some() {
        d.set("refresh_blockers", turn.refresh_solo_blockers());
    }
    d.set("slot", i64::from(step.slot.unwrap_or(0)));
    d.set("ready", &step.ready.iter().map(GString::from).collect::<PackedStringArray>());
    d.set("alone", step.alone);
    Ok(d)
}

/// D7 — one held unit's arrival window: `{"earliest" (`deployment::arrival_round`), "now" (`deployment::may_arrive` at
/// `round`)}`.
pub fn window(row_json: &str, round: i64) -> Result<VarDictionary, String> {
    let u = parse::<deployment::HeldReserve>(row_json)?;
    let mut d = VarDictionary::new();
    d.set("earliest", deployment::arrival_round(&u));
    d.set("now", deployment::may_arrive(&u, round));
    Ok(d)
}

/// D8a/D11a — the mission reserve rule of a catalog `reserves` entry (`deployment::MissionReserveRule`): a missing key
/// keeps the default; a number may come as a float (the table's JSON) and truncates like the table's `int()`.
fn reserve_rule(v: &serde_json::Value) -> Result<deployment::MissionReserveRule, String> {
    let d = deployment::MissionReserveRule::default();
    if !v.is_object() {
        return Err("malformed mission reserves: not an object".into());
    }
    let int = |k: &str, or: i64| v.get(k).and_then(serde_json::Value::as_f64).map_or(or, |x| x as i64);
    Ok(deployment::MissionReserveRule {
        who: v.get("who").and_then(serde_json::Value::as_str).map_or(d.who.clone(), str::to_string),
        recycle: v.get("recycle").and_then(serde_json::Value::as_bool).unwrap_or(d.recycle),
        arrive_on: int("arrive_on", d.arrive_on),
        from_round: int("from_round", d.from_round),
    })
}

/// The slots a mission reserve rule covers (`deployment::mission_reserve_sides`), attacker first.
pub fn reserve_sides(reserves_json: &str, attacker: i64, defender: i64) -> Result<VarDictionary, String> {
    let rule = reserve_rule(&parse(reserves_json)?)?;
    let mut d = VarDictionary::new();
    d.set("sides", &deployment::mission_reserve_sides(&rule, attacker, defender).into_iter().collect::<PackedInt64Array>());
    Ok(d)
}

#[derive(Deserialize)]
struct ReserveRoundQuery {
    reserves: serde_json::Value,
    attacker: i64,
    defender: i64,
    round: i64,
    units: Vec<deployment::MissionUnit>,
}

/// The round start of a mission's reserves (`deployment::mission_reserve_round`): `query_json` = `{reserves (the
/// catalog entry), attacker, defender, round, units: [[side, alive, mission, held], ...]}`. Returns `{"arrive_on",
/// "from_round", "open", "sides": [{"slot", "held", "on_table", "lost", "lost_units", "rolls"}]}` (row indices, attacker
/// first).
pub fn reserve_round(query_json: &str) -> Result<VarDictionary, String> {
    let q = parse::<ReserveRoundQuery>(query_json)?;
    let rule = reserve_rule(&q.reserves)?;
    let ids = |v: &[usize]| v.iter().map(|&i| i as i64).collect::<PackedInt64Array>();
    let mut sides = VarArray::new();
    for s in deployment::mission_reserve_round(&rule, q.attacker, q.defender, &q.units, q.round) {
        let mut d = VarDictionary::new();
        d.set("slot", s.slot);
        d.set("held", &ids(&s.held));
        d.set("on_table", s.on_table as i64);
        d.set("lost", s.lost);
        d.set("lost_units", &ids(&s.lost_units));
        d.set("rolls", &ids(&s.rolls));
        sides.push(&d.to_variant());
    }
    let mut d = VarDictionary::new();
    d.set("arrive_on", rule.arrive_on);
    d.set("from_round", rule.from_round);
    d.set("open", deployment::mission_arrivals_open(&rule, q.round));
    d.set("sides", &sides);
    Ok(d)
}

/// The human mission reserve judge (`deployment::mission_reserve_judge`): `query_json` = `{reserves (the catalog
/// entry: its gates), zones (catalog zone elements), units: [{mission, models: [[x, z, r]]}], enemies: [[x, z, r]],
/// markers: [[x, z]]}` and `centres` = each unit's centre in metres (exact, as the zone door reads it). Returns
/// `{"unit" (-1 = none breaks), "kind" ("zone", "enemy", "marker"), "limit_in"}`.
pub fn reserve_judge(query_json: &str, centres: &[Vector2]) -> Result<VarDictionary, String> {
    use deployment::{GateBreak, ReserveBreak};
    let q: serde_json::Value = parse(query_json)?;
    let num = |v: &serde_json::Value, i: usize| v.get(i).and_then(|x| x.as_f64()).unwrap_or(0.0);
    let bases = |v: &serde_json::Value| -> Vec<Occupied> {
        v.as_array().map(|a| a.as_slice()).unwrap_or(&[]).iter()
            .map(|b| Occupied { pos: (num(b, 0), num(b, 1)), radius: num(b, 2) }).collect()
    };
    let placed: Vec<deployment::PlacedReserve> = q["units"].as_array().map(|a| a.as_slice()).unwrap_or(&[]).iter()
        .enumerate().map(|(i, u)| deployment::PlacedReserve {
            mission: u["mission"].as_bool().unwrap_or(false),
            centre: centres.get(i).map_or((0.0, 0.0), |c| (f64::from(c.x), f64::from(c.y))),
            models: bases(&u["models"]),
        }).collect();
    let markers: Vec<(f64, f64)> = q["markers"].as_array().map(|a| a.as_slice()).unwrap_or(&[]).iter()
        .map(|p| (num(p, 0), num(p, 1))).collect();
    let gate = |k: &str| q["reserves"]["gates"][k].as_f64().unwrap_or(0.0);
    let found = deployment::mission_reserve_judge(&zones_of_list(&q["zones"]), gate("min_from_enemy_in"),
        gate("min_from_marker_in"), &placed, &bases(&q["enemies"]), &markers);
    let (unit, kind, limit_in) = match found {
        None => (-1, "", 0.0),
        Some((i, ReserveBreak::Zone)) => (i as i64, "zone", 0.0),
        Some((i, ReserveBreak::Gate(GateBreak::FromEnemy(v)))) => (i as i64, "enemy", v),
        Some((i, ReserveBreak::Gate(GateBreak::FromMarker(v)))) => (i as i64, "marker", v),
        Some((i, ReserveBreak::Gate(GateBreak::FromFriend(v)))) => (i as i64, "friend", v),
    };
    let mut d = VarDictionary::new();
    d.set("unit", unit);
    d.set("kind", kind);
    d.set("limit_in", limit_in);
    Ok(d)
}

/// The legal deployment edges for `system` at `rules_epoch`, each with its opposite edge.
pub fn edges(system: &str, rules_epoch: u32) -> VarDictionary {
    let mut rows = VarArray::new();
    for c in deployment::deploy_edges(system, rules_epoch) {
        let mut row = VarDictionary::new();
        row.set("edge", c.edge);
        row.set("opposite", c.opposite);
        rows.push(&row.to_variant());
    }
    let mut d = VarDictionary::new();
    d.set("edges", &rows);
    d
}

/// P-4 — one side's deployment setup (`deployment::side_zone`, `side_marker_owners`): `query_json` = a
/// `SideSetupQuery`. Returns `{"zone": [x, z, w, h] metres, "marker_owners": [-Z owner, +Z owner] | []}`.
pub fn side_setup(query_json: &str) -> Result<VarDictionary, String> {
    let q = parse::<deployment::SideSetupQuery>(query_json)?;
    let mut d = VarDictionary::new();
    d.set("zone", &deployment::side_zone(&q).into_iter().collect::<PackedFloat64Array>());
    d.set("marker_owners", &deployment::side_marker_owners(&q).map_or(vec![], |o| o.to_vec()).into_iter()
        .collect::<PackedInt64Array>());
    Ok(d)
}

/// The side's draw phase and partitions after the fill (`deployment::deploy_partitions`) on the stream at `state`:
/// `units_json` = one `[scout, ambush]` row per deployable unit (alive, unattached, not riding), in list order.
/// Returns `{"section_of": [..per unit..], "main": [..], "scouts": [..], "reserved": [..], "state"}`.
pub fn order(state: i64, units_json: &str) -> Result<VarDictionary, String> {
    let units: Vec<(bool, bool)> = parse(units_json)?;
    let mut rng = stream(state);
    let parts = deployment::deploy_partitions(&units, &mut rng);
    let ids = |v: &[usize]| v.iter().map(|&i| i as i64).collect::<PackedInt64Array>();
    let mut d = VarDictionary::new();
    d.set("section_of", &parts.section_of.into_iter().collect::<PackedInt64Array>());
    d.set("main", &ids(&parts.main));
    d.set("scouts", &ids(&parts.scouts));
    d.set("reserved", &ids(&parts.reserved));
    d.set("state", rng.state_i64());
    Ok(d)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PlaceUnit {
    key: String,
    /// One `[is_oval, w_mm, d_mm, tough]` row per deployment model: the host's models, then every joined hero's.
    models: Vec<(bool, i64, i64, i64)>,
    scout: bool,
    ignores_terrain: bool,
    vanguard: bool,
    place_in_in: f64,
    regiment: bool,
    skirmish: bool,
    facing_rad: f64,
    /// A regiment's tray: how many of `models` are its own (the rest are joined Heroes') and its files.
    #[serde(default)]
    block: Option<PlaceBlock>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PlaceBlock {
    hosts: usize,
    frontage: usize,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PlaceQuery {
    unit: PlaceUnit,
    section: i64,
    /// `[x, y, w, h]` metres: the side's (or phase's) zone rectangle.
    zone: [f64; 4],
    /// The catalog shape inside the rectangle (`DeploymentCatalog.zone_shapes`); `[]` = the rectangle alone.
    zones: serde_json::Value,
    /// `{"min_from_enemy_in", "max_from_friend_in", "min_from_marker_in"}`; `{}` = none.
    gates: serde_json::Map<String, serde_json::Value>,
    /// The side's own discs so far, `[x_m, z_m, radius_m]` (the door returns the list to carry on).
    occupied: Vec<[f64; 3]>,
    /// The side's own placed model bases, `[x_m, z_m, radius_m]` (the friend reach is measured on them).
    friends: Vec<[f64; 3]>,
    /// The enemy's placed bases, `[x_m, z_m, radius_m]`.
    enemy: Vec<[f64; 3]>,
    /// Per-base Scout flags (`NmlCore.deploy_scout`), parallel to `enemy` (empty = all `false`; mismatched length fails closed).
    #[serde(default)]
    enemy_scouts: Vec<bool>,
    /// Per-base Vanguard flags (`NmlCore.deploy_unit_kind`), parallel to `enemy` (empty = all `false`; mismatched length fails closed).
    #[serde(default)]
    enemy_vanguards: Vec<bool>,
    objectives: Vec<[f64; 2]>,
    /// The table's size in feet: the board's extent when no terrain line rides along.
    table_ft: [f64; 2],
    rules_epoch: u32,
}

/// The regiment `block` of `models` (base rows, the tray's own first) at `yaw`, from `PENDING_EPOCH_AOFR_BLOCK_DEPLOY`.
fn block_of(models: &[(bool, i64, i64, i64)], block: Option<&PlaceBlock>, yaw: f64, rules_epoch: u32) -> Option<deployment::BlockSpec> {
    let on = nml_core::acts::rule_on(rules_epoch, nml_core::acts::PENDING_EPOCH_AOFR_BLOCK_DEPLOY);
    let base_m = |&(_, w_mm, d_mm, _): &(bool, i64, i64, i64)| [w_mm as f64 / 1000.0, d_mm as f64 / 1000.0];
    block.filter(|b| on && (1..=models.len()).contains(&b.hosts)).map(|b| {
        let heroes: Vec<[f64; 2]> = models[b.hosts..].iter().map(base_m).collect();
        deployment::block_spec(base_m(&models[0]), b.hosts, &heroes, b.frontage, yaw)
    })
}

fn disc(b: &[f64; 3]) -> Occupied {
    Occupied { pos: (b[0], b[1]), radius: b[2] }
}

/// One AI unit's deployment spot (`deployment::deploy_turn`). Returns `{"spot", "models": [Vector2..], "pushed",
/// "contain": [x, z, w, h] | [], "contain_shaped", "vanguard_note", "occupied": [[x, z, r]..],
/// "events": [{rule, chosen, why, x_m, z_m}..], "base_r"}`, and `"yaw"` for a regiment that deploys as one block (from
/// `PENDING_EPOCH_AOFR_BLOCK_DEPLOY`): the tray stands at `spot` turned to it.
pub fn place(query_json: &str, terrain: &Variant) -> Result<VarDictionary, String> {
    let q: PlaceQuery = parse(query_json)?;
    let board = &board_of(terrain, q.table_ft)?;
    let u = &q.unit;
    if u.models.is_empty() {
        return Err(format!("unit {:?} has no deployment models", u.key));
    }
    let model_shapes: Vec<ModelShape> =
        u.models.iter().map(|&(is_oval, w_mm, d_mm, tough)| ModelShape { is_oval, w_mm, d_mm, tough, n: 1 }).collect();
    let mut spec = UnitSpec {
        key: u.key.clone(),
        model_count: u.models.len() as i64,
        scout: u.scout,
        ignores_terrain: u.ignores_terrain,
        vanguard: u.vanguard,
        place_in_m: Some(u.place_in_in * nml_core::IN2M),
        facing_rad: u.facing_rad,
        skirmish: u.skirmish,
        model_shapes,
        ..UnitSpec::default()
    };
    let zone_rect = Rect::new(q.zone[0], q.zone[1], q.zone[2], q.zone[3]);
    spec.block = block_of(&u.models, u.block.as_ref(), deployment::across_yaw(&zone_rect), q.rules_epoch);
    spec.base_r_m = deploy_base_radius_of(&spec);
    spec.footprint = if u.regiment { Vec::new() } else { deploy_footprint_offsets(u.models.len(), spec.base_r_m, u.skirmish) };
    let gate = |k: &str| q.gates.get(k).and_then(serde_json::Value::as_f64).unwrap_or(0.0) * nml_core::IN2M;
    let gates = (!q.gates.is_empty()).then(|| Gates {
        min_from_enemy_m: gate("min_from_enemy_in"),
        max_from_friend_m: gate("max_from_friend_in"),
        min_from_marker_m: gate("min_from_marker_in"),
    });
    let zones = zones_of_list(&q.zones);
    let mut occupied: Vec<Occupied> = q.occupied.iter().map(disc).collect();
    let friends: Vec<Occupied> = q.friends.iter().map(disc).collect();
    if !q.enemy_scouts.is_empty() && q.enemy_scouts.len() != q.enemy.len() {
        return Err(format!("enemy_scouts length {} != enemy length {}", q.enemy_scouts.len(), q.enemy.len()));
    }
    if !q.enemy_vanguards.is_empty() && q.enemy_vanguards.len() != q.enemy.len() {
        return Err(format!("enemy_vanguards length {} != enemy length {}", q.enemy_vanguards.len(), q.enemy.len()));
    }
    let enemies: Vec<DeployEnemyBase> = q.enemy.iter().enumerate()
        .map(|(i, b)| DeployEnemyBase {
            base: disc(b),
            scout: q.enemy_scouts.get(i).copied().unwrap_or(false),
            vanguard: q.enemy_vanguards.get(i).copied().unwrap_or(false),
        })
        .collect();
    let objectives: Vec<(f64, f64)> = q.objectives.iter().map(|o| (o[0], o[1])).collect();
    let (p, events) = deploy_turn_for_enemies(&spec, q.section, &zone_rect,
        (!zones.is_empty()).then_some(zones.as_slice()), gates.as_ref(), &mut occupied, &friends, &enemies, &objectives, board,
        q.rules_epoch);
    if !p.spot.0.is_finite() || !p.spot.1.is_finite() {
        return Err(format!("no spot for unit {:?}", u.key));
    }
    let mut d = VarDictionary::new();
    d.set("spot", Vector2::new(p.spot.0 as f32, p.spot.1 as f32));
    d.set("models", &p.models.iter().map(|m| Vector2::new(m.0 as f32, m.1 as f32)).collect::<PackedVector2Array>());
    d.set("pushed", p.vanguard_pushed);
    if let Some(b) = &spec.block { d.set("yaw", b.yaw); }
    // The zone the finish holds the unit to (`deployment::placed_containment`): [] = none, `contain_shaped` = under the
    // catalog shape; a pushed Vanguard unit's note is logged from the free-placement epoch on.
    let zone = [q.zone[0] as f32, q.zone[1] as f32, q.zone[2] as f32, q.zone[3] as f32];
    let held = deployment::placed_containment(zone, u.scout, p.vanguard_pushed, q.rules_epoch);
    d.set("contain", &held.map_or_else(Vec::new, |(r, _)| r.iter().map(|&v| f64::from(v)).collect()).into_iter().collect::<PackedFloat64Array>());
    d.set("contain_shaped", held.is_some_and(|(_, shaped)| shaped));
    d.set("vanguard_note", p.vanguard_pushed && nml_core::acts::rule_on(q.rules_epoch, nml_core::acts::EPOCH_16_FREE_PLACEMENT));
    d.set("base_r", spec.base_r_m);
    let mut occ = VarArray::new();
    for o in &occupied {
        occ.push(&[o.pos.0, o.pos.1, o.radius].iter().copied().collect::<PackedFloat64Array>().to_variant());
    }
    d.set("occupied", &occ);
    let mut ev = VarArray::new();
    for e in &events {
        let mut row = VarDictionary::new();
        row.set("rule", e.rule.as_str());
        row.set("chosen", e.chosen.as_str());
        row.set("why", e.why.as_str());
        row.set("x_m", e.data.x_m);
        row.set("z_m", e.data.z_m);
        ev.push(&row.to_variant());
    }
    d.set("events", &ev);
    Ok(d)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RedeployUnit {
    key: String,
    /// One `[is_oval, w_mm, d_mm, tough]` row per deployment model: the host's models, then every joined hero's.
    models: Vec<(bool, i64, i64, i64)>,
    /// 1 | 2.
    side: i64,
    /// The unit's centre `[x_m, z_m]` on the table now.
    pos: [f64; 2],
    scout: bool,
    ignores_terrain: bool,
    regiment: bool,
    skirmish: bool,
    facing_rad: f64,
    /// The unit, or a hero joined to it, carries Re-Deployment AND its side lets the core choose (an AI seat).
    re_deploy: bool,
    /// The registry's `max_units` for a carrier (2 = the book).
    max_units: i64,
    /// Already deployed again in this Re-Deployment (a one-at-a-time caller).
    #[serde(default)]
    re_deployed: bool,
    /// `[x, y, w, h]` metres: the rectangle this unit's deployment recorded; absent = none. The core takes a side's
    /// zone of record from its first non-Scout row in list order (`deployment::redeploy_side_zone`).
    #[serde(default)]
    zone: Option<[f64; 4]>,
    /// A regiment's tray (`PlaceUnit::block`): it is re-placed as one block and keeps the facing it stands in.
    #[serde(default)]
    block: Option<PlaceBlock>,
    /// Each base's `[x_m, z_m]` as it stands, in `models` order: what a block may not be set on.
    #[serde(default)]
    at: Vec<[f64; 2]>,
    /// The drawn zone this unit was deployed under (`PlaceQuery::zones`); absent = the rectangle alone.
    #[serde(default)]
    shapes: serde_json::Value,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RedeployQuery {
    /// Every living unit on the table (attached heroes ride in their host's rows), both sides.
    units: Vec<RedeployUnit>,
    /// `[x, y, w, h]` metres per side: `[side 1, side 2]`.
    zones: [[f64; 4]; 2],
    objectives: Vec<[f64; 2]>,
    /// The side that activates next (1 | 2): it places first.
    first_side: i64,
    table_ft: [f64; 2],
    rules_epoch: u32,
    /// Most units to re-place in this call; absent = all.
    #[serde(default)]
    limit: Option<usize>,
}

/// Re-Deployment (`deployment::redeployment_pass_from`): who may be moved, how many and in which order are the core's;
/// a side whose units all carry `re_deploy: false` (a human seat) moves nothing here. Returns `{"re_placed": [{key,
/// side, spot, models: [Vector2..], gain_in}], "events": [{unit, rule, chosen, why}..]}`.
pub fn redeploy(query_json: &str, terrain: &Variant) -> Result<VarDictionary, String> {
    let q: RedeployQuery = parse(query_json)?;
    let board = &board_of(terrain, q.table_ft)?;
    let mut specs: [Vec<UnitSpec>; 2] = [Vec::new(), Vec::new()];
    let mut row_zones: [Vec<Option<Rect>>; 2] = [Vec::new(), Vec::new()];
    let mut sides = [SideDeploy::default(), SideDeploy::default()];
    for u in &q.units {
        let s = match u.side { 1 => 0, 2 => 1, _ => return Err(format!("unit {:?}: side must be 1 or 2", u.key)) };
        if u.models.is_empty() {
            return Err(format!("unit {:?} has no deployment models", u.key));
        }
        let model_shapes: Vec<ModelShape> =
            u.models.iter().map(|&(is_oval, w_mm, d_mm, tough)| ModelShape { is_oval, w_mm, d_mm, tough, n: 1 }).collect();
        let mut spec = UnitSpec {
            key: u.key.clone(),
            model_count: u.models.len() as i64,
            scout: u.scout,
            ignores_terrain: u.ignores_terrain,
            re_deploy: u.re_deploy,
            re_deployed: u.re_deployed,
            re_deploy_max_units: Some(u.max_units),
            facing_rad: u.facing_rad,
            model_shapes,
            block: block_of(&u.models, u.block.as_ref(), u.facing_rad, q.rules_epoch),
            shapes: zones_of_list(&u.shapes),
            zone: u.zone.map(|r| Rect::new(r[0], r[1], r[2], r[3])),
            ..UnitSpec::default()
        };
        spec.base_r_m = deploy_base_radius_of(&spec);
        spec.footprint = if u.regiment { Vec::new() } else { deploy_footprint_offsets(u.models.len(), spec.base_r_m, u.skirmish) };
        let spot = (u.pos[0], u.pos[1]);
        sides[s].placements.push(Placement { key: u.key.clone(), section: 0, scout: u.scout, spot, vanguard_pushed: false, models: u.at.iter().map(|m| (m[0], m[1])).collect() });
        row_zones[s].push(spec.zone);
        specs[s].push(spec);
    }
    let first = match q.first_side { 1 => 0, 2 => 1, _ => return Err("first_side must be 1 or 2".into()) };
    let z = |r: [f64; 4]| Rect::new(r[0], r[1], r[2], r[3]);
    let objectives: Vec<(f64, f64)> = q.objectives.iter().map(|o| (o[0], o[1])).collect();
    let [side1, side2] = &mut sides;
    let out = deployment::redeployment_pass_from_row_zones(&specs[0], &specs[1], side1, side2, &row_zones[0], &row_zones[1],
        z(q.zones[0]), z(q.zones[1]), &objectives, board, first, q.rules_epoch, q.limit.unwrap_or(usize::MAX));
    let mut rows = VarArray::new();
    for r in &out.re_placed {
        let side = &sides[(r.side - 1) as usize];
        let models = side.placements.iter().find(|p| p.key == r.key).map(|p| p.models.clone()).unwrap_or_default();
        let mut row = VarDictionary::new();
        row.set("key", r.key.as_str());
        row.set("side", r.side);
        row.set("spot", Vector2::new(r.to.0 as f32, r.to.1 as f32));
        row.set("models", &models.iter().map(|m| Vector2::new(m.0 as f32, m.1 as f32)).collect::<PackedVector2Array>());
        row.set("gain_in", r.gain_in);
        rows.push(&row.to_variant());
    }
    let mut ev = VarArray::new();
    for e in &out.events {
        let mut row = VarDictionary::new();
        row.set("unit", e.unit.as_str());
        row.set("rule", e.rule.as_str());
        row.set("chosen", e.chosen.as_str());
        row.set("why", e.why.as_str());
        row.set("stays", e.chosen == deployment::STAYS_CHOSEN);
        ev.push(&row.to_variant());
    }
    let mut d = VarDictionary::new();
    d.set("re_placed", &rows);
    d.set("events", &ev);
    Ok(d)
}

/// The live board for a deployment query: the table's terrain line (`AiActRecorder._terrain_line`); null = a bare
/// table of `table_ft` (the Vanguard placement keeps to its extent). Containers block like the arrival door's board.
fn board_of(terrain: &Variant, table_ft: [f64; 2]) -> Result<Terrain, String> {
    if terrain.get_type() == VariantType::NIL {
        let plain: nml_core::terrain::PlainTerrain = serde_json::from_value(serde_json::json!({
            "cells": [], "sandbox": [], "walls": [],
            "cell_params": {"table_size_feet": table_ft, "grid_rotation_degrees": 0.0, "grid_size_inches": 6.0,
                "inches_to_meters": nml_core::IN2M},
        }))
        .map_err(|e| format!("bare table: {e}"))?;
        return Ok(Terrain::build(&plain));
    }
    let d = terrain.try_to::<VarDictionary>().map_err(|_| "terrain must be a Dictionary or null".to_string())?;
    let mut t = Terrain::build(&crate::plain::terrain_of(&d));
    t.block_containers(deployment::PROBE_RADIUS_M);
    Ok(t)
}

/// One on-table unit of a `deploy_settle` query: a `[is_oval, w_mm, d_mm, tough]` row and an `[x, z]` per model (an
/// attached hero's models ride in its host's rows: the Hero rule's "deploy as part of" the unit); `fixed` = a player's unit.
#[derive(Deserialize)]
struct SettleRow {
    models: Vec<(bool, i64, i64, i64)>,
    /// One block number per model: a regiment's own models and its joined Heroes share their block's number; -1 marks
    /// a loose model. Shorter = loose. A non-negative number also marks the model's square/rect base.
    #[serde(default)] blocks: Vec<i64>,
    pos: Vec<[f64; 2]>,
    zone: [f64; 4],
    side: i64,
    flying: bool,
    regiment: bool,
    skirmish: bool,
    fixed: bool,
    /// The catalog zone shape the unit deployed under (`DeploymentCatalog.zone_shapes`, polygons / discs in table
    /// inches); `[]` = the `zone` rectangle alone. Every whole base must stay inside it.
    #[serde(default)]
    zones: serde_json::Value,
    facing_rad: f64,
}

/// Where a Regiments block may leave its transport (`nml_core::regiment_exit`). The query: `from` [x, z, half width, half
/// depth, yaw] of the transport's base, `slots` and `half` (the block's seats in the tray's frame and each base's half width and depth),
/// `others` (every other base, rows as `deploy_break`'s), `table_ft`, `yaw`, and `at` [x, z] to judge one spot instead of
/// asking for the first. Answers `{"fits": false}` or `{"fits": true, "at": Vector2}`.
pub fn regiment_exit(query_json: &str, terrain: &Variant) -> Result<VarDictionary, String> {
    let q: serde_json::Value = parse(query_json)?;
    let from: [f64; 5] = parse(&q["from"].to_string())?;
    let slots: Vec<[f64; 2]> = parse(&q["slots"].to_string())?;
    let half: Vec<[f64; 2]> = parse(&q["half"].to_string())?;
    let others = crate::judged_bases(&q["others"], true);
    let board = board_of(terrain, parse(&q["table_ft"].to_string())?)?;
    let yaw = q["yaw"].as_f64().ok_or("regiment_exit: no yaw")?;
    let [x, z, hx, hz, from_yaw] = from;
    let exit = nml_core::regiment_exit::Exit { from: (x, z), from_half: [hx, hz], from_yaw, slots: &slots, half: &half, others: &others };
    let spot = match q["at"].is_null() {
        true => exit.first_spot(yaw, &board),
        false => Some(parse::<[f64; 2]>(&q["at"].to_string())?).map(|[x, z]| (x, z)).filter(|&at| exit.fits(at, yaw, &board)),
    };
    let mut d = VarDictionary::new();
    d.set("fits", spot.is_some());
    if let Some((x, z)) = spot {
        d.set("at", Vector2::new(x as f32, z as f32));
    }
    Ok(d)
}

/// `deployment::impossible_rest` over every base on the table. `query_json`: `{"bases": [base...]` (as `NmlCore.deploy_break`
/// reads one)`, "blocks": [the number of the regiment block each base is ranked in, -1 = loose], "table_ft"}`. Returns
/// `{"bases": [[index, "off_table" | "ground" | "stacked", the base it stands on or -1]..]}`, empty = all can stand.
pub fn impossible(query_json: &str, terrain: &Variant) -> Result<VarDictionary, String> {
    use deployment::Impossible;
    let q: serde_json::Value = parse(query_json)?;
    let bases = crate::judged_bases(&q["bases"], true);
    let blocks: Vec<i64> = parse(&q["blocks"].to_string())?;
    if blocks.len() != bases.len() {
        return Err(format!("{} block numbers for {} bases", blocks.len(), bases.len()));
    }
    let board = board_of(terrain, parse(&q["table_ft"].to_string())?)?;
    let rows = deployment::impossible_rest(&bases, &blocks, &board).into_iter().map(|(i, why)| {
        let (kind, on) = match why {
            Impossible::OffTable => ("off_table", -1),
            Impossible::Ground => ("ground", -1),
            Impossible::Stacked { on } => ("stacked", on as i64),
        };
        varray![i as i64, kind, on].to_variant()
    });
    let mut d = VarDictionary::new();
    d.set("bases", &rows.collect::<VarArray>());
    Ok(d)
}

#[derive(Deserialize)]
struct SettleQuery {
    units: Vec<SettleRow>,
    tray: Vec<[f64; 3]>,
    table_ft: [f64; 2],
    /// The game's rules epoch: from `EPOCH_128_DEPLOY_COHERENCY_HEIGHT` a pair at different elevations links at 3".
    rules_epoch: u32,
}

/// The deployment finish (`deploy_finish_fixed` + `settle_verdicts`). Player units, regiments (a rank-and-file tray is
/// one rigid block: the finish never reforms it, as the table never did) are fixed obstacles; a unit under a catalog zone
/// shape is settled inside it; a skirmish unit is repaired at its 6" chain. Returns `{"units":
/// [PackedVector2Array..] (query order), "held": [[i, reason]..], "verdicts": [PackedStringArray (empty = legal)..]}`.
pub fn settle(query_json: &str, terrain: &Variant) -> Result<VarDictionary, String> {
    let q: SettleQuery = parse(query_json)?;
    let board = board_of(terrain, q.table_ft)?;
    // Every form the finish knows is settled by the core now; the "held" answer stays for the door's counter (empty).
    let held: Vec<Option<&str>> = q.units.iter().map(|_| None).collect();
    let mut units = Vec::with_capacity(q.units.len());
    for (i, u) in q.units.iter().enumerate() {
        let model_shapes = u.models.iter().map(|&(is_oval, w_mm, d_mm, tough)| ModelShape { is_oval, w_mm, d_mm, tough, n: 1 });
        let mut spec = UnitSpec { model_count: u.models.len() as i64, facing_rad: u.facing_rad, model_shapes: model_shapes.collect(), ..UnitSpec::default() };
        spec.base_r_m = deploy_base_radius_of(&spec);
        spec.footprint = if u.regiment { Vec::new() } else { deploy_footprint_offsets(u.models.len(), spec.base_r_m, u.skirmish) };
        let mut blocks: Vec<i64> = (0..u.models.len()).map(|k| u.blocks.get(k).copied().unwrap_or(-1)).collect();
        let block_id = if blocks.iter().any(|&b| b >= 0) { i as i64 } else { -1 };
        for b in blocks.iter_mut() {
            *b = if *b >= 0 { block_id } else { -1 };
        }
        let geoms = deployment::settle_shape_geoms_blocks(&spec, q.rules_epoch, &blocks);
        if geoms.len() != u.pos.len() {
            return Err(format!("unit {i}: {} base rows for {} positions", geoms.len(), u.pos.len()));
        }
        let models = u.pos.iter().map(|m| [m[0] as f32, m[1] as f32]).collect();
        let zone = Rect::new(u.zone[0], u.zone[1], u.zone[2], u.zone[3]);
        let chain_in = if u.skirmish { 6.0 } else { 9.0 };
        let shapes = if u.zones.is_null() { Vec::new() } else { zones_of_list(&u.zones) };
        units.push(deployment::SettleUnit { models, geoms, zone, flying: u.flying, footprint: spec.footprint, chain_in, shapes, blocks });
    }
    let fixed: Vec<bool> = q.units.iter().zip(&held).map(|(u, h)| u.fixed || u.regiment || h.is_some()).collect();
    let tray: Vec<([f32; 2], f64)> = q.tray.iter().map(|m| ([m[0] as f32, m[1] as f32], m[2])).collect();
    let walls = board.walls_world_tiered_m().to_vec();
    deployment::deploy_finish_fixed(&mut units, &fixed, &board, &walls, &tray, q.rules_epoch);
    let sides: Vec<i64> = q.units.iter().map(|u| u.side).collect();
    let chain: Vec<f64> = q.units.iter().map(|u| if u.skirmish { 6.0 } else { 9.0 }).collect();
    let verdicts = deployment::settle_verdicts(&units, &sides, &chain, &board, &walls, &tray, q.rules_epoch);
    let mut d = VarDictionary::new();
    let pts = |u: &deployment::SettleUnit| u.models.iter().map(|m| Vector2::new(m[0], m[1])).collect::<PackedVector2Array>();
    d.set("units", &units.iter().map(|u| pts(u).to_variant()).collect::<VarArray>());
    let rows = held.iter().enumerate().filter_map(|(i, h)| h.map(|why| varray![i as i64, why].to_variant()));
    d.set("held", &rows.collect::<VarArray>());
    let why = |v: &deployment::SettleVerdict| v.reasons().into_iter().map(GString::from).collect::<PackedStringArray>();
    d.set("verdicts", &verdicts.iter().map(|v| why(v).to_variant()).collect::<VarArray>());
    Ok(d)
}
