use super::*;
use crate::activation::{step_activation, ActStep, Input};

pub(super) fn volley(st: &State, statics: &[UnitStatic], epoch: u32, choices: &[(&str, &str)]) -> ActStep {
    wounded(st, statics, epoch, choices, 6)
}

pub(super) fn wounded(st: &State, statics: &[UnitStatic], epoch: u32, choices: &[(&str, &str)], save: u8) -> ActStep {
    let seams = Seams { rules_epoch: epoch, ..Default::default() };
    let mut t = vec![Input::Begin, Input::Intent {
        kind: HOLD, shoot: Some("b".into()), split: None, charge: None,
        no_step: false, no_defender_step: false, teleport: None,
    }];
    t.extend(choices.iter().map(|&(id, option)| Input::Choice { id: id.into(), option: option.into() }));
    for _ in 0..40 {
        match step_activation(statics, st, "a", &Default::default(), seams, &t, false) {
            ActStep::NeedRoll { faces, kind, .. } => t.push(Input::Faces(vec![if kind == "defense" { save } else { 6 }; faces])),
            other => return other,
        }
    }
    panic!("volley did not finish")
}

#[test]
fn unused_probes_are_silent_only_from_199_and_unused_answers_are_refused() {
    let (st, statics) = buff_line();
    for id in ["feat:precision:shoot:a", "feat:piercing:melee:b", "feat:protection:cast0:b"] {
        let step = volley(&st, &statics, 199, &[(id, "")]);
        assert!(matches!(step, ActStep::Done { .. }), "{step:?}");
        assert!(matches!(volley(&st, &statics, 198, &[(id, "")]), ActStep::Refused { .. }));
        assert!(matches!(volley(&st, &statics, 199, &[(id, "use")]), ActStep::Refused { .. }));
    }
}

#[test]
fn one_owner_and_log_per_decision_across_groups() {
    use crate::dice::Feat;
    for (feat, key, label) in [
        (Feat::Precision, "precision", "Precision Feat"),
        (Feat::Piercing, "piercing", "Piercing Feat"),
        (Feat::Protection, "protection", "Protection Feat"),
    ] {
        for option in [None, Some("use"), Some("keep"), Some("yes")] {
            let mut tray = Tray::supplied(vec![]);
            let id = format!("feat:{key}:melee:unit:1");
            tray.offer_free(id, option.map(String::from));
            let decide = |t: &mut Tray, owner| t.feat_choice(feat, "melee", owner, "Guard", 1);
            assert_eq!(decide(&mut tray, "unit:2"), None);
            assert!(tray.feed().unwrap().free_choices[0].reached.is_none());
            for _ in 0..2 {
                assert_eq!(decide(&mut tray, "unit:1"), Some(option == Some("use")));
            }
            let c = &tray.feed().unwrap().free_choices[0];
            assert_eq!(c.reached, Some((0, "unit:1".into())));
            assert_eq!(c.hints, ["use", "keep"]);
            assert_eq!(c.bad.is_some(), option == Some("yes"));
            let lines = tray.all_lines();
            if matches!(option, Some("use" | "keep")) {
                assert_eq!(lines.len(), 1);
                assert_eq!(lines[0].side, 1);
                assert_eq!(lines[0].text, format!("Guard {}s {label}", option.unwrap()));
            } else {
                assert!(lines.is_empty());
            }
        }
    }
}
