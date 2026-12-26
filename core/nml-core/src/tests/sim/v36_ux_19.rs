//! Rules 3.6 row UX-19 tests (Hit & Run all-models gate) for the sim module; owned by lane ux.

use super::*;

// ------------------------------- UX-19: the Hit & Run all-models gate ---

/// The refusal line a unit writes when only some of its models carry the
/// Hit & Run family (the table's twin: `SoloController.last_hit_and_run_note`).
const HNR_REFUSAL: &str = "Hit & Run: a stays put - not every model in the unit has the rule";

/// One HOLD-and-shoot activation of `buff_line`'s host "a" (its joined hero is
/// "ah"), with the Hit & Run flag on the host and/or the hero, at `epoch`.
fn hnr_shot(host: bool, hero: bool, epoch: u32) -> (State, State, ShootResult) {
    let (st, mut statics) = buff_line();
    statics[0].hit_and_run_active = host;
    statics[1].hit_and_run_active = hero;
    let terrain = crate::terrain::Terrain::default();
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    let mut tray = Tray::seeded(11);
    let mut rng = crate::rng::GodotRng::new(0);
    let (next, shot) = resolve_stochastic_tray_on_board(
        &statics, &st, &buff_action(Some("b")), &terrain, seams, &mut rng, &mut tray,
    )
    .unwrap();
    (st, next, shot)
}

/// The host took the post-attack step: the once-per-round use is spent and
/// its models stand somewhere else.
fn stepped(st: &State, next: &State) -> bool {
    next.hit_and_run_round[0] == next.round && next.positions[0] != st.positions[0]
}

#[test]
fn hit_and_run_host_with_a_joined_hero_without_it_still_steps_at_epoch_72() {
    let (st, next, shot) = hnr_shot(true, false, crate::acts::EPOCH_72_PLAYTEST_RULES);
    assert!(stepped(&st, &next), "below the 3.6 epoch the host alone decides, as before");
    assert!(!shot.log.iter().any(|l| l.contains("stays put")), "{:?}", shot.log);
}

#[test]
fn hit_and_run_host_with_a_joined_hero_without_it_stays_put_and_says_why_at_epoch_73() {
    let (st, next, shot) = hnr_shot(true, false, crate::acts::EPOCH_73_V36);
    assert!(!stepped(&st, &next), "the hero lacks the rule, so the unit may not step");
    assert_ne!(next.hit_and_run_round[0], next.round, "the once-per-round use stays unspent");
    assert!(shot.log.iter().any(|l| l == HNR_REFUSAL), "rules-must-log: {:?}", shot.log);
}

#[test]
fn hit_and_run_on_the_joined_hero_alone_never_steps_and_says_why_from_epoch_73() {
    let (st, next, shot) = hnr_shot(false, true, crate::acts::EPOCH_72_PLAYTEST_RULES);
    assert!(!stepped(&st, &next), "the host's rules decide below the 3.6 epoch");
    assert!(!shot.log.iter().any(|l| l.contains("stays put")), "epoch 72 stays silent: {:?}", shot.log);
    let (st, next, shot) = hnr_shot(false, true, crate::acts::EPOCH_73_V36);
    assert!(!stepped(&st, &next), "one carrier among the models is not enough");
    assert!(shot.log.iter().any(|l| l == HNR_REFUSAL), "rules-must-log: {:?}", shot.log);
}

#[test]
fn hit_and_run_steps_when_every_model_carries_it_at_epoch_73() {
    let (st, next, shot) = hnr_shot(true, true, crate::acts::EPOCH_73_V36);
    assert!(stepped(&st, &next), "host and hero both carry it: the step stays");
    assert!(shot.log.iter().any(|l| l.contains("Hit & Run: a steps up to 3\"")), "{:?}", shot.log);
    assert!(!shot.log.iter().any(|l| l.contains("stays put")), "{:?}", shot.log);
}

#[test]
fn hit_and_run_proposal_checks_the_living_hero_from_73() {
    let (mut st, _) = buff_line();
    Rc::get_mut(&mut st.profiles).unwrap().list[0].special_rules.push("Hit & Run".into());
    let mut reg = crate::rules::Registries::new("");
    let mut ask = |s: &State, epoch| hit_and_run_proposal(&mut reg, s, 0, epoch, 3.05, s.round, false);
    assert!(!ask(&st, 72).refused);
    assert!(ask(&st, 73).refused);
    st.alive[1] = 0;
    assert!(!ask(&st, 73).refused);
    assert_eq!(st.hit_and_run_round[0], -1);
}

