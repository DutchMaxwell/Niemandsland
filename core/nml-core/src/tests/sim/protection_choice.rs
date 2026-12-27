use super::*;
use super::feat_choice::{volley, wounded};
use crate::activation::ActStep;

const ASK: &str = "feat:protection:shoot:b";

fn protected(system: &str, faction: &str, rules: &[&str]) -> (State, Vec<UnitStatic>) {
    let (mut st, mut stats) = buff_line();
    let mut list = st.profiles.list.clone();
    let b = &mut list[2];
    b.game_system = system.into();
    b.faction_folder = faction.into();
    b.name = "Guard".into();
    b.model_count = 3;
    b.wounds_max = vec![1; 3];
    b.special_rules = rules.iter().map(|r| r.to_string()).collect();
    stats[2] = UnitStatic::build_for(&mut crate::rules::Registries::new(&repo_root()), b, 199);
    assert_eq!(stats[2].ctx.regen_feat, 5);
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    (st, stats)
}

#[test]
fn ask_only_after_a_failed_save_then_keep_use_and_spent() {
    for (sys, faction, rule) in [("aof", "saurians", PROTECTION_FEAT), ("aofs", "crazed_zealots", "Protection Feat Aura")] {
        let (st, stats) = protected(sys, faction, &[rule]);
        assert!(matches!(volley(&st, &stats, 199, &[(ASK, "")]), ActStep::Done { .. }));
        let step = wounded(&st, &stats, 199, &[(ASK, "")], 1);
        let ActStep::NeedChoice { id, owner, .. } = step else { panic!("no choice for {rule}") };
        assert_eq!((id.as_str(), owner.as_str()), (ASK, "b"));
        let step = wounded(&st, &stats, 199, &[(ASK, "keep")], 1);
        let ActStep::Done { state, lines, .. } = step else { panic!("keep refused") };
        assert!(state.feats_used[2].is_empty());
        assert_eq!(state.alive[2], 2);
        assert!(lines.iter().any(|l| l.text == "Guard keeps Protection Feat"));
        let step = wounded(&state, &stats, 199, &[(ASK, "use")], 1);
        let ActStep::Done { state, lines, .. } = step else { panic!("use refused") };
        assert_eq!(state.alive[2], 2);
        assert_eq!(state.feats_used[2], [PROTECTION_FEAT]);
        assert!(lines.iter().any(|l| l.text.contains("Protection Feat die (5+)")));
        let step = wounded(&state, &stats, 199, &[(ASK, "")], 1);
        let ActStep::Done { state, .. } = step else { panic!("spent offered") };
        assert_eq!(state.alive[2], 1);
    }
}

fn cast(st: &mut State, stats: &[UnitStatic], seq: i64, tray: &mut Tray) -> ShootResult {
    let spell = Spell { name: "Bolt".into(), effect_hits: 1, ..Default::default() };
    let mut shot = ShootResult::default();
    tray_spell_damage(stats, st, 0, 0, 0, 2, seq, &spell, Some(1), Cover::Recorded(None),
        Seams { rules_epoch: 199, ..Default::default() }, tray, &mut shot);
    shot
}

#[test]
fn automatic_protection_does_not_inherit_the_warding_gate() {
    // Construct the combination directly. No current book grants both rules together.
    let (st, mut stats) = protected("aof", "saurians", &[PROTECTION_FEAT, "Regeneration"]);
    let c = &mut stats[2].ctx;
    c.regen_gate_over_in = 9.0;
    (c.regen_groups[1], c.regen_names[1], c.regen_gated[1]) = (6, "Warding", true);
    let def = protection_defense(&stats, &st, 2, "shoot", 199, &mut Tray::supplied(vec![]));
    assert_eq!(def.regen_names, ["regeneration", PROTECTION_FEAT, "Warding", ""]);
    assert!(def.gate_in_force());
    let shut = def.gate_shut();
    assert_eq!(shut.regen_names, ["regeneration", PROTECTION_FEAT, "", ""]);
    assert_eq!(shut.regen_groups, [5, 5, 0, 0]);
}

