//! One-core P3 step 16: `NmlCore.step_activation` - marshalling only. The table's
//! inputs go in as plain dictionaries; `nml_core::activation::step_activation`
//! rules; the answer comes out as a plain dictionary (lines and landings included).
use crate::plain;
use godot::prelude::*;
use nml_core::activation::{activation_bands, allowance, begin_check, check_move_ways, delta_of, drag_price as core_drag_price, drop_difficult_left, restored_of, step_activation, step_delta, ActStep, CastInput, Check, ConsolidatePlan, DragAsk, Drop, Input, UnitDelta};
use nml_core::io::{Seams, SplitShot};
use nml_core::landing::Landing;
use nml_core::logline::LogLine;
use nml_core::mv::legal;
use nml_core::sim::ReanimationSkip;
use nml_core::rng::{GodotRng, PCG_DEFAULT_INC_64};
use nml_core::start_rolls::{self, StartInches};
use nml_core::state::State;
use nml_core::terrain::Terrain;
use nml_core::unit::UnitStatic;

/// An intent's optional `teleport`: a world XZ destination in metres (`Vector2` or `[x, z]` array); absent = none.
/// Any other shape or non-finite coordinate makes the input not understood (a refusal, never a silent drop).
fn teleport_of(v: Option<Variant>) -> Option<Option<[f64; 2]>> {
    let Some(v) = v else { return Some(None) };
    let pair = if let Ok(p) = v.try_to::<Vector2>() {
        [p.x as f64, p.y as f64]
    } else if matches!(v.get_type(), VariantType::ARRAY | VariantType::PACKED_FLOAT32_ARRAY | VariantType::PACKED_FLOAT64_ARRAY) {
        let a: Vec<Variant> = plain::any_array(&v).iter_shared().collect();
        let [x, z] = a.as_slice() else { return None };
        let num = |n: &Variant| n.try_to::<f64>().ok().or_else(|| n.try_to::<i64>().ok().map(|i| i as f64));
        [num(x)?, num(z)?]
    } else {
        return None;
    };
    (pair[0].is_finite() && pair[1].is_finite()).then_some(Some(pair))
}

/// An intent's optional `split`: an array of `{member, weapon, target}` text entries, absent = none. A value that is not
/// such an array makes the whole input not understood (a refusal, never a silent drop).
fn split_of(v: Option<Variant>) -> Option<Vec<SplitShot>> {
    let Some(v) = v else { return Some(Vec::new()) };
    if v.get_type() != VariantType::ARRAY {
        return None;
    }
    plain::any_array(&v)
        .iter_shared()
        .map(|e| {
            let d = e.try_to::<VarDictionary>().ok()?;
            let text = |k: &str| Some(d.get(k)?.try_to::<GString>().ok()?.to_string());
            Some(SplitShot { member: text("member")?, weapon: text("weapon")?, target: text("target")? })
        })
        .collect()
}

/// A choice's `option`: text as it is, or an array of slots (ints, or `slot:<n>` text) joined as the core reads the owner's
/// ordered wound-allocation answer (`slot:2,slot:2,slot:0`); absent = "" (an ask). Any other shape is not understood: a
/// refusal, never an ask in disguise.
fn option_of(v: Option<Variant>) -> Option<String> {
    let Some(v) = v else { return Some(String::new()) };
    if let Ok(s) = v.try_to::<GString>() {
        return Some(s.to_string());
    }
    if !matches!(v.get_type(), VariantType::ARRAY | VariantType::PACKED_INT32_ARRAY | VariantType::PACKED_INT64_ARRAY | VariantType::PACKED_STRING_ARRAY) {
        return None;
    }
    let slot = |s: Variant| s.try_to::<i64>().map(|n| format!("slot:{n}")).ok().or_else(|| s.try_to::<GString>().ok().map(|t| t.to_string()));
    plain::any_array(&v).iter_shared().map(slot).collect::<Option<Vec<_>>>().map(|s| s.join(","))
}

/// An array's entries; `None` when the value is no array (a refusal, never a silent empty list).
fn list_of(v: &Variant) -> Option<Vec<Variant>> {
    matches!(v.get_type(), VariantType::ARRAY | VariantType::PACKED_STRING_ARRAY).then(|| plain::any_array(v).iter_shared().collect())
}

/// A cast's text list (`targets`, `conduit_shaken`): absent = none, any other shape is not understood.
fn texts_of(v: Option<Variant>) -> Option<Vec<String>> {
    v.map_or(Some(Vec::new()), |v| list_of(&v)?.iter().map(|s| s.try_to::<GString>().ok().map(|s| s.to_string())).collect())
}

/// A cast's payers, `[[unit key, tokens]..]` in spend order: absent = none, any other shape is not understood.
pub(crate) fn payers_of(v: Option<Variant>) -> Option<Vec<(String, i64)>> {
    v.map_or(Some(Vec::new()), |v| list_of(&v)?.iter().map(|p| match list_of(p)?.as_slice() { [k, n] => Some((k.try_to::<GString>().ok()?.to_string(), plain::int(n))), _ => None }).collect())
}

/// A cast's interference pools as `CastInput` holds them: per foe slot its payers.
type Pools = Vec<(i64, Vec<(String, i64)>)>;

/// A cast's interference pools, `[[foe slot, payers]..]`: absent = none, any other shape is not understood.
fn pools_of(v: Option<Variant>) -> Option<Pools> {
    v.map_or(Some(Vec::new()), |v| list_of(&v)?.iter().map(|p| match list_of(p)?.as_slice() { [slot, list] => Some((plain::int(slot), payers_of(Some(list.clone()))?)), _ => None }).collect())
}

/// CC-4: `{"t": "cast", ..}`, one planned cast, read field for field as the Python seam's `cast_of` does: `seq`, `caster`,
/// `spell`, `targets`, `base` and `threshold` are required; the token and conduit lists, `once` and `open` default to none /
/// false when absent. A present field of the wrong shape is not understood (a refusal, never a default in disguise).
fn cast_of(d: &VarDictionary) -> Option<CastInput> {
    let text = |k: &str| d.get(k).map_or(Some(String::new()), |v| v.try_to::<GString>().ok().map(|s| s.to_string()));
    let (num, flag) = (|k: &str| d.get(k).map_or(0, |v| plain::int(&v)), |k: &str| d.get(k).is_some_and(|v| plain::flag(&v)));
    Some(CastInput {
        seq: plain::int(&d.get("seq")?),
        caster: d.get("caster")?.try_to::<GString>().ok()?.to_string(),
        spell: d.get("spell")?.try_to::<GString>().ok()?.to_string(),
        targets: texts_of(Some(d.get("targets")?))?,
        base: plain::int(&d.get("base")?),
        threshold: plain::int(&d.get("threshold")?),
        lent: payers_of(d.get("lent"))?,
        boost: num("boost"),
        boost_sources: payers_of(d.get("boost_sources"))?,
        interference: num("interference"),
        interference_sources: payers_of(d.get("interference_sources"))?,
        conduit: text("conduit")?,
        conduit_shaken: texts_of(d.get("conduit_shaken"))?,
        pools: pools_of(d.get("pools"))?,
        once: flag("once"),
        open: flag("open"),
    })
}

