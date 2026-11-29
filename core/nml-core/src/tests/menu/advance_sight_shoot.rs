//! Unit tests for advance-to-sight-and-shoot rows (`Knobs::menu_advance_sight_shoot`).
use super::*;
use crate::acts::{ActStatics, Knobs, EPOCH_73_V36};
use crate::plan::plan_with_rollout;
use crate::sight;
use crate::sim::Unsupported;
use crate::state::{Profile, Profiles, Roster};
use crate::terrain::{CellParams, ContainerObb, PlainTerrain};
use std::collections::HashMap;
use std::rc::Rc;

fn blocker_board() -> Terrain {
    Terrain::build(&PlainTerrain {
        containers: vec![ContainerObb { c: [0.0, 0.0], he: [2.0 * IN2M, 2.0 * IN2M], yaw: 0.0 }],
        cell_params: CellParams {
            table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0,
            grid_size_inches: 1.0, inches_to_meters: IN2M,
        },
        ..Default::default()
    })
}

fn scene(enemies_x_z: &[(f64, f64)], sees: bool) -> (State, Vec<UnitStatic>, Terrain) {
    let board = blocker_board();
    let n = 1 + enemies_x_z.len();
    let mut st = crate::sim::tests::four_unit_line();
    let mut keys = vec!["m".to_string()];
    let mut profs: Vec<Profile> = vec![serde_json::from_str(r#"{"unit_id":"m","name":"Mine"}"#).unwrap()];
    let mut pos = vec![vec![[-8.0 * IN2M, 0.0, 0.0]]];
    for (k, &(x, z)) in enemies_x_z.iter().enumerate() {
        let id = format!("f{k}");
        profs.push(serde_json::from_str(&format!(r#"{{"unit_id":"{id}","name":"Foe{k}"}}"#)).unwrap());
        keys.push(id);
        pos.push(vec![[x * IN2M, 0.0, z * IN2M]]);
    }
    let index: HashMap<String, usize> = keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
    st.roster = Rc::new(Roster { keys: keys.clone(), index, profile: (0..n).collect() });
    st.profiles = Rc::new(Profiles { list: profs, index: HashMap::new() });
    st.player = std::iter::once(1).chain(std::iter::repeat_n(2, enemies_x_z.len())).collect();
    st.alive = vec![1; n];
    st.activated = vec![false; n];
    st.shaken = vec![false; n];
    st.dormant = vec![false; n];
    st.aircraft = vec![false; n];
    st.attached = Rc::new(vec![vec![]; n]);
    st.attached_to = Rc::new(vec![None; n]);
    st.positions = pos;
    st.wounds = vec![vec![3]; n];
    st.radii = Rc::new(vec![vec![0.016]; n]);
    st.bands = vec![crate::state::Bands { advance: 6.0, rush: 12.0, charge: None }; n];
    st.mods = vec![Default::default(); n];
    st.mods_base = vec![Default::default(); n];
    let mut los_m = HashMap::new();
    for k in &keys[1..] {
        los_m.insert(k.clone(), sees);
    }
    st.los = std::iter::once(Some(Rc::new(los_m))).chain(std::iter::repeat_n(None, n - 1)).collect();
    st.rebuild_sees();
    let gun = ShootProfile { name: "Rifle".into(), attacks: 4, count: 1, range: 24, ..Default::default() };
    let mut statics = vec![UnitStatic {
        name: "Mine".into(), model_count: 1, wounds_max: vec![3],
        ctx: Ctx { quality: 4, defense: 4, tough: 3, models: 1, ..Default::default() },
        shoot: vec![gun], rules_epoch: EPOCH_73_V36, ..Default::default()
    }];
    for k in 0..enemies_x_z.len() {
        statics.push(UnitStatic {
            name: format!("Foe{k}"), model_count: 1, wounds_max: vec![3],
            ctx: Ctx { quality: 4, defense: 4, tough: 3, models: 1, ..Default::default() },
            rules_epoch: EPOCH_73_V36, ..Default::default()
        });
    }
    (st, statics, board)
}

#[test]
fn advance_sight_shoot_peeks_around_blocker_and_caps_at_three() {
    let (mut st, statics, board) = scene(&[(8.0, 0.0)], false);
    let mut sc = Scratch::default();
    let off = candidates_tuned(&st, &board, &statics, 0, &mut sc, Tuning::default());
    let on = candidates_tuned(
        &st, &board, &statics, 0, &mut sc,
        Tuning { advance_sight_shoot: true, ..Tuning::default() },
    );
    assert_eq!(on.len(), off.len() + 1, "expected one appended peek row: {on:?}");
    assert_eq!(format!("{:?}", &on[..off.len()]), format!("{:?}", &off[..]), "prefix order changed");
    let last = on.last().unwrap();
    assert_eq!(last.kind, ADVANCE);
    assert_eq!(last.shoot.as_deref(), Some("f0"));
    // Verify the chosen point actually sees f0 on the board.
    st.positions[0] = vec![last.dest.unwrap()];
    let zones = crate::sim::board_zones(&board, false, EPOCH_73_V36);
    assert!(sight::unit_sees(&st, &zones, 0, 1, EPOCH_73_V36), "chosen dest must see f0: {:?}", last.dest);
    // Negative cases: already seen, or out of range (40").
    for (label, (s, stx, b)) in [
        ("already_seen", scene(&[(8.0, 0.0)], true)),
        ("out_of_range", scene(&[(40.0, 0.0)], false)),
    ] {
        let base = candidates_tuned(&s, &b, &stx, 0, &mut sc, Tuning::default());
        let with = candidates_tuned(&s, &b, &stx, 0, &mut sc, Tuning { advance_sight_shoot: true, ..Tuning::default() });
        assert_eq!(with.len(), base.len(), "{label}: must not append: {with:?}");
    }
    // Cap at 3 unseen enemies per unit.
    let (s4, stx4, b4) = scene(&[(8.0, 0.0), (10.0, 0.5), (12.0, -0.5), (14.0, 0.2)], false);
    let base4 = candidates_tuned(&s4, &b4, &stx4, 0, &mut sc, Tuning::default());
    let with4 = candidates_tuned(&s4, &b4, &stx4, 0, &mut sc, Tuning { advance_sight_shoot: true, ..Tuning::default() });
    assert_eq!(with4.len(), base4.len() + 3, "must cap at 3 unseen rows: {with4:?}");
}

#[test]
fn advance_sight_shoot_declined_without_moved_shoot_permission() {
    let (st, statics, board) = scene(&[(8.0, 0.0)], false);
    let knobs = Knobs { menu_advance_sight_shoot: true, menu_wide: false, moved_shoot: false, ..Knobs::default() };
    let err = plan_with_rollout(&st, &board, &statics, &knobs, &ActStatics::default(), 1).unwrap_err();
    assert!(matches!(err, Unsupported::KnobPair(_)), "expected KnobPair refusal, got {err:?}");
}
