//! Shared helpers for the Z4c Regiments 3.6.1 shooting, casting and Takedown pins.
use super::*;
use crate::acts::CURRENT_RULES_EPOCH;
use crate::io::{Action, Seams};
use crate::rules::Registries;
use crate::state::{Profile, Profiles, Roster};
use crate::terrain::{Obb, PlainTerrain, Terrain};
use crate::unit::UnitStatic;

pub(super) const NOW: u32 = CURRENT_RULES_EPOCH;
pub(super) const R_IN: f64 = 0.5;
pub(super) const R_M: f64 = R_IN * IN2M;

pub(super) fn registries() -> Registries {
    Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")))
}

pub(super) fn weapon(name: &str, range: f64, attacks: i64, count: i64, ap: i64, rules: &[&str]) -> serde_json::Value {
    serde_json::json!({
        "name": name, "range": range, "attacks": attacks, "count": count, "ap": ap, "rules": rules,
    })
}

#[allow(clippy::too_many_arguments)]
pub(super) fn aofr_profile(
    id: &str,
    quality: i64,
    defense: i64,
    models: usize,
    tough: i64,
    weapons: Vec<serde_json::Value>,
    rules: &[&str],
    caster_value: i64,
    hero_rules: Vec<Vec<&str>>,
) -> Profile {
    serde_json::from_value(serde_json::json!({
        "unit_id": id,
        "name": id,
        "quality": quality,
        "defense": defense,
        "tough": tough,
        "wounds_max": vec![tough; models],
        "model_count": models,
        "weapons": weapons,
        "game_system": "aofr",
        "faction_folder": "goblins",
        "special_rules": rules,
        "caster_value": caster_value,
        "item_grants": [],
        "attached_hero_rules": hero_rules,
    }))
    .unwrap()
}

/// Builds a 4-unit `aofr` board (`a`, `ah` on side 1; `b`, `bh` on side 2) with unit-0-to-unit-2 base-edge gap
/// `gap_in` (every model has radius 0.5"). Units with `models == 0` are left dead/empty.
pub(super) fn board(
    profiles: [Profile; 4],
    pos_in: [Vec<[f64; 2]>; 4],
    attach_a: bool,
    attach_b: bool,
) -> (State, Vec<UnitStatic>) {
    let mut reg = registries();
    let statics: Vec<UnitStatic> = profiles.iter().map(|p| UnitStatic::build_for(&mut reg, p, NOW)).collect();
    let mut st = four_unit_line();
    let keys = vec!["a".to_string(), "ah".to_string(), "b".to_string(), "bh".to_string()];
    let mut index = HashMap::new();
    for (i, k) in keys.iter().enumerate() {
        index.insert(k.clone(), i);
    }
    st.roster = Rc::new(Roster { keys, index, profile: vec![0, 1, 2, 3] });
    st.profiles = Rc::new(Profiles { list: profiles.to_vec(), index: HashMap::new() });
    st.round = 1;
    st.rounds_total = 4;
    st.player = vec![1, 1, 2, 2];
    st.moved_round = vec![-1; 4];
    st.act_moved_round = vec![-1; 4];
    st.attached = Rc::new(vec![
        if attach_a { vec![1] } else { vec![] },
        vec![],
        if attach_b { vec![3] } else { vec![] },
        vec![],
    ]);
    st.attached_to = Rc::new(vec![
        None,
        if attach_a { Some(0) } else { None },
        None,
        if attach_b { Some(2) } else { None },
    ]);
    let mut radii = Vec::with_capacity(4);
    for i in 0..4 {
        let pts: Vec<[f64; 3]> = pos_in[i].iter().map(|&[x, z]| [x * IN2M, 0.0, z * IN2M]).collect();
        let n = pts.len();
        st.positions[i] = pts;
        radii.push(vec![R_M; n]);
        st.alive[i] = n as i64;
        st.wounds[i] = vec![profiles[i].tough.max(1); n];
    }
    st.radii = Rc::new(radii);
    (st, statics)
}

pub(super) fn empty_profile(id: &str) -> Profile {
    aofr_profile(id, 4, 4, 1, 1, vec![], &[], 0, vec![])
}

/// Two-unit `aofr` shooting duel (`a` at x=0, `b` at x = `gap_in` + 1" so base-edge gap == `gap_in`).
pub(super) fn aofr_duel(att: Profile, def: Profile, gap_in: f64) -> (State, Vec<UnitStatic>) {
    let att_n = att.model_count.max(1) as usize;
    let def_n = def.model_count.max(1) as usize;
    let att_pos: Vec<[f64; 2]> = (0..att_n).map(|k| [0.0, k as f64]).collect();
    let def_x = gap_in + 2.0 * R_IN;
    let def_pos: Vec<[f64; 2]> = (0..def_n).map(|k| [def_x, k as f64]).collect();
    board(
        [att, empty_profile("ah"), def, empty_profile("bh")],
        [att_pos, vec![], def_pos, vec![]],
        false,
        false,
    )
}

pub(super) fn seams_now() -> Seams {
    Seams {
        rules_epoch: NOW,
        sighting: true,
        shelf_sight: true,
        moved_shoot: true,
        tray_exact: true,
        hero_attach: true,
        ..Seams::default()
    }
}

pub(super) fn shoot_on_board(
    statics: &[UnitStatic],
    st: &State,
    kind: i64,
    terrain: &Terrain,
    seams: Seams,
    mut tray: Tray,
) -> (State, ShootResult) {
    tray.indirect_held = crate::unit::indirect_hold(kind, seams.rules_epoch);
    let dest = if kind == ADVANCE { Some([0.0, 0.0, 0.5 * IN2M]) } else { None };
    let action = Action {
        kind,
        unit: "a".into(),
        dest,
        shoot: Some("b".into()),
        charge: None,
        patient: false,
        split: None,
        traced: None,
        teleport: None,
    };
    let mut rng = crate::rng::GodotRng::new(0);
    resolve_stochastic_tray_on_board(statics, st, &action, terrain, seams, &mut rng, &mut tray).unwrap()
}

pub(super) fn sandbox_terrain(boxes: &[([f64; 2], [f64; 2], i32)]) -> Terrain {
    Terrain::build(&PlainTerrain {
        sandbox: boxes
            .iter()
            .map(|&(c, he, kind)| Obb {
                c: [c[0] * IN2M, c[1] * IN2M],
                he: [he[0] * IN2M, he[1] * IN2M],
                yaw: 0.0,
                kind,
                slabs: Vec::new(),
            })
            .collect(),
        ..Default::default()
    })
}
