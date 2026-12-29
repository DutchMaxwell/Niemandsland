use super::*;
use crate::acts::PENDING_EPOCH_CASTER_GROUP;
use crate::rules::{Registries, Spell};
use crate::state::{Profile, Profiles, Roster};
use crate::terrain::{CellParams, ContainerObb, PlainTerrain, Terrain};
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

fn flat_board() -> Terrain {
    Terrain::build(&PlainTerrain {
        cell_params: CellParams {
            table_size_feet: [8., 8.],
            grid_rotation_degrees: 0.,
            grid_size_inches: 3.,
            inches_to_meters: IN2M,
        },
        ..Default::default()
    })
}

fn wall_board() -> Terrain {
    Terrain::build(&PlainTerrain {
        containers: vec![ContainerObb {
            c: [4. * IN2M, 0.],
            he: [1. * IN2M, 1.5 * IN2M],
            yaw: 0.,
        }],
        cell_params: CellParams {
            table_size_feet: [8., 8.],
            grid_rotation_degrees: 0.,
            grid_size_inches: 3.,
            inches_to_meters: IN2M,
        },
        ..Default::default()
    })
}

fn caster_line(
    caster: Vec<[f64; 3]>,
    enemy: Option<[f64; 3]>,
    other: Option<[f64; 3]>,
    other_rule: &str,
    enemy2: Option<[f64; 3]>,
) -> (State, Vec<UnitStatic>) {
    let caster_len = caster.len();
    let caster_profile = profile("cultists", "gf", "battle_brothers", &["Caster Group"], caster_len as i64);
    let foe_profile = profile("foe", "gf", "goblins", &[], 1);
    let other_profile = if other_rule.is_empty() { foe_profile.clone() } else { profile("other", "gf", "battle_brothers", &[other_rule], 1) };
    let mut st = four_unit_line();
    let keys = vec!["a".to_string(), "b".to_string(), "c".to_string(), "d".to_string()];
    let index = keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
    st.roster = Rc::new(Roster { keys, index, profile: vec![0, 1, 2, 1] });
    st.profiles = Rc::new(Profiles { list: vec![caster_profile.clone(), foe_profile.clone(), other_profile.clone()], index: HashMap::new() });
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
    let mut statics: Vec<UnitStatic> = [caster_profile, foe_profile, other_profile].iter().map(|p| UnitStatic::build_for(&mut reg, p, E)).collect();
    statics[0].is_caster = true;
    statics[0].caster_group = true;
    statics[0].spells = vec![bolt(18., true)];
    (st, statics)
}

fn run(st: &State, statics: &[UnitStatic], bearer: usize, board: &Terrain) -> State {
    let mut next = st.clone();
    next.caster_bearer[0] = Some(bearer);
    let los = vec![true; st.units()];
    cast_phase_on(statics, &mut next, 0, &los, Seams { rules_epoch: E, ..Default::default() }, Cover::Board(board), None);
    next
}

fn damage(s: &State) -> f64 {
    (1000.0 - s.wounds[1][0] as f64) + s.wound_frac[1]
}

#[test]
fn a_direct_cast_uses_the_bearers_own_sight_not_the_units() {
    // Near model is within range but blind behind the wall; the far model sees but is out of range.
    // On the old unit-level reading the near model supplied range and the far model supplied sight.
    let board = wall_board();
    let (st, statics) = caster_line(
        vec![[0., 0., 0.], [0., 0., 20. * IN2M]],
        Some([8. * IN2M, 0., 0.]),
        None,
        "",
        None,
    );
    let near = run(&st, &statics, 0, &board);
    assert_eq!(damage(&near), 0.0, "the near bearer is blind: neither model may cast");
    let far = run(&st, &statics, 1, &board);
    assert_eq!(damage(&far), 0.0, "the far bearer sees but is out of the bolt's range: neither model may cast");
}