/// meleefix: `{"t": "consolidate", "unit", "planner", "task", "marker", "lane", "spread", "runners"}`, one melee unit's planner
/// inputs (`SoloController.consolidation_input`); `unit` is required, the rest default to none.
pub(crate) fn consolidate_of(d: &VarDictionary) -> Option<ConsolidatePlan> {
    let flag = |k: &str| d.get(k).is_some_and(|v| plain::flag(&v));
    Some(ConsolidatePlan {
        unit: plain::text(&d.get("unit")?),
        planner: flag("planner"),
        task: d.get("task").map_or(String::new(), |v| plain::text(&v)),
        marker: d.get("marker").map_or(-1, |v| plain::int(&v)),
        lane: flag("lane"),
        spread: flag("spread"),
        runners: d.get("runners").map_or(Vec::new(), |v| plain::any_array(&v).iter_shared().map(|n| plain::int(&n)).collect()),
    })
}

pub(crate) fn teleport_space(radius: f64, walls: VarArray, discs: VarArray) -> Option<nml_core::sim::TeleportClearance> {
    use nml_core::sim::{TeleportClearance, TeleportObstacle};
    let xy = |v: Vector2| [v.x, v.y];
    let segment = |v: Variant| {
        let w = v.try_to::<VarArray>().ok()?;
        Some([xy(w.get(0)?.try_to::<Vector2>().ok()?), xy(w.get(1)?.try_to::<Vector2>().ok()?)])
    };
    let model = |v: Variant| {
        let d = v.try_to::<VarDictionary>().ok()?;
        let flag = |k: &str| d.get(k).and_then(|b| b.try_to::<bool>().ok()).unwrap_or(false);
        Some(TeleportObstacle {
            centre: xy(d.get("c")?.try_to::<Vector2>().ok()?), radius: d.get("r")?.try_to::<f64>().ok()?,
            own: flag("own"), reserve: flag("reserve"), aircraft: flag("aircraft"), target: flag("target"),
        })
    };
    let walls = walls.iter_shared().map(segment).collect::<Option<Vec<_>>>()?;
    let mut table = TeleportClearance { radius, walls, discs: Vec::new() };
    for v in discs.iter_shared() {
        table.add_model(model(v)?);
    }
    Some(table)
}

/// The inches rolled at an activation start as the table hands them on: one number, or each bearer's own `{unit key: inches}`.
pub(crate) fn start_inches(v: Variant) -> StartInches {
    match v.try_to::<VarDictionary>() {
        Ok(d) => StartInches { unit: 0.0, own: d.iter_shared().map(|(k, x)| (plain::text(&k), plain::num(&x))).collect() },
        Err(_) => plain::num(&v).into(),
    }
}

/// `NmlCore.roll_start_inches`: the start rolls of a joined unit whose members roll for themselves, on the table's stream:
/// `{"own": {unit key: inches}, "lines": [..], "state": <the stream after them>}`. Empty where one roll holds for the unit.
pub fn start_rolls_of(statics: &[UnitStatic], state: &State, unit: &str, stream: i64, rules_epoch: u32) -> VarDictionary {
    let mut d = VarDictionary::new();
    let Some(&si) = state.roster.index.get(unit) else { return d };
    if !start_rolls::asks_each(state, si, rules_epoch) { return d; }
    let mut rng = GodotRng { state: stream as u64, inc: (PCG_DEFAULT_INC_64 << 1) | 1 };
    let (rolled, lines) = start_rolls::roll_each(statics, state, si, rules_epoch, &mut rng);
    let own: VarDictionary = rolled.own.iter().map(|(key, inches)| (key.as_str().to_variant(), inches.to_variant())).collect();
    let lines: VarArray = lines.iter().map(|line| line.as_str().to_variant()).collect();
    d.set("own", &own);
    d.set("lines", &lines);
    d.set("state", rng.state_i64());
    d
}

pub(crate) fn input_of(v: &Variant) -> Option<Input> {
    let d = v.try_to::<VarDictionary>().ok()?;
    let field = |k: &str| d.get(k);
    Some(match plain::text(&field("t")?).as_str() {
        "begin" => Input::Begin,
        // `{"t": "start"}`: the activation start alone, right after `begin` (only faces and choices may follow).
        "start" => Input::Start,
        // `{"t": "casts"}`: the activation's casts alone, right after `begin` (only casts, faces and choices may follow).
        "casts" => Input::Casts,
        "cancel" => Input::Cancel,
        "exited" => Input::Exited,
        "missed_charge" => Input::MissedCharge(field("reach_at").map(|v| plain::text(&v)).filter(|k| !k.is_empty())),
        "teleport_space" => {
            let p = field("from")?.try_to::<Vector2>().ok()?;
            let table = teleport_space(field("radius")?.try_to().ok()?, field("walls")?.try_to().ok()?, field("discs")?.try_to().ok()?)?;
            // `who`: the unit keys of those the player places, absent = everybody who has the rule
            let who = field("who").map_or(Vec::new(), |v| plain::any_array(&v).iter_shared().map(|k| k.to_string()).collect());
            Input::TeleportSpace { from: [p.x, 0.0, p.y], table, who }
        }
        "intent" => Input::Intent {
            kind: plain::int(&field("kind")?),
            shoot: field("shoot").map(|s| plain::text(&s)).filter(|s| !s.is_empty()),
            split: Some(split_of(field("split"))?).filter(|l| !l.is_empty()),
            // A CHARGE names its target by roster key (`charge`); absent or "" = none (the core refuses a charge without one).
            charge: field("charge").map(|s| plain::text(&s)).filter(|s| !s.is_empty()),
            // Step 20: `"no_step": true` = no core Hit & Run step (the player drags it); absent = false.
            no_step: field("no_step").is_some_and(|v| plain::flag(&v)),
            // `"no_defender_step": true` = no core Hit & Run step for the charged unit (its player drags it); absent = false.
            no_defender_step: field("no_defender_step").is_some_and(|v| plain::flag(&v)),
            // Teleport / Ethereal landing centroid [x, z] in world metres; absent = none.
            teleport: teleport_of(field("teleport"))?,
        },
        "faces" => Input::Faces(plain::any_array(&field("faces")?).iter_shared().map(|f| plain::int(&f).clamp(0, 6) as u8).collect()),
        // P4.0-5: `{"t": "choice", "id": ..., "option": ...}`; an empty/absent `option` asks the core.
        "choice" => Input::Choice { id: plain::text(&field("id")?), option: option_of(field("option"))? },
        "placed" => Input::Placed {
            at: plain::any_array(&field("positions")?).iter_shared().map(|p| p.try_to::<Vector3>().ok().map(|p| [p.x as f64, p.y as f64, p.z as f64])).collect::<Option<Vec<_>>>()?,
            // Optional: per model its walked path (Vector2 = world XZ metres); absent = none.
            trails: match field("trails") {
                None => Vec::new(),
                Some(t) => plain::any_array(&t).iter_shared().map(|m| plain::any_array(&m).iter_shared().map(|p| p.try_to::<Vector2>().ok().map(|p| [p.x as f64, p.y as f64])).collect::<Option<Vec<_>>>()).collect::<Option<Vec<_>>>()?,
            },
            // AoF: Regiments: the block's end pose, optional (`block_pose`); a malformed one refuses the input
            pose: field("pose").map(block_pose).map(|p| p.map(Some)).unwrap_or(Some(None))?,
            // `"free": true` = the players had the movement limit off; absent = false.
            free: field("free").is_some_and(|v| plain::flag(&v)),
        },
        "cast" => Input::Cast(cast_of(&d)?),
        // meleefix: `{"t": "consolidate", "unit", "planner", "task", "marker", "lane", "spread", "runners"}`; `unit` is required.
        "consolidate" => Input::Consolidate(consolidate_of(&d)?),
        // D-PAR3 14a: `{"t": "paid", "start", "dangerous", "beats", "surprise", "pre_melee", "wounds_start", "bounding_in"}`, each flag absent = false,
        // `surprise` absent = `start`, `pre_melee` = [own unit, charge target] wounds, absent = [0, 0], `wounds_start` = the own
        // unit's combined wounds at its activation start, absent = no snapshot; `bounding_in` = the inches rolled there, absent = 0.
        "paid" => {
            let on = |k: &str| field(k).is_some_and(|v| plain::flag(&v));
            let surprise = field("surprise").map_or(on("start"), |v| plain::flag(&v));
            let pre: Vec<i64> = field("pre_melee").map_or(Vec::new(), |v| plain::any_array(&v).iter_shared().map(|w| plain::int(&w)).collect());
            let pre_melee = [pre.first().copied().unwrap_or(0), pre.get(1).copied().unwrap_or(0)];
            let wounds_start = field("wounds_start").map(|v| plain::int(&v));
            Input::Paid { start: on("start"), dangerous: on("dangerous"), beats: on("beats"), surprise, pre_melee, wounds_start, bounding_in: field("bounding_in").map_or_else(StartInches::default, start_inches) }
        }
        _ => return None,
    })
}

