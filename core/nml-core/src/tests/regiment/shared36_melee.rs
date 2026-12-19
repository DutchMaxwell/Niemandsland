//! Z4b (Regiments 3.6.1): pins of the shared 3.6.1 melee and morale rules as they reach an AoF: Regiments (`aofr`)
//! unit at `CURRENT_RULES_EPOCH`. Book: AoF: Regiments Advanced Rules v3.6.1 (ADV, the print-friendly text's line
//! numbers cited per test). Every unit is built from an aofr profile through the REAL registry
//! (`UnitStatic::build_for`), and the melee runs through the core's own charge (`tray_charge`) on the shipped seams.
//! A pin whose book reading the core does not give yet is `#[ignore]`d with its finding.
use super::*;
use crate::acts::CURRENT_RULES_EPOCH;
use crate::rules::Registries;

const NOW: u32 = CURRENT_RULES_EPOCH;

/// The seams the shipped game plays (`plan::seams_of`): joined heroes, wounds on heroes last, a hero counts in the
/// unit's size, Fearless rolls when Shaken.
fn seams() -> Seams {
    Seams { rules_epoch: NOW, hero_attach: true, hero_last: true, hero_counts_in_size: true,
        fearless_roll_when_shaken: true, casualties_bearers_last: true, morale_by_probability: true,
        tray_exact: crate::acts::rule_on(NOW, crate::acts::EPOCH_70_TRAY_EXACT), ..Seams::default() }
}

/// An aofr goblins unit of `models` Quality 4 models with `tough` (named as the list does, "Tough(X)") and `defense`,
/// carrying `rules`, each model with one melee weapon of `attacks` attacks carrying `weapon_rules`.
fn unit(name: &str, models: i64, tough: i64, defense: i64, rules: &[&str], attacks: i64, weapon_rules: &[&str]) -> Profile {
    let mut rules: Vec<String> = rules.iter().map(|r| r.to_string()).collect();
    if tough > 1 {
        rules.push(format!("Tough({tough})")); // the army list names it; the core reads the rule, not the profile field
    }
    serde_json::from_value(serde_json::json!({"unit_id": name, "name": name, "quality": 4, "defense": defense,
        "tough": tough, "wounds_max": vec![tough; models as usize], "model_count": models, "game_system": "aofr",
        "faction_folder": "goblins", "special_rules": rules, "item_grants": [],
        "weapons": [{"name": "Blade", "range": 0, "attacks": attacks, "count": models, "ap": 0, "rules": weapon_rules}]}))
    .unwrap()
}

fn plain(name: &str, models: i64) -> Profile {
    unit(name, models, 1, 4, &[], 1, &[])
}

/// Four slots on the core's test line: 0 the charger, 1 unused, 2 the defender host, 3 a Hero joined to it when
/// `joined` (else unused). Each unit's models stand in a column 1" apart; the defender 1" ahead of the charger.
fn table(charger: Profile, host: Profile, hero: Option<Profile>) -> (State, Vec<UnitStatic>) {
    let joined = hero.is_some();
    let list = vec![charger, plain("unused", 1), host, hero.unwrap_or_else(|| plain("unused hero", 1))];
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let statics: Vec<UnitStatic> = list.iter().map(|p| UnitStatic::build_for(&mut reg, p, NOW)).collect();
    let mut st = four_unit_line();
    st.roster = Rc::new(Roster { keys: vec!["a".into(), "x".into(), "b".into(), "bh".into()], index: HashMap::new(),
        profile: vec![0, 1, 2, 3] });
    for (u, (p, x_in)) in list.iter().zip([0.0, -9.0, 1.0, 2.0]).enumerate() {
        let used = !matches!(u, 1) && (u != 3 || joined);
        let n = if used { p.model_count as usize } else { 0 };
        st.positions[u] = (0..n).map(|k| [x_in * IN2M, 0.0, k as f64 * IN2M]).collect();
        Rc::make_mut(&mut st.radii)[u] = vec![0.4 * IN2M; n];
        st.wounds[u] = vec![p.tough; n];
        st.alive[u] = n as i64;
    }
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    // The table sends each unit's Banner share with the state (`io.rs` "morale_bonus"); the core reads it there.
    st.morale_bonus = statics.iter().map(|s| s.ctx.morale_bonus).collect();
    st.attached = Rc::new(vec![vec![], vec![], if joined { vec![3] } else { vec![] }, vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, if joined { Some(2) } else { None }]);
    (st, statics)
}

