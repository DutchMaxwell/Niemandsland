use super::*;
use crate::acts::PENDING_EPOCH_CASTER_GROUP;
use crate::rules::{Registries, Spell};
use crate::state::{Profile, Profiles, Roster};
use crate::unit::UnitStatic;
use std::collections::HashMap;
use std::rc::Rc;

const E: u32 = PENDING_EPOCH_CASTER_GROUP;
const R: f64 = 0.5 * IN2M;

fn profile(unit_id: &str, system: &str, faction: &str, rules: &[&str], models: i64) -> Profile {
    serde_json::from_value(serde_json::json!({
        "unit_id": unit_id, "name": unit_id, "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": vec![1; models as usize], "model_count": models,
        "special_rules": rules, "game_system": system, "faction_folder": faction,
        "caster_value": 0, "base_radius": R
    })).unwrap()
}

fn bolt(range_in: f64, needs_los: bool) -> Spell {
    Spell {
        name: "bolt".into(),
        status: "modeled".into(),
        threshold: 1,
        range_in,
        target_count: 1,
        effect_kind: "damage".into(),
        effect_hits: 3,
        needs_los,
        ..Default::default()
    }
}

fn buff(range_in: f64) -> Spell {
    Spell {
        name: "bless".into(),
        status: "modeled".into(),
        threshold: 1,
        range_in,
        target_count: 1,
        effect_kind: "buff".into(),
        effect_hits: 0,
        needs_los: false,
        ..Default::default()
    }
}

fn caster_line(
    caster: Vec<[f64; 3]>,
    enemy: Option<[f64; 3]>,
    other: Option<[f64; 3]>,
    enemy2: Option<[f64; 3]>,
) -> (State, Vec<UnitStatic>) {
    let caster_len = caster.len();
    let caster_profile = profile("cultists", "gf", "battle_brothers", &["Caster Group"], caster_len as i64);
    let foe_profile = profile("foe", "gf", "goblins", &[], 1);
    let mut st = four_unit_line();
    let keys = vec!["a".to_string(), "b".to_string(), "c".to_string(), "d".to_string()];
    let index = keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
    st.roster = Rc::new(Roster { keys, index, profile: vec![0, 1, 1, 1] });
    st.profiles = Rc::new(Profiles { list: vec![caster_profile.clone(), foe_profile.clone()], index: HashMap::new() });
    st.player = vec![0, 1, 0, 1];
    st.round = 1;
    st.rounds_total = 4;
    st.alive = vec![caster_len as i64, enemy.is_some() as i64, other.is_some() as i64, enemy2.is_some() as i64];
    st.positions = vec![
        caster,
        enemy.map_or_else(Vec::new, |p| vec![p]),
        other.map_or_else(Vec::new, |p| vec![p]),
        enemy2.map_or_else(Vec::new, |p| vec![p]),
    ];
    st.wounds = vec![
        vec![1; caster_len],
        enemy.map_or_else(Vec::new, |_| vec![1000]),
        other.map_or_else(Vec::new, |_| vec![1]),
        enemy2.map_or_else(Vec::new, |_| vec![1]),
    ];
    st.radii = Rc::new(vec![
        vec![R; caster_len],
        enemy.map_or_else(Vec::new, |_| vec![R]),
        other.map_or_else(Vec::new, |_| vec![R]),
        enemy2.map_or_else(Vec::new, |_| vec![R]),
    ]);
    st.casts = vec![2, 0, 0, 0];
    st.lends = vec![0; 4];
    st.wound_frac = vec![0.0; 4];
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.caster_bearer = vec![Some(0), None, None, None];
    st.caster_committed = vec![false; 4];
    st.command_epoch = E;
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let mut statics: Vec<UnitStatic> = [caster_profile, foe_profile].iter().map(|p| UnitStatic::build_for(&mut reg, p, E)).collect();
    statics[0].is_caster = true;
    statics[0].caster_group = true;
    statics[0].spells = vec![bolt(18., true)];
    (st, statics)
}

#[test]
fn the_default_bearer_ranks_by_legal_spell_and_target_pairs_then_roster_order() {
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let (mut st, mut statics) = caster_line(
        vec![[0., 0., 0.], [20. * IN2M, 0., 0.], [20. * IN2M, 0., 0.]],
        Some([30. * IN2M, 0., 0.]),
        None,
        Some([30. * IN2M, 0., 10. * IN2M]),
    );
    statics[0].spells = vec![bolt(12., false)];
    assert_eq!(caster_group_default(&statics, &st, 0, seams, None), Some(1),
        "slot 0 reaches nothing; slots 1 and 2 tie on one pair, so roster order picks slot 1");
    st.positions[0][2] = [20. * IN2M, 0., 5. * IN2M];
    assert_eq!(caster_group_default(&statics, &st, 0, seams, None), Some(2),
        "slot 2 reaches both enemies");
    st.alive[1] = 0;
    st.alive[3] = 0;
    st.positions[1].clear();
    st.positions[3].clear();
    assert_eq!(caster_group_default(&statics, &st, 0, seams, None), Some(0),
        "no legal target anywhere: roster order picks the first living model");
}

#[test]
fn a_friendly_buff_counts_its_legal_friendly_targets_from_the_ranked_model() {
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let (st, mut statics) = caster_line(
        vec![[0., 0., 0.], [2. * IN2M, 0., 0.]],
        None,
        Some([14. * IN2M, 0., 0.]),
        None,
    );
    statics[0].spells = vec![buff(12.)];
    assert_eq!(caster_group_default(&statics, &st, 0, seams, None), Some(1),
        "slot 0 is 13\" from the ally, slot 1 is 11\" within the 12\" buff: slot 1 has one more legal pair");
}

#[test]
fn a_passenger_group_takes_the_first_living_model_in_roster_order() {
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let (mut st, statics) = caster_line(
        vec![[0., 0., 0.], [2. * IN2M, 0., 0.]],
        Some([10. * IN2M, 0., 0.]),
        None,
        None,
    );
    st.positions[0].clear();
    st.alive[0] = 2;
    assert_eq!(caster_group_default(&statics, &st, 0, seams, None), Some(0),
        "a passenger group has no bases on the board, but its first living model is still the default");
}