/// The transcript off a Variant array; `Err(i)` = entry `i` is not an input the core knows (a refusal, never a silent drop).
pub fn inputs_of(t: &VarArray) -> Result<Vec<Input>, usize> {
    t.iter_shared().enumerate().map(|(i, v)| input_of(&v).ok_or(i)).collect()
}

pub(crate) fn lines_of(lines: &[LogLine]) -> VarArray {
    let mut out = VarArray::new();
    for l in lines {
        let mut d = VarDictionary::new();
        d.set("rule", l.rule);
        d.set("category", l.category as i64);
        d.set("side", l.side);
        d.set("text", l.text.as_str());
        d.set("detail", l.detail.as_deref().unwrap_or(""));
        out.push(&d.to_variant());
    }
    out
}

fn line_casters_of(casters: &[Option<String>]) -> Option<VarArray> {
    if !casters.iter().any(Option::is_some) {
        return None;
    }
    let mut out = VarArray::new();
    for c in casters {
        out.push(&c.as_deref().unwrap_or("").to_variant());
    }
    Some(out)
}

pub(crate) fn landings_of(state: &State, landings: &[Landing]) -> VarArray {
    let mut out = VarArray::new();
    for l in landings {
        let mut models = VarArray::new();
        for m in &l.models {
            let mut d = VarDictionary::new();
            d.set("at", Vector3::new(m.at[0] as f32, m.at[1] as f32, m.at[2] as f32));
            d.set("slot", m.slot as i64);
            d.set("wounds_left", m.wounds_left);
            d.set("dead", m.dead);
            models.push(&d.to_variant());
        }
        let mut d = VarDictionary::new();
        d.set("unit", state.roster.keys[l.unit].as_str());
        d.set("models", &models);
        d.set("loss_line", l.loss_line);
        let mut moved_to = VarArray::new();   // H-8: a beat's push (Mind Control), landed before later landings
        for p in &l.moved_to {
            moved_to.push(&Vector3::new(p[0] as f32, p[1] as f32, p[2] as f32).to_variant());
        }
        d.set("moved_to", &moved_to);
        if let Some(pose) = &l.pose {
            d.set("pose", &crate::movecall::pose_dict(state, l.unit, pose));   // AoF: Regiments: a block that turned
        }
        out.push(&d.to_variant());
    }
    out
}

pub(crate) fn delta_array(before: &State, after: &State, statics: &[UnitStatic], rules_epoch: u32) -> VarArray {
    pack_delta(delta_of(before, after), after, statics, rules_epoch)
}

fn pack_delta(rows: Vec<UnitDelta>, after: &State, statics: &[UnitStatic], rules_epoch: u32) -> VarArray {
    let mut out = VarArray::new();
    for u in rows {
        let mut removed = VarArray::new();
        for i in &u.removed {
            removed.push(&(*i as i64).to_variant());
        }
        let mut d = VarDictionary::new();
        d.set("unit", u.key.as_str());
        d.set("removed", &removed);
        d.set("shaken", u.shaken);
        d.set("alive", u.alive);
        d.set("moved", u.moved);
        d.set("unknown", u.unknown);
        let mut positions = VarArray::new();
        for p in &u.positions {
            positions.push(&Vector3::new(p[0] as f32, p[1] as f32, p[2] as f32).to_variant());
        }
        d.set("positions", &positions);
        if let (Some(pose), Some(&i)) = (&u.pose, after.roster.index.get(&u.key)) {
            d.set("pose", &crate::movecall::pose_dict(after, i, pose)); // AoF: Regiments: the block's tray
        }
        d.set("fatigued", u.fatigued);
        d.set("casts", u.casts);
        d.set("lends", u.lends);
        let mut stamps = VarDictionary::new();
        for (key, value) in &u.stamps {
            stamps.set(*key, *value);
        }
        d.set("stamps", &stamps.to_variant());
        d.set("versatile_pick_mode", u.versatile_pick_mode);
        let mut pools = VarDictionary::new();
        for (key, value) in &u.pools {
            pools.set(*key, *value);
        }
        d.set("pools", &pools.to_variant());
        let mut feats = VarArray::new();
        for name in &u.feats_used {
            feats.push(&name.as_str().to_variant());
        }
        d.set("feats_used", &feats);
        for (key, names) in [("limited_used", &u.limited_used), ("storm_used", &u.storm_used), ("precision_used", &u.precision_used)] {
            let mut list = VarArray::new();
            for name in names {
                list.push(&name.as_str().to_variant());
            }
            d.set(key, &list);
        }
        if let Some(picks) = &u.speed_debuff {
            d.set("speed_debuff", &crate::plain::variant_of(&serde_json::json!(picks)));
        }
        d.set("growth_markers", u.growth_markers);
        let balances = nml_core::activation::growth_by_rule(statics, after, &u.key, rules_epoch);
        if !balances.is_empty() {
            let mut named = VarDictionary::new();
            for (name, count) in balances {
                named.set(name, count);
            }
            d.set("growth_by_rule", &named);
        }
        d.set("piercing_tag_used", u.piercing_tag_used);
        d.set("piercing_tag_persistent", u.piercing_tag_persistent);
        d.set("surprise_attack_used", u.surprise_attack_used);
        for (key, records) in [("buffs_spent", &u.buffs_spent), ("buffs_offered", &u.buffs_offered)] {
            d.set(key, &records.iter().map(|(spell, scope)| varray![spell.as_str(), scope.as_str()].to_variant()).collect::<VarArray>());
        }
        let mut gained = VarArray::new();
        for name in &u.buffs_gained {
            gained.push(&name.as_str().to_variant());
        }
        d.set("buffs_gained", &gained);
        let mut left = VarArray::new();
        for (name, scope, grant) in &u.marks_left {
            left.push(&varray![name.as_str(), scope.as_str(), grant.as_str()].to_variant());
        }
        d.set("marks_left", &left);
        let mut beats = VarArray::new();
        for b in &u.beat_buffs_left {
            let mut bd = VarDictionary::new();
            bd.set("name", b.name.as_str());
            bd.set("hit_mod", b.hit_mod);
            bd.set("casting_mod", b.casting_mod);
            bd.set("morale_mod", b.morale_mod);
            bd.set("def_mod", b.def_mod);
            bd.set("move_mod", b.move_mod);
            if b.rush_in != b.move_mod {
                bd.set("rush_in", b.rush_in);
            }
            bd.set("grants_rule", b.grants_rule.as_str());
            bd.set("scope", b.scope.as_str());
            bd.set("beneficiary", b.beneficiary.as_str());
            bd.set("duration", b.duration.as_str());
            if b.model { bd.set("model", true); }
            beats.push(&bd.to_variant());
        }
        d.set("beat_buffs_left", &beats);
        d.set("teleport_used", u.teleport_used);
        out.push(&d.to_variant());
    }
    out
}

