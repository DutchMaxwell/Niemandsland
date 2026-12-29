//! The owner's pick of a Buff's or Debuff's targets, and the words of its card.
use super::*;
use crate::acts::CURRENT_RULES_EPOCH;
use crate::sim::pick_card;

/// buff_line's "a" carries a Defense Debuff (24", one pick); "b" (the automatic pick: Tough 3) at 12" and "bh", standing
/// alone here, at 20".
fn debuff_line(second_enemy: bool) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = vec![UtilityBuff {
        range_in: 24.0, target: "enemy".into(), def_mod: -1, once: true, ..ub("Defense Debuff")
    }];
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None; 4]);
    statics[2].ctx.tough = 3;
    st.positions[3] = vec![[20.0 * IN2M, 0.0, 0.0]];
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    st.wounds[3] = vec![1];
    st.alive[3] = i64::from(second_enemy);
    (st, statics)
}

fn declare(st: &State, statics: &[UnitStatic], answer: Option<&str>) -> crate::activation::ActStep {
    declare_at(CURRENT_RULES_EPOCH, st, statics, answer)
}

fn declare_at(rules_epoch: u32, st: &State, statics: &[UnitStatic], answer: Option<&str>) -> crate::activation::ActStep {
    use crate::activation::{step_activation, ActStep, Input};
    let seams = Seams { rules_epoch, hero_attach: true, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    t.extend(answer.map(|o| Input::Choice { id: format!("tag_target:{}:{}", "a", statics[0].utility_buffs[0].name), option: o.into() }));
    for _ in 0..40 {
        match step_activation(statics, st, "a", &board, seams, &t, false) {
            ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![6; faces])),
            other => return other,
        }
    }
    panic!("no end in 40 steps")
}

#[test]
fn the_owner_picks_who_gets_a_debuff_when_there_is_a_choice() {
    use crate::activation::ActStep;
    let (st, statics) = debuff_line(true);
    let ActStep::NeedChoice { id, options, owner, .. } = declare(&st, &statics, Some("")) else { panic!("the owner is asked") };
    assert_eq!((id.as_str(), options, owner.as_str()),
        ("tag_target:a:Defense Debuff", vec!["max:1".to_string(), "b".into(), "bh".into()], "a"));
    let on = |answer| {
        let ActStep::Done { state, lines, .. } = declare(&st, &statics, answer) else { panic!("resolves") };
        let said = lines.iter().map(|l| l.text.clone()).collect::<Vec<_>>().join("\n");
        (!state.buffs[2].is_empty(), !state.buffs[3].is_empty(), said)
    };
    let (b, bh, said) = on(Some("bh"));
    assert!(!b && bh, "the picked unit carries it: {said}");
    assert!(said.contains("Defense Debuff") && said.contains("picked by the owner"), "{said}");
    let (b, bh, said) = on(Some("auto"));
    assert!(b && !bh && said.contains("automatic"), "a closed card takes the automatic pick and says so: {said}");
    let (b, bh, _) = on(None);
    assert!(b && !bh, "nothing offered (computer, recorded games): the automatic pick as before");
}

/// Below 199 the same table input asks nothing: no id is offered and the automatic pick stays.
#[test]
fn below_199_nobody_is_asked_and_the_automatic_pick_stays() {
    use crate::activation::ActStep;
    let below = crate::acts::EPOCH_199_MARK_GRANTS - 1;
    let (st, statics) = debuff_line(true);
    let seams = Seams { rules_epoch: below, ..Seams::default() };
    assert!(crate::sim::open_pick_ids(&statics, &st, 0, seams).is_empty());
    for answer in [Some(""), Some("bh"), None] {
        let ActStep::Done { state, lines, .. } = declare_at(below, &st, &statics, answer) else { panic!("no question: {answer:?}") };
        assert!(!state.buffs[2].is_empty() && state.buffs[3].is_empty(), "the automatic pick: {answer:?}");
        assert!(!lines.iter().any(|l| l.text.contains("picked by the owner")), "{answer:?}");
    }
}

/// An answer that is not a legal pick is refused at its own input with the reason. A refused step hands back no state, so
/// nothing is spent: the legal answer to the same question still places the Debuff once.
#[test]
fn an_answer_that_is_not_a_legal_target_is_refused_and_spends_nothing() {
    use crate::activation::ActStep;
    let (st, statics) = debuff_line(true);
    // An own unit, more picks than the row has, an unknown key, the same key twice.
    for answer in ["ah", "b,bh", "zz", "bh,bh"] {
        let ActStep::Refused { index, reason } = declare(&st, &statics, Some(answer)) else { panic!("refused: {answer}") };
        assert_eq!(index, 2, "{answer}");
        assert!(reason.starts_with("Defense Debuff: ") && reason.ends_with("picks up to 1 of the legal targets"), "{reason}");
    }
    let ActStep::Done { state, .. } = declare(&st, &statics, Some("bh")) else { panic!("the legal answer resolves") };
    assert_eq!((state.buffs[2].len(), state.buffs[3].len()), (0, 1));
}

