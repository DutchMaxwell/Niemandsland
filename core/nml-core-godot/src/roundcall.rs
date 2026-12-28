//! One-core P3 step 46 (N3 b): `NmlCore.round_end` / `round_begin`, marshalling only - `nml_core::round` rules. The table's
//! words go in as a plain dictionary, the answer comes out as one. Neither call hands Seams to the core.
use crate::{actcall, plain};
use godot::prelude::*;
use nml_core::activation::Input;
use nml_core::dangerous::{DangerousArgs, DangerousStep, WoundMoraleArgs};
use nml_core::dice::Morale;
use nml_core::effect::{EffectHitsArgs, EffectStep, SurpriseStep};
use nml_core::mission::{mission_winner, role_winner, vp_of};
use nml_core::round::{MoraleArgs, MoraleStep, RoundBeginOut, RoundEndOut, RoundWords};
use nml_core::state::{Marker, State};

/// `{"labels": {player id: label}, "cite": String, "placed_by": {unit key: rule}}`. An absent key reads empty; a key of
/// another shape is refused (`Err`), never read as empty.
pub fn words_of(d: &VarDictionary) -> Result<RoundWords, &'static str> {
    let dict = |k: &str| d.get(k).map_or(Ok(VarDictionary::new()), |v| v.try_to::<VarDictionary>().map_err(|_| "words: labels and placed_by must be dictionaries"));
    let text = |v: &Variant| v.try_to::<GString>().map(|s| s.to_string()).map_err(|_| "words: the cite, labels, unit keys and rules must be strings");
    let mut w = RoundWords { cite: d.get("cite").map_or(Ok(String::new()), |v| text(&v))?, ..RoundWords::default() };
    for (k, v) in dict("labels")?.iter_shared() {
        w.labels.push((k.try_to::<i64>().map_err(|_| "words: a label's key must be a player id")?, text(&v)?));
    }
    for (k, v) in dict("placed_by")?.iter_shared() {
        w.placed_by.push((text(&k)?, text(&v)?));
    }
    Ok(w)
}

/// The round end's answer: objective owners, VP ledger and memo, lines, plus marker updates/events.
pub fn end_of(state: &State, res: &RoundEndOut) -> VarDictionary {
    let mut out = VarDictionary::new();
    let owners: VarArray = res.owners.iter().map(|o| o.to_variant()).collect();
    let vp = vp_of(state.vp.as_deref());
    out.set("owners", &owners);
    out.set("vp", &varray![vp[0], vp[1]]);
    out.set("vp_memo", &state.vp_memo.as_deref().map_or_else(|| VarDictionary::new().to_variant(), plain::variant_of));
    out.set("lines", &actcall::lines_of(&res.lines));
    let mut markers = VarArray::new();
    for mk in &state.markers_meta {
        let mut d = VarDictionary::new();
        d.set("revealed", mk.revealed); d.set("destroyed", mk.destroyed); d.set("destroyed_seq", mk.destroyed_seq);
        d.set("carried_by", if mk.carried_by >= 0 { state.key(mk.carried_by as usize) } else { "" });
        markers.push(&d.to_variant());
    }
    out.set("markers", &markers);
    let seq: VarArray = state.destroy_seq.iter().map(|n| n.to_variant()).collect();
    out.set("destroy_seq", &seq);
    let mut reveals = VarArray::new();
    for r in &res.reveals {
        let mut d = VarDictionary::new();
        d.set("index", r.index as i64); d.set("secret", r.secret.as_str()); d.set("unit_id", r.unit_id.as_str());
        reveals.push(&d.to_variant());
    }
    out.set("reveals", &reveals);
    let mut carried = VarArray::new();
    for c in &res.carried {
        let mut d = VarDictionary::new();
        d.set("index", c.index as i64); d.set("unit_id", c.unit_id.as_str());
        carried.push(&d.to_variant());
    }
    out.set("carried", &carried);
    out
}

