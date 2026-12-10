//! Lines audit (21.11.): the marker families' placement and spend sentences were pushed to `ShootResult.log` alone. Each test runs the act
//! on a SUPPLIED tray (what a door step runs on) with the dice a seeded run drew, and reads the tray's lines.
use super::*;

/// The tray lines of one act: a seeded run draws the dice, a supplied tray replays them.
fn tray_texts(st: &State, statics: &[UnitStatic], action: &Action, seed: i64, epoch: u32) -> Vec<String> {
    let terrain = crate::terrain::Terrain::default();
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    let run = |tray: &mut Tray| resolve_stochastic_tray_on_board(statics, st, action, &terrain, seams, &mut crate::rng::GodotRng::new(0), tray).unwrap().1;
    let seeded = run(&mut Tray::seeded(seed));
    let mut tray = Tray::supplied(seeded.rolls.iter().map(|r| r.faces.clone()).collect());
    run(&mut tray);
    tray.all_lines().into_iter().map(|l| l.text).collect()
}

fn volley_on_b() -> Action {
    Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None }
}

fn has(lines: &[String], text: &str) -> bool {
    lines.iter().any(|l| l == text)
}

/// Piercing Tag below 73 (the table's 3.5 words) and at 73 (one token, +1 AP): the placement and the spend say themselves on the tray,
/// the spend once (the table's own spend, `CoreActivation._spend_tag`, is gone: the core's line is the only one).
/// RED on main: the placement was `ShootResult.log` only.
#[test]
fn a_piercing_tag_says_its_placement_and_its_spend_on_the_door_tray() {
    let (st, statics) = tag_line("Piercing Tag", 1, 24.0);
    let old = tray_texts(&st, &statics, &volley_on_b(), 27, 6);
    assert!(has(&old, "Piercing Tag: tagger places 1 marker on b — friendly attackers may spend them for +AP"), "{old:?}");
    assert!(has(&old, "Piercing Tag: 1 marker spent — +AP(1) on this volley"), "{old:?}");
    assert_eq!(old.iter().filter(|l| l.contains(" spent")).count(), 1, "the spend is said once: {old:?}");
    let v36 = tray_texts(&st, &statics, &volley_on_b(), 27, crate::acts::EPOCH_73_V36);
    assert!(has(&v36, "Piercing Tag: tagger places 1 token, stacked on b — a friendly attack may spend one token for +1 AP"), "{v36:?}");
    let spent: Vec<&String> = v36.iter().filter(|l| l.contains(" spent")).collect();
    assert!(spent.len() == 1 && spent[0].starts_with("Piercing Tag: one token spent — +1 AP on this volley"), "{v36:?}");
}

/// Piercing Target placements in the table's words, and the `... stands while <T> lives` read once on the tray (the core's line; the
/// table's `CoreActivation._spend_tag` is gone).
#[test]
fn a_piercing_target_says_its_placement_in_the_tables_words() {
    let (st, statics) = tag_line("Piercing Target", 1, 18.0);
    let old = tray_texts(&st, &statics, &volley_on_b(), 27, crate::acts::EPOCH_67_MARKERS_BURSTS);
    assert!(has(&old, "Piercing Target: tagger places 1 marker on b — friendly attackers may spend them for +AP"), "{old:?}");
    assert!(has(&old, "Piercing Target: +AP(1) stands while b lives"), "{old:?}");
    assert_eq!(old.iter().filter(|l| l.contains("stands while")).count(), 1, "said once: {old:?}");
    let v36 = tray_texts(&st, &statics, &volley_on_b(), 27, crate::acts::EPOCH_73_V36);
    assert!(has(&v36, "Piercing Target: tagger places 1 token on each of b — a friendly attack gets +1 AP"), "{v36:?}");
    assert_eq!(v36.iter().filter(|l| l.contains("stands while")).count(), 1, "said once: {v36:?}");
}

/// The fallen Vengeance unit's marker line, in the table's words (`_solo_vengeance_on_destroyed`: `Vengeance marker(s)`, both units by name);
/// the recorded log says `marker(s)`. RED on main: `ShootResult.log` only.
#[test]
fn the_door_tray_says_the_vengeance_line_in_the_tables_words() {
    let (mut st, mut statics) = buff_line();
    statics[2].vengeance_active = true;
    statics[2].model_count = 3;
    let mut tray = Tray::supplied(Vec::new());
    vengeance_on_kill(&statics, &mut st, 2, 0, &mut ShootResult::default(), &mut tray);
    let said: Vec<String> = tray.all_lines().into_iter().map(|l| l.text).collect();
    let want = format!("Vengeance: {} falls — 3 Vengeance markers on {} (its enemies get +1 to hit per marker)", statics[2].name, statics[0].name);
    assert!(has(&said, &want), "{said:?}");
}
