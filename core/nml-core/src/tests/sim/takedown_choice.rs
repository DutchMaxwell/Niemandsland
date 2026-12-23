use super::feat_choice::volley;
use super::*;
use crate::activation::ActStep;
use crate::Registries;

const SHOT: &str = "feat:takedown_shot:shoot:a";
const PICK: &str = "takedown_model:a:b";

#[test]
fn offer_shot_before_the_model_pick_and_skip_both_once_spent() {
    let (st, mut stats) = super::feat_takedown_shot::ts_line(199);
    stats[0].shoot[0].attacks = 2;
    stats[0].shoot.push(gun("Rifle", 1, 24));
    let ask = |st: &State, choice, pick| volley(st, &stats, 199, &[(PICK, pick), (SHOT, choice)]);
    assert!(
        matches!(ask(&st, "", ""), ActStep::NeedChoice { id, owner, options, .. } if id == SHOT && owner == "a" && options == ["use", "keep", "2"])
    );
    let ActStep::Done { state, lines, .. } = ask(&st, "keep", "") else {
        panic!("keep still asks for a model")
    };
    assert!(state.feats_used[0].is_empty());
    assert_eq!(
        lines
            .iter()
            .filter(|l| l.text == "a keeps Takedown Shot")
            .count(),
        1
    );
    assert!(matches!(ask(&state, "use", ""), ActStep::NeedChoice { id, .. } if id == PICK));
    let ActStep::Done { state, lines, .. } = ask(&state, "use", "slot:1") else {
        panic!("use refused")
    };
    assert_eq!(state.feats_used[0], ["Takedown Shot"]);
    assert_eq!(
        lines
            .iter()
            .filter(|l| l.text == "a uses Takedown Shot")
            .count(),
        1
    );
    assert!(matches!(ask(&state, "", ""), ActStep::Done { .. }));
    assert!(matches!(ask(&state, "use", ""), ActStep::Refused { .. }));
}

#[test]
fn keeping_the_bonus_does_not_hide_an_ordinary_takedown_weapon() {
    let (st, mut stats) = super::feat_takedown_shot::ts_line(199);
    let mut rifle = gun("Rifle", 1, 24);
    rifle.takedown = true;
    stats[0].shoot.push(rifle);
    let step = volley(&st, &stats, 199, &[(PICK, ""), (SHOT, "keep")]);
    assert!(matches!(step, ActStep::NeedChoice { id, .. } if id == PICK));
}

#[test]
fn strike_back_can_keep_then_use_the_extra_attack_once() {
    let (mut st, mut stats) = buff_line();
    let mut p = st.profiles.list[2].clone();
    p.game_system = "aof".into();
    p.faction_folder = "ogres".into();
    p.special_rules = vec!["Takedown Strike".into()];
    let mut reg = Registries::new(&repo_root());
    let mut melee = UnitStatic::build_for(&mut reg, &p, 199).melee;
    stats[2].melee = vec![gun("Claws", 1, 0), melee.pop().unwrap()];
    stats[0].ctx.defense = 4;
    st.positions[2] = vec![[1.5 * IN2M, 0.0, 0.0]; 3];
    for (answer, offered, rolls) in [("keep", true, 0), ("use", true, 1), ("", false, 0)] {
        let mut tray = Tray::supplied(vec![vec![6]; 12]);
        tray.offer_free(
            "feat:takedown_strike:melee:b".into(),
            offered.then(|| answer.into()),
        );
        tray.offer_wound_alloc("takedown_model:b:a:melee".into(), None);
        let mut shot = ShootResult::default();
        strike_phase(
            &stats,
            &mut st,
            2,
            0,
            false,
            0.0,
            Seams {
                rules_epoch: 199,
                ..Default::default()
            },
            &mut tray,
            &mut shot,
            StrikeSet::All,
            Cover::Recorded(None),
        );
        assert_eq!(
            shot.rolls
                .iter()
                .filter(|r| r.kind == "attack" && r.target == 2)
                .count(),
            rolls
        );
        assert!(shot
            .rolls
            .iter()
            .any(|r| r.kind == "attack" && r.target == 4));
        assert_eq!(
            st.limited_used[2].iter().any(|s| s == "Takedown Strike"),
            answer != "keep"
        );
        assert_eq!(
            tray.feed().unwrap().wound_choices[0].reached.is_some(),
            answer == "use"
        );
        if offered {
            assert_eq!(
                tray.feed().unwrap().free_choices[0].hints,
                ["use", "keep", "1"]
            );
        }
        assert_eq!(
            tray.feed().unwrap().free_choices[0].reached,
            offered.then(|| (0, "b".into()))
        );
        assert_eq!(
            tray.all_lines()
                .iter()
                .filter(|l| l.text == format!("b {answer}s Takedown Strike"))
                .count(),
            usize::from(offered)
        );
    }
}
