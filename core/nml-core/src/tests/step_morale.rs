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

#[test]
fn step_morale_reads_lone_hero_shaken_when_host_is_dead_from_epoch_94() {
    let mut st = crate::sim::tests::four_unit_line();
    st.player = vec![1, 1, 2, 2];
    st.alive[0] = 0;
    st.wounds[0].clear();
    st.positions[0].clear();
    let statics = static_of(4, 4, false, false);
    // At EPOCH_94+: stale dead-host Shaken flag does not auto-fail an unshaken lone hero, and logs the Hero lender line.
    st.shaken[0] = true;
    st.shaken[1] = false;
    match step_morale(&statics, &st, "a", &MoraleArgs::default(), seams(), &[]) {
        MoraleStep::NeedRoll { kind: "morale", lines, .. } => {
            assert!(lines.iter().any(|l| l.text == "Hero Squad tests on behalf of Squad (Q4+)"), "missing Hero line: {lines:?}");
        }
        other => panic!("expected morale NeedRoll with Hero line, got {other:?}"),
    }
    // When the lone hero itself is Shaken, it auto-fails even if the dead host flag is clear.
    st.shaken[0] = false;
    st.shaken[1] = true;
    assert!(matches!(step_morale(&statics, &st, "a", &MoraleArgs::default(), seams(), &[]), MoraleStep::Done { already_shaken: true, .. }));
    // Below EPOCH_94: dead-host Shaken still auto-fails.
    st.shaken[0] = true;
    st.shaken[1] = false;
    let pre94 = Seams { rules_epoch: crate::acts::EPOCH_73_V36, ..seams() };
    assert!(matches!(step_morale(&statics, &st, "a", &MoraleArgs::default(), pre94, &[]), MoraleStep::Done { already_shaken: true, .. }));
}

#[test]
fn step_morale_drops_banner_and_great_banner_on_named_cause() {
    let mut st = crate::sim::tests::four_unit_line();
    st.player = vec![1, 1, 2, 2];
    st.alive[0] = 4;
    st.morale_bonus[0] = 1;
    st.buffs[0].push(crate::mods::LiveMod {
        hit_mod: 0, casting_mod: 0, morale_mod: 1, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0,
        range_in: 0, grants_rule: std::rc::Rc::from(""), scope: std::rc::Rc::from(""),
        attackers: false, once: true, game: false, name: std::rc::Rc::from("Great Banner"),
    });
    let statics = static_of(4, 4, false, false);
    // Without a cause, both +1 Banner and +1 Great Banner apply (Q4 -> target 2+).
    match step_morale(&statics, &st, "a", &MoraleArgs::default(), seams(), &[]) {
        MoraleStep::NeedRoll { target, skip_great_banner, .. } => assert_eq!((target, skip_great_banner), (2, false)),
        other => panic!("expected NeedRoll without cause, got {other:?}"),
    }
    // With a non-shooting/melee cause at EPOCH_73+, both drop (target stays 4+, skip_great_banner = true).
    let cause_args = MoraleArgs { cause: Some("Spell Drain".into()), ..Default::default() };
    match step_morale(&statics, &st, "a", &cause_args, seams(), &[]) {
        MoraleStep::NeedRoll { target, skip_great_banner, lines, .. } => {
            assert_eq!((target, skip_great_banner), (4, true));
            assert!(lines.iter().any(|l| l.text.contains("Great Banner:") && l.text.contains("Spell Drain")));
        }
        other => panic!("expected NeedRoll with cause, got {other:?}"),
    }
}