/// Referee winner verdict ("p1" / "p2" / "draw"): uses the live board handle when present (including
/// `escort` / `extract` role missions), or the pure `args` dictionary when `state` is `None`.
pub fn mission_winner_of(state: Option<&State>, args: &VarDictionary) -> &'static str {
    let ints = |k: &str| args.get(k).map(|v| plain::any_array(&v).iter_shared().map(|e| plain::int(&e)).collect::<Vec<_>>());
    let num = |k: &str| args.get(k).map_or(0.0, |v| plain::num(&v));
    if let Some(st) = state {
        if &*st.scoring == "escort" || &*st.scoring == "extract" {
            let (w, d) = (num("table_w_in"), num("table_d_in"));
            if w <= 0.0 || d <= 0.0 { return ""; }
            let edge = args.get("deploy_edge").map(|v| plain::int(&v)).filter(|&e| e != 0)
                .or_else(|| st.markers_meta.iter().map(|m| m.deploy_edge).find(|&e| e != 0)).unwrap_or(0);
            return role_winner(&st.scoring, st, edge, w, d).unwrap_or("");
        }
        let owners = ints("owners").unwrap_or_else(|| st.objectives.iter().map(|o| o.owner).collect());
        let alive = |k: &str, p: i64| args.get(k).map(|v| plain::int(&v)).filter(|&n| n >= 0)
            .unwrap_or_else(|| (0..st.units()).filter(|&u| st.player[u] == p).map(|u| st.alive[u].max(0)).sum());
        return mission_winner(&st.scoring, &owners, vp_of(st.vp.as_deref()), &st.markers_meta, alive("alive1", 1), alive("alive2", 2));
    }
    let scoring = args.get("scoring").map_or_else(|| "end".to_string(), |v| plain::text(&v));
    let owners = ints("owners").unwrap_or_default();
    let vpv = ints("vp").unwrap_or_default();
    let vp = [*vpv.first().unwrap_or(&0), *vpv.get(1).unwrap_or(&0)];
    let markers: Vec<Marker> = args.get("markers").map(|v| plain::any_array(&v).iter_shared().filter_map(|e| e.try_to::<VarDictionary>().ok()).map(|m| Marker {
        owned_by: m.get("owned_by").map_or(0, |x| plain::int(&x)),
        destroyed: m.get("destroyed").is_some_and(|x| plain::flag(&x)),
        ..serde_json::from_str::<Marker>("{}").unwrap()
    }).collect()).unwrap_or_default();
    mission_winner(&scoring, &owners, vp, &markers, args.get("alive1").map_or(0, |v| plain::int(&v)), args.get("alive2").map_or(0, |v| plain::int(&v)))
}

/// The round begin's answer: the opener, the "Round %d begins" line, and per-unit expired spell records.
pub fn begin_of(res: &RoundBeginOut) -> VarDictionary {
    let mut out = VarDictionary::new();
    out.set("opener", res.opener);
    out.set("fatigue_resets", &res.fatigue_resets.iter().map(GString::from).collect::<PackedStringArray>());
    out.set("lines", &actcall::lines_of(&res.lines));
    let mut expired = VarDictionary::new();
    for (unit_id, buffs) in &res.expired_buffs {
        let mut arr = VarArray::new();
        for b in buffs {
            let mut d = VarDictionary::new();
            d.set("index", b.index as i64);
            d.set("spell", b.spell.as_str());
            d.set("scope", b.scope.as_str());
            arr.push(&d.to_variant());
        }
        expired.set(unit_id.as_str(), &arr);
    }
    out.set("expired_buffs", &expired);
    out
}

/// A call the core did not take: the reason, no handle.
pub fn refused(reason: &str) -> VarDictionary {
    let mut d = VarDictionary::new();
    d.set("refused", reason);
    d
}

pub fn morale_refused(reason: &str) -> VarDictionary {
    let mut d = VarDictionary::new();
    d.set("step", "refused"); d.set("reason", reason); d
}

pub fn morale_args_of(opts: &VarDictionary) -> (MoraleArgs, Option<u32>) {
    let flag = |k: &str, def: bool| opts.get(k).map_or(def, |v| plain::flag(&v));
    let opt_f = |k: &str| opts.get(k).map(|v| plain::num(&v)).filter(|&x| x >= 0.0);
    let cause = opts.get("cause").map(|v| plain::text(&v)).filter(|s| !s.is_empty());
    let epoch = opts.get("rules_epoch").and_then(|v| u32::try_from(plain::int(&v)).ok());
    (MoraleArgs {
        melee: flag("melee", false), charged_by_enemy: !flag("own_charge", false), cause,
        over_in: opt_f("over_in"), charge_from_in: opt_f("charge_from_in"), use_hero: flag("use_hero", true), ask_hero_morale: flag("ask_hero_morale", false),
        land: flag("land", false), human_owner: flag("human_owner", false), alloc: morale_alloc_of(opts), charged_side: None,
    }, epoch)
}