#[test]
fn keep_still_rolls_self_repair_and_the_next_cast_can_use_protection() {
    let (mut st, stats) = protected("gf", "robot_legions", &[PROTECTION_FEAT, "Self-Repair"]);
    assert_eq!(stats[2].ctx.regen_target, 6);
    let mut tray = Tray::supplied(vec![vec![1], vec![6], vec![1], vec![5]]);
    for (i, answer) in ["keep", "use"].into_iter().enumerate() {
        tray.offer_free(Feat::Protection.id(&format!("cast{i}"), "b"), Some(answer.into()));
    }
    for (seq, target) in [(0, 6), (1, 5)] {
        let shot = cast(&mut st, &stats, seq, &mut tray);
        assert_eq!(shot.rolls.iter().map(|r| r.target).collect::<Vec<_>>(), [4, target]);
        assert_eq!(st.alive[2], 3);
        assert_eq!(st.feats_used[2].len(), seq as usize);
    }
}

#[test]
fn tied_living_models_get_no_protection_or_question_in_melee() {
    let (mut st, mut stats) = protected("aof", "saurians", &[PROTECTION_FEAT]);
    st.alive[2] = 1;
    st.alive[3] = 1;
    st.wounds[2] = vec![1];
    st.wounds[3] = vec![1];
    st.positions[2] = vec![[1.5 * IN2M, 0.0, 0.0]];
    st.positions[3] = vec![[2.5 * IN2M, 0.0, 0.0]];
    stats[3].ctx.tough = 1;
    for both in [false, true] {
        let mut next = st.clone();
        if both { stats[3] = stats[2].clone(); }
        let mut tray = Tray::supplied(vec![vec![6], vec![1], vec![5]]);
        tray.offer_free("feat:protection:melee:b".into(), Some("use".into()));
        let mut shot = ShootResult::default();
        strike_phase(&stats, &mut next, 0, 2, false, 0.0,
            Seams { rules_epoch: 199, hero_attach: true, ..Default::default() },
            &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
        assert_eq!(tray.feed().unwrap().free_choices[0].reached.is_some(), both);
        assert_eq!(shot.rolls.iter().any(|r| r.target == 5), both);
        for i in [2, 3] { assert_eq!(next.feats_used[i].len(), usize::from(both)); }
    }
}

#[test]
fn an_earlier_save_can_leave_no_wound_for_the_feat() {
    let (st, mut stats) = protected("aof", "saurians", &[PROTECTION_FEAT, "Regeneration"]);
    for target in [5, 4] {
        let c = &mut stats[2].ctx;
        c.regen_target = target;
        c.regen_groups[0] = target;
        let step = wounded(&st, &stats, 199, &[(ASK, "")], 1);
        let ActStep::Done { state, .. } = step else { panic!("no wound left") };
        assert!(state.feats_used[2].is_empty());
        assert_eq!(state.alive[2], 3);
    }
}

#[test]
fn one_decision_covers_both_deadly_wound_groups() {
    let (mut st, stats) = protected("aof", "saurians", &[PROTECTION_FEAT]);
    let mut tray = Tray::supplied(vec![vec![1, 1], vec![6, 6], vec![6, 6]]);
    tray.offer_free("feat:protection:cast0:b".into(), Some("use".into()));
    let spell = Spell { name: "Bolt".into(), effect_hits: 2, weapon_rules: vec!["Deadly(2)".into()], ..Default::default() };
    let mut shot = ShootResult::default();
    tray_spell_damage(&stats, &mut st, 0, 0, 0, 2, 0, &spell, Some(2), Cover::Recorded(None),
        Seams { rules_epoch: 199, ..Default::default() }, &mut tray, &mut shot);
    assert_eq!(shot.rolls.iter().map(|r| (r.target, r.count)).collect::<Vec<_>>(), [(4, 2), (5, 2), (5, 2)]);
    assert_eq!(st.alive[2], 3);
    assert_eq!(st.feats_used[2], [PROTECTION_FEAT]);
    assert_eq!(tray.all_lines().iter().filter(|l| l.text == "Guard uses Protection Feat").count(), 1);
}

#[test]
fn protection_remembers_the_carriers_when_the_host_has_no_feat() {
    let (mut st, mut stats) = protected("aof", "saurians", &[PROTECTION_FEAT]);
    st.alive[2] = 1;
    st.alive[3] = 2;
    stats[3] = stats[2].clone();
    stats[2].ctx.regen_feat = 0;
    let mut tray = Tray::supplied(vec![]);
    tray.offer_free(ASK.into(), Some("use".into()));
    let def = protection_defense(&stats, &st, 2, "shoot", 199, &mut tray);
    assert_eq!(def.regen_feat, 5);
    assert_eq!(tray.feat_choice(Feat::Protection, "shoot", "b", "Guard", 2), Some(true));
    finish_protection(&stats, &mut st, 2, true, 199, &def, &tray);
    assert!(st.feats_used[2].is_empty());
    assert_eq!(st.feats_used[3], [PROTECTION_FEAT]);
    // A new volley has a fresh tray even when the shooter names the same unit.
    let mut tray = Tray::supplied(vec![]);
    tray.offer_free(ASK.into(), Some("use".into()));
    assert_eq!(protection_defense(&stats, &st, 2, "shoot", 199, &mut tray).regen_feat, 0);
}

#[test]
fn bypass_wounds_do_not_announce_a_protection_roll_when_kept() {
    let (st, stats) = protected("gf", "robot_legions", &[PROTECTION_FEAT, "Self-Repair"]);
    let mut tray = Tray::supplied(vec![vec![6]]);
    tray.offer_free(ASK.into(), Some("keep".into()));
    let def = protection_defense(&stats, &st, 2, "shoot", 199, &mut tray);
    let mut rolls = vec![];
    assert_eq!(crate::dice::ignore_batch(1, 0, 1, &def, "Guard", &mut tray, &mut rolls), 0);
    assert_eq!(rolls.iter().map(|r| r.target).collect::<Vec<_>>(), [6]);
    let line = tray.all_lines().into_iter().find(|l| l.text.contains("still rolls")).unwrap();
    assert!(!line.text.contains("Protection Feat"), "{}", line.text);
}

fn cast_at_joined_hero(host: bool, hero: bool) {
    let (mut st, mut stats) = protected("aof", "saurians", &[PROTECTION_FEAT]);
    st.alive[3] = 1;
    st.wounds[3] = vec![1];
    st.positions[3] = vec![[13.0 * IN2M, 0.0, 0.0]];
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    stats[3] = stats[2].clone();
    if !host { stats[2].ctx.regen_feat = 0; }
    if !hero { stats[3].ctx.regen_feat = 0; }
    let spell = Spell { name: "Bolt".into(), effect_hits: 1, ..Default::default() };
    let mut tray = Tray::supplied(vec![vec![1], vec![5], vec![1], vec![5]]);
    for key in ["b", "bh"] {
        tray.offer_free(Feat::Protection.id("cast0", key), Some("use".into()));
    }
    let mut shot = ShootResult::default();
    tray_spell_damage(&stats, &mut st, 0, 0, 0, 3, 0, &spell, Some(1), Cover::Recorded(None),
        Seams { rules_epoch: 199, hero_attach: true, ..Default::default() }, &mut tray, &mut shot);
    assert_eq!(shot.attacked, [3]);
    assert_eq!(st.feats_used[2].len(), usize::from(host), "host latch");
    assert_eq!(st.feats_used[3].len(), usize::from(host && hero), "Hero latch");
    assert_eq!(shot.rolls.iter().filter(|r| r.target == 5).count(), usize::from(host));
    let choices = &tray.feed().unwrap().free_choices;
    assert!(choices[1].reached.is_none(), "no separate Hero decision");
    assert_eq!(choices[0].reached.is_some(), host, "three host models decide the majority");
    assert_eq!(tray.all_lines().iter().filter(|l| l.text.contains("uses Protection Feat")).count(), usize::from(host));
    if host {
        // A second group of this same spell hits the host. One use covers both groups.
        tray_spell_damage(&stats, &mut st, 0, 0, 0, 2, 0, &spell, Some(1), Cover::Recorded(None),
            Seams { rules_epoch: 199, hero_attach: true, ..Default::default() }, &mut tray, &mut shot);
        assert_eq!(shot.rolls.iter().filter(|r| r.target == 5).count(), 2);
        assert_eq!(st.alive[2], 3);
        assert_eq!(st.feats_used[2], [PROTECTION_FEAT]);
        assert_eq!(tray.all_lines().iter().filter(|l| l.text.contains("uses Protection Feat")).count(), 1);
        tray.offer_free(Feat::Protection.id("cast1", "b"), Some("use".into()));
        for ti in [2, 3] {
            assert_eq!(protection_defense(&stats, &st, ti, "cast1", 199, &mut tray).regen_feat, 0);
        }
    }
}

#[test]
fn hero_alone_cannot_protect_against_a_spell_naming_it() { cast_at_joined_hero(false, true); }

#[test]
fn host_can_protect_a_named_hero_without_its_own_feat() { cast_at_joined_hero(true, false); }

#[test]
fn spell_naming_a_hero_spends_protection_once_for_all_carriers() { cast_at_joined_hero(true, true); }

fn breath(human_owner: bool) -> crate::effect::EffectHitsArgs {
    crate::effect::EffectHitsArgs {
        name: "Breath".into(), mission_trap: false, hits: 1, human_owner,
        protection: human_owner.then(String::new), ..Default::default()
    }
}

#[test]
fn effect_asks_after_the_save_before_rolling_or_landing() {
    use crate::effect::{step_effect_hits, EffectStep};
    let (st, stats) = protected("aof", "saurians", &[PROTECTION_FEAT]);
    let seams = Seams { rules_epoch: 199, ..Default::default() };
    let run = |dice: &[Vec<u8>]| step_effect_hits(&stats, &st, "b", &breath(true), seams, dice, None).0;
    assert!(matches!(run(&[]), EffectStep::NeedRoll { kind: "defense", .. }));
    assert!(matches!(run(&[vec![6]]), EffectStep::Done { wounds_landed: 0, .. }));
    let step = run(&[vec![1]]);
    let EffectStep::NeedChoice { id, owner, options, landings, lines, .. } = step else { panic!("{step:?}") };
    assert_eq!((id.as_str(), owner.as_str()), ("feat:protection:effect:b", "b"));
    assert_eq!(options, ["use", "keep"]);
    assert!(landings.is_empty() && !lines.iter().any(|l| l.text.contains("takes 1 wound")));
}

#[test]
fn automatic_effect_protection_is_used_up_even_when_the_wound_is_ignored() {
    use crate::effect::{step_effect_hits, EffectStep};
    let (st, stats) = protected("aof", "saurians", &[PROTECTION_FEAT]);
    let seams = Seams { rules_epoch: 199, ..Default::default() };
    let (step, next) = step_effect_hits(&stats, &st, "b", &breath(false), seams, &[vec![1], vec![5]], None);
    assert!(matches!(step, EffectStep::Done { wounds_landed: 0, .. }));
    let next = next.unwrap();
    assert_eq!(next.feats_used[2], [PROTECTION_FEAT]);
    let (step, _) = step_effect_hits(&stats, &next, "b", &breath(false), seams, &[vec![1]], None);
    assert!(matches!(step, EffectStep::Done { wounds_landed: 1, .. }));
}

#[test]
fn effect_protection_answers_are_independent_of_wound_allocation() {
    use crate::effect::{step_effect_hits, EffectStep};
    let (st, stats) = protected("aof", "saurians", &[PROTECTION_FEAT]);
    let run = |epoch, answer: &str, dice: &[Vec<u8>]| {
        let args = crate::effect::EffectHitsArgs { protection: Some(answer.into()), ..breath(false) };
        let seams = Seams { rules_epoch: epoch, ..Default::default() };
        step_effect_hits(&stats, &st, "b", &args, seams, dice, None)
    };
    let failed = &[vec![1]];
    assert!(matches!(run(199, "", failed).0, EffectStep::NeedChoice { .. }));
    assert!(matches!(run(199, "invalid", failed).0, EffectStep::Refused(_)));
    assert!(matches!(run(199, "use", failed).0, EffectStep::NeedRoll { kind: "regeneration", target: 5, .. }));
    let (step, next) = run(199, "keep", failed);
    let EffectStep::Done { wounds_landed: 1, lines, .. } = step else { panic!("{step:?}") };
    assert!(lines.iter().any(|l| l.text.contains("keeps Protection Feat")));
    assert!(next.unwrap().feats_used[2].is_empty());
    for epoch in [198, 199] {
        let (step, next) = run(epoch, "use", &[vec![1], vec![5]]);
        let EffectStep::Done { wounds_landed: 0, lines, .. } = step else { panic!("{step:?}") };
        assert_eq!(lines.iter().filter(|l| l.text.contains("uses Protection Feat")).count(), usize::from(epoch == 199));
        assert_eq!(next.unwrap().feats_used[2].len(), usize::from(epoch == 199));
    }
}

#[test]
fn regeneration_can_save_the_effect_wound_before_protection_is_needed() {
    use crate::effect::{step_effect_hits, EffectStep};
    let (st, stats) = protected("aof", "saurians", &[PROTECTION_FEAT, "Regeneration"]);
    let seams = Seams { rules_epoch: 199, ..Default::default() };
    let run = |face| step_effect_hits(&stats, &st, "b", &breath(true), seams, &[vec![1], vec![face]], None);
    assert!(matches!(run(1).0, EffectStep::NeedChoice { .. }));
    let (step, next) = run(5);
    assert!(matches!(step, EffectStep::Done { wounds_landed: 0, .. }));
    assert!(next.unwrap().feats_used[2].is_empty());
}

const REACTIONS: [&str; 7] = ["ask", "keep", "use", "failed", "auto", "spent", "legacy"];

fn check_reaction(attack: &str, self_destruct: bool) {
    for answer in REACTIONS {
        let (mut stats, mut st) = super::melee_landing_gaps::two_unit_melee(3, 3, 1);
        Rc::make_mut(&mut st.roster).index = [("a".into(), 0), ("b".into(), 1)].into_iter().collect();
        // as a built unit has it: below 199 this name is what says that the feat was rolled
        (stats[0].ctx.regen_feat, stats[0].ctx.regen_pending_notes[3]) = (5, PROTECTION_FEAT);
        if attack == "retaliate" {
            stats[1].ctx.retaliate_hits_per_wound = 1;
        } else {
            stats[1].ctx.death_hits_per_kill = 1;
            stats[1].ctx.self_destruct_rating = i64::from(self_destruct);
        }
        let mut tray = protection_tray(&mut st, 0, attack, answer, vec![vec![5, 1, 1, 1, 1, 1], vec![1], vec![1]]);
        strike_phase(&stats, &mut st, 0, 1, true, 7.0, protection_seams(answer), &mut tray,
            &mut ShootResult::default(), StrikeSet::All, Cover::Recorded(None));
        assert_eq!(st.alive[1], 2);
        check_protection(&st, 0, &tray, answer, 3, 3);
    }
}

fn protection_seams(answer: &str) -> Seams {
    Seams { rules_epoch: if answer == "legacy" { 198 } else { 199 }, tray_exact: true, ..Default::default() }
}

fn protection_tray(st: &mut State, victim: usize, attack: &str, answer: &str, mut dice: Vec<Vec<u8>>) -> Tray {
    if answer == "spent" { Rc::make_mut(&mut st.feats_used)[victim].push(PROTECTION_FEAT.into()); }
    if matches!(answer, "use" | "auto") || (answer == "legacy" && attack != "crossing_attack") {
        dice.push(vec![5]);
    }
    if answer == "failed" { dice.push(vec![1]); }
    let mut tray = Tray::supplied(dice);
    if !matches!(answer, "auto" | "legacy") {
        let choice = match answer {
            "use" | "failed" => Some("use".into()),
            "keep" => Some("keep".into()),
            _ => None,
        };
        tray.offer_free(Feat::Protection.id(attack, st.key(victim)), choice);
    }
    tray
}

fn check_protection(st: &State, victim: usize, tray: &Tray, answer: &str, initial: i64, base: usize) {
    let feed = tray.feed().unwrap();
    assert_eq!(feed.starved_at, None, "{answer}");
    assert_eq!(feed.mismatch, None, "{answer}");
    assert_eq!(feed.draws(), base + usize::from(matches!(answer, "use" | "failed" | "auto" | "legacy")), "{answer}");
    if let Some(c) = feed.free_choices.first() {
        let owner = c.reached.as_ref().map(|(_, key)| key.as_str());
        assert_eq!(owner, (answer != "spent").then(|| st.key(victim)), "{answer}");
    }
    assert_eq!(st.feats_used[victim].len(), usize::from(matches!(answer, "use" | "failed" | "auto" | "spent")), "{answer}");
    assert_eq!(st.alive[victim], initial - i64::from(matches!(answer, "ask" | "keep" | "spent" | "failed")), "{answer}");
}

#[test]
fn crossing_attack_ignores_wounds_before_asking_or_spending_protection() {
    let (mut st, mut stats) = super::kill_credit_199::two_unit_state();
    stats[0].crossing_attack = Some(crate::unit::CrossingAttackSpec { dice: 1, wound_target: 6 });
    stats[1].ctx = Ctx {
        rules_epoch: 199, regeneration: true, regen_named: true, regen_target: 5, regen_feat: 5,
        ..stats[1].ctx
    };
    st.positions[1][0][0] = 5.0 * IN2M;
    let mut action = advance_to(12.0);
    action.unit = "killer".into();
    let mut tray = protection_tray(&mut st, 1, "crossing_attack", "ask", vec![vec![6], vec![5]]);
    let (next, _) = resolve_stochastic_tray_on_board(&stats, &st, &action, &Default::default(),
        Seams { rules_epoch: 199, ..Default::default() }, &mut GodotRng::new(0), &mut tray).unwrap();
    let feed = tray.feed().unwrap();
    assert_eq!(feed.draws(), 2);
    assert!(feed.free_choices[0].reached.is_none());
    assert_eq!(next.alive[1], 1);
    assert!(next.feats_used[1].is_empty());
}

fn check_movement(attack: &str) {
    for answer in REACTIONS {
        let (mut st, mut stats) = super::kill_credit_199::two_unit_state();
        let seams = Seams { tray_exact: false, ..protection_seams(answer) };
        (stats[1].ctx.regen_feat, stats[1].ctx.regen_pending_notes[3]) = (5, PROTECTION_FEAT);
        stats[1].ctx.rules_epoch = seams.rules_epoch;
        let mut dice = vec![vec![6]];
        if attack == "crossing_strike" { dice.push(vec![1]); }
        let mut tray = protection_tray(&mut st, 1, attack, answer, dice);
        let st = movement_strike(attack, stats, st, seams, &mut tray);
        if attack == "crossing_attack" && answer == "legacy" {
            assert_eq!(st.alive[1], 0);
            assert!(st.feats_used[1].is_empty());
        } else {
            check_protection(&st, 1, &tray, answer, 1, 1 + usize::from(attack == "crossing_strike"));
        }
    }
}

fn movement_strike(attack: &str, mut stats: Vec<UnitStatic>, mut st: State, seams: Seams, tray: &mut Tray) -> State {
    if attack == "retreating_strike" {
        st.positions[1][0][0] = 2.0 * IN2M;
        stats[0].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec {
            name: "Retreating Strike".into(), rating: 1, trigger: "post_melee_move".into(),
        }];
        tray_retreating_strike(&stats, &mut st, 0, seams, tray, &mut ShootResult::default());
    } else {
        if attack == "crossing_attack" {
            stats[0].crossing_attack = Some(crate::unit::CrossingAttackSpec { dice: 1, wound_target: 6 });
        } else {
            stats[0].strafe_shoot = vec![ShootProfile { name: "Payload".into(), attacks: 1, count: 1, range: 24, ..Default::default() }];
        }
        st.positions[1][0][0] = 5.0 * IN2M;
        let mut action = advance_to(12.0);
        action.unit = "killer".into();
        (st, _) = resolve_stochastic_tray_on_board(&stats, &st, &action, &Default::default(), seams, &mut GodotRng::new(0), tray).unwrap();
    }
    st
}