/// `NmlCore.move_allowance`: the unit's move allowance in inches per mode at its activation start, and the rules
/// that widen it. Empty for a unit the roster does not know. `by_member`: the unit is part of a joined unit whose squad and Heroes
/// move by their own rules, so the answer is for this part alone.
pub fn allowance_of(statics: &[UnitStatic], state: &State, unit: &str, terrain: &Terrain, seams: Seams) -> VarDictionary {
    let mut d = VarDictionary::new();
    let Some(&si) = state.roster.index.get(unit) else { return d };
    let a = allowance(statics, state, si, seams, terrain);
    let mut by = VarArray::new();
    for n in &a.widened_by {
        by.push(&n.as_str().to_variant());
    }
    d.set("advance", a.advance);
    d.set("rush", a.rush);
    d.set("charge", a.charge);
    d.set("widened_by", &by);
    d.set("by_member", nml_core::model_allowance::by_member(state, si, seams.rules_epoch));
    d
}

/// `NmlCore.activation_bands`: `nml_core::activation::activation_bands` of `unit` against `target`, or `not_ok`.
#[allow(clippy::too_many_arguments)]
pub fn activation_bands_of(statics: &[UnitStatic], state: &State, unit: &str, target: &str, bounding_in: StartInches, feat: [f64; 2],
    vr_in: f64, seams: Seams, terrain: &Terrain) -> VarDictionary {
    let Some(&si) = state.roster.index.get(unit) else { return not_ok("unknown unit") };
    let ti = if target.is_empty() {
        None
    } else {
        let Some(&index) = state.roster.index.get(target) else { return not_ok("unknown unit") };
        Some(index)
    };
    let b = activation_bands(statics, state, si, ti, bounding_in, feat, vr_in, seams, terrain);
    let mut d = VarDictionary::new();
    d.set("ok", true);
    d.set("gather_advance", b.gather[0]);
    d.set("gather_rush", b.gather[1]);
    for (k, v) in [("advance", b.advance), ("rush", b.rush), ("reach", b.reach), ("rapid_mark_in", b.rapid_mark), ("charge", b.charge), ("charge_band", b.charge_band)] {
        d.set(k, v);
    }
    let mut shroud = VarArray::new();
    for v in b.shroud.into_iter().flatten() {
        shroud.push(&v.to_variant());
    }
    d.set("shroud", &shroud);
    let lines: VarArray = b.lines.iter().map(|l| l.as_str().to_variant()).collect();
    d.set("lines", &lines);
    if !b.reach_own.is_empty() {
        d.set("reach_own", &own_of(state, &b.reach_own));
    }
    each_own(&mut d, state, b.versus.as_ref());
    d
}

/// Where a joined Hero and his squad go each their own distance (`{unit key: inches}`): `charge_own` the charge band of each, `picked_own`
/// the caller's band of each once Versatile Reach is picked, `gap_in` the gap of the one the door's other numbers belong to.
fn each_own(d: &mut VarDictionary, state: &State, versus: Option<&nml_core::activation::ChargeVs>) {
    let Some((c, gap)) = versus.and_then(|c| Some((c, c.gap?))) else { return };
    for (k, v) in [("gap_in", gap), ("versatile_in", c.versatile)] { d.set(k, v); }
    let mut own = own_of(state, &c.own);
    if !c.models.is_empty() {
        // Unit keys are strings. The integer key holds final inches in mover order.
        let limits: PackedFloat64Array = c.models.iter().map(|(_, b)| *b).collect();
        own.set(-1, &limits);
    }
    d.set("charge_own", &own);
    d.set("picked_own", &own_of(state, &c.picked));
}

/// `NmlCore.charge_vs_board`: `nml_core::activation::charge_vs` of `unit` against `target`, or `not_ok`.
pub fn charge_vs_of(statics: &[UnitStatic], state: &State, unit: &str, target: &str, band_in: &Variant, rules_epoch: u32) -> VarDictionary {
    let (Some(&si), Some(&ti)) = (state.roster.index.get(unit), state.roster.index.get(target)) else { return not_ok("unknown unit") };
    let band = match crate::movecall::given(state, si, rules_epoch, band_in) { Ok(band) => band, Err(why) => return not_ok(&why) };
    let c = nml_core::activation::charge_vs(statics, state, si, ti, band, rules_epoch);
    let mut d = VarDictionary::new();
    d.set("ok", true);
    for (k, v) in [("rapid_mark_in", c.rapid_mark), ("charge", c.charge), ("charge_band", c.charge_band), ("versatile_in", c.versatile)] {
        d.set(k, v);
    }
    let shroud: VarArray = c.shroud.into_iter().flatten().map(|v| v.to_variant()).collect();
    d.set("shroud", &shroud);
    each_own(&mut d, state, Some(&c));
    d
}

/// `{unit key: inches}` for the members of a joined unit.
pub fn own_of(state: &State, own: &[(usize, f64)]) -> VarDictionary {
    let mut d = VarDictionary::new();
    for &(u, inches) in own {
        d.set(state.roster.keys[u].as_str(), inches);
    }
    d
}

/// `NmlCore.speed_feat_spend`: `unit`'s open Speed Feat at `rules_epoch` (`nml_core::sim::speed_feat_open`), or `open` false.
pub fn speed_feat_spend_of(statics: &[UnitStatic], state: &State, unit: &str, rules_epoch: u32) -> VarDictionary {
    let Some(&si) = state.roster.index.get(unit) else { return not_ok(&format!("unknown unit {unit}")) };
    let mut d = VarDictionary::new();
    d.set("ok", true);
    let spec = nml_core::sim::speed_feat_open(statics, state, si, rules_epoch);
    d.set("open", spec.is_some());
    if let Some(spec) = spec {
        d.set("name", spec.name.as_str());
        d.set("advance_mod", spec.advance_mod);
        d.set("rush_mod", spec.rush_mod);
    } else if let Some(unspent) = nml_core::sim::unspent_speed_feat(statics, state, si, rules_epoch) {
        let shaken = nml_core::acts::rule_on(rules_epoch, nml_core::acts::EPOCH_199_MARK_GRANTS)
            && nml_core::sim::whole_unit_shaken(state, si, rules_epoch);
        d.set("name", unspent.name.as_str());
        d.set("reason", if shaken { "must stay idle while Shaken" } else { "has already activated this round" });
    }
    d
}