#[test]
fn the_far_model_that_sees_casts_when_it_is_the_bearer() {
    let board = wall_board();
    let (st, statics) = caster_line(
        vec![[0., 0., 0.], [0., 0., 6. * IN2M]],
        Some([8. * IN2M, 0., 0.]),
        None,
        "",
        None,
    );
    assert_eq!(damage(&run(&st, &statics, 0, &board)), 0.0, "the near bearer is blind");
    let far = run(&st, &statics, 1, &board);
    assert!(damage(&far) > 0.0, "the far bearer sees the target within range and casts");
}

#[test]
fn a_conduit_originates_the_cast_only_when_the_bearer_is_within_its_reach() {
    let board = flat_board();
    // Bearer slot 0 is 10" from the conduit and 22" from the enemy; slot 1 is 14.1" from the conduit.
    let (mut st, statics) = caster_line(
        vec![[0., 0., 0.], [0., 0., 10. * IN2M]],
        Some([22. * IN2M, 0., 0.]),
        Some([10. * IN2M, 0., 0.]),
        "Spell Conduit",
        None,
    );
    st.casts[0] = 1;
    let near = run(&st, &statics, 0, &board);
    assert!(damage(&near) > 0.0, "the bearer within 12\" uses the conduit origin");
    assert_eq!(near.casts[0], 0, "the bearer pays the token");
    assert!(near.cast_events.iter().any(|e| e.get("origin").is_some_and(|o| o["unit"] == "c")),
        "the conduit is the cast origin: {:?}", near.cast_events);
    assert!(near.cast_events.iter().any(|e| e["log"].as_str().is_some_and(|l| l.contains("Spell Conduit"))),
        "the conduit rule logs: {:?}", near.cast_events);

    let far = run(&st, &statics, 1, &board);
    assert_eq!(damage(&far), 0.0, "the bearer past 12\" cannot use the conduit");
    assert_eq!(far.casts[0], 1, "no token is paid without a legal origin");
}

#[test]
fn payment_uses_the_bearers_distance_to_the_accumulator() {
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let (st, statics) = caster_line(
        vec![[0., 0., 0.], [0., 0., 20. * IN2M]],
        Some([22. * IN2M, 0., 0.]),
        Some([10. * IN2M, 0., 0.]),
        "Spell Accumulator",
        None,
    );
    let mut st = st;
    st.casts[0] = 1;
    st.casts[2] = 2;
    st.caster_bearer[0] = Some(0);
    assert_eq!(cast_payers(&statics, &st, 0, 3, seams), Some(vec![(0, 1), (2, 2)]),
        "the near bearer is within 12\" of the accumulator");
    st.caster_bearer[0] = Some(1);
    assert_eq!(cast_payers(&statics, &st, 0, 3, seams), None,
        "the far bearer cannot reach the accumulator");
}

#[test]
fn the_table_query_uses_the_bearers_origin_for_the_conduit_distance() {
    use crate::combat::ContactBase;
    use crate::sim::{SpellUnit, TableCast, table_spell_targets};
    let radius = (0.375 - 12.0 * IN2M) / 2.0;
    let base = |x: f64| vec![ContactBase { at: [x, 0.0, 0.0], foot: crate::geom::Footprint::Round(radius) }];
    let caster = SpellUnit { side: 1, alive: true, unit: 1, bases: base(0.0), origin: Some(base(30.0 * IN2M)), ..Default::default() };
    let conduit = SpellUnit { side: 1, alive: true, unit: 2, conduit_in: Some(12.0), bases: base(10.0 * IN2M), ..Default::default() };
    let enemy = SpellUnit { side: 2, alive: true, unit: 3, bases: base(18.0 * IN2M), ..Default::default() };
    let cast = TableCast { caster: 0, own: 1, other: 2, friendly: false, range_in: 9.0, needs_los: false, epoch: E };
    let rows = [caster, conduit, enemy];
    assert!(table_spell_targets(&rows, &cast, |_, _| true).is_empty(),
        "the bearer is 20\" from the conduit: the full unit beside it cannot lend the conduit");
    let mut near = rows;
    near[0].origin = Some(base(0.0));
    assert_eq!(table_spell_targets(&near, &cast, |_, _| true), [2]);
}


