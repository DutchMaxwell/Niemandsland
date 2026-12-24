//! Core twins of the twelve full-strength cases of the table's morale golden witness
//! (`test/fixtures/one_core/golden_morale.json`, scenarios `pass`, `shake` and `once`). The witness drove a
//! standalone morale test through a GDScript wrapper that production no longer calls; the game reaches the same
//! `round::step_morale` inside the core activation step. Each case here is the witness unit (10 models, the
//! scenario's Quality, the fixture's epoch) on the die face the fixture's seed rolled, with the fixture's outcome.

use crate::acts::EPOCH_125_SHROUD_SIGHT_LIVE;
use crate::io::Seams;
use crate::round::{step_morale, MoraleArgs, MoraleStep};
use crate::unit::{Ctx, UnitStatic};

fn seams() -> Seams {
    Seams {
        rules_epoch: EPOCH_125_SHROUD_SIGHT_LIVE,
        hero_attach: true,
        hero_counts_in_size: true,
        ..Default::default()
    }
}

/// The witness unit `Mor`: 10 single-wound models at full strength, Quality `quality`, optionally carrying a
/// one-use +1 morale buff named "Great Banner" (the witness's `once_mod`).
fn witness(quality: i64, once_mod: bool) -> (crate::state::State, [UnitStatic; 1]) {
    let mut st = crate::sim::tests::four_unit_line();
    st.player = vec![2, 2, 1, 1];
    st.alive[0] = 10;
    st.wounds[0] = vec![1; 10];
    st.positions[0] = vec![[0.0, 0.0, 0.0]; 10];
    if once_mod {
        st.buffs[0].push(crate::mods::LiveMod {
            hit_mod: 0,
            casting_mod: 0,
            morale_mod: 1,
            ap_mod: 0,
            def_mod: 0,
            defense_mod: 0,
            move_mod: 0,
            range_in: 0,
            grants_rule: std::rc::Rc::from(""),
            scope: std::rc::Rc::from(""),
            model: false, attackers: false,
            once: true,
            game: false,
            name: std::rc::Rc::from("Great Banner"),
        });
    }
    let statics = [UnitStatic {
        name: "Mor".into(),
        quality,
        model_count: 10,
        ctx: Ctx {
            quality,
            ..Default::default()
        },
        ..Default::default()
    }];
    (st, statics)
}

/// One witness case: the target the test asks for, then the outcome on the fixture's face.
fn case(
    quality: i64,
    once_mod: bool,
    face: u8,
    want_target: i64,
    want_outcome: &str,
) -> Vec<String> {
    let (st, statics) = witness(quality, once_mod);
    let mut said: Vec<String> = Vec::new();
    match step_morale(&statics, &st, "a", &MoraleArgs::default(), seams(), &[]) {
        MoraleStep::NeedRoll {
            kind,
            faces,
            target,
            lines,
            ..
        } => {
            assert_eq!(
                (kind, faces, target),
                ("morale", 1, want_target),
                "Q{quality} once={once_mod}"
            );
            said.extend(lines.into_iter().map(|l| l.text));
        }
        other => panic!("expected a morale NeedRoll, got {other:?}"),
    }
    match step_morale(
        &statics,
        &st,
        "a",
        &MoraleArgs::default(),
        seams(),
        &[vec![face]],
    ) {
        MoraleStep::Done {
            outcome,
            self_wounds,
            already_shaken,
            ..
        } => {
            assert_eq!(
                (outcome, self_wounds, already_shaken),
                (want_outcome, 0, false),
                "Q{quality} face {face}"
            );
        }
        other => panic!("expected a morale Done, got {other:?}"),
    }
    said
}

/// `pass` (seeds 0, 17, 34, 36): Quality 2, full strength; the seeds rolled 6, 2, 3, 2 and every one passes on 2+.
#[test]
fn golden_morale_pass_cases_pass_on_two_plus() {
    for face in [6, 2, 3, 2] {
        case(2, false, face, 2, "passed");
    }
}

/// `shake` (seeds 8, 17, 49, 225): Quality 6, full strength; the seeds rolled 3, 2, 1, 3 and every one fails on
/// 6+ and turns the unit Shaken (full strength and not melee: Shaken, not Rout).
#[test]
fn golden_morale_shake_cases_turn_the_unit_shaken() {
    for face in [3, 2, 1, 3] {
        case(6, false, face, 6, "shaken");
    }
}

/// `once` (seeds 1, 4, 13, 20): Quality 5 with a one-use +1 morale buff; every seed rolled a 4, which passes on the
/// buffed 4+, and the buff names itself the way the fixture's first line does.
#[test]
fn golden_morale_once_cases_pass_on_the_buffed_four_plus() {
    for _seed in [1, 4, 13, 20] {
        let said = case(5, true, 4, 4, "passed");
        assert!(
            said.iter()
                .any(|t| t == "Great Banner +1: +1 to morale test rolls — Mor passes on 4+"),
            "{said:?}"
        );
    }
}