/// `regroup_around`'s answer: the unit's positions after the core's 1 in placer and its line, or `not_ok` for an unknown
/// unit or model slot.
pub fn regroup_of(state: &State, unit: &str, model_slot: i64, terrain: &Terrain) -> VarDictionary {
    let Some(&u) = state.roster.index.get(unit) else { return not_ok(&format!("unknown unit {unit}")) };
    let Some(m) = usize::try_from(model_slot).ok().filter(|&m| m < state.positions[u].len()) else { return not_ok("unknown model slot") };
    let (pos, line) = nml_core::sim::regroup_around(state, u, m, terrain);
    let mut positions = VarArray::new();
    for p in &pos {
        positions.push(&Vector3::new(p[0] as f32, p[1] as f32, p[2] as f32).to_variant());
    }
    let mut d = VarDictionary::new();
    d.set("ok", true);
    d.set("positions", &positions);
    d.set("line", line.as_str());
    d
}

/// `NmlCore.hit_and_run`'s answer: the table's post-attack Hit & Run step `sim::hit_and_run_step` takes for `unit` at
/// the shoot (`after_shoot`) leg, and where it left the unit and its living joined heroes (world metres, alive order).
/// `moved` false when the rule does not step; `mixed` marks the UX-19 refusal (some but not all models carry it).
pub fn hit_and_run_of(statics: &[UnitStatic], state: &State, unit: &str, terrain: &Terrain, seams: Seams, after_shoot: bool, attacked: bool) -> VarDictionary {
    let Some(&si) = state.roster.index.get(unit) else { return not_ok(&format!("unknown unit {unit}")) };
    let Some(a) = nml_core::sim::hit_and_run_step(statics, state, si, seams, nml_core::sim::Cover::Board(terrain), after_shoot, attacked) else {
        return not_ok("no state for the unit");
    };
    let mut units = VarDictionary::new();
    for (u, ps) in &a.units {
        let mut row = VarArray::new();
        for p in ps {
            row.push(&Vector3::new(p[0] as f32, p[1] as f32, p[2] as f32).to_variant());
        }
        units.set(state.key(*u), &row);
    }
    let mut d = VarDictionary::new();
    d.set("ok", true);
    d.set("moved", a.moved);
    d.set("mixed", a.mixed);
    if let Some(pose) = &a.pose {
        d.set("pose", &crate::movecall::pose_dict(state, si, pose));
    }
    if let Some(why) = a.refusal {
        d.set("refusal", why);
    }
    d.set("rule", a.rule.as_str());
    d.set("move_in", a.move_in);
    d.set("dice", a.dice);
    d.set("units", &units);
    d.set("marks", &marks_dict(state, &a.marks));
    d
}