#[test]
fn a_target_unit_is_measured_with_all_its_models_at_both_epochs() {
    use crate::combat::ContactBase;
    use crate::sim::{SpellUnit, TableCast, table_spell_targets};
    let radius = 0.5 * IN2M;
    let base = |x: f64| vec![ContactBase { at: [x, 0.0, 0.0], foot: crate::geom::Footprint::Round(radius) }];
    for epoch in [199, E] {
        let caster = SpellUnit { side: 1, alive: true, unit: 1, bases: base(0.0), ..Default::default() };
        // The two models need separate footprints; the row's restricted origin is only the second one.
        let mut models = base(12.0 * IN2M);
        models.extend(base(14.0 * IN2M));
        let enemy = SpellUnit { side: 2, alive: true, unit: 2, bases: models, origin: Some(base(14.0 * IN2M)), ..Default::default() };
        let cast = TableCast { caster: 0, own: 1, other: 2, friendly: false, range_in: 12.0, needs_los: false, epoch };
        let rows = [caster, enemy];
        assert_eq!(table_spell_targets(&rows, &cast, |_, _| true), [1],
            "epoch {epoch}: the enemy model at 11\" is a legal target even though the unit's conduit carrier is at 13\"");
    }
}

#[test]
fn a_friendly_spell_at_199_measures_the_whole_target_beside_a_distant_conduit() {
    use crate::combat::ContactBase;
    use crate::sim::{SpellUnit, TableCast, table_spell_targets};
    let radius = 0.5 * IN2M;
    let base = |x: f64| vec![ContactBase { at: [x, 0.0, 0.0], foot: crate::geom::Footprint::Round(radius) }];
    for epoch in [199, E] {
        let caster = SpellUnit { side: 1, alive: true, unit: 1, bases: base(0.0), ..Default::default() };
        // The ally's distant item-only Spell Conduit is out of lending reach; its nearer ordinary model is in spell range.
        let mut models = base(12.0 * IN2M);
        models.extend(base(14.0 * IN2M));
        let ally = SpellUnit {
            side: 1, alive: true, unit: 2, bases: models, conduit_in: Some(12.0),
            origin: Some(base(14.0 * IN2M)), ..Default::default()
        };
        let cast = TableCast { caster: 0, own: 1, other: 2, friendly: true, range_in: 12.0, needs_los: false, epoch };
        let rows = [caster, ally];
        assert_eq!(table_spell_targets(&rows, &cast, |_, _| true), [0, 1],
            "epoch {epoch}: the caster and the ally's ordinary model at 11\" are legal targets even though the distant conduit is at 13\"");
    }
}

#[test]
fn the_table_query_links_a_conduit_from_the_full_caster_below_246() {
    use crate::combat::ContactBase;
    use crate::sim::{SpellUnit, TableCast, table_spell_targets};
    let radius = (0.375 - 12.0 * IN2M) / 2.0;
    let base = |x: f64| vec![ContactBase { at: [x, 0.0, 0.0], foot: crate::geom::Footprint::Round(radius) }];
    let caster = SpellUnit { side: 1, alive: true, unit: 1, bases: base(0.0), origin: Some(base(30.0 * IN2M)), ..Default::default() };
    let conduit = SpellUnit { side: 1, alive: true, unit: 2, conduit_in: Some(12.0), bases: base(10.0 * IN2M), ..Default::default() };
    let enemy = SpellUnit { side: 2, alive: true, unit: 3, bases: base(18.0 * IN2M), ..Default::default() };
    let rows = [caster, conduit, enemy];
    for epoch in [199, 245] {
        let cast = TableCast { caster: 0, own: 1, other: 2, friendly: false, range_in: 9.0, needs_los: false, epoch };
        assert_eq!(table_spell_targets(&rows, &cast, |_, _| true), [2],
            "epoch {epoch}: the conduit at 10\" links the caster's bases at 0, not its distant item carrier at 30\"");
    }
}