/// The core's charge of unit 0 into unit 2 on tray seed `seed`: the result, the tray's lines and the loser.
fn charge(st: &mut State, statics: &[UnitStatic], seed: i64) -> (ShootResult, Vec<String>) {
    let mut tray = Tray::seeded(seed);
    let mut shot = ShootResult::default();
    tray_charge(statics, st, 0, 2, seams(), &mut tray, &mut shot, 0.0, Cover::Recorded(None));
    (shot, tray.all_lines().into_iter().map(|l| l.text).collect())
}

/// The same charge on planted dice: each group is one roll of exactly that many faces, in the order the core asks.
fn charge_on(st: &mut State, statics: &[UnitStatic], planted: Vec<Vec<u8>>) -> Vec<String> {
    let mut tray = Tray::supplied(planted);
    let mut shot = ShootResult::default();
    tray_charge(statics, st, 0, 2, seams(), &mut tray, &mut shot, 0.0, Cover::Recorded(None));
    tray.all_lines().into_iter().map(|l| l.text).collect()
}

fn targets(r: &ShootResult, kind: &str, owner: &str) -> Vec<i64> {
    r.rolls.iter().filter(|x| x.kind == kind && x.owner == owner).map(|x| x.target).collect()
}


/// ADV 786-788 (Fatigue): after a melee where they attacked, units hit on unmodified 6s, and those hits don't count as
/// 6s for special rules. A fatigued Rending block hits on 6s only and its sixes trigger nothing; fresh, it hits on 4+.
#[test]
fn a_fatigued_regiment_hits_on_sixes_that_trigger_no_rule() {
    let (mut st, statics) = table(unit("Block", 10, 1, 4, &[], 3, &["Rending"]), plain("Foe", 10), None);
    st.fatigued[0] = true;
    let (r, _) = charge(&mut st, &statics, 27);
    assert_eq!(targets(&r, "attack", "Block"), vec![6]);
    assert!(r.log.iter().any(|l| l.starts_with("Fatigued: Block")), "no Fatigue line: {:?}", r.log);
    let (mut st, statics) = table(unit("Block", 10, 1, 4, &[], 3, &["Rending"]), plain("Foe", 10), None);
    let (r, _) = charge(&mut st, &statics, 27);
    assert_eq!(targets(&r, "attack", "Block"), vec![4]);
}

/// ADV 882-883 (Shaken): Shaken units may strike back counting as Fatigued.
#[test]
fn a_shaken_regiment_strikes_back_on_sixes() {
    let (mut st, statics) = table(plain("Block", 5), unit("Foe", 10, 1, 4, &[], 2, &[]), None);
    st.shaken[2] = true;
    let (r, _) = charge(&mut st, &statics, 27);
    assert_eq!(targets(&r, "attack", "Foe"), vec![6]);
}

/// The wounds the charger "took" in the core's melee result line (`[Melee result] <charger> took N wounds, ...`).
fn charger_took(r: &ShootResult) -> i64 {
    let line = r.log.iter().find(|l| l.starts_with("[Melee result] ")).expect("a melee result line");
    line.split(" took ").nth(1).and_then(|s| s.split(' ').next()).and_then(|n| n.parse().ok()).expect("a number")
}

/// ADV 1350-1356 (Fear(X)): in melee with this model, enemies count as having taken +X wounds when checking who won.
#[test]
fn fear_adds_its_rating_to_the_enemys_wounds_in_the_melee_result() {
    let run = |rules: &[&str]| {
        let (mut st, statics) = table(plain("Block", 5), unit("Foe", 5, 1, 4, rules, 1, &[]), None);
        charger_took(&charge(&mut st, &statics, 27).0)
    };
    assert_eq!(run(&["Fear(2)"]) - run(&[]), 2);
}