#[test]
fn retaliate_protection() { check_reaction("retaliate", false); }
#[test]
fn deathstrike_protection() { check_reaction("deathstrike", false); }
#[test]
fn dying_self_destruct_protection() { check_reaction("deathstrike", true); }
#[test]
fn crossing_attack_protection() { check_movement("crossing_attack"); }
#[test]
fn crossing_strike_protection() { check_movement("crossing_strike"); }
#[test]
fn retreating_strike_protection() { check_movement("retreating_strike"); }

// A spell lends one roll, not one successful save. None stops at the hit or Defense die.
#[test]
fn lent_regeneration_spends_only_on_a_roll() {
    let uses = protected("aof", "saurians", &[PROTECTION_FEAT]).1[2].lent_uses.clone();
    assert!(uses.as_ref().unwrap().contains_key("Regeneration"));
    let mut wrong = vec![];
    for attack in ["retaliate", "deathstrike", "dying_self_destruct", "crossing_attack", "crossing_strike", "retreating_strike"] {
        let reaction = matches!(attack, "retaliate" | "deathstrike" | "dying_self_destruct");
        let victim = usize::from(!reaction);
        for epoch in [198, 199] {
            for die in [Some(5), Some(1), None] {
                let (mut stats, mut st) = if reaction {
                    super::melee_landing_gaps::two_unit_melee(3, 3, 1)
                } else {
                    let (st, stats) = super::kill_credit_199::two_unit_state();
                    (stats, st)
                };
                let initial = st.alive[victim];
                stats[victim].lent_uses = uses.clone();
                stats[victim].growth = super::growth_markers::mixed_growth();
                stats[victim].ctx.rules_epoch = epoch;
                st.buffs[victim].push(super::v361_buff_grants::grant("Regeneration"));
                let save = if die.is_none() { 6 } else { 1 };
                let mut dice = match attack {
                    "crossing_strike" => vec![vec![6], vec![save]],
                    _ if reaction => vec![vec![5, 1, 1, 1, 1, 1], vec![1], vec![save]],
                    _ => vec![vec![if die.is_some() { 6 } else { 1 }]],
                };
                let skips = epoch == 198 && attack == "crossing_attack";
                if let Some(face) = die.filter(|_| !skips) { dice.push(vec![face]); }
                let draws = dice.len();
                let mut tray = Tray::supplied(dice);
                let seams = Seams { tray_exact: reaction, rules_epoch: epoch, ..Default::default() };
                if reaction {
                    stats[1].ctx.retaliate_hits_per_wound = i64::from(attack == "retaliate");
                    stats[1].ctx.death_hits_per_kill = i64::from(attack != "retaliate");
                    stats[1].ctx.self_destruct_rating = i64::from(attack == "dying_self_destruct");
                    strike_phase(&stats, &mut st, 0, 1, true, 7.0, seams, &mut tray,
                        &mut ShootResult::default(), StrikeSet::All, Cover::Recorded(None));
                } else {
                    st = movement_strike(attack, stats, st, seams, &mut tray);
                }
                let feed = tray.feed().unwrap();
                let case = (attack, epoch, die);
                assert_eq!(feed.starved_at, None, "{case:?}");
                assert_eq!(feed.mismatch, None, "{case:?}");
                assert_eq!(feed.draws(), draws, "{case:?}");
                let landed = die == Some(1) || (skips && die.is_some());
                assert_eq!(st.alive[victim], initial - i64::from(landed), "{case:?}");
                let spent = !st.buffs[victim].iter().any(mods::is_regen_grant);
                let expected = die.is_some() && (epoch == 199 || attack == "retaliate" || (reaction && landed));
                let markers = i64::from(epoch == 199 && die == Some(5));
                if spent != expected || st.growth_regenerative_strength[victim] != markers { wrong.push(case); }
            }
        }
    }
    assert!(wrong.is_empty(), "{wrong:?}");
}

