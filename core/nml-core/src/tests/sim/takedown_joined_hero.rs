//! Takedown may pick a joined Hero, resolved as its own unit of [1] (`EPOCH_180_TAKEDOWN_HERO`, live in
//! `CURRENT_RULES_EPOCH`). Books: GF Advanced
//! Rules v3.6.0 / AoF / AoF: Regiments Advanced Rules v3.6.1, Takedown: "pick any model in the target unit ... resolve as
//! if it was a unit of [1]"; the book's example is a Stealth Hero in a unit without Stealth (-1 to hit). The picked model
//! keeps its OWN Stealth and its OWN Defense (a unit of [1] overrides the Hero's "unit Defense" clause).
use super::*;
use crate::activation::{step_activation, ActStep, Input};
use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_174_SPINOFF_361, EPOCH_180_TAKEDOWN_HERO};
use crate::io::{Action, Seams};
use crate::rules::Registries;
use crate::state::{Profile, Profiles, Roster};
use crate::terrain::Terrain;
use crate::unit::UnitStatic;

const ON: u32 = CURRENT_RULES_EPOCH;
const OFF: u32 = EPOCH_180_TAKEDOWN_HERO - 1;

fn profile(id: &str, quality: i64, defense: i64, tough: i64, takedown: bool, rules: &[&str], hero_rules: Vec<Vec<&str>>) -> Profile {
    let weapons = if takedown {
        vec![serde_json::json!({"name": "Sniper", "range": 24.0, "attacks": 1, "count": 1, "ap": 0, "rules": ["Takedown"]})]
    } else {
        vec![]
    };
    serde_json::from_value(serde_json::json!({
        "unit_id": id, "name": id, "quality": quality, "defense": defense, "tough": tough, "wounds_max": [tough],
        "model_count": 1, "weapons": weapons, "game_system": "aofr", "faction_folder": "goblins",
        "special_rules": rules, "caster_value": 0, "item_grants": [], "attached_hero_rules": hero_rules,
    }))
    .unwrap()
}

/// Shooter `a` at the origin; target host `b` at 15" with `host_models` models and its joined Hero `bh` beside them.
fn board(host: Profile, hero: Profile, host_models: usize, epoch: u32) -> (State, Vec<UnitStatic>) {
    let shooter = profile("a", 4, 4, 1, true, &[], vec![]);
    let spare = profile("ah", 4, 4, 1, false, &[], vec![]);
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let profiles = [shooter, spare, host, hero];
    let statics: Vec<UnitStatic> = profiles.iter().map(|p| UnitStatic::build_for(&mut reg, p, epoch)).collect();
    let mut st = four_unit_line();
    let keys: Vec<String> = ["a", "ah", "b", "bh"].iter().map(|k| k.to_string()).collect();
    let index = keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
    st.roster = Rc::new(Roster { keys, index, profile: vec![0, 1, 2, 3] });
    st.profiles = Rc::new(Profiles { list: profiles.to_vec(), index: HashMap::new() });
    (st.round, st.rounds_total, st.player) = (1, 4, vec![1, 1, 2, 2]);
    (st.moved_round, st.act_moved_round) = (vec![-1; 4], vec![-1; 4]);
    st.attached = Rc::new(vec![vec![], vec![], vec![3], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, Some(2)]);
    let at = |x: f64, z: f64| [x * IN2M, 0.0, z * IN2M];
    let pos = [vec![at(0.0, 0.0)], vec![], (0..host_models).map(|k| at(15.0, k as f64)).collect(), vec![at(15.0, -1.0)]];
    for (i, p) in pos.into_iter().enumerate() {
        st.alive[i] = p.len() as i64;
        st.wounds[i] = vec![profiles[i].tough.max(1); p.len()];
        st.positions[i] = p;
    }
    st.radii = Rc::new(st.positions.iter().map(|p| vec![0.5 * IN2M; p.len()]).collect());
    (st, statics)
}

fn seams(epoch: u32, pick: Option<usize>, hero: Option<usize>) -> Seams {
    Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, takedown_pick: pick, takedown_hero: hero, ..Seams::default() }
}

