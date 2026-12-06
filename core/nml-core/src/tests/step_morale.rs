//! Unit tests for `crate::round::step_morale`: pass, Shaken, Rout, already-Shaken auto-fail,
//! Fearless recovery, No Retreat self-wounds, and unknown-unit refusal.

use crate::acts::EPOCH_110_EDITION_361;
use crate::io::Seams;
use crate::round::{step_morale, MoraleArgs, MoraleStep};
use crate::unit::{Ctx, UnitStatic};

fn seams() -> Seams {
    Seams { rules_epoch: EPOCH_110_EDITION_361, hero_attach: true, hero_counts_in_size: true, ..Default::default() }
}

fn static_of(quality: i64, models: i64, fearless: bool, no_retreat: bool) -> [UnitStatic; 1] {
    [UnitStatic {
        name: "Squad".into(),
        quality,
        model_count: models,
        fearless,
        fearless_own: fearless,
        ctx: Ctx { quality, fearless, no_retreat, ..Default::default() },
        ..Default::default()
    }]
}

#[test]
fn step_morale_resolves_pass_shaken_rout_and_autofail() {
    let mut st = crate::sim::tests::four_unit_line();
    st.player = vec![1, 1, 2, 2];
    st.alive[0] = 4;
    let statics = static_of(4, 4, false, false);
    match step_morale(&statics, &st, "a", &MoraleArgs::default(), seams(), &[]) {
        MoraleStep::NeedRoll { kind, faces, target, .. } => assert_eq!((kind, faces, target), ("morale", 1, 4)),
        other => panic!("expected morale NeedRoll, got {other:?}"),
    }
    match step_morale(&statics, &st, "a", &MoraleArgs::default(), seams(), &[vec![4]]) {
        MoraleStep::Done { outcome, self_wounds, already_shaken, .. } => assert_eq!((outcome, self_wounds, already_shaken), ("passed", 0, false)),
        other => panic!("expected pass Done, got {other:?}"),
    }
    match step_morale(&statics, &st, "a", &MoraleArgs::default(), seams(), &[vec![2]]) {
        MoraleStep::Done { outcome, .. } => assert_eq!(outcome, "shaken"),
        other => panic!("expected shaken Done, got {other:?}"),
    }
    st.alive[0] = 2;
    let melee = MoraleArgs { melee: true, ..Default::default() };
    match step_morale(&statics, &st, "a", &melee, seams(), &[vec![2]]) {
        MoraleStep::Done { outcome, .. } => assert_eq!(outcome, "routed"),
        other => panic!("expected routed Done, got {other:?}"),
    }
    st.shaken[0] = true;
    match step_morale(&statics, &st, "a", &melee, seams(), &[]) {
        MoraleStep::Done { outcome, already_shaken, lines, .. } => {
            assert_eq!((outcome, already_shaken), ("routed", true));
            assert!(lines.iter().any(|l| l.text.contains("is already Shaken")));
        }
        other => panic!("expected auto-fail Done, got {other:?}"),
    }
    assert!(matches!(step_morale(&statics, &st, "missing", &MoraleArgs::default(), seams(), &[]), MoraleStep::Refused(_)));
}

#[test]
fn step_morale_handles_fearless_and_no_retreat() {
    let mut st = crate::sim::tests::four_unit_line();
    st.player = vec![1, 1, 2, 2];
    st.alive[0] = 3;
    st.wounds[0] = vec![1, 1, 1];
    st.positions[0] = vec![[0.0, 0.0, 0.0]; 3];
    let f_stat = static_of(5, 3, true, false);
    match step_morale(&f_stat, &st, "a", &MoraleArgs::default(), seams(), &[vec![2]]) {
        MoraleStep::NeedRoll { kind, faces, target, .. } => assert_eq!((kind, faces, target), ("fearless", 1, 4)),
        other => panic!("expected fearless NeedRoll, got {other:?}"),
    }
    match step_morale(&f_stat, &st, "a", &MoraleArgs::default(), seams(), &[vec![2], vec![5]]) {
        MoraleStep::Done { outcome, .. } => assert_eq!(outcome, "passed"),
        other => panic!("expected Fearless pass Done, got {other:?}"),
    }
    let nr_stat = static_of(5, 3, false, true);
    // `four_unit_line` joins `ah` (1 wound) to `a` (3 wounds), so wounds_to_destroy = 4.
    match step_morale(&nr_stat, &st, "a", &MoraleArgs::default(), seams(), &[vec![2]]) {
        MoraleStep::NeedRoll { kind, faces, target, .. } => assert_eq!((kind, faces, target), ("no_retreat", 4, 4)),
        other => panic!("expected no_retreat NeedRoll, got {other:?}"),
    }
    match step_morale(&nr_stat, &st, "a", &MoraleArgs::default(), seams(), &[vec![2], vec![1, 2, 5, 6]]) {
        MoraleStep::Done { outcome, self_wounds, .. } => assert_eq!((outcome, self_wounds), ("passed", 2)),
        other => panic!("expected No Retreat pass Done, got {other:?}"),
    }
}
