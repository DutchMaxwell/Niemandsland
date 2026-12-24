//! The owner's picks (`tag_target:..`): the ids an activation may ask, the card the table prints for each, and the targets of
//! a Buff or Debuff, and Spell Drain and the placed Marks, which the books put "before attacking". The owner is asked `tag_target:<bearer>:<rule>` only where the table offers that id and there are more
//! legal targets than picks (`EPOCH_199_MARK_GRANTS`).

use super::*;

/// The Marks this beat places; the other Marks still land on the unit attacked (`tray_vs_marks`).
const PLACED_BEFORE: [&str; 2] = ["Piercing Shooting Mark", "Unpredictable Fighter Mark"];
/// The AP grant the Piercing Shooting Mark leaves on the marked unit (its row prints the value, not a rule name).
const MARK_AP_GRANT: &str = "AP(+1) when shooting";

/// The rows this module owns from 199: the Buff loop and the attack seam leave them.
pub(super) fn owns(b: &UtilityBuff) -> bool {
    b.spell_token_drain > 0 || PLACED_BEFORE.contains(&b.name.as_str())
}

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

/// The rows whose owner picks: every Buff and Debuff, and the rows this module owns.
fn asks(b: &UtilityBuff) -> bool {
    owns(b) || (!b.vs_target && b.reposition_in == 0.0 && (b.name.ends_with(" Buff") || b.name.ends_with(" Debuff")))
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
pub(super) const PICKS_A_MODEL: [&str; 3] = ["Casting Buff", "Speed Debuff", "Spell Drain"];

/// Of those, the ones whose candidates are single models: a unit and each of its joined Heroes apart.
pub(super) const PICKS_BY_MEMBER: [&str; 2] = ["Casting Buff", "Spell Drain"];

/// The owner's single pick among `keys` for `bearer`'s `rule`: `None` keeps the automatic pick. Asked only with a choice, from
/// `EPOCH_199_MARK_GRANTS`. The second value ends the rule's log line.
pub(super) fn one_of(tray: &mut Tray, next: &State, seams: Seams, bearer: usize, rule: &str, keys: &[String]) -> (Option<usize>, &'static str) {
    let key = next.roster.keys[bearer].clone();
    let id = format!("tag_target:{key}:{rule}");
    if keys.len() < 2 || !rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
        || !tray.feed().is_some_and(|f| f.free_choices.iter().any(|c| c.id == id))
    {
        return (None, "");
    }
    let hints = std::iter::once("max:1".to_string()).chain(keys.iter().cloned()).collect();
    let Some(answer) = tray.reach_free_hinted(&id, &key, hints) else { return (None, "") };
    if answer == "auto" {
        return (None, " (automatic)");
    }
    let found = keys.iter().position(|k| *k == answer);
    if found.is_none() {
        tray.refuse_free(&id, format!("{rule}: {answer} is not a legal pick"));
    }
    (found, " (picked by the owner)")
}

/// The picks that fall inside a step, as `(rule, card sentence)`.
fn step_sentence(rule: &str) -> Option<String> {
    match rule {
        "Mend" => Some("{unit}'s Mend: check 1 wounded friendly model to heal.".to_string()),
        "Crossing Attack" | "Crossing Strike" | "Strafing" => Some(format!("{{unit}}'s {rule}: check 1 enemy unit it crossed.")),
        _ => None,
    }
}

/// Every wounded model on the bearer's side, keyed as Mend's options are, with the wounds it has left.
fn wounded_models(statics: &[UnitStatic], state: &State, bearer: usize) -> Vec<(String, String)> {
    let mut out = Vec::new();
    for u in (0..state.units()).filter(|&u| state.player[u] == state.player[bearer]) {
        let max = &statics[state.roster.profile[u]].wounds_max;
        let off = max.len().saturating_sub(state.positions[u].len()); // casualties come off the front
        for (m, &left) in state.wounds[u].iter().enumerate() {
            if let Some(&full) = max.get(off + m).filter(|&&full| left < full) {
                out.push((format!("{}#{m}", state.roster.keys[u]), format!(" ({left} of {full} wounds left)")));
            }
        }
    }
    out
}

/// The card a human owner answers: the table prints these words and works none of them out. `{unit}` stands for the bearer's
/// name as the table shows it.
pub struct PickCard {
    pub title: String,
    pub text: String,
    pub ok: &'static str,
    pub cancel: &'static str,
    /// The short name the other table's waiting line uses.
    pub name: String,
    /// Words the table writes after an option's unit name, by option (the wounds of a model Mend can heal).
    pub notes: Vec<(String, String)>,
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
    let mut chain = vec![si];
    if seams.hero_attach {
        chain.extend(state.attached[si].iter().copied());
    }
    if rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        for &b in chain.iter().filter(|&&b| state.alive[b] > 0) {
            let s = &statics[state.roster.profile[b]];
            for rule in [s.mend_active.then_some("Mend"), s.crossing_attack.is_some().then_some("Crossing Attack")].into_iter().flatten() {
                ids.push(format!("tag_target:{}:{rule}", state.roster.keys[b]));
            }
        }
        // One strafe per activation for the whole chain, asked of the acting unit.
        let strafes: Vec<_> = chain.iter().flat_map(|&b| statics[state.roster.profile[b]].strafe_shoot.iter()).collect();
        if !strafes.is_empty() {
            let rule = crate::unit::strafing_rule_name(strafes);
            ids.push(format!("tag_target:{}:{rule}", state.roster.keys[si]));
        }
    }
    ids
}