/// `a` holds and fires its Sniper at `b`; dice: the hit roll, then the save. Returns state, shot result, and tray lines.
fn shoot_with_lines(statics: &[UnitStatic], st: &State, seams: Seams, dice: [u8; 2]) -> (State, ShootResult, Vec<String>) {
    let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false,
        split: None, traced: None, teleport: None };
    let mut tray = Tray::supplied(vec![vec![dice[0]], vec![dice[1]]]);
    let mut rng = crate::rng::GodotRng::new(0);
    let (next, shot) = resolve_stochastic_tray_on_board(statics, st, &action, &Terrain::default(), seams, &mut rng, &mut tray).unwrap();
    let lines = tray.all_lines().into_iter().map(|l| l.text).collect();
    (next, shot, lines)
}

/// `a` holds and fires its Sniper at `b`; dice: the hit roll, then the save.
fn shoot(statics: &[UnitStatic], st: &State, seams: Seams, dice: [u8; 2]) -> (State, ShootResult) {
    let (next, shot, _) = shoot_with_lines(statics, st, seams, dice);
    (next, shot)
}

/// The Takedown choice the step API opens for `a` shooting `b` (empty answer = "show me the options").
fn options(statics: &[UnitStatic], st: &State, epoch: u32) -> Option<Vec<String>> {
    let step = step_activation(statics, st, "a", &Terrain::default(), seams(epoch, None, None), &[
        Input::Begin,
        Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None },
        Input::Choice { id: "takedown_model:a:b".into(), option: String::new() },
    ], true);
    match step {
        ActStep::NeedChoice { options, .. } => Some(options),
        _ => None,
    }
}

fn plain_host() -> Profile {
    profile("b", 4, 5, 1, false, &[], vec![vec!["Hero", "Stealth"]])
}

fn stealth_hero() -> Profile {
    profile("bh", 3, 3, 3, false, &["Hero", "Stealth"], vec![])
}

#[test]
fn the_takedown_choice_offers_the_joined_hero_after_the_host_slots() {
    let (st, statics) = board(plain_host(), stealth_hero(), 2, ON);
    assert_eq!(options(&statics, &st, EPOCH_180_TAKEDOWN_HERO), Some(vec!["slot:0".into(), "slot:1".into(), "hero:bh".into()]));
    assert_eq!(options(&statics, &st, ON), Some(vec!["slot:0".into(), "slot:1".into(), "hero:bh".into()]));
    assert_eq!(options(&statics, &st, OFF), Some(vec!["slot:0".into(), "slot:1".into()]), "earlier epochs: host slots only");
    assert_eq!(options(&statics, &st, EPOCH_174_SPINOFF_361), Some(vec!["slot:0".into(), "slot:1".into()]), "174 replay: host slots only");
    // A host of one model with its Hero is two models to pick from.
    let (st1, statics1) = board(plain_host(), stealth_hero(), 1, ON);
    assert_eq!(options(&statics1, &st1, EPOCH_180_TAKEDOWN_HERO), Some(vec!["slot:0".into(), "hero:bh".into()]));
    assert_eq!(options(&statics1, &st1, ON), Some(vec!["slot:0".into(), "hero:bh".into()]));
    assert_eq!(options(&statics1, &st1, OFF), None, "earlier epochs: one host model opens no choice");
    assert_eq!(options(&statics1, &st1, EPOCH_174_SPINOFF_361), None, "174 replay: one host model opens no choice");
}

/// The book's example: the Stealth Hero in a unit without Stealth is hit on 5+ (Quality 4, -1), saves at its own
/// Defense 3+ (not the unit's 5+), and the wound lands on the Hero, not on a host model.
#[test]
fn a_picked_hero_is_its_own_unit_of_one_with_its_own_stealth_and_defense() {
    let (st, statics) = board(plain_host(), stealth_hero(), 2, ON);
    let (next, shot, lines) = shoot_with_lines(&statics, &st, seams(ON, None, Some(3)), [5, 2]);
    assert_eq!((shot.rolls[0].kind, shot.rolls[0].target), ("attack", 5), "the Hero's own Stealth: -1 to hit");
    assert_eq!((shot.rolls[1].kind, shot.rolls[1].target), ("defense", 3), "the Hero's own Defense 3+");
    assert_eq!((next.wounds[3].clone(), next.wounds[2].clone()), (vec![2], vec![1, 1]), "the Hero takes the wound");
    assert!(lines.iter().any(|l| l == "To-hit vs b: Stealth -1 → hits on 5+"),
        "picked Stealth Hero must name Stealth -1 in To-hit line: {lines:?}");
    // Below the epoch the same answer is no Hero pick: the unit's Stealth (off) and Defense 5+, a host model is hit.
    let (old, shot_old) = shoot(&statics, &st, seams(OFF, None, Some(3)), [5, 2]);
    assert_eq!((shot_old.rolls[0].target, shot_old.rolls[1].target), (4, 5));
    assert_eq!((old.wounds[3].clone(), old.alive[2]), (vec![3], 1), "a host model is killed, the Hero untouched");
}

