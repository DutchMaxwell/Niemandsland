//! The owner's picks (`tag_target:..`): the ids an activation may ask, the card the table prints for each, and the targets of
//! a Buff or Debuff. The owner is asked `tag_target:<bearer>:<rule>` only where the table offers that id and there are more
//! legal targets than picks (`EPOCH_199_MARK_GRANTS`).

use super::*;

/// The targets of `b` and how they came to be: the owner's answer where one is asked, else `auto`. The second value ends the
/// log line ("" = nothing was asked: the computer, a recorded game, or no choice to make).
#[allow(clippy::too_many_arguments)] // the tray and report join the seam's parity args
pub(super) fn picks(
    statics: &[UnitStatic], next: &State, bearer: usize, b: &UtilityBuff, auto: Vec<usize>, seams: Seams,
    board: Option<&Terrain>, tray: Option<&mut Tray>,
) -> (Vec<usize>, &'static str) {
    let Some(tray) = tray.filter(|_| asks(b) && rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)) else {
        return (auto, "");
    };
    let key = next.roster.keys[bearer].clone();
    let id = format!("tag_target:{key}:{}", b.name);
    if !tray.feed().is_some_and(|f| f.free_choices.iter().any(|c| c.id == id)) {
        return (auto, "");
    }
    let max = b.max_targets.max(1) as usize;
    let options = every_target(statics, next, bearer, b, seams, board);
    if options.len() <= max {
        return (auto, "");
    }
    let hints = std::iter::once(format!("max:{max}")).chain(options.iter().map(|&u| next.roster.keys[u].clone())).collect();
    let Some(answer) = tray.reach_free_hinted(&id, &key, hints) else { return (auto, "") };
    if answer == "auto" {
        return (auto, " (automatic)");
    }
    let mut chosen: Vec<usize> = Vec::new();
    for part in answer.split(',') {
        match options.iter().copied().find(|&u| next.roster.keys[u] == part) {
            Some(u) if !chosen.contains(&u) && chosen.len() < max => chosen.push(u),
            _ => {
                let name = &statics[next.roster.profile[bearer]].name;
                tray.refuse_free(&id, format!("{}: {name} picks up to {max} of the legal targets", b.name));
                return (Vec::new(), "");
            }
        }
    }
    (chosen, " (picked by the owner)")
}

/// The rows whose owner picks: every Buff and Debuff.
fn asks(b: &UtilityBuff) -> bool {
    !b.vs_target && b.reposition_in == 0.0 && (b.name.ends_with(" Buff") || b.name.ends_with(" Debuff"))
}

fn every_target(
    statics: &[UnitStatic], next: &State, bearer: usize, b: &UtilityBuff, seams: Seams, board: Option<&Terrain>,
) -> Vec<usize> {
    let all = UtilityBuff { max_targets: next.units() as i64, ..b.clone() };
    let mut out = utility_targets(statics, next, bearer, &all, seams, board);
    // Rules 3.6 Speed Debuff: an ordinary model of a multi-model unit is no legal pick.
    if b.target == "enemy" && crate::rules::base_rule_name(&b.grants_rule) == "Slow"
        && rule_on(seams.rules_epoch, crate::acts::EPOCH_73_V36)
    {
        out.retain(|&u| next.alive[u] <= 1 || !next.attached[u].is_empty());
    }
    out
}

/// Army books 3.6.1: these rules pick one MODEL in every game that has them, every other pick rule a unit.
pub(super) const PICKS_A_MODEL: [&str; 2] = ["Casting Buff", "Speed Debuff"];

/// The card a human owner answers: the table prints these words and works none of them out. `{unit}` stands for the bearer's
/// name as the table shows it.
pub struct PickCard {
    pub title: String,
    pub text: String,
    pub ok: &'static str,
    pub cancel: &'static str,
    /// The short name the other table's waiting line uses.
    pub name: String,
    pub max: usize,
}

/// The tag rule of `bearer` that is still open, in the order its beats ask (Piercing Tag first).
fn open_tag(statics: &[UnitStatic], state: &State, bearer: usize) -> Option<&'static str> {
    let s = &statics[state.roster.profile[bearer]];
    let tag = s.piercing_tags.iter().any(|t| t.name == "Piercing Tag");
    if tag && !state.piercing_tag_used[bearer] {
        return Some("Piercing Tag");
    }
    ["Precision Target", "Precision Tag"].into_iter().find(|name| {
        s.utility_buffs.iter().any(|b| b.name == *name) && !state.precision_used[bearer].iter().any(|u| u == name)
    })
}