#[test]
fn lent_regeneration_used_on_retaliate_cannot_roll_again_on_deathstrike() {
    let (mut stats, mut st) = super::melee_landing_gaps::two_unit_melee(3, 3, 1);
    stats[0].lent_uses = protected("aof", "saurians", &[PROTECTION_FEAT]).1[2].lent_uses.clone();
    stats[1].ctx.retaliate_hits_per_wound = 1;
    stats[1].ctx.death_hits_per_kill = 1;
    st.buffs[0].push(super::v361_buff_grants::grant("Regeneration"));
    let mut tray = Tray::supplied(vec![vec![5, 1, 1, 1, 1, 1], vec![1], vec![1], vec![5], vec![1]]);
    strike_phase(&stats, &mut st, 0, 1, true, 7.0, protection_seams("auto"), &mut tray,
        &mut ShootResult::default(), StrikeSet::All, Cover::Recorded(None));
    let feed = tray.feed().unwrap();
    assert_eq!(feed.starved_at, None);
    assert_eq!(feed.mismatch, None);
    assert_eq!(feed.draws(), 5);
    assert_eq!(st.alive[0], 2);
}

#[test]
fn retreating_strike_second_bearer_sees_the_first_ignore_roll() {
    for epoch in [198, 199] {
        let (mut st, mut stats) = buff_line();
        for u in &mut stats[..2] {
            u.retreating_strikes = vec![crate::unit::RetreatingStrikeSpec {
                name: "Retreating Strike".into(), rating: 1, trigger: "post_melee_move".into(),
            }];
        }
        let grant = super::v361_buff_grants::grant("Regeneration");
        st.cast_buffs.push((2, grant.clone(), false));
        st.buffs[2].extend([grant, super::v361_buff_grants::grant("Evasive")]);
        let mut dice = vec![vec![6, 1], vec![5], vec![6]];
        if epoch == 198 { dice.push(vec![5]); }
        let mut tray = Tray::supplied(dice);
        let seams = Seams { hero_attach: true, rules_epoch: epoch, ..Default::default() };
        roll_retreating_strike(&stats, &mut st, (0, 2), seams, &mut tray, &mut ShootResult::default(), false);
        let feed = tray.feed().unwrap();
        assert_eq!(feed.starved_at, None, "{epoch}");
        assert_eq!(feed.mismatch, None, "{epoch}");
        assert_eq!(feed.draws(), if epoch == 198 { 4 } else { 3 });
        assert_eq!(st.alive[2], if epoch == 198 { 3 } else { 2 });
        assert_eq!(st.cast_buffs[0].2, epoch == 199);
        assert!(mods::granted(&st, 2, "Evasive"));
    }
}

