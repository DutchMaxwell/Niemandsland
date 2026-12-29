//! The owner's picks (`tag_target:..`): the ids an activation may ask, the card the table prints for each, and the targets of
//! a Buff or Debuff, and Spell Drain and the placed Marks, which the books put "before attacking". The owner is asked `tag_target:<bearer>:<rule>` only where the table offers that id and there are more
//! legal targets than picks (`EPOCH_199_MARK_GRANTS`).

use super::*;

/// Marks trigger against the target or leave a grant for units attacking it.
fn placed_mark(b: &UtilityBuff) -> bool {
    b.vs_target || b.beneficiary == "attackers"
}

/// The AP grant the Piercing Shooting Mark leaves on the marked unit (its row prints the value, not a rule name).
const MARK_AP_GRANT: &str = "AP(+1) when shooting";

/// A numeric hit bonus adds no named rule to the attackers' record.
fn mark_grant(b: &UtilityBuff) -> &str {
    if !b.grants_rule.is_empty() || b.hit_mod != 0 {
        &b.grants_rule
    } else if b.ap_mod > 0 {
        MARK_AP_GRANT
    } else {
        // The Unstoppable Mark rows give only vs_target, as in tray_vs_marks.
        b.name.strip_suffix(" Mark").unwrap_or(&b.name)
    }
}

fn mark_effect(b: &UtilityBuff) -> String {
    if b.hit_mod == 0 {
        return mark_grant(b).to_owned();
    }
    let when = match b.scope.as_str() {
        "shooting" => " when shooting",
        "melee" => " in melee",
        _ => "",
    };
    format!("{:+} to hit{when}", b.hit_mod)
}