#[test]
fn the_narrowed_origin_carries_the_chosen_models_turn() {
    let board = flat_board();
    let center = 9.0 * IN2M + 12.5 / 1000.0 + R + 0.2 * IN2M;
    let (mut st, mut statics) = caster_line(
        vec![[0., 0., 0.], [0., 0., 0.]],
        Some([center, 0., 0.]),
        None,
        "",
        None,
    );
    let mut profiles = st.profiles.list.clone();
    profiles[0].base_shape = "oval".into();
    profiles[0].base_w_mm = 50.0;
    profiles[0].base_d_mm = 25.0;
    profiles[0].base_radius = (50.0_f64.powi(2) + 25.0_f64.powi(2)).sqrt() / 2000.0;
    st.profiles = Rc::new(Profiles { list: profiles, index: HashMap::new() });
    Rc::make_mut(&mut st.radii)[0] = vec![(50.0_f64.powi(2) + 25.0_f64.powi(2)).sqrt() / 2000.0; 2];
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    statics[0] = UnitStatic::build_for(&mut reg, &st.profiles.list[0], E);
    statics[0].is_caster = true;
    statics[0].caster_group = true;
    statics[0].spells = vec![bolt(9.0, false)];
    st.base_turns = Rc::new(vec![vec![0.0, std::f64::consts::FRAC_PI_2], vec![], vec![], vec![]]);
    assert!(damage(&run(&st, &statics, 0, &board)) > 0.0, "the long axis towards the enemy reaches within 9\"");
    assert_eq!(damage(&run(&st, &statics, 1, &board)), 0.0, "the short axis towards the enemy is just out of reach");
    let long = damage(&run(&st, &statics, 0, &board));
    let mut turned_other = st.clone();
    Rc::make_mut(&mut turned_other.base_turns)[0][1] = std::f64::consts::FRAC_PI_2;
    assert_eq!(damage(&run(&turned_other, &statics, 0, &board)), long, "turning the other model changes no offer");
    Rc::make_mut(&mut turned_other.base_turns)[0][0] = std::f64::consts::FRAC_PI_2;
    assert_eq!(damage(&run(&turned_other, &statics, 1, &board)), 0.0, "turning the other model changes no offer");
}

#[test]
fn the_default_counts_a_target_unit_once_with_its_joined_hero() {
    let (mut st, mut statics) = caster_line(
        vec![[0., 0., 0.], [10. * IN2M, 0., 0.]],
        Some([0., 0., 8. * IN2M]),
        Some([10. * IN2M, 0., 8. * IN2M]),
        "",
        Some([10. * IN2M, 0., 8. * IN2M]),
    );
    statics[0].spells = vec![bolt(9., false)];
    let mut profiles = st.profiles.list.clone();
    profiles[2] = profile("hero", "gf", "goblins", &["Hero"], 1);
    st.profiles = Rc::new(Profiles { list: profiles, index: HashMap::new() });
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    statics[2] = UnitStatic::build_for(&mut reg, &st.profiles.list[2], E);
    st.player[2] = 1;
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![2]]);
    st.attached_to = Rc::new(vec![None, None, Some(3), None]);
    let seams = Seams { rules_epoch: E, hero_attach: true, ..Default::default() };
    assert_eq!(caster_group_default(&statics, &st, 0, seams, None), Some(0),
        "both candidates reach one target unit each; roster order breaks the tie");
}

#[test]
fn the_default_counts_a_host_whose_only_survivor_is_its_joined_hero() {
    let (mut st, mut statics) = caster_line(
        vec![[0., 0., 0.], [10. * IN2M, 0., 0.]],
        Some([0., 0., 8. * IN2M]),
        Some([0., 0., 8. * IN2M]),
        "",
        Some([10. * IN2M, 0., 8. * IN2M]),
    );
    statics[0].spells = vec![bolt(9., false)];
    let mut profiles = st.profiles.list.clone();
    profiles[2] = profile("hero", "gf", "goblins", &["Hero"], 1);
    st.profiles = Rc::new(Profiles { list: profiles, index: HashMap::new() });
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    statics[2] = UnitStatic::build_for(&mut reg, &st.profiles.list[2], E);
    st.player[2] = 1;
    st.alive[1] = 0;
    st.positions[1].clear();
    st.wounds[1].clear();
    st.attached = Rc::new(vec![vec![], vec![2], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None, Some(1), None]);
    let seams = Seams { rules_epoch: E, hero_attach: true, ..Default::default() };
    assert_eq!(caster_group_default(&statics, &st, 0, seams, None), Some(0),
        "candidate 0 reaches the host through its surviving joined Hero, candidate 1 reaches unit 3: one target each");
}

