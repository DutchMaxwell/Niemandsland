//! Unit tests for cover-side objective rush rows (`Knobs::menu_rush_cover`).
use super::*;
use crate::acts::EPOCH_73_V36;
use crate::OBJECTIVE_CONTROL_IN;
use crate::state::{Objective, Profile, Profiles, Roster};
use crate::terrain::{CellParams, ContainerObb, Obb, PlainTerrain, RUINS};
use std::collections::HashMap;
use std::rc::Rc;

fn base_params() -> CellParams {
    CellParams {
        table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0,
        grid_size_inches: 3.0, inches_to_meters: IN2M,
    }
}

fn fixture(board: Terrain) -> (State, Vec<UnitStatic>, Terrain) {
    let mut st = crate::sim::tests::four_unit_line();
    let p0: Profile = serde_json::from_str(r#"{"unit_id":"m","name":"Mine"}"#).unwrap();
    let p1: Profile = serde_json::from_str(r#"{"unit_id":"f","name":"Foe"}"#).unwrap();
    st.roster = Rc::new(Roster {
        keys: vec!["m".into(), "f".into()],
        index: [("m", 0usize), ("f", 1usize)].iter().map(|(k, i)| (k.to_string(), *i)).collect(),
        profile: vec![0, 1],
    });
    st.profiles = Rc::new(Profiles { list: vec![p0, p1], index: HashMap::new() });
    st.player = vec![1, 2];
    st.alive = vec![1, 1];
    st.activated = vec![false, false];
    st.shaken = vec![false, false];
    st.dormant = vec![false, false];
    st.aircraft = vec![false, false];
    st.attached = Rc::new(vec![vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None]);
    st.positions = vec![vec![[-10.0 * IN2M, 0.0, 0.0]], vec![[18.0 * IN2M, 0.0, 0.0]]];
    st.wounds = vec![vec![3], vec![3]];
    st.radii = Rc::new(vec![vec![0.016], vec![0.016]]);
    st.bands = vec![crate::state::Bands { advance: 6.0, rush: 12.0, charge: None }; 2];
    st.mods = vec![Default::default(); 2];
    st.mods_base = vec![Default::default(); 2];
    st.objectives = vec![Objective { pos: [0.0, 0.0, 0.0], owner: 0 }];
    let gun = ShootProfile { name: "Rifle".into(), attacks: 4, count: 1, range: 24, ..Default::default() };
    let statics = vec![
        UnitStatic {
            name: "Mine".into(), model_count: 1, wounds_max: vec![3],
            ctx: Ctx { quality: 4, defense: 4, tough: 3, models: 1, ..Default::default() },
            rules_epoch: EPOCH_73_V36, ..Default::default()
        },
        UnitStatic {
            name: "Foe".into(), model_count: 1, wounds_max: vec![3],
            ctx: Ctx { quality: 4, defense: 4, tough: 3, models: 1, ..Default::default() },
            shoot: vec![gun], rules_epoch: EPOCH_73_V36, ..Default::default()
        },
    ];
    (st, statics, board)
}

#[test]
fn rush_cover_picks_cover_or_shielded_ring_side_and_skips_open_board() {
    let mut sc = Scratch::default();
    // 1. Cover zone (RUINS) on the -x side of the marker, leaving the marker centre in the open.
    let cover_board = Terrain::build(&PlainTerrain {
        sandbox: vec![Obb { c: [-2.5 * IN2M, 0.0], he: [1.5 * IN2M, 2.0 * IN2M], yaw: 0.0, kind: RUINS, slabs: vec![] }],
        cell_params: base_params(), ..Default::default()
    });
    let (st, statics, board) = fixture(cover_board);
    let off = candidates_tuned(&st, &board, &statics, 0, &mut sc, Tuning::default());
    let on = candidates_tuned(&st, &board, &statics, 0, &mut sc, Tuning { rush_cover: true, ..Tuning::default() });
    assert_eq!(on.len(), off.len() + 1, "expected one cover-side RUSH row: {on:?}");
    assert_eq!(format!("{:?}", &on[..off.len()]), format!("{:?}", &off[..]), "prefix order changed");
    let last = on.last().unwrap();
    assert_eq!(last.kind, RUSH);
    let dest = last.dest.unwrap();
    assert!(gives_cover(board.type_at(geom::to_f32(dest))), "dest must sit in cover: {dest:?}");
    assert!(dest[0].hypot(dest[2]) / IN2M <= OBJECTIVE_CONTROL_IN, "dest must sit inside the 3\" ring");

    // 2. Blocker shields one side (+z) of the ring from the enemy shooter at (+18", 0").
    let blocker_board = Terrain::build(&PlainTerrain {
        containers: vec![ContainerObb { c: [4.5 * IN2M, 2.0 * IN2M], he: [1.5 * IN2M, 1.5 * IN2M], yaw: 0.0 }],
        cell_params: base_params(), ..Default::default()
    });
    let (sb, stxb, bb) = fixture(blocker_board);
    let off_b = candidates_tuned(&sb, &bb, &stxb, 0, &mut sc, Tuning::default());
    let on_b = candidates_tuned(&sb, &bb, &stxb, 0, &mut sc, Tuning { rush_cover: true, ..Tuning::default() });
    assert_eq!(on_b.len(), off_b.len() + 1, "expected one shielded-side RUSH row: {on_b:?}");
    let db = on_b.last().unwrap().dest.unwrap();
    assert!(db[2] > 0.0, "shielded dest should lie on +z side behind container: {db:?}");

    // 3. Open flat board: no ring point beats the marker centre, so no row is appended.
    let open_board = Terrain::build(&PlainTerrain { cell_params: base_params(), ..Default::default() });
    let (so, stxo, bo) = fixture(open_board);
    let off_o = candidates_tuned(&so, &bo, &stxo, 0, &mut sc, Tuning::default());
    let on_o = candidates_tuned(&so, &bo, &stxo, 0, &mut sc, Tuning { rush_cover: true, ..Tuning::default() });
    assert_eq!(on_o.len(), off_o.len(), "open board must not append redundant rush row: {on_o:?}");
}