#[test]
fn one_legal_target_is_no_question() {
    let (st, statics) = debuff_line(false);
    let step = declare(&st, &statics, Some(""));
    assert!(matches!(step, crate::activation::ActStep::Done { .. }), "nothing to choose, nothing asked");
}

/// debuff_line with a Speed Debuff; "b" (the automatic pick) is a ten-model unit.
fn speed_debuff_line(second_enemy: bool) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = debuff_line(second_enemy);
    statics[0].utility_buffs = vec![UtilityBuff {
        range_in: 24.0, target: "enemy".into(), grants_rule: "Slow".into(), once: true, ..ub("Speed Debuff")
    }];
    st.positions[2] = (0..10).map(|i| [(12.0 + 0.02 * i as f64) * IN2M, 0.0, 0.0]).collect();
    Rc::make_mut(&mut st.radii)[2] = vec![IN2M; 10];
    st.wounds[2] = vec![1; 10];
    st.alive[2] = 10;
    statics[2].model_count = 10;
    statics[2].wounds_max = vec![1; 10];
    (st, statics)
}

/// Speed Debuff slows a single model or a unit with a joined Hero, nothing else, so only those are offered.
#[test]
fn speed_debuff_offers_only_units_it_slows() {
    use crate::activation::ActStep;
    let done = |st: &State, statics: &[UnitStatic]| {
        let ActStep::Done { state, lines, .. } = declare(st, statics, Some("")) else { panic!("no question without a choice") };
        let said = lines.iter().map(|l| l.text.clone()).collect::<Vec<_>>().join("\n");
        (!state.buffs[2].is_empty(), !state.buffs[3].is_empty(), said)
    };
    // One unit it lands on: no question, the ten-model unit is not offered and the single model gets it.
    let (st, statics) = speed_debuff_line(true);
    let (b, bh, said) = done(&st, &statics);
    assert!(!b && bh, "{said}");
    // The same ten models with a joined Hero are a target.
    let (mut joined, statics) = speed_debuff_line(true);
    joined.attached = Rc::new(vec![vec![], vec![], vec![3], vec![]]);
    joined.attached_to = Rc::new(vec![None, None, None, Some(2)]);
    let (b, _, said) = done(&joined, &statics);
    assert!(b, "{said}");
    // None it lands on: no card, the automatic pick and its line.
    let (none, statics) = speed_debuff_line(false);
    let (b, _, said) = done(&none, &statics);
    assert!(!b && said.contains("no effect (ordinary model of a multi-model unit)"), "{said}");
    // Two it lands on: asked, and the ten-model unit is not on the list.
    let (mut two, mut statics) = speed_debuff_line(true);
    two.player[1] = two.player[2];
    two.positions[1] = vec![[16.0 * IN2M, 0.0, 0.0]];
    statics[1].ctx.tough = 1;
    let ActStep::NeedChoice { options, .. } = declare(&two, &statics, Some("")) else { panic!("the owner is asked") };
    assert_eq!(options.len(), 3, "{options:?}");
    assert!(options[0] == "max:1" && options.contains(&"ah".to_string()) && options.contains(&"bh".to_string()), "{options:?}");
}