/// ADV 1361-1367 (Fearless): when a unit where MOST models have this rule fails a Morale Test, it rolls its 4+. Three
/// Fearless models with a joined Hero without it: 3 of 4 is most; one Fearless model with the Hero: 1 of 2 is not.
#[test]
fn fearless_needs_most_of_the_joined_units_models() {
    let (mut st, statics) = table(plain("Block", 5), unit("Foe", 3, 1, 4, &["Fearless"], 1, &[]),
        Some(unit("Hero", 1, 3, 4, &["Hero"], 1, &[])));
    assert!(statics[2].fearless_own);
    assert!(morale_fearless(&statics, &st, 2, seams()), "3 of 4 models are Fearless");
    st.alive[2] = 1;
    assert!(!morale_fearless(&statics, &st, 2, seams()), "1 of 2 models is not most");
}

/// ADV 1405-1414 (Regeneration): when a unit where MOST models have this rule takes wounds, it rolls a 5+ ignore for
/// each. Every striker hits, every save fails, then sixes: with 3 of 4 models regenerating every wound is ignored; with
/// 1 of 2 (not most) four wounds kill the host and its Tough(3) Hero (4 of the 5 strikers reach the smaller unit).
#[test]
fn regeneration_needs_most_of_the_joined_units_models() {
    let run = |host_models: i64, strikers: usize| {
        let (mut st, statics) = table(unit("Block", 5, 1, 4, &[], 1, &[]),
            unit("Foe", host_models, 1, 4, &["Regeneration"], 1, &[]), Some(unit("Hero", 1, 3, 4, &["Hero"], 1, &[])));
        let lines = charge_on(&mut st, &statics, vec![vec![4; strikers], vec![1; strikers], vec![6; strikers]]);
        (st.alive[2], st.alive[3], lines)
    };
    let (host, hero, lines) = run(3, 5);
    assert_eq!((host, hero), (3, 1), "3 of 4 regenerate: {lines:?}");
    let (host, hero, lines) = run(1, 4);
    assert_eq!((host, hero), (0, 0), "1 of 2 is not most: {lines:?}");
}

/// ADV 1302-1305 (Bane), 1444-1446 (Rending), 1463-1465 (Unstoppable): each ignores Regeneration. Five hits on 4s,
/// five failed saves, then sixes: a plain blade's wounds are all regenerated; each of the three kills five models.
#[test]
fn bane_rending_and_unstoppable_ignore_regeneration() {
    let run = |weapon: &[&str]| {
        let (mut st, statics) = table(unit("Block", 5, 1, 4, &[], 1, weapon),
            unit("Foe", 10, 1, 4, &["Regeneration"], 1, &[]), None);
        let lines = charge_on(&mut st, &statics, vec![vec![4; 5], vec![1; 5], vec![6; 5]]);
        (st.alive[2], lines)
    };
    let (alive, lines) = run(&[]);
    assert_eq!(alive, 10, "a plain blade meets Regeneration: {lines:?}");
    for rule in ["Bane", "Rending", "Unstoppable"] {
        let (alive, lines) = run(&[rule]);
        assert_eq!(alive, 5, "{rule} ignores Regeneration: {lines:?}");
    }
}

/// ADV 1381-1385 (Furious): when charging, unmodified 6s to hit deal 1 extra hit. The charger's two sixes add two hits;
/// the same rule on the defender's strike-back, rolling only sixes, adds none.
#[test]
fn furious_adds_hits_on_the_charge_only() {
    let (mut st, statics) = table(unit("Block", 5, 1, 4, &["Furious"], 1, &[]), plain("Foe", 10), None);
    let lines = charge_on(&mut st, &statics, vec![vec![6, 6, 4, 1, 1], vec![1; 5]]);
    assert!(lines.iter().any(|l| l == "Furious: +2 hits on the charge (unmodified 6s)"), "{lines:?}");
    let (mut st, statics) = table(plain("Block", 5), unit("Foe", 10, 1, 4, &["Furious"], 1, &[]), None);
    let lines = charge_on(&mut st, &statics, vec![vec![1; 5], vec![6; 8], vec![6; 8]]);
    assert!(lines.iter().any(|l| l.starts_with("Foe strikes with Blade at Block — 8 hits")), "{lines:?}");
    assert!(!lines.iter().any(|l| l.starts_with("Furious")), "{lines:?}");
}

