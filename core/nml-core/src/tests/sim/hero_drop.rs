//! A joined Hero moves with his unit (GF / AoF Core Rules v3.6.1 p. 2, Hero): a player's drop measures him like every model of
//! the unit, and a Hero drawn alone is a move of the unit.
use super::*;
use crate::acts::{EPOCH_198_GRANT_SCOPE, EPOCH_199_MARK_GRANTS};
use crate::activation::{check_landed_move, check_move, drop_difficult, step_activation, ActStep, Check, Drop, Input};
use crate::terrain::{CellParams, PlainTerrain, Terrain, FOREST};

/// The two-model unit "a" of `system` with its joined Hero "ah", all on x = 0; the enemy stands far off.
fn joined(system: &str) -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = buff_line();
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.round = 1;
    st.positions[1] = vec![[0.0, 0.0, 2.0 * IN2M]];
    st.positions[2].iter_mut().for_each(|p| p[2] = 30.0 * IN2M);
    let mut list = st.profiles.list.clone();
    list.iter_mut().for_each(|p| p.game_system = system.into());
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    (st, statics)
}

fn seams(epoch: u32) -> Seams {
    Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, cast_fold: true, cast: true, ..Seams::default() }
}

/// The placement of the unit's two models and its Hero, moved `unit` and `hero` inches along x.
fn placed(st: &State, unit: f64, hero: f64) -> Vec<[f64; 3]> {
    [(0, unit), (1, hero)].iter().flat_map(|&(u, dx)| st.positions[u].iter().map(move |p| [p[0] + dx * IN2M, p[1], p[2]])).collect()
}

fn drawn(mode: i64, at: Vec<[f64; 3]>) -> Drop {
    Drop { mode, placed: at, ..Default::default() }
}

/// Difficult forest at x 3..6", across the unit's and the Hero's way.
fn forest() -> Terrain {
    let cells = vec![[16.0, 14.0, FOREST as f64], [16.0, 15.0, FOREST as f64]];
    let cell_params = CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M };
    Terrain::build(&PlainTerrain { cells, cell_params, ..Default::default() })
}

fn refused(system: &str, epoch: u32, mode: i64, unit: f64, hero: f64, terrain: &Terrain) -> bool {
    let (st, statics) = joined(system);
    let drop = drawn(mode, placed(&st, unit, hero));
    matches!(check_move(&statics, &st, 0, seams(epoch), terrain, &drop, true), Check::Refused { .. })
}

#[test]
fn a_players_drop_measures_the_joined_hero_like_every_model() {
    let open = Terrain::default();
    for system in ["gf", "aof"] {
        assert!(refused(system, EPOCH_199_MARK_GRANTS, ADVANCE, 0.0, 9.0, &open), "{system}: the Hero alone ran 9 inches on an Advance");
        assert!(!refused(system, EPOCH_199_MARK_GRANTS, ADVANCE, 0.0, 6.0, &open), "{system}: 6 inches is his unit's Advance");
        assert!(!refused(system, EPOCH_199_MARK_GRANTS, RUSH, 0.0, 9.0, &open), "{system}: a Rush holds him");
    }
    assert!(!refused("gf", EPOCH_198_GRANT_SCOPE, ADVANCE, 0.0, 9.0, &open), "below 199 the drop answers as before");
    assert!(!refused("gff", EPOCH_199_MARK_GRANTS, ADVANCE, 0.0, 9.0, &open), "the other games keep their answer");
}

#[test]
fn the_forest_caps_the_joined_hero_and_shows_in_the_drag_band() {
    let (st, statics) = joined("gf");
    let drop = drawn(RUSH, placed(&st, 0.0, 9.0));
    assert!(matches!(check_move(&statics, &st, 0, seams(EPOCH_199_MARK_GRANTS), &forest(), &drop, true), Check::Refused { .. }), "9 inches through a forest");
    assert!(drop_difficult(&st, 0, &forest(), &drop, seams(EPOCH_199_MARK_GRANTS)), "the band is cut where the check refuses");
}