/// The owner's answer to `wound_alloc:morale:<unit>:0` (opts "morale_alloc"; "" = not answered yet).
fn morale_alloc_of(opts: &VarDictionary) -> String {
    opts.get("morale_alloc").map_or_else(String::new, |v| plain::text(&v))
}

pub fn supplied_of(arr: &VarArray) -> Result<Vec<Vec<u8>>, &'static str> {
    arr.iter_shared().map(|g| plain::any_array(&g).iter_shared().map(|f| {
        let v = plain::int(&f);
        (1..=6).contains(&v).then_some(v as u8).ok_or("supplied dice faces must be in 1..=6")
    }).collect()).collect()
}

fn options_of(options: &[String]) -> VarArray { options.iter().map(|o| o.as_str().to_variant()).collect() }

/// `state` = the board the step ran on (its landings name models by their place on it).
pub fn morale_step_of(state: &State, step: MoraleStep) -> VarDictionary {
    let mut d = VarDictionary::new();
    match step {
        MoraleStep::NeedRoll { index, faces, kind, count, target, owner, skip_great_banner, spend_roles, keep_spell, lines } => {
            d.set("step", "need_roll"); d.set("index", index as i64); d.set("faces", faces as i64);
            d.set("kind", kind); d.set("count", count); d.set("target", target);
            d.set("owner", owner.as_str()); d.set("skip_great_banner", skip_great_banner);
            d.set("spend_roles", &spend_roles.iter().map(|r| r.to_variant()).collect::<VarArray>());
            d.set("keep_spell", keep_spell); d.set("lines", &actcall::lines_of(&lines));
        }
        MoraleStep::NeedChoice { id, options, owner, wounds, lines, landings } => {
            d.set("step", "need_choice"); d.set("id", id.as_str()); d.set("options", &options_of(&options));
            d.set("owner", owner.as_str()); d.set("wounds", wounds); d.set("lines", &actcall::lines_of(&lines));
            d.set("landings", &actcall::landings_of(state, &landings));
        }
        MoraleStep::Done { outcome, self_wounds, already_shaken, skip_great_banner, lines, landings } => {
            d.set("step", "done"); d.set("outcome", outcome); d.set("self_wounds", self_wounds);
            d.set("already_shaken", already_shaken); d.set("skip_great_banner", skip_great_banner); d.set("lines", &actcall::lines_of(&lines));
            d.set("landings", &actcall::landings_of(state, &landings));
        }
        MoraleStep::Refused(reason) => return morale_refused(&reason),
    }
    d
}

pub fn dangerous_args_of(opts: &VarDictionary) -> (DangerousArgs, Option<u32>) {
    let placed = |k: &str| opts.get(k).and_then(|v| actcall::input_of(&v)).and_then(|p| match p { Input::Placed { at, trails, .. } => Some((at, trails)), _ => None });
    let flag = |k: &str, def: bool| opts.get(k).map_or(def, |v| plain::flag(&v));
    let pose = match opts.get("walked").and_then(|v| actcall::input_of(&v)) { Some(Input::Placed { pose, .. }) => pose, _ => None };
    (DangerousArgs {
        protection: opts.get("protection").map(|v| plain::text(&v)),
        dice: opts.get("dice").map_or(0, |v| plain::int(&v)), unstable: flag("unstable", false), wreck: flag("wreck", false),
        cite: opts.get("cite").map_or_else(String::new, |v| plain::text(&v)), human_owner: flag("human_owner", false),
        check_morale: flag("check_morale", false), skip_hero: !flag("use_hero", true), ask_hero_morale: flag("ask_hero_morale", false),
        land: flag("land", false), morale_alloc: morale_alloc_of(opts),
        // `walked` = the session's `placed` input: the move this test is owed for.
        walked: placed("walked"), pose, stepped: placed("stepped"),
    }, opts.get("rules_epoch").and_then(|v| u32::try_from(plain::int(&v)).ok()))
}