/// A Stealth host down to one model with a joined Hero without Stealth: the unit reads 1 of 2 (no "most models"), but
/// the picked host model keeps its own Stealth.
#[test]
fn a_picked_host_model_keeps_its_own_stealth_when_the_unit_lost_most_models() {
    let host = profile("b", 4, 5, 1, false, &["Stealth"], vec![vec!["Hero"]]);
    let hero = profile("bh", 3, 3, 3, false, &["Hero"], vec![]);
    let (st, statics) = board(host, hero, 1, ON);
    let (_, shot) = shoot(&statics, &st, seams(ON, Some(0), None), [5, 2]);
    assert_eq!((shot.rolls[0].target, shot.rolls[1].target), (5, 5), "own Stealth -1 to hit, the host's Defense 5+");
    let (_, shot_old) = shoot(&statics, &st, seams(OFF, Some(0), None), [5, 2]);
    assert_eq!(shot_old.rolls[0].target, 4, "earlier epochs: the unit's 1-of-2 Stealth read");
}

/// A joined Hero without Stealth in a Stealth host unit (2 Stealth host models + 1 non-Stealth Hero => unit has Stealth):
/// from EPOCH_180_TAKEDOWN_HERO picking the Hero resolves without Stealth (hits on 4+) and NEITHER `To-hit vs` NOR the
/// `Takedown ... vs` summary line may claim `Stealth` (RED without the `compose_to_hit_note` effective-stealth fix).
/// Below epoch 180 the unit's Stealth stays active and is named in the to-hit note.
#[test]
fn a_picked_non_stealth_hero_in_a_stealth_unit_omits_stealth_from_to_hit_notes() {
    let mut host = profile("b", 4, 5, 1, false, &["Stealth"], vec![vec!["Hero"]]);
    (host.model_count, host.wounds_max) = (2, vec![1, 1]);
    let hero = profile("bh", 3, 3, 3, false, &["Hero"], vec![]);
    let (st, statics) = board(host, hero, 2, ON);
    assert!(statics[2].ctx.stealth, "fixture precondition: host unit as a whole has Stealth");
    let (_, shot, lines) = shoot_with_lines(&statics, &st, seams(ON, None, Some(3)), [4, 2]);
    assert_eq!((shot.rolls[0].kind, shot.rolls[0].target), ("attack", 4), "non-Stealth Hero takes no Stealth -1");
    assert!(lines.iter().any(|l| l.contains("has no Stealth of its own")), "announce explains lack of Stealth: {lines:?}");
    assert!(lines.iter().all(|l| !(l.starts_with("To-hit vs") && l.contains("Stealth"))),
        "To-hit note must not name Stealth for a non-Stealth Takedown pick: {lines:?}");
    assert!(lines.iter().all(|l| !(l.contains("unit of [1]:") && l.contains("Stealth"))),
        "Takedown summary note must not name Stealth for a non-Stealth pick: {lines:?}");
    // Below epoch 180: unit Stealth still applies (5+) and is named in To-hit vs.
    let (_, shot_old, lines_old) = shoot_with_lines(&statics, &st, seams(OFF, None, Some(3)), [5, 2]);
    assert_eq!(shot_old.rolls[0].target, 5, "earlier epochs: unit Stealth -1 applies");
    assert!(lines_old.iter().any(|l| l.starts_with("To-hit vs") && l.contains("Stealth -1")),
        "earlier epochs: unit Stealth -1 stays named in To-hit line: {lines_old:?}");
}