/// The marks a step has set, `{unit: {mark: round}}`.
fn marks_dict(state: &State, marks: &[(usize, &'static str, i64)]) -> VarDictionary {
    let mut d = VarDictionary::new();
    for (u, ..) in marks {
        let own: VarDictionary = marks.iter().filter(|m| m.0 == *u).map(|m| (m.1.to_variant(), m.2.to_variant())).collect();
        d.set(state.key(*u), &own);
    }
    d
}

/// `NmlCore.dash_step`'s answer: end-of-activation Dash step (`sim::dash_step`, `EPOCH_198_GRANT_SCOPE` 198).
pub fn dash_step_of(statics: &[UnitStatic], state: &State, unit: &str, terrain: &Terrain, seams: Seams, rng_state: i64) -> VarDictionary {
    let Some(&si) = state.roster.index.get(unit) else { return not_ok(&format!("unknown unit {unit}")) };
    let mut rng = nml_core::rng::GodotRng { state: rng_state as u64, inc: (nml_core::rng::PCG_DEFAULT_INC_64 << 1) | 1 };
    let Some(a) = nml_core::sim::dash_step(statics, state, si, seams, nml_core::sim::Cover::Board(terrain), &mut rng) else { return not_ok("no state for the unit") };
    let mut units = VarDictionary::new();
    for (u, ps) in &a.units {
        units.set(state.key(*u), &ps.iter().map(|p| Vector3::new(p[0] as f32, p[1] as f32, p[2] as f32).to_variant()).collect::<VarArray>());
    }
    let mut d = VarDictionary::new();
    d.set("ok", true); d.set("moved", a.moved); d.set("rule", a.rule.as_str());
    d.set("inches", a.inches); d.set("dice", a.dice); d.set("state", rng.state_i64()); d.set("units", &units); d.set("marks", &marks_dict(state, &a.marks));
    d
}

/// `NmlCore.charge_close_in`'s answer: the charger's units after `close_in::table_charge_close_in`.
pub fn close_in_of(state: &State, terrain: &Terrain, charger: &str, target: &str, origins: &PackedVector3Array, band_in: &Variant,
    rules_epoch: u32) -> VarDictionary {
    let Some(&c) = state.roster.index.get(charger) else { return not_ok(&format!("unknown unit {charger}")) };
    let Some(&t) = state.roster.index.get(target) else { return not_ok(&format!("unknown unit {target}")) };
    let band = match crate::movecall::band_of(state, c, rules_epoch, band_in) { Ok(band) => band, Err(why) => return not_ok(&why) };
    let o: Vec<[f64; 3]> = origins.as_slice().iter().map(|v| [f64::from(v.x), f64::from(v.y), f64::from(v.z)]).collect();
    let Some((n, end)) = nml_core::mv::close_in::table_charge_close_in(state, terrain, c, t, &o, &band, nml_core::mv::close_route::Toll::Free, rules_epoch) else {
        return not_ok("the origins do not line up with the charger's models");
    };
    units_moved(&end, c, n)
}

/// `NmlCore.pile_in`'s answer: the defender's units after `close_in::table_pile_in`.
pub fn pile_in_of(state: &State, terrain: &Terrain, defender: &str, charger: &str, rules_epoch: u32) -> VarDictionary {
    let Some(&d) = state.roster.index.get(defender) else { return not_ok(&format!("unknown unit {defender}")) };
    let Some(&c) = state.roster.index.get(charger) else { return not_ok(&format!("unknown unit {charger}")) };
    let (n, end) = nml_core::mv::close_in::table_pile_in(state, terrain, d, c, rules_epoch);
    units_moved(&end, d, n)
}

/// `{"ok": true, "moved": n, "units": {key: [Vector3, ..]}}` for `u` and every hero joined to it, positions in alive order.
fn units_moved(end: &State, u: usize, n: usize) -> VarDictionary {
    let mut units = VarDictionary::new();
    for k in std::iter::once(u).chain(end.attached[u].iter().copied()) {
        let mut positions = VarArray::new();
        for p in &end.positions[k] {
            positions.push(&Vector3::new(p[0] as f32, p[1] as f32, p[2] as f32).to_variant());
        }
        units.set(end.roster.keys[k].as_str(), &positions);
    }
    let mut d = VarDictionary::new();
    d.set("ok", true);
    d.set("moved", n as i64);
    d.set("units", &units);
    d
}

/// `{"ok": false, "reason"}`: a refusal that is not the core's own (unknown handle or unit, a drop that is not understood).
/// `check_rest`'s answer: `{"ok", "illegal": [..]}` by `legal::rest_illegal` over the named unit keys, or `not_ok` naming an
/// unknown key.
pub fn rest_of(state: &State, terrain: &Terrain, keys: &PackedStringArray, rules_epoch: u32) -> VarDictionary {
    let mut units = Vec::new();
    for k in keys.as_slice() {
        let Some(&u) = state.roster.index.get(&k.to_string()) else { return not_ok(&format!("unknown unit {k}")) };
        units.push(u);
    }
    let found = legal::rest_illegal(state, terrain, &units, rules_epoch);
    let mut d = VarDictionary::new();
    d.set("ok", found.is_empty());
    d.set("illegal", &plain::variant_of(&legal::illegal_json(state, &found)));
    d
}

pub fn not_ok(reason: &str) -> VarDictionary {
    let mut d = VarDictionary::new();
    d.set("ok", false);
    d.set("reason", reason);
    d
}

/// An AoF: Regiments block's end pose `{"anchor": Vector3, "facing": float}`: its front edge's centre (world metres) and
/// the tray's Godot yaw (radians).
pub(crate) fn block_pose(p: Variant) -> Option<nml_core::activation::BlockPose> {
    let p = p.try_to::<VarDictionary>().ok()?;
    let a = p.get("anchor")?.try_to::<Vector3>().ok()?;
    Some(nml_core::activation::BlockPose { anchor: [a.x as f64, a.y as f64, a.z as f64], facing_rad: p.get("facing")?.try_to::<f64>().ok()?,
        ranks: p.get("ranks").and_then(|v| v.try_to::<i64>().ok()).and_then(|n| u8::try_from(n).ok()),
        walk: p.get("walk").and_then(block_pose).map(|w| (w.anchor, w.facing_rad)) })
}

/// A drop off the table's dictionary: `mode` (int), `positions` (Vector3 per model), `gone` (optional, `Drop::gone`) and `trails` (per model its path as Vector2,
/// x = world X, y = world Z, metres; absent or an empty entry = no trail). `pose` (AoF: Regiments, optional): the block's end
/// pose `{"anchor": Vector3, "facing": float}`, its front edge's centre in world metres and the tray's yaw in radians.
fn drop_of(d: &VarDictionary) -> Result<Drop, &'static str> {
    let list = |k: &str| d.get(k).map(|v| plain::any_array(&v)).unwrap_or_default();
    let placed = list("positions").iter_shared().map(|p| p.try_to::<Vector3>().ok().map(|p| [p.x as f64, p.y as f64, p.z as f64])).collect::<Option<Vec<_>>>();
    let trail = |t: Variant| plain::any_array(&t).iter_shared().map(|p| p.try_to::<Vector2>().ok().map(|p| [p.x as f64, p.y as f64])).collect::<Option<Vec<_>>>();
    let trails = list("trails").iter_shared().map(trail).collect::<Option<Vec<_>>>();
    let pose = d.get("pose").map(|p| block_pose(p).ok_or("pose needs an anchor (Vector3) and a facing (float)")).transpose()?;
    match (placed, trails) {
        (Some(placed), Some(trails)) => Ok(Drop { mode: d.get("mode").map_or(0, |m| plain::int(&m)), placed, trails, pose, gone: list("gone").iter_shared().map(|n| plain::int(&n).max(0) as usize).collect(), bounding_in: d.get("bounding_in").map_or_else(StartInches::default, start_inches), exited: d.get("exited").is_some_and(|v| plain::flag(&v)), ..Default::default() }),
        (None, _) => Err("positions are not all Vector3"),
        _ => Err("trails are not all Vector2"),
    }
}

/// `NmlCore.check_move`: `{"ok": true, "lines"}` or `{"ok": false, "reason"}` for one drop of `unit` (its start is `state`). `"ways"` where
/// a model went round other units: per model its whole trail as it walked it, empty for one that has none.
pub fn check_of(statics: &[UnitStatic], state: &State, unit: &str, terrain: &Terrain, seams: Seams, drop: &VarDictionary, enforce: bool) -> VarDictionary {
    let Some(&si) = state.roster.index.get(unit) else { return not_ok("unknown unit") };
    if state.aircraft[si] && nml_core::acts::rule_on(seams.rules_epoch, nml_core::acts::EPOCH_199_MARK_GRANTS) {
        if let (Some(rows), Some(half)) = (drop.get("aircraft_bases"), drop.get("half")) {
            let half = half.to::<Vector2>();
            let bases = crate::contact_bases(&rows.to::<PackedFloat64Array>(), i64::from(seams.rules_epoch));
            if !nml_core::mv::step::aircraft_on_board(&bases, [half.x as f64, half.y as f64]) {
                return not_ok("Aircraft base crosses the table edge");
            }
        }
    }
    let drop = match drop_of(drop) {
        Ok(d) => {
            let d = match drop.get("reach_at") { Some(t) => d.reaching(state, &t.to_string(), seams), None => d };
            match drop.get("target") { Some(t) => d.against(state, &t.to_string(), seams), None => d }
        }
        Err(why) => return not_ok(why),
    };
    let (check, ways) = check_move_ways(statics, state, si, seams, terrain, &drop, enforce);
    match check {
        Check::Ok { lines } => {
            let mut d = VarDictionary::new();
            d.set("ok", true);
            d.set("lines", &lines_of(&lines));
            if !ways.is_empty() {
                let way = |w: &Vec<[f64; 2]>| w.iter().map(|q| Vector2::new(q[0] as f32, q[1] as f32)).collect::<PackedVector2Array>();
                d.set("ways", &ways.iter().map(way).collect::<Array<PackedVector2Array>>());
            }
            // a block's drop: the ranks it was judged with and whether it turned, for the pose the table keeps of the walk
            if let Some(pose) = drop.pose.filter(|_| nml_core::acts::rule_on(seams.rules_epoch, nml_core::acts::PENDING_EPOCH_AOFR_BLOCK_MOVE)) {
                let held = nml_core::regiment::walked(state, si, Some(pose));
                if let Some(ranks) = nml_core::regiment::ranks(&held, si) {
                    d.set("ranks", i64::from(ranks));
                }
                d.set("turned", nml_core::regiment::drop_turns(&held, si, pose, drop.mode == nml_core::sim::HOLD));
            }
            d
        }
        Check::Refused { reason } => not_ok(&reason),
    }
}

fn xy_of(v: &Variant) -> Option<[f64; 2]> {
    if let Ok(p) = v.try_to::<Vector2>() { return (p.x.is_finite() && p.y.is_finite()).then_some([p.x as f64, p.y as f64]); }
    let a: Vec<Variant> = plain::any_array(v).iter_shared().collect();
    let [x, z] = a.as_slice() else { return None; };
    let n = |v: &Variant| v.try_to::<f64>().ok().or_else(|| v.try_to::<i64>().ok().map(|i| i as f64));
    let (x, z) = (n(x)?, n(z)?);
    (x.is_finite() && z.is_finite()).then_some([x, z])
}

fn arr_of(v: &Variant) -> Option<Vec<Variant>> {
    let ok = matches!(v.get_type(), VariantType::ARRAY | VariantType::PACKED_BYTE_ARRAY | VariantType::PACKED_INT32_ARRAY | VariantType::PACKED_INT64_ARRAY | VariantType::PACKED_FLOAT32_ARRAY | VariantType::PACKED_FLOAT64_ARRAY | VariantType::PACKED_STRING_ARRAY | VariantType::PACKED_VECTOR2_ARRAY | VariantType::PACKED_VECTOR3_ARRAY);
    ok.then(|| plain::any_array(v).iter_shared().collect())
}

fn path_of(v: &Variant) -> Option<Vec<[f64; 2]>> {
    arr_of(v)?.iter().map(xy_of).collect()
}

fn legs_of(v: &Variant) -> Option<Vec<Vec<[f64; 2]>>> {
    let a = arr_of(v)?;
    if a.is_empty() { return Some(Vec::new()); }
    if xy_of(&a[0]).is_some() { return Some(vec![path_of(v)?]); }
    a.iter().map(path_of).collect()
}

type PriorLegs = Vec<Vec<Vec<[f64; 2]>>>;

fn drag_ask_of(d: &VarDictionary) -> Result<(DragAsk, PriorLegs), &'static str> {
    let pts = |k: &str| d.get(k).and_then(|v| path_of(&v));
    let anchor = d.get("anchor").and_then(|v| xy_of(&v)).ok_or("anchor is not a point")?;
    let offsets = pts("offsets").ok_or("offsets are not all points")?;
    let path = pts("path").ok_or("path is not all points")?;
    let mode = d.get("mode").and_then(|v| v.try_to::<i64>().ok()).ok_or("mode is not an integer")?;
    let index = |m: Variant| m.try_to::<i64>().ok().and_then(|n| usize::try_from(n).ok());
    let models = match d.get("models") {
        Some(v) => plain::any_array(&v).iter_shared().map(index).collect::<Option<Vec<_>>>().ok_or("models are not indices")?,
        None => Vec::new(),
    };
    let prior = match d.get("prior") {
        Some(v) => plain::any_array(&v).iter_shared().map(|m| legs_of(&m).ok_or("prior is not paths of points")).collect::<Result<Vec<_>, _>>()?,
        None => Vec::new(),
    };
    let bounding_in = d.get("bounding_in").map_or_else(StartInches::default, start_inches);
    let exited = d.get("exited").is_some_and(|v| plain::flag(&v));
    let half = d.get("half").and_then(|v| xy_of(&v));
    Ok((DragAsk { mode, anchor, offsets, models, path, bounding_in, exited, half }, prior))
}