pub fn dangerous_step_of(state: &State, step: DangerousStep) -> (VarDictionary, Option<State>) {
    let mut d = VarDictionary::new();
    match step {
        DangerousStep::NeedRoll { index, faces, kind, count, target, owner, skip_great_banner, spend_roles, keep_spell, lines, landings } => {
            d.set("step", "need_roll"); d.set("index", index as i64); d.set("faces", faces as i64); d.set("kind", kind);
            d.set("count", count); d.set("target", target); d.set("owner", owner.as_str()); d.set("skip_great_banner", skip_great_banner);
            d.set("spend_roles", &spend_roles.iter().map(|r| r.to_variant()).collect::<VarArray>());
            d.set("keep_spell", keep_spell);
            d.set("lines", &actcall::lines_of(&lines)); d.set("landings", &actcall::landings_of(state, &landings)); (d, None)
        }
        DangerousStep::NeedChoice { id, options, owner, wounds, lines, landings } => {
            d.set("step", "need_choice"); d.set("id", id.as_str()); d.set("options", &options_of(&options)); d.set("owner", owner.as_str());
            d.set("wounds", wounds); d.set("lines", &actcall::lines_of(&lines)); d.set("landings", &actcall::landings_of(state, &landings)); (d, None)
        }
        DangerousStep::Done { state: next, landings, lines, wounds_landed, spent_regen_grant, regen_spent, morale, skip_great_banner } => {
            if let Some(spent) = regen_spent {
                let mut records = VarArray::new();
                for (u, idx) in spent {
                    let r = &state.buffs[u][idx];
                    records.push(&varray![state.key(u), r.name.as_ref(), r.scope.as_ref()].to_variant());
                }
                d.set("regen_spent", &records);
            }
            d.set("step", "done"); d.set("landings", &actcall::landings_of(state, &landings)); d.set("lines", &actcall::lines_of(&lines));
            d.set("wounds_landed", wounds_landed); d.set("spent_regen_grant", spent_regen_grant); d.set("morale_checked", morale.is_some()); d.set("skip_great_banner", skip_great_banner);
            if let Some(m) = morale {
                d.set("outcome", match m.outcome { Morale::Passed => "passed", Morale::Shaken => "shaken", Morale::Routed => "routed" });
                d.set("self_wounds", m.self_wounds); d.set("already_shaken", m.already_shaken);
            }
            (d, Some(*next))
        }
        DangerousStep::Refused(reason) => (morale_refused(&reason), None),
    }
}

pub fn wound_morale_args_of(opts: &VarDictionary) -> (WoundMoraleArgs, Option<u32>) {
    let flag = |k: &str, def: bool| opts.get(k).map_or(def, |v| plain::flag(&v));
    (WoundMoraleArgs {
        alive_before: opts.get("alive_before").map_or(0, |v| plain::int(&v)), wounds_before: opts.get("wounds_before").map_or(-1, |v| plain::int(&v)),
        cause: opts.get("cause").map_or_else(|| "Dangerous terrain".to_string(), |v| plain::text(&v)),
        melee: flag("melee", false), skip_hero: !flag("use_hero", true), ask_hero_morale: flag("ask_hero_morale", false),
        land: flag("land", false), human_owner: flag("human_owner", false), morale_alloc: morale_alloc_of(opts),
    }, opts.get("rules_epoch").and_then(|v| u32::try_from(plain::int(&v)).ok()))
}

pub fn wound_morale_step_of(state: &State, step: Option<MoraleStep>) -> VarDictionary {
    let Some(s) = step else { let mut d = VarDictionary::new(); d.set("step", "done"); d.set("triggered", false); d.set("lines", &VarArray::new()); return d; };
    let mut d = morale_step_of(state, s); d.set("triggered", true); d
}