/// From 199 a living joined Hero keeps the step side open when the host has lost its own models.
#[test]
fn hit_and_run_proposal_keeps_a_living_hero_at_199() {
    let (mut st, _) = buff_line();
    for u in [0, 1] {
        Rc::get_mut(&mut st.profiles).unwrap().list[u].special_rules.push("Hit & Run".into());
    }
    st.alive[0] = 0;
    st.alive[1] = 1;
    let mut reg = crate::rules::Registries::new("");
    let mut refused = |epoch| hit_and_run_proposal(&mut reg, &st, 0, epoch, 3.05, st.round, false).refused;
    assert!(refused(198), "below 199 the host's own models decide");
    assert!(!refused(crate::acts::EPOCH_199_MARK_GRANTS), "from 199 the living joined Hero is the unit");
}

/// The step by hand has the inches of the unit's own rule: 3, or the 6 its Enhanced form gives, as the computer's step has. A step
/// that is refused names none.
#[test]
fn the_step_by_hand_goes_as_far_as_the_rule_says() {
    let ask = |rules: &[&str], faction: &str, inches: f64| {
        let (mut st, _) = buff_line();
        Rc::get_mut(&mut st.profiles).unwrap().list[0] = boost_carrier("gf", faction, rules);
        st.alive[1] = 0;
        let mut reg = crate::rules::Registries::new(&repo_root());
        let a = hit_and_run_proposal(&mut reg, &st, 0, crate::acts::CURRENT_RULES_EPOCH, inches, st.round, false);
        (a.refused, a.move_in, a.rule)
    };
    for (faction, rule) in [("rebel_guerrillas", "Guerrilla"), ("dark_elf_raiders", "Harassing")] {
        let more = format!("Enhanced {rule}");
        assert_eq!(ask(&[rule], faction, 3.0), (false, 3.0, rule.to_string()));
        assert_eq!(ask(&[rule], faction, 3.1), (true, 0.0, String::new()));
        assert_eq!(ask(&[rule, &more], faction, 6.0), (false, 6.0, more.clone()));
        assert_eq!(ask(&[rule, &more], faction, 6.1), (true, 0.0, String::new()));
    }
}

/// The move by hand after a volley: a rule lent once counts for the whole joined unit while the core offers that move, whatever the
/// table's rule list says. Lent after the shot, it waits for the next one. A rule lent for longer and a printed one need no offer.
#[test]
fn a_rule_lent_once_opens_the_step_by_hand_only_while_it_is_offered() {
    let rule = "Hit & Run Shooter";
    let (old, new) = (crate::acts::EPOCH_198_GRANT_SCOPE, crate::acts::EPOCH_199_MARK_GRANTS);
    let refused = |listed: &str, lent: Option<bool>, offered: bool, epoch: u32| {
        let (mut st, _) = buff_line();
        if !listed.is_empty() {
            for u in [0, 1] { Rc::get_mut(&mut st.profiles).unwrap().list[u].special_rules.push(listed.into()); }
        }
        if let Some(once) = lent {
            st.buffs[0].push(crate::mods::LiveMod { once, ..super::v361_buff_grants::grant(rule) });
        }
        if offered { st.step_offered.push((0, st.buffs[0][0].clone(), false)); }
        hit_and_run_proposal(&mut crate::rules::Registries::new(""), &st, 0, epoch, 2.5, st.round, false).refused
    };
    let spell = format!("{rule} (spell)");
    assert!(!refused(&spell, Some(true), true, new), "offered");
    assert!(!refused("", Some(true), true, new), "offered, and the table's list has lost the entry to an earlier spell");
    assert!(refused(&spell, Some(true), false, new), "lent after the shot");
    assert!(refused("", None, false, new), "no rule at all");
    assert!(!refused("", Some(false), false, new), "lent for the round");
    assert!(!refused(rule, None, false, new), "printed");
    assert!(!refused(rule, Some(true), false, new), "printed, and lent after the shot");
    assert!(!refused(&spell, Some(true), false, old), "below 199 the table's list decides");
}
