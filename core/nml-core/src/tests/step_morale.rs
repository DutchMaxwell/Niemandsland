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
fn step_morale_reports_the_face_spend_decision() {
    let mut st = crate::sim::tests::four_unit_line();
    st.player = vec![1, 1, 2, 2];
    st.alive[0] = 4;
    let statics = static_of(4, 4, false, false);
    match step_morale(&statics, &st, "a", &MoraleArgs::default(), seams(), &[]) {
        MoraleStep::NeedRoll { spend_roles, keep_spell, .. } => assert_eq!((spend_roles, keep_spell), (vec!["morale".to_string()], "")),
        other => panic!("expected morale NeedRoll, got {other:?}"),
    }
    let cause = MoraleArgs { cause: Some("Spell Drain".into()), ..Default::default() };
    match step_morale(&statics, &st, "a", &cause, seams(), &[]) {
        MoraleStep::NeedRoll { spend_roles, keep_spell, .. } => {
            assert_eq!((spend_roles, keep_spell), (vec!["morale".to_string()], "Great Banner"))
        }
        other => panic!("expected caused morale NeedRoll, got {other:?}"),
    }
    let fearless = static_of(5, 4, true, false);
    match step_morale(&fearless, &st, "a", &MoraleArgs::default(), seams(), &[vec![1]]) {
        MoraleStep::NeedRoll { kind, spend_roles, keep_spell, .. } => {
            assert_eq!((kind, spend_roles, keep_spell), ("fearless", vec![], ""))
        }
        other => panic!("expected fearless NeedRoll, got {other:?}"),
    }
    let no_retreat = static_of(5, 4, false, true);
    match step_morale(&no_retreat, &st, "a", &MoraleArgs::default(), seams(), &[vec![1]]) {
        MoraleStep::NeedRoll { kind, spend_roles, keep_spell, .. } => {
            assert_eq!((kind, spend_roles, keep_spell), ("no_retreat", vec![], ""))
        }
        other => panic!("expected no_retreat NeedRoll, got {other:?}"),
    }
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
        model: false, attackers: false, once: true, game: false, name: std::rc::Rc::from("Great Banner"),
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


/// Squad (`models` x 1 wound, No Retreat, Q5) with a joined Captain (1 wound): profiles 0 and 1, so each says its own name.
fn joined(models: usize) -> (crate::state::State, Vec<UnitStatic>) {
    let mut st = crate::sim::tests::four_unit_line();
    st.player = vec![1, 1, 2, 2];
    let roster = &st.roster;
    st.roster = std::rc::Rc::new(crate::state::Roster { keys: roster.keys.clone(), index: roster.index.clone(), profile: vec![0, 1, 0, 1] });
    st.alive[0] = models as i64;
    st.wounds[0] = vec![1; models];
    st.positions[0] = (0..models).map(|k| [k as f64 * 0.03, 0.0, 0.0]).collect();
    std::rc::Rc::make_mut(&mut st.radii)[0] = vec![0.016; models];
    let [mut squad] = static_of(5, models as i64, false, true);
    squad.wounds_max = vec![1; models];
    let [mut captain] = static_of(5, 1, false, false);
    captain.name = "Captain".into();
    (st, vec![squad, captain])
}

fn land() -> MoraleArgs {
    MoraleArgs { land: true, ..Default::default() }
}

fn texts(lines: &[crate::logline::LogLine]) -> Vec<&str> {
    lines.iter().map(|l| l.text.as_str()).collect()
}

fn tail(lines: &[crate::logline::LogLine], n: usize) -> Vec<&str> {
    texts(&lines[lines.len().saturating_sub(n)..])
}

/// EPOCH_129_NO_RETREAT_UNIT: a test inside an activation (`tray_morale_for`) rolls No Retreat for the whole unit (Squad 3 +
/// Captain 1 = 4 dice) and lands the wound past the host on the hero; below it, the host's 3 dice on the host only.
#[test]
fn activation_no_retreat_rolls_the_whole_unit_from_epoch_129() {
    for (epoch, dice, hero_alive) in [(crate::acts::EPOCH_128_DEPLOY_COHERENCY_HEIGHT, 3, 1), (crate::acts::EPOCH_129_NO_RETREAT_UNIT, 4, 0)] {
        let (mut st, statics) = joined(3);
        let mut tray = crate::dice::Tray::supplied(vec![vec![2], vec![1; dice]]);
        let mut shot = crate::dice::ShootResult::default();
        let seams = Seams { rules_epoch: epoch, ..seams() };
        crate::sim::tray_morale_for(&mut st, &statics, 0, false, true, None, seams, &mut tray, &mut shot, None, None);
        let rolled = shot.rolls.last().map(|r| r.count);
        assert_eq!((rolled, st.alive[0], st.alive[1]), (Some(dice as i64), 0, hero_alive), "epoch {epoch}");
    }
}

/// Finding (1): No Retreat rolls one die per wound of the whole unit (Squad 3 + Captain 1); four self-wounds destroy it. The
/// door lands the wound past the host's last model on the joined hero (`sim::land_pool_wounds`: "Heroes must be assigned
/// wounds last", p.15 Tough) and says the table's lines, the outcome line last.
#[test]
fn land_puts_no_retreat_wounds_past_the_host_on_the_joined_hero() {
    let (st, statics) = joined(3);
    match step_morale(&statics, &st, "a", &land(), seams(), &[vec![2], vec![1, 2, 3, 1]]) {
        MoraleStep::Done { outcome, self_wounds, lines, landings, .. } => {
            assert_eq!((outcome, self_wounds), ("passed", 4));
            assert_eq!(tail(&lines, 5), ["Squad has No Retreat — the test counts as passed; 4 self-wounds (1-3 on 4 dice, can't be ignored)",
                "Squad takes 4 wounds (0/4)", "Squad destroyed", "Captain destroyed", "Squad passes morale"], "{lines:?}");
            assert_eq!(landings.iter().map(|l| (l.unit, l.models.iter().filter(|m| m.dead).count())).collect::<Vec<_>>(), [(0, 3), (1, 1)]);
        }
        other => panic!("expected Done, got {other:?}"),
    }
    // Without `land` the door keeps its answer: no landing, no outcome line (the table lands and says it).
    match step_morale(&statics, &st, "a", &MoraleArgs::default(), seams(), &[vec![2], vec![1, 2, 3, 1]]) {
        MoraleStep::Done { lines, landings, .. } => {
            assert!(landings.is_empty());
            assert!(!texts(&lines).iter().any(|t| t.contains("takes") || t.contains("passes morale")), "{lines:?}");
        }
        other => panic!("expected Done, got {other:?}"),
    }
}

/// Finding (1), the lone hero: the host is gone, the joined hero is the unit (one die for its one wound); the self-wound lands
/// on the hero (the table's host-first landing, like `sim::land_pool_wounds`, finds no host model and goes on to the hero).
#[test]
fn land_puts_a_lone_heros_no_retreat_wound_on_the_hero() {
    let (mut st, mut statics) = joined(1);
    (st.alive[0], st.wounds[0], st.positions[0]) = (0, Vec::new(), Vec::new());
    statics[1].ctx.no_retreat = true;
    match step_morale(&statics, &st, "a", &land(), seams(), &[vec![2], vec![1]]) {
        MoraleStep::Done { self_wounds, landings, .. } => {
            assert_eq!(self_wounds, 1);
            assert_eq!(landings.iter().map(|l| (l.unit, l.models[0].dead)).collect::<Vec<_>>(), [(1, true)]);
        }
        other => panic!("expected Done, got {other:?}"),
    }
}

/// The rout lands too: the outcome line, then the whole chain off the table (R3-C3) as the table's overkill wipe said it.
#[test]
fn land_routs_the_whole_chain_after_the_outcome_line() {
    let (mut st, mut statics) = joined(4);
    statics[0].ctx.no_retreat = false;
    st.alive[0] = 1;   // 1 + the Captain of 4 + 1: below half (the hero counts in the size)
    st.wounds[0].truncate(1);
    st.positions[0].truncate(1);
    let melee = MoraleArgs { melee: true, ..land() };
    match step_morale(&statics, &st, "a", &melee, seams(), &[vec![2]]) {
        MoraleStep::Done { outcome, lines, landings, .. } => {
            assert_eq!(outcome, "routed");
            assert_eq!(tail(&lines, 4), ["Squad fails morale at half strength — ROUTS", "Squad takes 2 wounds (0/5)", "Squad destroyed",
                "Captain destroyed"], "{lines:?}");
            assert_eq!(landings.iter().map(|l| (l.unit, l.models.len())).collect::<Vec<_>>(), [(0, 1), (1, 1)]);
        }
        other => panic!("expected Done, got {other:?}"),
    }
}

/// A human owner places No Retreat's self-wounds (rulebook p.8 "in any order"; the Dangerous door's shape): unanswered = the
/// choice with the chain's slots, an answer lands its pick, a slot outside the options is refused.
#[test]
fn land_asks_a_human_owner_where_the_self_wounds_go() {
    let (mut st, statics) = joined(3);
    st.kits = (0..st.units()).map(|_| std::rc::Rc::new(Vec::new())).collect();
    st.kits[0] = std::rc::Rc::new((0..3).map(|w| crate::state::Kit { wounds_max: 1, weapons: vec![w], equipment: 0 }).collect());
    let faces = [vec![2], vec![1, 5, 5, 5]];
    let ask = |alloc: &str| step_morale(&statics, &st, "a", &MoraleArgs { human_owner: true, alloc: alloc.into(), ..land() }, seams(), &faces);
    match ask("") {
        MoraleStep::NeedChoice { id, options, wounds, .. } => {
            assert_eq!((id.as_str(), wounds), ("wound_alloc:morale:a:0", 1));
            assert_eq!(options, ["slot:0", "slot:1", "slot:2"]);
        }
        other => panic!("expected the allocation choice, got {other:?}"),
    }
    match ask("slot:2") {
        MoraleStep::Done { lines, landings, .. } => {
            assert!(texts(&lines).contains(&"a: the owner allocates 1 wound"), "{lines:?}");
            assert_eq!(landings.iter().map(|l| (l.unit, l.models[0].slot, l.models[0].dead)).collect::<Vec<_>>(), [(0, 2, true)]);
        }
        other => panic!("expected Done on slot:2, got {other:?}"),
    }
    assert!(matches!(ask("slot:9"), MoraleStep::Refused(_)));
}
