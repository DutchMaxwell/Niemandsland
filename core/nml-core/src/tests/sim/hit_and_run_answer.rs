//! The door's Hit & Run answer (`sim::hit_and_run_answer` — what the table's post-attack tail reads instead of
//! deciding it) against the core's own internal reads on a small fixture: the carries gate IS the gate
//! `tray_hit_and_run` runs on the built statics, the band the Boost spelling's own `move_in` else the shared
//! 3" base, the mixed verdict `hit_and_run_mixed`'s over the same situation, the note the refusal's line.
//! Book text: army books, Hit & Run "Once per round, units where all models have this rule may move by up to
//! 3\" after shooting or being in melee."

use super::*;
use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_72_PLAYTEST_RULES};
use crate::rules::Registries;
use crate::state::Profile;
use crate::unit::UnitStatic;

fn repo_root() -> String {
    format!("{}/../..", env!("CARGO_MANIFEST_DIR"))
}

fn profile(rules: &[&str], heroes: &[Vec<String>]) -> Profile {
    serde_json::from_value(serde_json::json!({"unit_id": "u", "name": "a", "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": [1], "model_count": 1, "weapons": [], "game_system": "gf", "faction_folder": "custodian_brothers",
        "special_rules": rules, "attached_hero_rules": heroes}))
    .unwrap()
}

#[test]
fn the_door_agrees_with_the_internal_reads() {
    let reg = &mut Registries::new(&repo_root());
    let epoch = CURRENT_RULES_EPOCH;
    // The carries gate and the band ARE the built statics' reads: the door's carries is exactly the
    // conjunction `tray_hit_and_run` runs on the unit, its band the entry's `move_in` else the shared base.
    for (rules, after_shoot) in [(vec!["Hit & Run".to_string()], true), (vec![], false),
            (vec!["Hit & Run Shooter".to_string()], true), (vec!["Hit & Run Fighter".to_string()], false),
            (vec!["Hit & Run Shooter".to_string()], false), (vec!["Fearless".to_string()], true)] {
        let p = profile(&rules.iter().map(String::as_str).collect::<Vec<_>>(), &[]);
        let us = UnitStatic::build_for(reg, &p, epoch);
        let (carries, _, band_in, _, _) = crate::sim::hit_and_run_answer(reg, &p, after_shoot, epoch);
        assert_eq!(carries, us.hit_and_run_active
            || (after_shoot && us.hit_and_run_shooter_active)
            || (!after_shoot && us.hit_and_run_fighter_active),
            "{rules:?} after_shoot={after_shoot}: the door carries exactly what the statics carry");
        assert_eq!(band_in, if us.hit_and_run_move_in > 0.0 { us.hit_and_run_move_in } else { crate::sim::HIT_AND_RUN_MOVE_IN },
            "{rules:?}: the band is the entry's move_in else the shared base");
    }
    // The mixed verdict IS `hit_and_run_mixed`'s on the same situation (the buff_line fixture: host "a" with
    // the joined hero "ah" attached and alive), and the note is the refusal's line naming the unit.
    let (st, mut statics) = buff_line();
    for (host, hero) in [(true, false), (false, true), (true, true)] {
        statics[0].hit_and_run_active = host;
        statics[1].hit_and_run_active = hero;
        let rules: Vec<&str> = if host { vec!["Hit & Run"] } else { vec![] };
        let heroes: Vec<Vec<String>> = if hero { vec![vec!["Hit & Run".to_string()]] } else { vec![vec![]] };
        let p = profile(&rules, &heroes);
        let internal = crate::sim::hit_and_run_mixed(&statics, &st, 0, true, epoch);
        let (_, _, _, mixed, note) = crate::sim::hit_and_run_answer(reg, &p, true, epoch);
        assert_eq!(mixed, internal, "host={host} hero={hero}: the door's mixed verdict is hit_and_run_mixed's");
        if mixed {
            assert_eq!(note, "Hit & Run: a stays put - not every model in the unit has the rule",
                "the refusal is the core's line");
        } else {
            assert!(note.is_empty(), "no refusal, no note");
        }
    }
    // Below EPOCH_73_V36 the host decides alone: neither verdict says mixed.
    statics[0].hit_and_run_active = true;
    statics[1].hit_and_run_active = false;
    assert!(!crate::sim::hit_and_run_mixed(&statics, &st, 0, true, EPOCH_72_PLAYTEST_RULES),
        "below the 3.6 epoch the host alone decides");
    let p = profile(&["Hit & Run"], &[vec![]]);
    let (_, _, _, mixed, _) = crate::sim::hit_and_run_answer(reg, &p, true, EPOCH_72_PLAYTEST_RULES);
    assert!(!mixed, "below the 3.6 epoch the door stays silent on the heroes");
}