/// The `tag_target:` ids the activation of `si` may ask its owner: the table offers them, the core asks where there is a choice.
pub fn open_pick_ids(statics: &[UnitStatic], state: &State, si: usize, seams: Seams) -> Vec<String> {
    let mut ids: Vec<String> = Vec::new();
    let mut bearers = vec![si];
    if seams.hero_attach {
        bearers.extend(state.attached[si].iter().copied());
    }
    for bearer in bearers.into_iter().filter(|&u| state.alive[u] > 0) {
        let key = &state.roster.keys[bearer];
        if open_tag(statics, state, bearer).is_some() {
            ids.push(format!("tag_target:{key}"));
        }
        if !rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
            continue;
        }
        for b in statics[state.roster.profile[bearer]].utility_buffs.iter().filter(|b| asks(b)) {
            let id = format!("tag_target:{key}:{}", b.name);
            if !ids.contains(&id) {
                ids.push(id);
            }
        }
    }
    ids
}

/// The card of the choice `id`, `max` = how many the core's options allow; `None` for a choice the core writes no card for.
pub fn pick_card(statics: &[UnitStatic], state: &State, id: &str, max: usize) -> Option<PickCard> {
    let mut parts = id.split(':');
    let (kind, key, third) = (parts.next()?, parts.next()?, parts.next());
    let card = |title: &str, text: String, ok, cancel| {
        Some(PickCard { title: title.to_string(), text, ok, cancel, name: format!("{title} target"), max })
    };
    if kind == "post_melee" && id.ends_with(":target") {
        return card("Retreating Strike", "{unit}'s Retreating Strike: check 1 enemy:".into(), "Strike", "Nearest");
    }
    if kind != "tag_target" {
        return None;
    }
    let bearer = *state.roster.index.get(key)?;
    let Some(rule) = third else {
        let rule = open_tag(statics, state, bearer).unwrap_or("Precision Tag");
        let text = match (rule, max > 1) {
            ("Precision Target", true) => format!("{{unit}}'s {rule}: check up to {max} enemies (1 token each):"),
            ("Precision Target", false) => format!("{{unit}}'s {rule}: check 1 enemy (1 token):"),
            (_, true) => format!("{{unit}}'s {rule}: check 1 enemy to stack {max}, or up to {max} for 1 each:"),
            (_, false) => format!("{{unit}}'s {rule}: check 1 enemy:"),
        };
        return card(rule, text, "Tag", "Automatic");
    };
    let b = statics[state.roster.profile[bearer]].utility_buffs.iter().find(|b| b.name == rule)?;
    let side = if b.target == "enemy" { "enemy" } else { "friendly" };
    let noun = if PICKS_A_MODEL.contains(&rule) { "model" } else { "unit" };
    let count = if max > 1 { format!("up to {max} {side} {noun}s") } else { format!("1 {side} {noun}") };
    card(rule, format!("{{unit}}'s {rule}: check {count}, {}.", gets(b, max > 1)), "Pick", "Automatic")
}

/// What the picked unit gets, in the card's words.
fn gets(b: &UtilityBuff, several: bool) -> String {
    let subject = if several { "each" } else { "it" };
    let once = if b.once { " once" } else { "" };
    let mut bits: Vec<String> = Vec::new();
    for (v, what) in [(b.hit_mod, "to hit"), (b.casting_mod, "to casting rolls"), (b.morale_mod, "to Morale tests"),
        (b.def_mod + b.defense_mod, "to Defense rolls")]
    {
        if v != 0 {
            bits.push(format!("{v:+} {what}"));
        }
    }
    if b.ap_mod != 0 {
        bits.push(format!("AP({:+})", b.ap_mod));
    }
    // Slow and Fast are said in inches (Common Rules rows), every other grant by its name.
    let speed = crate::rules::RulesMap::default().printed_move_delta(&b.grants_rule, false);
    if !b.grants_rule.is_empty() && speed.is_none() {
        bits.push(b.grants_rule.clone());
    }
    let mut out: Vec<String> = Vec::new();
    if !bits.is_empty() {
        out.push(format!("gets {}", bits.join(" and ")));
    }
    if let Some([advance, rush]) = speed {
        let way = if advance < 0 { "slower" } else { "faster" };
        out.push(format!("moves {}\" {way} on Advance and {}\" {way} on Rush or Charge", advance.abs(), rush.abs()));
    }
    if b.move_mod != 0 {
        out.push(format!("moves {}\" {}", b.move_mod.abs(), if b.move_mod < 0 { "slower" } else { "faster" }));
    }
    format!("{subject} {}{once}", out.join(" and "))
}