/// The rows this module owns from 199: the Buff loop and the attack seam leave them.
pub(super) fn owns(b: &UtilityBuff) -> bool {
    b.spell_token_drain > 0 || placed_mark(b)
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

const SPOTTERS: [&str; 2] = ["Piercing Spotter", "Precision Spotter"];

/// Every Utility Buff asks the owner here unless another question handles it or there is no unit to pick.
fn asks(b: &UtilityBuff) -> bool {
    !matches!(b.name.as_str(),
        // Dedicated token questions.
        "Precision Tag" | "Precision Target"
        // These affect the joined unit automatically.
        | "Rending when Shooting Aura" | "Thrust in Melee Aura" | "Unstoppable when Shooting Aura"
        // Legacy movement action, absent from the 3.6.1 books.
        | "Re-Position Artillery"
    )
}

fn every_target(
    statics: &[UnitStatic], next: &State, bearer: usize, b: &UtilityBuff, seams: Seams, board: Option<&Terrain>,
) -> Vec<usize> {
    if b.name == "Precision Spotter" {
        return precision_candidates(next, bearer, b, seams, board).into_iter().map(|(_, u)| u).collect();
    }
    let mut all = UtilityBuff { max_targets: next.units() as i64, ..b.clone() };
    // Unstoppable Mark has vs_target but no explicit target side in the registry.
    if b.vs_target && all.target != "enemy" {
        all.target = "enemy".into();
    }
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

/// The rule whose burst asks its owner for one unit (`surprise_strike`).
pub(super) const SURPRISE_ATTACK: &str = "Surprise Attack";

/// The owner's single pick among `keys` for `bearer`'s `rule`: `None` keeps the automatic pick. Asked only with a choice, from
/// `EPOCH_199_MARK_GRANTS`. The second value ends the rule's log line.
pub(super) fn one_of(tray: &mut Tray, next: &State, seams: Seams, bearer: usize, rule: &str, keys: &[String]) -> (Option<usize>, &'static str) {
    let key = next.roster.keys[bearer].clone();
    let id = format!("tag_target:{key}:{rule}");
    // A submitted model answer must still match if a casualty or a move has shrunk the list.
    if !rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
        || !tray.feed().is_some_and(|f| f.free_choices.iter().any(|c| c.id == id
            && (keys.len() >= 2 || speed_debuff::by_model(rule, seams.rules_epoch) && c.answer.is_some())))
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

/// `bearer` has its burst still to come.
fn surprise_open(statics: &[UnitStatic], state: &State, bearer: usize) -> bool {
    statics[state.roster.profile[bearer]].surprise_attack.is_some() && !state.surprise_attack_used[bearer]
}

/// The picks that fall inside a step, as their card's sentence.
fn step_sentence(rule: &str) -> Option<String> {
    match rule {
        SURPRISE_ATTACK => Some("{unit}'s Surprise Attack: check 1 enemy unit.".to_string()),
        "Mend" => Some("{unit}'s Mend: check 1 wounded friendly model to heal.".to_string()),
        "Crossing Attack" | "Crossing Strike" | "Strafing" => Some(format!("{{unit}}'s {rule}: check 1 enemy unit it crossed.")),
        _ => None,
    }
}

/// The words the table writes after an option's unit name: the wounds of a model Mend can heal, carried by the option itself
/// (`<unit>#<model>#<left>#<full>`), so the card names the wounds of the step that asks.
pub fn option_note(option: &str) -> Option<String> {
    let mut parts = option.split('#').skip(2);
    let (left, full) = (parts.next()?, parts.next()?);
    Some(format!(" ({left} of {full} wounds left)"))
}

/// The card a human owner answers: the table prints these words and works none of them out. `{unit}` stands for the bearer's
/// name as the table shows it.
pub struct PickCard {
    pub title: String,
    pub text: String,
    pub ok: &'static str,
    pub cancel: &'static str,
    /// True when the once-per-game rule may be kept for a later activation (`Automatic` | `Keep for later` | `Tag`).
    pub keep: bool,
    /// The short name the other table's waiting line uses.
    pub name: String,
    pub max: usize,
}

/// The tag rule of `bearer` that is still open, in the order its beats ask (Piercing Tag first).
fn open_tag(statics: &[UnitStatic], state: &State, bearer: usize, from_199: bool) -> Option<&'static str> {
    let s = &statics[state.roster.profile[bearer]];
    let tag = s.piercing_tags.iter().find_map(|t| ["Piercing Tag", "Piercing Target"].into_iter().find(|name| t.name == *name && (from_199 || *name == "Piercing Tag")));
    if tag.is_some() && !state.piercing_tag_used[bearer] {
        return tag;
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
        if open_tag(statics, state, bearer, rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)).is_some() {
            ids.push(format!("tag_target:{key}"));
        }
        if rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) && surprise_open(statics, state, bearer) {
            ids.push(format!("tag_target:{key}:{SURPRISE_ATTACK}"));
        }
        if !rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
            continue;
        }
        let unit = &statics[state.roster.profile[bearer]];
        if state.piercing_spot_round[bearer] != state.round
            && unit.piercing_tags.iter().any(|t| t.name == "Piercing Spotter" && t.place_roll > 0)
        {
            ids.push(format!("tag_target:{key}:Piercing Spotter"));
        }
        for b in unit.utility_buffs.iter().filter(|b| asks(b)) {
            if b.name == "Precision Spotter" && !spot_round_open(state.spot_round[bearer], state.round) {
                continue;
            }
            let id = format!("tag_target:{key}:{}", b.name);
            if !ids.contains(&id) {
                ids.push(id);
            }
        }
        if statics[state.roster.profile[bearer]].fatigue_debuff.iter().any(|spec| spec.effect == "fatigue") {
            ids.push(format!("tag_target:{key}:Fatigue Debuff"));
        }
        if !statics[state.roster.profile[bearer]].mind_control.is_empty() {
            ids.push(format!("tag_target:{key}:Mind Control"));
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
        // One strafe per activation for the whole chain, asked of the unit or of the Hero that stands for it: offered under each.
        let strafes: Vec<_> = chain.iter().flat_map(|&b| statics[state.roster.profile[b]].strafe_shoot.iter()).collect();
        if !strafes.is_empty() {
            let rule = crate::unit::strafing_rule_name(strafes);
            ids.extend(chain.iter().map(|&b| format!("tag_target:{}:{rule}", state.roster.keys[b])));
        }
    }
    ids
}

