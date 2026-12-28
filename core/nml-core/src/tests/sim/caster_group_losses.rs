use super::*;
use crate::acts::PENDING_EPOCH_CASTER_GROUP as E;
use crate::caster_group::{bearer, committed};
use crate::rules::Registries;
use crate::state::{Kit, Profile, Profiles, Roster};
use crate::unit::UnitStatic;
use std::collections::HashMap;
use std::rc::Rc;

fn unit_profile(system: &str) -> Profile {
    serde_json::from_value(serde_json::json!({
        "unit_id": "cult", "name": "Cultists", "quality": 4, "defense": 5, "tough": 1,
        "wounds_max": [1, 1, 1, 1], "model_count": 4,
        "special_rules": ["Caster Group"], "game_system": system,
        "faction_folder": "battle_brothers", "caster_value": 0, "base_radius": 0.016
    }))
    .unwrap()
}

fn caster_board(system: &str) -> (State, Vec<UnitStatic>) {
    let mut st = four_unit_line();
    let keys = vec!["a".to_string(), "ah".to_string(), "b".to_string(), "bh".to_string()];
    let index = keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
    let foe: Profile = serde_json::from_value(serde_json::json!({
        "unit_id": "foe", "name": "Foe", "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": [1], "model_count": 1, "special_rules": [], "game_system": system,
        "faction_folder": "goblins", "caster_value": 0, "base_radius": 0.016
    }))
    .unwrap();
    let profiles = Rc::new(Profiles { list: vec![unit_profile(system), foe], index: HashMap::from([("a".into(), 0), ("ah".into(), 1), ("b".into(), 1), ("bh".into(), 1)]) });
    st.roster = Rc::new(Roster { keys, index, profile: vec![0, 1, 1, 1] });
    st.profiles = profiles.clone();
    st.round = 1;
    st.rounds_total = 4;
    st.player = vec![1, 1, 2, 2];
    st.alive = vec![4, 1, 1, 1];
    st.positions = vec![
        (0..4).map(|k| [k as f64 * 0.05, 0.0, 0.0]).collect(),
        vec![[0.05, 0.0, 0.0]], vec![[10.0 * IN2M, 0.0, 0.0]], vec![[10.05 * IN2M, 0.0, 0.0]],
    ];
    st.wounds = vec![vec![1, 1, 1, 1], vec![1], vec![1], vec![1]];
    st.radii = Rc::new(vec![vec![0.016; 4], vec![0.016], vec![0.016], vec![0.016]]);
    st.casts = vec![3, 0, 0, 0];
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, None]);
    st.caster_bearer = vec![Some(1), None, None, None];
    st.caster_committed = vec![true; 4];
    st.command_epoch = E;
    st.kits = vec![
        Rc::new((0..4).map(|i| Kit { weapons: if i == 1 { vec![0] } else { vec![] }, equipment: 0, wounds_max: 1 }).collect()),
        Rc::new(vec![]), Rc::new(vec![]), Rc::new(vec![]),
    ];
    st.kit_names = vec![Rc::new(vec!["Hazardous Blade".into()]), Rc::new(vec![]), Rc::new(vec![]), Rc::new(vec![])];
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let statics = profiles.list.iter().map(|p| UnitStatic::build_for(&mut reg, p, E)).collect();
    (st, statics)
}

#[test]
fn a_melee_takedown_that_kills_the_bearer_hands_over_at_once() {
    let (mut st, _statics) = caster_board("gf");
    let mut shot = ShootResult::default();
    shot.takedown_groups.push(1);
    let dealt = land_takedown_groups(&mut st, 0, &mut shot, (Some(1), None), None, None);
    assert_eq!(dealt, 1, "the Takedown kills the picked bearer, nothing else hits");
    assert_eq!(st.alive[0], 3);
    assert_eq!(bearer(&st, 0, E), Some(0), "the next living model takes over");
    assert_eq!(st.casts[0], 3, "the pool stays with the group");
    assert!(committed(&st, 0, E), "the lock stays");

    let (mut old, _) = caster_board("gf");
    old.command_epoch = E - 1;
    let mut shot = ShootResult::default();
    shot.takedown_groups.push(1);
    land_takedown_groups(&mut old, 0, &mut shot, (Some(1), None), None, None);
    assert_eq!(old.caster_bearer[0], None, "at 245 the old compact leaves the removed slot empty");
    assert_eq!(old.casts[0], 3, "and the pool is not re-read");
}

#[test]
fn a_hazardous_weapon_that_kills_its_bearer_hands_over_at_once() {
    let (mut st, statics) = caster_board("gf");
    let mut shot = ShootResult::default();
    shot.hazardous_self.push(("Cultists".into(), "Hazardous Blade".into(), 1, 1, None));
    let mut tray = Tray::supplied(vec![]);
    let seams = Seams { rules_epoch: E, tray_exact: true, ..Default::default() };
    land_hazardous_self(&statics, &mut st, &[0], Cover::Recorded(None), seams, &mut tray, &mut shot);
    assert_eq!(st.alive[0], 3, "the one self-wound kills the bearer");
    assert_eq!(bearer(&st, 0, E), Some(0), "the next living model takes over");
    assert_eq!(st.casts[0], 3, "the pool stays with the group");
    assert!(committed(&st, 0, E), "the lock stays");

    let (mut old, statics) = caster_board("gf");
    old.command_epoch = E - 1;
    let mut shot = ShootResult::default();
    shot.hazardous_self.push(("Cultists".into(), "Hazardous Blade".into(), 1, 1, None));
    let mut tray = Tray::supplied(vec![]);
    let seams = Seams { rules_epoch: E - 1, tray_exact: true, ..Default::default() };
    land_hazardous_self(&statics, &mut old, &[0], Cover::Recorded(None), seams, &mut tray, &mut shot);
    assert_eq!(old.caster_bearer[0], None, "at 245 the old compact leaves the removed slot empty");
    assert_eq!(old.casts[0], 3, "and the pool is not re-read");
}
