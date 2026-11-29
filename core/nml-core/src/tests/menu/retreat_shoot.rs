//! Unit tests for the retreat-and-shoot menu row (`Knobs::menu_retreat_shoot`).
use super::*;
use crate::acts::{ActStatics, Knobs, EPOCH_73_V36};
use crate::plan::plan_with_rollout;
use crate::sim::Unsupported;
use crate::state::{Profile, Profiles, Roster};
use std::collections::HashMap;
use std::rc::Rc;

fn fixture(gap_in: f64, ranged: bool, cumbersome: bool) -> (State, Vec<UnitStatic>) {
    let mut st = crate::sim::tests::four_unit_line();
    let p0: Profile = serde_json::from_str(r#"{"unit_id":"m","name":"Mine"}"#).unwrap();
    let p1: Profile = serde_json::from_str(r#"{"unit_id":"f","name":"Foe"}"#).unwrap();
    st.roster = Rc::new(Roster {
        keys: vec!["m".into(), "f".into()],
        index: [("m", 0usize), ("f", 1usize)].iter().map(|(k, i)| (k.to_string(), *i)).collect(),
        profile: vec![0, 1],
    });
    st.profiles = Rc::new(Profiles { list: vec![p0, p1], index: HashMap::new() });
    st.player = vec![1, 2];
    st.alive = vec![1, 1];
    st.activated = vec![false, false];
    st.attached = Rc::new(vec![vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None]);
    st.positions = vec![vec![[0.0, 0.0, 0.0]], vec![[gap_in * IN2M, 0.0, 0.0]]];
    st.wounds = vec![vec![3], vec![3]];
    st.radii = Rc::new(vec![vec![0.016], vec![0.016]]);
    let gun = ShootProfile { name: "Rifle".into(), attacks: 4, count: 1, range: 24, ..Default::default() };
    let statics = vec![
        UnitStatic {
            name: "Mine".into(), model_count: 1, wounds_max: vec![3],
            ctx: Ctx { quality: 4, defense: 4, tough: 3, models: 1, ..Default::default() },
            shoot: if ranged { vec![gun] } else { vec![] },
            cumbersome, rules_epoch: EPOCH_73_V36, ..Default::default()
        },
        UnitStatic {
            name: "Foe".into(), model_count: 1, wounds_max: vec![3],
            ctx: Ctx { quality: 4, defense: 4, tough: 3, models: 1, ..Default::default() },
            rules_epoch: EPOCH_73_V36, ..Default::default()
        },
    ];
    (st, statics)
}

#[test]
fn retreat_shoot_appends_kite_shot_last_and_skips_when_ineligible() {
    let (st, statics) = fixture(15.0, true, false);
    let mut sc = Scratch::default();
    let off = candidates_tuned(&st, &Terrain::default(), &statics, 0, &mut sc, Tuning::default());
    let on = candidates_tuned(
        &st, &Terrain::default(), &statics, 0, &mut sc,
        Tuning { retreat_shoot: true, ..Tuning::default() },
    );
    assert_eq!(on.len(), off.len() + 1, "expected one appended row: {on:?}");
    assert_eq!(format!("{:?}", &on[..off.len()]), format!("{:?}", &off[..]), "prefix must keep exact order");
    let last = on.last().unwrap();
    assert_eq!(last.kind, ADVANCE);
    assert_eq!(last.shoot.as_deref(), Some("f"));
    let d_in = geom::length(geom::sub(geom::to_f32(last.dest.unwrap()), [0.0, 0.0, 0.0])) as f64 / IN2M;
    assert!((d_in - RETREAT_GOAL_IN).abs() < 0.01, "retreat dest must sit at 100 in, got {d_in}");
    // Ineligible cases: melee-only, cumbersome, or already at max range (zero kite step).
    for (label, (s, stx)) in [
        ("melee", fixture(15.0, false, false)),
        ("cumbersome", fixture(15.0, true, true)),
        ("at_max_range", fixture(24.0, true, false)),
    ] {
        let base = candidates_tuned(&s, &Terrain::default(), &stx, 0, &mut sc, Tuning::default());
        let with = candidates_tuned(
            &s, &Terrain::default(), &stx, 0, &mut sc,
            Tuning { retreat_shoot: true, ..Tuning::default() },
        );
        assert_eq!(with.len(), base.len(), "{label}: must not append a row: {with:?}");
    }
}

#[test]
fn retreat_shoot_declined_without_moved_shoot_permission() {
    let (st, statics) = fixture(15.0, true, false);
    let knobs = Knobs { menu_retreat_shoot: true, menu_wide: false, moved_shoot: false, ..Knobs::default() };
    let err = plan_with_rollout(&st, &Terrain::default(), &statics, &knobs, &ActStatics::default(), 1).unwrap_err();
    assert!(matches!(err, Unsupported::KnobPair(_)), "expected KnobPair refusal, got {err:?}");
}