#[test]
fn the_core_writes_the_card_of_a_buff_or_debuff() {
    let (st, mut statics) = debuff_line(true);
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, ..Seams::default() };
    assert_eq!(crate::sim::open_pick_ids(&statics, &st, 0, seams), vec!["tag_target:a:Defense Debuff".to_string()]);
    let card = |statics: &[UnitStatic], st: &State, id: &str, max| {
        let c = pick_card(statics, st, id, max).expect("a card");
        (c.title, c.text, c.ok, c.cancel, c.name)
    };
    let (title, text, ok, cancel, name) = card(&statics, &st, "tag_target:a:Defense Debuff", 1);
    assert_eq!((title.as_str(), ok, cancel, name.as_str()), ("Defense Debuff", "Pick", "Automatic", "Defense Debuff target"));
    assert_eq!(text, "{unit}'s Defense Debuff: check 1 enemy unit, it gets -1 to Defense rolls once.");
    statics[0].utility_buffs[0] = UtilityBuff {
        range_in: 12.0, target: "friendly".into(), move_mod: 2, grants_rule: "Fearless".into(), once: true, ..ub("Speed Buff")
    };
    assert_eq!(card(&statics, &st, "tag_target:a:Speed Buff", 3).1,
        "{unit}'s Speed Buff: check up to 3 friendly units, each gets Fearless and moves 2\" faster once.");
    // Slow and Fast are said in inches, from the printed row, not by their names.
    for (name, grant, target, side, noun, way) in
        [("Speed Debuff", "Slow", "enemy", "enemy", "model", "slower"), ("Speed Buff", "Fast", "friendly", "friendly", "unit", "faster")]
    {
        statics[0].utility_buffs[0] = UtilityBuff { range_in: 12.0, target: target.into(), grants_rule: grant.into(), once: true, ..ub(name) };
        assert_eq!(card(&statics, &st, &format!("tag_target:{}:{name}", "a"), 1).1,
            format!("{{unit}}'s {name}: check 1 {side} {noun}, it moves 2\" {way} on Advance and 4\" {way} on Rush or Charge once."));
    }

    // The books pick a model, not a unit, for Casting Buff, Speed Debuff and Spell Drain.
    statics[0].utility_buffs[0] = UtilityBuff { range_in: 12.0, target: "friendly".into(), casting_mod: 1, once: true, ..ub("Casting Buff") };
    assert_eq!(card(&statics, &st, "tag_target:a:Casting Buff", 1).1, "{unit}'s Casting Buff: check 1 friendly model, it gets +1 to casting rolls once.");
}

/// A unit is picked where any of its living models is in reach: here only the joined Hero "bh" is (from 199).
#[test]
fn a_joined_hero_in_reach_makes_its_unit_a_target() {
    let (mut st, statics) = debuff_line(true);
    st.positions[2] = vec![[30.0 * IN2M, 0.0, 0.0]];
    st.attached = Rc::new(vec![vec![], vec![], vec![3], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, Some(2)]);
    let b = &statics[0].utility_buffs[0];
    let found = |rules_epoch| {
        let seams = Seams { rules_epoch, hero_attach: true, ..Seams::default() };
        let tags: Vec<usize> = precision_candidates(&st, 0, b, seams, None).into_iter().map(|(_, u)| u).collect();
        (utility_targets(&statics, &st, 0, b, seams, None), tags)
    };
    assert_eq!(found(CURRENT_RULES_EPOCH), (vec![2], vec![2]));
    assert_eq!(found(CURRENT_RULES_EPOCH - 1), (vec![], vec![]), "recorded games measure the unit alone");
}

/// "a" (Casting Buff) with its joined Hero "ah"; "ah" always casts, "a" only with `host_casts`. Returns the state after "a"
/// activated, plus the casting net of "a" and of "ah".
fn casting_buffed(host_casts: bool) -> (State, Vec<UnitStatic>, i64, i64) {
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = vec![UtilityBuff {
        range_in: 24.0, target: "friendly_caster".into(), casting_mod: 1, once: true, ..ub("Casting Buff")
    }];
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    statics[0].is_caster = host_casts;
    statics[1].is_caster = true;
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, hero_attach: true, tray_exact: true, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let next = resolve_stochastic_tray_on_board(&statics, &st, &buff_action(None), &board, seams,
        &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap().0;
    let nets = (casting_net_of(&statics, &next, 0, seams), casting_net_of(&statics, &next, 1, seams));
    (next, statics, nets.0, nets.1)
}

#[test]
fn a_casting_buff_belongs_to_one_model() {
    let (mut st, _, host, hero) = casting_buffed(true);
    assert_eq!((host, hero), (1, 0), "the host casts on 3+, its Hero still on 4+");
    crate::mods::spend_once(&mut st, 1, &[crate::mods::Role::Casting], false);
    assert_eq!(st.buffs[0].len(), 1, "the Hero's cast leaves the host's +1");
    let (_, _, _, hero) = casting_buffed(false);
    assert_eq!(hero, 1, "a Hero who is the only caster gets the buff");
    // The table's question goes the same way: its records, the caster's first, then the host's.
    let held: crate::io::PlainLedger =
        serde_json::from_str(r#"{"buffs":[{"spell":"Casting Buff","casting_mod":1,"duration":"once","model":true}]}"#).unwrap();
    let held = crate::io::ledger_buffs(&held, CURRENT_RULES_EPOCH);
    let net = |chain: &[(&[crate::mods::LiveMod], i64)]| crate::spell::casting_net("c", chain, 0, CURRENT_RULES_EPOCH);
    assert_eq!((net(&[(&held, 0)]), net(&[(&[], 0), (&held, 0)])), (1, 0));
}

mod speed_debuff_model;