#[test]
fn lent_repair_waits_for_its_own_die_after_protection() {
    for answer in ["use", "keep"] {
        let (mut st, mut stats) = protected("gf", "robot_legions", &[PROTECTION_FEAT, "Self-Repair"]);
        assert!(stats[2].lent_uses.as_ref().unwrap().contains_key("Enhanced Self-Repair"));
        st.buffs[2].push(super::v361_buff_grants::grant("Enhanced Self-Repair"));
        stats[0].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec {
            name: "Retreating Strike".into(), rating: 1, trigger: "post_melee_move".into(),
        }];
        let mut tray = Tray::supplied(vec![vec![6, 1], vec![5]]);
        tray.offer_free(Feat::Protection.id("retreating_strike", st.key(2)), Some(answer.into()));
        roll_retreating_strike(&stats, &mut st, (0, 2), protection_seams(answer), &mut tray, &mut ShootResult::default(), false);
        let feed = tray.feed().unwrap();
        assert_eq!(feed.starved_at, None);
        assert_eq!(feed.mismatch, None);
        assert_eq!(feed.draws(), 2);
        assert_eq!(st.alive[2], 3);
        assert_eq!(st.feats_used[2].len(), usize::from(answer == "use"));
        assert_eq!(mods::granted(&st, 2, "Enhanced Self-Repair"), answer == "use", "{answer}");
    }
}