/// ADV 1485-1487 (Surge): each unmodified 6 to hit deals 1 extra hit.
#[test]
fn surge_adds_a_hit_per_six() {
    let (mut st, statics) = table(unit("Block", 5, 1, 4, &[], 1, &["Surge"]), plain("Foe", 10), None);
    let lines = charge_on(&mut st, &statics, vec![vec![6, 6, 4, 1, 1], vec![1; 5]]);
    assert!(lines.iter().any(|l| l == "Surge: +2 hits (unmodified 6s)"), "{lines:?}");
}

/// ADV 1335-1338 (Deadly(X)): each wound goes to one model multiplied by X, and does not carry over: on a Tough(2)
/// model a Deadly(3) wound deals 2.
#[test]
fn deadly_multiplies_a_wound_on_one_model_without_carrying_over() {
    let (_, statics) = table(unit("Block", 5, 1, 4, &[], 1, &["Deadly(3)"]), plain("Foe", 5), None);
    assert_eq!(statics[0].melee[0].deadly, 3);
    assert_eq!((crate::combat::deadly_multiplier(3, 2), crate::combat::deadly_multiplier(3, 6)), (2, 3));
}

/// ADV 1268-1269 (Sergeant): this model gets AP(+1) on its weapons when attacking.
#[test]
fn a_sergeant_strikes_at_ap_plus_one() {
    let (_, statics) = table(unit("Block", 5, 1, 4, &["Sergeant"], 1, &[]), plain("Foe", 5), None);
    assert_eq!(statics[0].melee[0].sergeant_ap, 1);
}

/// ADV 1272-1273 (Banner): +1 to Morale Test rolls triggered by shooting/melee. A test another rule forced (here
/// Dangerous terrain) gets no +1; a melee test keeps it.
#[test]
fn a_banner_counts_only_on_shooting_and_melee_tests() {
    let run = |cause: Option<&str>| {
        let (mut st, statics) = table(plain("Block", 5), unit("Foe", 10, 1, 4, &["Banner"], 1, &[]), None);
        st.alive[2] = 4;
        let mut tray = Tray::seeded(27);
        let mut shot = ShootResult::default();
        tray_morale_for(&mut st, &statics, 2, cause.is_none(), true, cause, seams(), &mut tray, &mut shot, None, Some(1.0));
        shot.log.iter().any(|l| l.starts_with("[Banner] Foe: no +1"))
    };
    assert!(run(Some("Dangerous Terrain")), "a Dangerous test drops the Banner");
    assert!(!run(None), "a melee test keeps it");
}

/// ADV 1316-1324 (Hero): Heroes with up to Tough(6) may deploy as part of a unit; units within 6" of a friendly Hero
/// with Tough(9)+ may use its Quality for Morale Tests.
#[test]
fn a_hero_joins_up_to_tough_6_and_lends_its_quality_from_tough_9_within_6() {
    use crate::rules::{book, hero_join_refusal_for};
    assert_eq!(hero_join_refusal_for("aofr", NOW, 6, 10, 0, false), None);
    assert!(hero_join_refusal_for("aofr", NOW, 7, 10, 0, false).is_some());
    let aura = book("aofr").hero_aura_at(NOW);
    assert_eq!((aura.reach_in, aura.min_tough, aura.joins), (6.0, 9, true));
}