pub fn effect_args_of(opts: &VarDictionary) -> (EffectHitsArgs, Option<u32>) {
    let text = |k: &str, def: &str| opts.get(k).map_or_else(|| def.to_string(), |v| plain::text(&v));
    let int = |k: &str, def: i64| opts.get(k).map_or(def, |v| plain::int(&v));
    let flag = |k: &str, def: bool| opts.get(k).map_or(def, |v| plain::flag(&v));
    let epoch = opts.get("rules_epoch").and_then(|v| u32::try_from(plain::int(&v)).ok());
    let human_owner = flag("human_owner", false);
    let protection = opts.get("protection").map(|v| plain::text(&v));
    if text("source", "") == "trap" {
        return (EffectHitsArgs { protection, ..EffectHitsArgs::mission_trap(human_owner) }, epoch);
    }
    (
        EffectHitsArgs {
            name: text("name", "Trap"),
            mission_trap: false,
            hits_dice: text("hits_dice", "d6+1"),
            hits: int("hits", 0),
            ap: int("ap", 0),
            melee_defense: flag("melee_defense", true),
            protection,
            human_owner,
        },
        epoch,
    )
}

pub fn effect_step_of(step: EffectStep, state: &State) -> VarDictionary {
    let mut d = VarDictionary::new();
    match step {
        EffectStep::NeedRoll { index, faces, kind, count, target, owner, lines, landings } => {
            d.set("step", "need_roll");
            d.set("index", index as i64);
            d.set("faces", faces as i64);
            d.set("kind", kind);
            d.set("count", count);
            d.set("target", target);
            d.set("owner", owner.as_str());
            d.set("lines", &actcall::lines_of(&lines));
            d.set("landings", &actcall::landings_of(state, &landings));
        }
        EffectStep::NeedChoice { id, options, owner, wounds, lines, landings } => {
            d.set("step", "need_choice");
            d.set("id", id.as_str());
            let opts: VarArray = options.iter().map(|s| s.as_str().to_variant()).collect();
            d.set("options", &opts);
            d.set("owner", owner.as_str());
            d.set("wounds", wounds);
            d.set("lines", &actcall::lines_of(&lines));
            d.set("landings", &actcall::landings_of(state, &landings));
        }
        EffectStep::Done { landings, lines, wounds_landed, spent_regen_grant } => {
            d.set("step", "done");
            d.set("landings", &actcall::landings_of(state, &landings));
            d.set("lines", &actcall::lines_of(&lines));
            d.set("wounds_landed", wounds_landed);
            d.set("spent_regen_grant", spent_regen_grant);
        }
        EffectStep::Refused(reason) => return morale_refused(&reason),
    }
    d
}

/// `step_surprise`'s answer (`nml_core::effect::step_surprise`): the shape of `dangerous_step_of`, plus `latched` and the
/// activation's `delta` rows (the door lands them with `CoreActivation.land_delta`) on done.
pub fn surprise_step_of(state: &State, statics: &[nml_core::unit::UnitStatic], rules_epoch: u32, step: SurpriseStep) -> (VarDictionary, Option<State>) {
    let mut d = VarDictionary::new();
    match step {
        SurpriseStep::NeedRoll { index, faces, kind, count, target, owner, owner_key, lines, landings } => {
            d.set("step", "need_roll"); d.set("index", index as i64); d.set("faces", faces as i64); d.set("kind", kind);
            d.set("count", count); d.set("target", target); d.set("owner", owner.as_str()); d.set("owner_key", owner_key.as_str());
            d.set("lines", &actcall::lines_of(&lines)); d.set("landings", &actcall::landings_of(state, &landings)); (d, None)
        }
        SurpriseStep::NeedChoice { id, options, owner, wounds, lines, landings } => {
            d.set("step", "need_choice"); d.set("id", id.as_str()); d.set("options", &options_of(&options)); d.set("owner", owner.as_str());
            d.set("wounds", wounds);
            d.set("lines", &actcall::lines_of(&lines)); d.set("landings", &actcall::landings_of(state, &landings)); (d, None)
        }
        SurpriseStep::Done { state: next, landings, lines, latched } => {
            d.set("step", "done"); d.set("landings", &actcall::landings_of(state, &landings)); d.set("lines", &actcall::lines_of(&lines));
            d.set("latched", &options_of(&latched));
            d.set("delta", &actcall::delta_array(state, &next, statics, rules_epoch));
            (d, Some(*next))
        }
        SurpriseStep::Refused(reason) => (morale_refused(&reason), None),
    }
}