/// `NmlCore.drag_price`: the read-only price of one drag (`DragAsk` + earlier legs);
/// `{ok, keep, model:{unit,index}, used, band, dry, why, reason}`.
/// Between two natural ends a rare legal place farther on may be missed: the player stops the stroke there and gets it.
pub fn drag_price_of(statics: &[UnitStatic], state: &State, unit: &str, terrain: &Terrain, seams: Seams, spec: &VarDictionary) -> VarDictionary {
    let Some(&si) = state.roster.index.get(unit) else { return not_ok("unknown unit") };
    let (ask, prior) = match drag_ask_of(spec) { Ok(x) => x, Err(why) => return not_ok(why) };
    let a = core_drag_price(statics, state, si, terrain, seams, &ask, &prior);
    let mut model = VarDictionary::new();
    model.set("unit", state.roster.keys.get(a.member).map_or("", String::as_str));
    model.set("index", a.model as i64);
    let mut d = VarDictionary::new();
    d.set("ok", true);
    d.set("keep", a.keep_m);
    d.set("model", &model);
    d.set("used", a.used_in);
    d.set("band", a.band_in);
    d.set("limit", a.limit_in);
    d.set("reason_limit_in", a.reason_limit_in);
    d.set("climb", a.climb_in);
    d.set("prior_in", a.prior_in);
    d.set("prior_climb_in", a.prior_climb_in);
    d.set("invalid", a.invalid);
    d.set("dry", a.dry);
    d.set("why", a.why);
    d.set("reason", a.reason.as_str());
    d
}

/// `NmlCore.move_difficult`: `{"ok": true, "difficult": bool, "left_in"}` (does `check_move` hold this drop to the Difficult cap, and
/// how far may the models in the hand go on then, each with 6" and the inches it rolled at the start) or `{"ok": false, "reason"}`.
/// `drop` as `check_move` takes it; its mode is not read. `spent_in` = the inches each model walked before, below 0 = not in the hand.
pub fn difficult_of(state: &State, unit: &str, terrain: &Terrain, drop: &VarDictionary, seams: Seams) -> VarDictionary {
    let Some(&si) = state.roster.index.get(unit) else { return not_ok("unknown unit") };
    let spent = drop.get("spent_in").map(|s| s.to::<PackedFloat64Array>()).unwrap_or_default();
    match drop_of(drop) {
        Ok(d) => {
            let mut out = VarDictionary::new();
            out.set("ok", true);
            let left = drop_difficult_left(state, si, terrain, &d, spent.as_slice(), seams);
            out.set("difficult", left.is_some());
            out.set("left_in", left.unwrap_or(f64::INFINITY));
            out
        }
        Err(why) => not_ok(why),
    }
}

/// `NmlCore.check_begin`: `{"ok": true}`, or `{"ok": false, "reason", "lines"}` when another
/// unit's activation is open (`open_name` != "") or the loaded game header mixes game systems.
pub fn begin_of(open_name: &str, systems: &[&str]) -> VarDictionary {
    match begin_check((!open_name.is_empty()).then_some(open_name), systems) {
        Ok(()) => {
            let mut d = VarDictionary::new();
            d.set("ok", true);
            d
        }
        Err(refused) => {
            let mut d = not_ok(&refused.reason);
            d.set("lines", &lines_of(&[refused.line]));
            d
        }
    }
}