/// The card of the choice `id`, `max` = how many the core's options allow; `None` for a choice the core writes no card for.
pub fn pick_card(statics: &[UnitStatic], state: &State, id: &str, max: usize) -> Option<PickCard> {
    let mut parts = id.split(':');
    let (kind, key, third) = (parts.next()?, parts.next()?, parts.next());
    let card = |title: &str, text: String, ok, cancel| {
        Some(PickCard { title: title.to_string(), text, ok, cancel, name: format!("{title} target"), max, notes: Vec::new() })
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
    if let Some(text) = step_sentence(rule) {
        let notes = if rule == "Mend" { wounded_models(statics, state, bearer) } else { Vec::new() };
        return card(rule, text, "Pick", "Automatic").map(|c| PickCard { notes, ..c });
    }
    let b = statics[state.roster.profile[bearer]].utility_buffs.iter().find(|b| b.name == rule)?;
    let side = if b.target == "enemy" || owns(b) { "enemy" } else { "friendly" };
    let noun = if PICKS_A_MODEL.contains(&rule) { "model" } else { "unit" };
    let count = if max > 1 { format!("up to {max} {side} {noun}s") } else { format!("1 {side} {noun}") };
    card(rule, format!("{{unit}}'s {rule}: check {count}, {}.", gets(b, max > 1)), "Pick", "Automatic")
}

/// What the picked unit gets, in the card's words.
fn gets(b: &UtilityBuff, several: bool) -> String {
    let (subject, object) = if several { ("each", "them") } else { ("it", "it") };
    let once = if b.once { " once" } else { "" };
    if b.spell_token_drain > 0 {
        return format!("{subject} takes a Morale test, on a fail its caster loses {} spell tokens", b.spell_token_drain);
    }
    if PLACED_BEFORE.contains(&b.name.as_str()) {
        let grant = if b.ap_mod > 0 && b.grants_rule.is_empty() { MARK_AP_GRANT } else { b.grants_rule.as_str() };
        return format!("friendly units get {grant} against {object}{once}");
    }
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

/// Spell Drain and the placed Marks, in the pre-attack slot of every activation.
#[allow(clippy::too_many_arguments)] // the tray and report join the seam's parity args
pub(super) fn tray_picks_before_attacking(
    statics: &[UnitStatic], next: &mut State, si: usize, attacked: &[usize], seams: Seams, cover: Cover, tray: &mut Tray,
    shot: &mut ShootResult,
) {
    if !rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        return;
    }
    let heroes = if seams.hero_attach { next.attached[si].clone() } else { Default::default() };
    for bearer in std::iter::once(si).chain(heroes) {
        if next.alive[bearer] <= 0 {
            continue;
        }
        for b in statics[next.roster.profile[bearer]].utility_buffs.iter().filter(|b| owns(b)) {
            let board = board_of(cover);
            let mut all = every_target(statics, next, bearer, b, seams, board);
            if b.spell_token_drain > 0 {
                // The automatic drain goes for a caster that still holds tokens.
                all.sort_by_key(|&u| !(statics[next.roster.profile[u]].is_caster && next.casts[u] > 0));
            }
            // An automatic Mark takes the enemies this activation attacks first, where they are legal.
            if b.spell_token_drain == 0 {
                all.sort_by_key(|u| attacked.iter().position(|t| t == u).unwrap_or(attacked.len()));
            }
            all.truncate(b.max_targets.max(1) as usize);
            let (targets, how) = picks(statics, next, bearer, b, all, seams, board, Some(tray));
            for ti in targets {
                if b.spell_token_drain > 0 {
                    let owner = statics[next.roster.profile[bearer]].name.clone();
                    if !how.is_empty() {
                        let line = format!("Spell Drain: {owner} picks {}{how}", statics[next.roster.profile[ti]].name);
                        say_rule(tray, "cast", next.player[bearer], || line.clone());
                        shot.log.push(line);
                    }
                    drain_tokens(statics, next, &owner, ti, b.spell_token_drain, seams, tray, shot);
                } else {
                    place_mark(statics, next, bearer, b, ti, how, tray, shot);
                }
            }
        }
    }
}

#[allow(clippy::too_many_arguments)] // the tray and report join the seam's parity args
fn place_mark(
    statics: &[UnitStatic], next: &mut State, bearer: usize, b: &UtilityBuff, ti: usize, how: &str, tray: &mut Tray,
    shot: &mut ShootResult,
) {
    let grant = if b.ap_mod > 0 && b.grants_rule.is_empty() { MARK_AP_GRANT } else { b.grants_rule.as_str() };
    let record = mods::LiveMod {
        hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: 0,
        grants_rule: Rc::from(grant), scope: Rc::from(b.scope.as_str()), model: false, attackers: true, once: true, game: false,
        name: Rc::from(b.name.as_str()),
    };
    if !next.buffs[ti].contains(&record) {
        next.buffs[ti].push(record);
        shot.marks_open.push((b.name.clone(), ti, ti));
    }
    let line = format!("{}: {} marks {} — friendly units attacking it gain {grant} (once){how}", b.name,
        statics[next.roster.profile[bearer]].name, statics[next.roster.profile[ti]].name);
    say_rule(tray, "mark", next.player[bearer], || line.clone());
    shot.log.push(line);
    let scope = if b.scope.is_empty() { String::new() } else { format!(" ({} only)", b.scope) };
    say_rule(tray, "mark", next.player[bearer], || format!("{} on {} is ACTIVE: grants {grant}{scope} — applies ONCE", b.name,
        statics[next.roster.profile[ti]].name));
}

/// Spell Drain on `ti`: a Morale test, and on a fail its caster loses `tokens`. FAB-B3: the test (and the Shaken it may
/// leave) always lands on the drained unit; with no caster in its chain there is no pool to lose.
#[allow(clippy::too_many_arguments)] // the tray and report join the seam's parity args
pub(super) fn drain_tokens(
    statics: &[UnitStatic], next: &mut State, owner: &str, ti: usize, tokens: i64, seams: Seams, tray: &mut Tray,
    shot: &mut ShootResult,
) {
    let target_name = statics[next.roster.profile[ti]].name.clone();
    // From 199 the picked MODEL loses the tokens, and its unit takes the test.
    let by_member = rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS);
    let unit = next.attached_to[ti].filter(|_| by_member && seams.hero_attach).unwrap_or(ti);
    let passed = control_morale_passed(statics, next, unit,
        ControlMoraleSource { owner, rule: "Spell Drain", on_target: false }, seams, tray, shot);
    if passed {
        shot.log.push(format!("Spell Drain: {} passes the Morale test, no tokens lost", target_name));
        trace_rule("cast", "Spell Drain", &format!("{} drains {}: no tokens (test passed)", owner, target_name));
    } else if let Some(cm) = if by_member { Some(ti).filter(|&u| statics[next.roster.profile[u]].is_caster) } else {
        caster_member_of(statics, next, ti, seams)
    } {
        let before = next.casts[cm];
        let after = (before - tokens).max(0);
        next.casts[cm] = after;
        let member_name = statics[next.roster.profile[cm]].name.clone();
        shot.log.push(format!("Spell Drain: {} loses {} spell tokens", member_name, before - after));
        if by_member { say_rule(tray, "drain", next.player[cm], || shot.log[shot.log.len() - 1].clone()); } // from 199 the table prints it
        trace_rule("cast", "Spell Drain", &format!("{} drains {} via {}: two tokens {} -> {}",
            owner, target_name, member_name, before, after));
    } else {
        shot.log.push(format!("Spell Drain: {} has no spell tokens to lose", target_name));
        trace_rule("cast", "Spell Drain", &format!("{} drains {}: no caster in its chain", owner, target_name));
    }
}