#[test]
fn a_hero_drawn_alone_is_a_move_and_nobody_moving_is_a_hold() {
    let shot = |unit: f64, hero: f64| {
        let (st, statics) = joined("gf");
        let t = [Input::Begin, Input::Placed { at: placed(&st, unit, hero), trails: vec![], pose: None, free: false },
            Input::Intent { kind: RUSH, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
        match step_activation(&statics, &st, "a", &Terrain::default(), seams(EPOCH_199_MARK_GRANTS), &t, true) {
            ActStep::Refused { reason, .. } => reason.contains("rushed this activation"),
            _ => false,
        }
    };
    assert!(shot(0.0, 9.0), "the Hero rushed: his unit has rushed");
    assert!(!shot(0.0, 0.0), "nobody moved: a Hold, the unit may shoot");
}

/// A CHARGE drop with Versatile Reach (+2" when the unit's gap is between 12" and 14"): the unit's nearest model `unit_gap`
/// inches from the one enemy model, its Hero `hero_gap`; the unit's first model and the Hero walk `unit` and `hero` inches
/// at it. Whether the drop check and the step's check refuse it.
fn charge(unit_gap: f64, hero_gap: f64, unit: f64, hero: f64) -> (bool, bool) {
    let (mut st, mut statics) = joined("gf");
    statics[0].versatile_reach_charge_in = Some(2.0);
    let r = 0.016;
    st.positions[0] = vec![[0.0; 3], [2.0 * IN2M, 0.0, 0.0]];
    st.positions[1] = vec![[0.0, 0.0, (unit_gap - hero_gap) * IN2M]];
    st.positions[2] = vec![[0.0, 0.0, unit_gap * IN2M + 2.0 * r]];
    st.positions[3].iter_mut().for_each(|p| p[2] = -40.0 * IN2M);
    st.radii = Rc::new(st.positions.iter().map(|p| vec![r; p.len()]).collect());
    let mut at = vec![[0.0, 0.0, unit * IN2M], st.positions[0][1], st.positions[1][0]];
    at[2][2] += hero * IN2M;
    let drop = drawn(CHARGE, at);
    let refused = |c: Check| matches!(c, Check::Refused { .. });
    let (s, t) = (seams(EPOCH_199_MARK_GRANTS), Terrain::default());
    (refused(check_move(&statics, &st, 0, s, &t, &drop, true)), refused(check_landed_move(&statics, &st, 0, s, &t, &drop, true)))
}

/// The charge band is the unit's, as the ruler and the step read it: the Hero's gap changes neither way.
#[test]
fn the_heros_gap_does_not_change_the_charge_band() {
    assert_eq!(charge(13.0, 11.5, 13.0, 11.5), (false, false), "the unit's 13 inches give +2, the Hero's 11.5 take nothing");
}

#[test]
fn a_hero_in_the_versatile_ring_adds_nothing_to_the_charge() {
    assert_eq!(charge(15.0, 13.0, 13.0, 13.0), (true, true), "the unit's 15 inches give nothing, the Hero's 13 add nothing");
}

/// A full placement as sent by the computer. Only the Hero may have moved, by hero_in inches.
fn shot_inputs(st: &State, kind: i64, hero_in: f64) -> Vec<Input> {
    let at = placed(st, 0.0, hero_in);
    vec![Input::Begin, Input::Placed { trails: vec![vec![]; at.len()], at, pose: None, free: false },
        Input::Intent { kind, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }]
}

#[test]
fn the_shot_check_accepts_a_stationary_joined_unit_after_declaring_rush() {
    for system in ["gf", "aof"] {
        let (st, statics) = joined(system);
        // The table includes the Hero in its preview when it has a trail, even on a return to the start.
        let blocked = |epoch, dx| {
            let at = placed(&st, 0.0, dx);
            let z = st.positions[1][0][2];
            let trails = vec![vec![], vec![], vec![[0., z], [IN2M, z], [dx * IN2M, z]]];
            let t = [Input::Begin, Input::Placed { at, trails, pose: None, free: false }];
            crate::activation::rush_shot_refusal_at(&statics, &st, 0, RUSH, &t, Seams { rules_epoch: epoch, ..Default::default() }, &Default::default()).is_some()
        };
        assert!(blocked(EPOCH_198_GRANT_SCOPE, 0.0), "{system}: old replay");
        assert!(blocked(EPOCH_199_MARK_GRANTS, 1.0), "{system}: only the Hero moved");
        assert!(!blocked(EPOCH_199_MARK_GRANTS, 0.0), "{system}: the whole unit held");
    }
}

fn one_shot(system: &str, epoch: u32, kind: i64, hero_in: f64, quick_shot: bool, face: u8) -> ActStep {
    let (mut st, mut statics) = joined(system);
    st.positions[2].iter_mut().for_each(|p| p[2] = 0.0);
    statics[0].quick_shot_active = quick_shot;
    // Keep the Ranged Slayer Hold gate fixed across the two epochs to isolate the action.
    statics[0].shoot[0].cond_ap.push(crate::unit::CondAp {
        name: "Ranged Slayer".into(), ap_bonus: 2, condition: "vs_tough_ge".into(), threshold: 3, gate: "hold_shot".into(), ..Default::default()
    });
    statics[2].ctx.tough = 3;
    let mut t = shot_inputs(&st, kind, hero_in);
    t.push(Input::Faces(vec![face]));
    step_activation(&statics, &st, "a", &Terrain::default(), Seams { moved_shoot: true, ..seams(epoch) }, &t, true)
}

#[test]
fn a_stationary_rush_fires_without_using_quick_shot() {
    for system in ["gf", "aof"] {
        let uses_quick_shot = |epoch, quick_shot| {
            let ActStep::Done { lines, volley_fired: true, .. } = one_shot(system, epoch, RUSH, 0.0, quick_shot, 1)
                else { panic!("{system}: expected one shot") };
            lines.iter().any(|l| l.text.contains("Quick Shot"))
        };
        assert!(uses_quick_shot(EPOCH_198_GRANT_SCOPE, true), "{system}: used Quick Shot in the replay");
        assert!(!uses_quick_shot(EPOCH_199_MARK_GRANTS, true), "{system}: Hold does not use Quick Shot");
        assert!(!uses_quick_shot(EPOCH_199_MARK_GRANTS, false), "{system}: even an ordinary rifle fires");
    }
}

#[test]
fn a_stationary_advance_gets_ranged_slayer_only_if_the_hero_also_stood_still() {
    for system in ["gf", "aof"] {
        let save = |epoch, hero_in| {
            let ActStep::NeedRoll { kind: "defense", target, .. } = one_shot(system, epoch, ADVANCE, hero_in, false, 6)
                else { panic!("{system}: expected the save") };
            target
        };
        assert_eq!(save(EPOCH_198_GRANT_SCOPE, 0.0), 4, "{system}: old replay");
        assert_eq!(save(EPOCH_199_MARK_GRANTS, 1.0), 4, "{system}: the Hero moved");
        assert_eq!(save(EPOCH_199_MARK_GRANTS, 0.0), 6, "{system}: Hold grants AP(+2)");
    }
}

/// AoF: Regiments (`PENDING_EPOCH_AOFR_JOINED_AURA`): a joined Hero moves with his unit from the new epoch; below it the
/// old answer stays.
#[test]
fn a_regiments_joined_hero_moves_with_his_unit_from_the_new_epoch() {
    let open = Terrain::default();
    let new = crate::acts::PENDING_EPOCH_AOFR_JOINED_AURA;
    assert!(refused("aofr", new, ADVANCE, 0.0, 9.0, &open), "the Hero alone ran 9 inches on an Advance");
    assert!(!refused("aofr", new, ADVANCE, 0.0, 6.0, &open), "6 inches is his unit's Advance");
    assert!(!refused("aofr", new - 1, ADVANCE, 0.0, 9.0, &open), "below the gate the drop answers as before");
}