#[test]
fn a_joined_hero_casts_from_its_own_origin_not_the_hosts_group_bearer() {
    let (mut st, mut statics) = caster_line(
        vec![[0., 0., 2. * IN2M], [0., 0., 4. * IN2M]],
        Some([8. * IN2M, 0., 0.]),
        Some([0., 0., 0.]),
        "",
        None,
    );
    let mut profiles = st.profiles.list.clone();
    profiles[2] = profile("hero", "gf", "battle_brothers", &["Hero"], 1);
    st.profiles = Rc::new(Profiles { list: profiles, index: HashMap::new() });
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    statics[2] = UnitStatic::build_for(&mut reg, &st.profiles.list[2], E);
    statics[2].is_caster = true;
    statics[2].spells = vec![bolt(18., true)];
    st.attached = Rc::new(vec![vec![2], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None, Some(0), None]);
    st.casts = vec![0, 0, 1, 0];
    let board = wall_board();
    let run = |bearer: usize, epoch: u32, hero_z: f64| {
        let mut next = st.clone();
        next.caster_bearer[0] = Some(bearer);
        next.positions[2] = vec![[0., 0., hero_z]];
        let los = vec![true, false, true, true];
        cast_phase_on(&statics, &mut next, 0, &los,
            Seams { rules_epoch: epoch, cast_fold: true, hero_attach: true, ..Default::default() },
            Cover::Board(&board), None);
        next
    };
    for bearer in [0, 1] {
        let blocked = run(bearer, E, 0.0);
        assert_eq!(damage(&blocked), 0.0, "the blind Hero cannot cast through the wall: {bearer}");
        assert_eq!(blocked.casts[2], 1, "no token is paid without a target: {bearer}");
    }
    for bearer in [0, 1] {
        let clear = run(bearer, E, 6. * IN2M);
        assert!(damage(&clear) > 0.0, "the Hero casts along the clear line: {bearer}");
        assert_eq!(clear.casts[2], 0, "the Hero pays for its own cast: {bearer}");
    }
    for bearer in [0, 1] {
        let after = run(bearer, 245, 6. * IN2M);
        assert_eq!(damage(&after), 0.0, "below 246 the folded host sight result stays: {bearer}");
        assert_eq!(after.casts[2], 1, "no token is paid without a target: {bearer}");
    }
}

#[test]
fn an_ordinary_caster_keeps_the_recorded_sight_from_246() {
    let board = flat_board();
    let (mut st, mut statics) = caster_line(
        vec![[0., 0., 0.]],
        Some([8. * IN2M, 0., 0.]),
        None,
        "",
        None,
    );
    let solo = profile("solo_caster", "gf", "battle_brothers", &[], 1);
    let mut profiles = st.profiles.list.clone();
    profiles[0] = solo.clone();
    st.profiles = Rc::new(Profiles { list: profiles, index: HashMap::new() });
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    statics[0] = UnitStatic::build_for(&mut reg, &solo, E);
    statics[0].is_caster = true;
    statics[0].spells = vec![bolt(18., true)];
    st.caster_bearer = vec![None, None, None, None];
    let los = vec![true, false, true, true];
    let run = |epoch: u32| {
        let mut next = st.clone();
        cast_phase_on(&statics, &mut next, 0, &los,
            Seams { rules_epoch: epoch, ..Default::default() },
            Cover::Board(&board), None);
        next
    };
    let at_245 = run(245);
    assert_eq!(damage(&at_245), 0.0, "the recorded blind sight blocks at 245");
    let at_246 = run(E);
    assert_eq!(damage(&at_246), 0.0,
        "the ordinary caster keeps the recorded sight at 246: {:?}", at_246.cast_events);
    assert_eq!(at_246.casts[0], 2, "no token is paid without a target");
}

