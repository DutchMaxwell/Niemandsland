//! One-core P3 step 46 (N3 b): `NmlCore.round_end` / `round_begin`, marshalling only - `nml_core::round` rules. The table's
//! words go in as a plain dictionary, the answer comes out as one. Neither call hands Seams to the core.
use crate::{actcall, plain};
use godot::prelude::*;
use nml_core::logline::LogLine;
use nml_core::mission::vp_of;
use nml_core::round::{MoraleArgs, MoraleStep, RoundWords};
use nml_core::state::State;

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

/// The round end's answer: every objective's owner, the VP ledger (`[0, 0]` without one) and its memo, the lines.
pub fn end_of(state: &State, lines: &[LogLine]) -> VarDictionary {
    let mut out = VarDictionary::new();
    let owners: VarArray = state.objectives.iter().map(|o| o.owner.to_variant()).collect();
    let vp = vp_of(state.vp.as_deref());
    out.set("owners", &owners);
    out.set("vp", &varray![vp[0], vp[1]]);
    out.set("vp_memo", &state.vp_memo.as_deref().map_or_else(|| VarDictionary::new().to_variant(), plain::variant_of));
    out.set("lines", &actcall::lines_of(lines));
    out
}

/// The round begin's answer: the opener and the "Round %d begins" line.
pub fn begin_of(opener: i64, lines: &[LogLine]) -> VarDictionary {
    let mut out = VarDictionary::new();
    out.set("opener", opener);
    out.set("lines", &actcall::lines_of(lines));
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
        over_in: opt_f("over_in"), charge_from_in: opt_f("charge_from_in"), use_hero: flag("use_hero", true),
    }, epoch)
}

pub fn supplied_of(arr: &VarArray) -> Result<Vec<Vec<u8>>, &'static str> {
    arr.iter_shared().map(|g| plain::any_array(&g).iter_shared().map(|f| {
        let v = plain::int(&f);
        (1..=6).contains(&v).then_some(v as u8).ok_or("supplied dice faces must be in 1..=6")
    }).collect()).collect()
}

pub fn morale_step_of(step: MoraleStep) -> VarDictionary {
    let mut d = VarDictionary::new();
    match step {
        MoraleStep::NeedRoll { index, faces, kind, count, target, owner, skip_great_banner, lines } => {
            d.set("step", "need_roll"); d.set("index", index as i64); d.set("faces", faces as i64);
            d.set("kind", kind); d.set("count", count); d.set("target", target);
            d.set("owner", owner.as_str()); d.set("skip_great_banner", skip_great_banner); d.set("lines", &actcall::lines_of(&lines));
        }
        MoraleStep::Done { outcome, self_wounds, already_shaken, skip_great_banner, lines } => {
            d.set("step", "done"); d.set("outcome", outcome); d.set("self_wounds", self_wounds);
            d.set("already_shaken", already_shaken); d.set("skip_great_banner", skip_great_banner); d.set("lines", &actcall::lines_of(&lines));
        }
        MoraleStep::Refused(reason) => return morale_refused(&reason),
    }
    d
}