/// One step. `Some(state)` only on `done`. `refused` carries the input's index and the sentence.
pub fn run(statics: &[UnitStatic], state: &State, unit: &str, terrain: &Terrain, seams: Seams, t: &[Input], enforce: bool) -> (VarDictionary, Option<State>) {
    let mut out = VarDictionary::new();
    let mut next = None;
    match step_activation(statics, state, unit, terrain, seams, t, enforce) {
        ActStep::NeedRoll { index, faces, kind, count, target, owner, owner_key, caster_slot, caster_model, strike, lines, line_casters, landings, cast_over, cast_landings } => {
            out.set("step", "need_roll");
            out.set("index", index as i64);
            out.set("faces", faces as i64);
            out.set("kind", kind);
            out.set("count", count);
            out.set("target", target);
            out.set("owner", owner.as_str());
            out.set("owner_key", owner_key.as_str());
            if let Some(slot) = caster_slot {
                out.set("caster_slot", slot as i64);
            }
            if let Some(model) = caster_model {
                out.set("caster_model", model);
            }
            out.set("strike", strike.map_or(-1, |n| n as i64));
            out.set("lines", &lines_of(&lines));
            if let Some(lc) = line_casters_of(&line_casters) {
                out.set("line_casters", &lc);
            }
            out.set("landings", &landings_of(state, &landings));
            if let Some(over) = cast_over { out.set("cast_over", over as i64); }
            if let Some(n) = cast_landings { out.set("cast_landings", n as i64); }
        }
        ActStep::Open => out.set("step", "open"),
        ActStep::NeedChoice { id, options, owner, wounds, deadly, lines, line_casters, landings, parry, payers, cast_over, cast_landings } => {
            out.set("step", "need_choice");
            out.set("id", id.as_str());
            out.set("wounds", wounds);
            out.set("deadly", &deadly.iter().map(|x| x.to_variant()).collect::<VarArray>());
            let mut all = VarArray::new();
            for o in &options {
                all.push(&o.as_str().to_variant());
            }
            out.set("options", &all);
            out.set("owner", owner.as_str());
            out.set("lines", &lines_of(&lines));
            if let Some(lc) = line_casters_of(&line_casters) {
                out.set("line_casters", &lc);
            }
            out.set("landings", &landings_of(state, &landings));
            if let Some(over) = cast_over { out.set("cast_over", over as i64); }
            if let Some(n) = cast_landings { out.set("cast_landings", n as i64); }
            if !payers.is_empty() {
                let mut ps = VarArray::new();
                for (k, n) in &payers {
                    let mut row = VarArray::new();
                    row.push(&k.as_str().to_variant());
                    row.push(&n.to_variant());
                    ps.push(&row.to_variant());
                }
                out.set("payers", &ps);
            }
            if let Some(q) = parry {
                let mut gs = VarArray::new();
                for g in &q.groups {
                    let mut d = VarDictionary::new();
                    d.set("sources", &g.sources.iter().map(|s| s.as_str().to_variant()).collect::<VarArray>());
                    d.set("ap", g.ap); d.set("deadly", g.deadly); d.set("on6", g.on6); d.set("count", g.count);
                    gs.push(&d.to_variant());
                }
                out.set("groups", &gs);
                out.set("blocked", q.blocked);
                out.set("recommendation", &q.recommendation.iter().map(|x| x.to_variant()).collect::<VarArray>());
                out.set("faces", &q.faces.iter().map(|x| x.to_variant()).collect::<VarArray>());
                out.set("mark", q.mark.as_str());
            }
        }
        ActStep::Refused { index, reason } => out = refused(index, &reason),
        ActStep::Cancelled { lines } => {
            out.set("step", "cancelled");
            out.set("lines", &lines_of(&lines));
        }
        ActStep::Done { state: s, lines, line_casters, landings, unported, revived: ids, reanimation_skip, volley_fired, speed_move, cast_over, cast_landings } => {
            out.set("step", "done");
            if let Some(kind) = speed_move {
                out.set("speed_move", kind);
            }
            if nml_core::acts::rule_on(seams.rules_epoch, nml_core::acts::EPOCH_151_HIT_AND_RUN_ATTACK) {
                out.set("volley_fired", volley_fired);
            }
            out.set("lines", &lines_of(&lines));
            if let Some(over) = cast_over { out.set("cast_over", over as i64); }
            if let Some(n) = cast_landings { out.set("cast_landings", n as i64); }
            if let Some(lc) = line_casters_of(&line_casters) {
                out.set("line_casters", &lc);
            }
            let mut marks = VarArray::new();
            for m in &unported {
                marks.push(&m.to_variant());
            }
            out.set("unported", &marks);
            out.set("landings", &landings_of(state, &landings));
            // A start alone answers what it restored (`revived` / `healed`), which the door lands itself, and no delta row.
            if t.get(1) == Some(&Input::Start) {
                out.set("shaken_skip", reanimation_skip == Some(ReanimationSkip::Shaken));
                out.set("aura_ended", reanimation_skip == Some(ReanimationSkip::AuraEnded));
                let (revived, healed) = restored_of(state, &s, &ids);
                let v3 = |p: [f64; 3]| Vector3::new(p[0] as f32, p[1] as f32, p[2] as f32);
                out.set("revived", &revived.iter().map(|r| vdict! { "unit" => r.key.as_str(), "dead" => r.dead as i64, "wounds" => r.wounds, "at" => v3(r.at) }.to_variant()).collect::<VarArray>());
                out.set("healed", &healed.iter().map(|h| vdict! { "unit" => h.key.as_str(), "slot" => h.slot as i64, "wounds_left" => h.wounds_left }.to_variant()).collect::<VarArray>());
                out.set("delta", &VarArray::new());
            } else {
                out.set("delta", &pack_delta(step_delta(state, &s, unit, t), &s, statics, seams.rules_epoch));
                if let Some(spell) = nml_core::activation::waiting_speed_spell(statics, state, &s, unit, t, seams.rules_epoch) {
                    out.set("waits", spell.as_str());
                }
            }
            out.set("illegal", &plain::variant_of(&legal::illegal_json(&s, &legal::landing_illegal(state, &s, terrain, seams.rules_epoch))));
            next = Some(s);
        }
    }
    (out, next)
}

/// The read-only volley_shots answer (`activation::volley_shots`): `{"step", "exact", "shots": [{"target", "member",
/// "weapon", "index", "attacks", "models", "why"}]}` in roll order, with a refused step's `"reason"`. `exact` is false
/// when a roll before the volley starved (its weapons read filler faces) or the step was refused.
pub fn volley_shots(statics: &[UnitStatic], state: &State, unit: &str, terrain: &Terrain, seams: Seams, t: &[Input], enforce: bool) -> VarDictionary {
    let (step, shots, refusal) = nml_core::activation::volley_shots_detail(statics, state, unit, terrain, seams, t, enforce);
    let mut out = VarDictionary::new();
    let kind = match &step {
        ActStep::NeedRoll { .. } => "need_roll",
        ActStep::Open => "open",
        ActStep::NeedChoice { .. } => "need_choice",
        ActStep::Refused { reason, .. } => {
            out.set("reason", reason.as_str());
            "refused"
        }
        ActStep::Cancelled { .. } => "cancelled",
        ActStep::Done { .. } => "done",
    };
    out.set("step", kind);
    out.set("exact", kind != "refused" && shots.iter().all(|s| s.exact));
    out.set("shots", &shots.iter().map(|s| vdict! {
        "target" => s.target.as_str(), "member" => s.member.as_str(), "weapon" => s.weapon.as_str(), "index" => s.index as i64,
        "attacks" => s.attacks, "models" => s.models, "why" => s.why, "reach" => s.reach, "cut" => s.cut.as_str(),
        "hold_lost" => s.hold_lost,
    }.to_variant()).collect::<VarArray>());
    if let Some(r) = refusal {
        out.set("refusal", &vdict! {
            "guns" => &r.guns.iter().map(|g| vdict! {
                "target" => g.target.as_str(), "member" => g.member.as_str(), "weapon" => g.weapon.as_str(), "index" => g.index as i64,
                "why" => g.why.as_str(), "range_in" => &g.range_in.map_or(Variant::nil(), |v| v.to_variant()),
                "distance_in" => &g.distance_in.map_or(Variant::nil(), |v| v.to_variant()),
                "shortfall_in" => &g.shortfall_in.map_or(Variant::nil(), |v| v.to_variant()), "cut" => g.cut.as_str(), "hold_lost" => g.hold_lost,
            }.to_variant()).collect::<VarArray>(),
        }.to_variant());
    }
    out
}

/// A refusal that is not the core's: the call itself was wrong (unknown handle, malformed entry).
pub fn refused(index: usize, reason: &str) -> VarDictionary {
    let mut d = VarDictionary::new();
    d.set("step", "refused");
    d.set("index", index as i64);
    d.set("reason", reason);
    d
}