/// ADV 1321-1323 (Hero): a unit within 6" of a friendly Hero with Tough(9)+ may use the Hero's Quality for Morale Tests
/// as long as the Hero isn't Shaken. A Quality 5 block 1" from a free Quality 3 Hero: lent at Tough(9), not at Tough(6),
/// not when the Hero is Shaken, not from 7" away.
#[test]
fn a_tough_9_hero_lends_its_quality_within_6_unless_shaken() {
    let lent = |tough: i64, shaken: bool, gap_in: f64| {
        let mut foe = unit("Foe", 5, 1, 4, &[], 1, &[]);
        foe.quality = 5;
        let mut hero = unit("Hero", 1, tough, 4, &["Hero"], 1, &[]);
        hero.quality = 3;
        let (mut st, statics) = table(plain("Block", 5), foe, Some(hero));
        st.attached = Rc::new(vec![vec![]; 4]);
        st.attached_to = Rc::new(vec![None; 4]);
        st.positions[3] = vec![[(1.0 + 0.8 + gap_in) * IN2M, 0.0, 0.0]];
        st.shaken[3] = shaken;
        hero_aura_quality(&statics, &st, 2, 5, seams())
    };
    assert_eq!(lent(9, false, 1.0), Some((3, 3)));
    assert_eq!(lent(6, false, 1.0), None, "Tough(6)");
    assert_eq!(lent(9, true, 1.0), None, "Shaken");
    assert_eq!(lent(9, false, 7.0), None, "7\" away");
}

/// ADV 1318-1320 (Hero): a joined Hero must use the unit's Defense until all other models have been killed. Two hits
/// into a Defense 5 host with a Defense 3 Hero: every save is rolled at the host's 5+.
#[test]
fn a_joined_hero_saves_at_the_units_defense() {
    let (mut st, statics) = table(unit("Block", 2, 1, 4, &[], 1, &[]), unit("Foe", 5, 1, 5, &[], 1, &[]),
        Some(unit("Hero", 1, 3, 3, &["Hero"], 1, &[])));
    let (r, _) = charge(&mut st, &statics, 27);
    let saves = targets(&r, "defense", "Foe");
    assert!(!saves.is_empty() && saves.iter().all(|&t| t == 5), "{:?}", r.rolls);
}

/// ADV 878-880 and 938-946 (Morale): a test is due at half or less of the starting size, or of the Tough value for a
/// single model; a failed melee test at that point Routs.
#[test]
fn half_or_less_counts_size_and_a_single_models_tough() {
    let (mut st, statics) = table(plain("Block", 5), plain("Foe", 10), None);
    st.alive[2] = 5;
    assert!(below_half(&st, &statics, &statics[2], 2, seams()));
    st.alive[2] = 6;
    assert!(!below_half(&st, &statics, &statics[2], 2, seams()));
    let (mut st, statics) = table(plain("Block", 5), unit("Giant", 1, 6, 4, &[], 1, &[]), None);
    st.wounds[2] = vec![3];
    assert!(below_half(&st, &statics, &statics[2], 2, seams()), "3 of Tough(6) left");
    st.wounds[2] = vec![4];
    assert!(!below_half(&st, &statics, &statics[2], 2, seams()), "4 of Tough(6) left");
    // ADV 1328-1331 and 1340-1345: a joined Hero adds 1 to the unit's size, [5] + Hero = [6].
    let (mut st, statics) = table(plain("Block", 5), plain("Foe", 5), Some(unit("Hero", 1, 3, 4, &["Hero"], 1, &[])));
    st.alive[2] = 2;
    assert!(below_half(&st, &statics, &statics[2], 2, seams()), "3 of 6 with the Hero");
    st.alive[2] = 3;
    assert!(!below_half(&st, &statics, &statics[2], 2, seams()), "4 of 6 with the Hero");
}

/// ADV 882-883 (Shaken units always fail Morale Tests) and 938-946: a failed melee test at half or less Routs, above
/// half the unit stays.
#[test]
fn a_shaken_regiment_at_half_routs_after_a_lost_melee() {
    let run = |alive: i64| {
        let (mut st, statics) = table(plain("Block", 5), plain("Foe", 10), None);
        st.alive[2] = alive;
        st.positions[2].truncate(alive as usize);
        st.wounds[2].truncate(alive as usize);
        Rc::make_mut(&mut st.radii)[2].truncate(alive as usize);
        st.shaken[2] = true;
        let mut tray = Tray::seeded(27);
        let mut shot = ShootResult::default();
        tray_morale_for(&mut st, &statics, 2, true, true, None, seams(), &mut tray, &mut shot, None, Some(1.0));
        st.alive[2]
    };
    assert_eq!(run(5), 0, "half: Routs");
    assert_eq!(run(6), 6, "above half: stays");
}