#[test]
fn the_default_does_not_count_a_target_four_inches_up() {
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let (st, mut statics) = caster_line(
        vec![[0., 0., 0.], [10. * IN2M, 0., 0.]],
        Some([0., 4. * IN2M, 0.]),
        None,
        "",
        Some([10. * IN2M, 0., 0.]),
    );
    statics[0].spells = vec![bolt(5., false)];
    assert_eq!(caster_group_default(&statics, &st, 0, seams, None), Some(1),
        "the slot 0 target is 4\" up and does not count; slot 1 reaches the ground target");
}

#[test]
fn only_the_second_model_that_reaches_the_enemy_wins_the_default() {
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let (st, mut statics) = caster_line(
        vec![[0., 0., 0.], [10. * IN2M, 0., 0.]],
        Some([13. * IN2M, 0., 0.]),
        None,
        "",
        None,
    );
    statics[0].spells = vec![bolt(5., false)];
    assert_eq!(caster_group_default(&statics, &st, 0, seams, None), Some(1),
        "only the second model is within 5\" of the enemy");
}

#[test]
fn a_conduit_helps_only_the_model_that_reaches_it_itself() {
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let (st, mut statics) = caster_line(
        vec![[0., 0., 0.], [30. * IN2M, 0., 0.]],
        Some([13. * IN2M, 0., 0.]),
        Some([10. * IN2M, 0., 0.]),
        "Spell Conduit",
        Some([30. * IN2M, 0., 0.]),
    );
    statics[0].spells = vec![bolt(5., false)];
    assert_eq!(caster_group_default(&statics, &st, 0, seams, None), Some(0),
        "slot 0 reaches the conduit; slot 1 only reaches the second enemy directly, so the pair counts tie and roster order picks slot 0");
}

#[test]
fn the_default_bearer_sees_from_its_own_base_behind_a_wall() {
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let (st, statics) = caster_line(
        vec![[0., 0., 0.], [0., 0., 6. * IN2M]],
        Some([8. * IN2M, 0., 0.]),
        None,
        "",
        None,
    );
    let board = wall_board();
    assert!(st.sees_idx(0, 1), "the unit's recorded sight row says it sees the enemy");
    assert_eq!(caster_group_default(&statics, &st, 0, seams, Some(&board)), Some(1),
        "the near bearer is blind behind the wall; the far bearer sees the enemy from its own base");
}

#[test]
fn a_conduit_carrier_behind_a_wall_does_not_count_a_pair() {
    let seams = Seams { rules_epoch: E, ..Default::default() };
    let (mut st, mut statics) = caster_line(
        vec![[30. * IN2M, 0., 0.], [-1. * IN2M, 0., 0.]],
        Some([8. * IN2M, 0., 0.]),
        Some([0., 0., 0.]),
        "Spell Conduit",
        None,
    );
    let mut profiles = st.profiles.list.clone();
    profiles[2] = profile("conduit", "gf", "battle_brothers", &[], 2);
    st.profiles = Rc::new(Profiles { list: profiles, index: HashMap::new() });
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    statics[2] = UnitStatic::build_for(&mut reg, &st.profiles.list[2], E);
    statics[2].spell_conduit = true;
    statics[2].spell_conduit_reach_in = 12.;
    st.alive[2] = 2;
    st.positions[2] = vec![[0., 0., 0.], [0., 0., 6. * IN2M]];
    st.wounds[2] = vec![1, 1];
    Rc::make_mut(&mut st.radii)[2] = vec![R; 2];
    st.bearers = vec![Rc::default(); 4];
    st.bearers[2] = Rc::new(vec![(0, "Spell Conduit".to_string())]);
    st.carried_rules = vec![Rc::default(); 4];
    st.carried_rules[2] = Rc::new([("Spell Conduit".to_string(), 1)].into_iter().collect());
    let board = wall_board();
    assert_eq!(caster_group_default(&statics, &st, 0, seams, Some(&board)), Some(0),
        "the carrier is blind behind the wall though the conduit unit's other model sees: the conduit pair does not count");
}