#[test]
fn retaliate_does_not_spend_lent_repair_when_protection_saved_every_wound() {
    let (mut stats, mut st) = super::melee_landing_gaps::two_unit_melee(3, 3, 1);
    Rc::make_mut(&mut st.roster).index = [("a".into(), 0), ("b".into(), 1)].into_iter().collect();
    let robot = &protected("gf", "robot_legions", &[PROTECTION_FEAT, "Self-Repair"]).1[2];
    stats[0].lent_uses = robot.lent_uses.clone();
    stats[0].ctx = Ctx { quality: 4, defense: 4, ..robot.ctx };
    stats[1].ctx.retaliate_hits_per_wound = 1;
    st.buffs[0].push(super::v361_buff_grants::grant("Enhanced Self-Repair"));
    let mut tray = protection_tray(&mut st, 0, "retaliate", "use", vec![vec![5, 1, 1, 1, 1, 1], vec![1], vec![1]]);
    strike_phase(&stats, &mut st, 0, 1, true, 7.0, protection_seams("use"), &mut tray,
        &mut ShootResult::default(), StrikeSet::All, Cover::Recorded(None));
    let feed = tray.feed().unwrap();
    assert_eq!(feed.starved_at, None);
    assert_eq!(feed.mismatch, None);
    assert_eq!(feed.draws(), 4);
    assert_eq!(st.feats_used[0].len(), 1);
    assert!(mods::granted(&st, 0, "Enhanced Self-Repair"));
}