/// The card of the choice `id`, `max` = how many the core's options allow; `None` for a choice the core writes no card for.
pub fn pick_card(statics: &[UnitStatic], state: &State, id: &str, max: usize) -> Option<PickCard> {
    pick_card_at(statics, state, id, max, 2, crate::acts::CURRENT_RULES_EPOCH)
}

/// [`pick_card`] knowing the legal `targets` count and `rules_epoch`: from 199 once-per-game tag/target cards offer
/// `Keep for later`, and a single legal target for a stack rule uses `"check the enemy to stack X:"`.
pub fn pick_card_at(
    statics: &[UnitStatic], state: &State, id: &str, max: usize, targets: usize, rules_epoch: u32,
) -> Option<PickCard> {
    let mut parts = id.split(':');
    let (kind, key, third) = (parts.next()?, parts.next()?, parts.next());
    let card = |title: &str, text: String, ok, cancel| {
        Some(PickCard { title: title.to_string(), text, ok, cancel, keep: false, name: format!("{title} target"), max })
    };
    if kind == "post_melee" && id.ends_with(":target") {
        return card("Retreating Strike", "{unit}'s Retreating Strike: check 1 enemy:".into(), "Strike", "Nearest");
    }
    if kind != "tag_target" {
        return None;
    }
    if let (Some(rule), Some(text), true) = (third, third.and_then(step_sentence), state.roster.index.contains_key(key)) {
        return card(rule, text, "Pick", "Automatic");
    }
    let bearer = *state.roster.index.get(key)?;
    if let Some(rule @ "Fatigue Debuff") = third {
        if statics[state.roster.profile[bearer]].fatigue_debuff.is_empty() {
            return None;
        }
        let text = format!("{{unit}}'s {rule}: check 1 enemy unit. It takes a Morale test. If it fails, it becomes Fatigued.");
        return card(rule, text, "Pick", "Automatic");
    }
    if let Some(rule @ "Mind Control") = third {
        let us = &statics[state.roster.profile[bearer]];
        let distance = us.mind_control.first()?.move_in;
        let text = if max == 1 {
            format!(r#"{{unit}}'s {rule}: check 1 enemy unit. It takes a Morale test. If it fails, you may move it up to {distance}" in a straight line."#)
        } else {
            format!(r#"{{unit}}'s {rule}: check up to {max} enemy units. Each takes a Morale test. If one fails, you may move it up to {distance}" in a straight line."#)
        };
        return card(rule, text, "Pick", "Automatic");
    }
    let Some(rule) = third else {
        let from_199 = rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS);
        let rule = open_tag(statics, state, bearer, true).unwrap_or("Precision Tag");
        let text = match (rule, max > 1, targets == 1 && from_199) {
            ("Precision Target" | "Piercing Target", true, false) => format!("{{unit}}'s {rule}: check up to {max} enemies (1 token each):"),
            ("Precision Target" | "Piercing Target", _, _) => format!("{{unit}}'s {rule}: check 1 enemy (1 token):"),
            (_, true, true) => format!("{{unit}}'s {rule}: check the enemy to stack {max}:"),
            (_, true, false) => format!("{{unit}}'s {rule}: check 1 enemy to stack {max}, or up to {max} for 1 each:"),
            (_, false, _) => format!("{{unit}}'s {rule}: check 1 enemy:"),
        };
        let cancel = if from_199 { "Keep for later" } else { "Automatic" };
        return Some(PickCard { title: rule.to_string(), text, ok: "Tag", cancel, keep: from_199, name: format!("{rule} target"), max });
    };
    if SPOTTERS.contains(&rule) {
        return card(rule, format!("{{unit}}'s {rule}: check 1 enemy unit."), "Pick", "Automatic");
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
    if placed_mark(b) {
        let grant = mark_effect(b);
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
                    let said = Some((next.player[bearer], how));
                    drain_tokens(statics, next, &owner, ti, b.spell_token_drain, said, seams, tray, shot);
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
    let grant = mark_effect(b);
    let record = mods::LiveMod {
        hit_mod: b.hit_mod, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: 0,
        grants_rule: Rc::from(mark_grant(b)), scope: Rc::from(b.scope.as_str()), model: false, attackers: true, once: true, game: false,
        name: Rc::from(b.name.as_str()),
    };
    if next.buffs[ti].contains(&record) {
        let line = format!("{} already carries {}", statics[next.roster.profile[ti]].name, b.name);
        say_rule(tray, "mark", next.player[bearer], || line.clone());
        shot.log.push(line);
        return;
    }
    if record.hit_mod != 0 {
        next.beat_buffs.push((ti, record.clone(), false));
    }
    next.buffs[ti].push(record);
    shot.marks_open.push((b.name.clone(), ti, ti));
    let line = format!("{}: {} marks {} — friendly units attacking it gain {grant} (once){how}", b.name,
        statics[next.roster.profile[bearer]].name, statics[next.roster.profile[ti]].name);
    say_rule(tray, "mark", next.player[bearer], || line.clone());
    shot.log.push(line);
    let scope = if b.scope.is_empty() || b.hit_mod != 0 { String::new() } else { format!(" ({} only)", b.scope) };
    say_rule(tray, "mark", next.player[bearer], || format!("{} on {} is ACTIVE: grants {grant}{scope} — applies ONCE", b.name,
        statics[next.roster.profile[ti]].name));
}

/// Spell Drain on `ti`: a Morale test, and on a fail its caster loses `tokens`. FAB-B3: the test (and the Shaken it may
/// leave) always lands on the drained unit; with no caster in its chain there is no pool to lose.
#[allow(clippy::too_many_arguments)] // the tray and report join the seam's parity args
pub(super) fn drain_tokens(
    statics: &[UnitStatic], next: &mut State, owner: &str, ti: usize, tokens: i64, said: Option<(i64, &str)>, seams: Seams,
    tray: &mut Tray, shot: &mut ShootResult,
) {
    let target_name = statics[next.roster.profile[ti]].name.clone();
    // From 199 the picked MODEL loses the tokens, and its unit takes the test.
    let by_member = rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS);
    let unit = next.attached_to[ti].filter(|_| by_member && seams.hero_attach).unwrap_or(ti);
    let passed = control_morale_passed(statics, next, unit,
        ControlMoraleSource { owner, rule: "Spell Drain", on_target: false }, seams, tray, shot);
    let mut key = "cast"; // "drain" = tokens were taken, so the table takes the lower count
    let outcome = if passed {
        trace_rule("cast", "Spell Drain", &format!("{} drains {}: no tokens (test passed)", owner, target_name));
        format!("{target_name} passes the Morale test, no tokens lost")
    } else if let Some(cm) = if by_member { Some(ti).filter(|&u| statics[next.roster.profile[u]].is_caster) } else {
        caster_member_of(statics, next, ti, seams)
    } {
        let before = next.casts[cm];
        let after = (before - tokens).max(0);
        next.casts[cm] = after;
        key = "drain";
        let member_name = statics[next.roster.profile[cm]].name.clone();
        trace_rule("cast", "Spell Drain", &format!("{} drains {} via {}: two tokens {} -> {}",
            owner, target_name, member_name, before, after));
        format!("{member_name} loses {} spell tokens", before - after)
    } else {
        trace_rule("cast", "Spell Drain", &format!("{} drains {}: no caster in its chain", owner, target_name));
        format!("{target_name} has no spell tokens to lose")
    };
    // From 199 one line in both places: the rule, the target, who chose and what happened. Older records keep theirs.
    match said {
        Some((side, how)) => {
            let line = format!("Spell Drain: {owner} picks {target_name}{how} — {outcome}");
            say_rule(tray, key, side, || line.clone());
            shot.log.push(line);
        }
        None => shot.log.push(format!("Spell Drain: {outcome}")),
    }
}
