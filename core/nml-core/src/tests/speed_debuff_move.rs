use super::*;
use crate::model_allowance::model_allowance;
use crate::mods::SpeedDebuff;

fn marked() -> (State, Vec<UnitStatic>, Seams) {
    let (mut st, statics) = squad_line();
    st.command_epoch = 247;
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.mark_speed_debuff(0, SpeedDebuff(0, 1));
    (st, statics, Seams { rules_epoch: 247, ..seams() })
}

#[test]
fn the_shorter_advance_belongs_to_one_base_even_when_its_neighbour_walks_further() {
    let (mut st, statics, s) = marked();
    st.positions[0].push([0., 0., 1.5 * INCHES_TO_METERS]);
    st.wounds[0].push(1);
    st.alive[0] = 2;
    Rc::make_mut(&mut st.radii)[0] = vec![0.64 * INCHES_TO_METERS; 2];
    let terrain = Terrain::default();
    let band = |i, s| model_allowance(&statics, &st, 0, i, s, &terrain);
    let rings = |n| crate::activation::mover_preview(&statics, &st, (0, n), 1., s, &terrain);
    assert_eq!(rings(1), Some([5., 9., 9.]));
    assert_eq!(rings(2), Some([7., 13., 13.]));
    assert_eq!(band(1, s).advance, 6.);
    assert_eq!(band(0, Seams { rules_epoch: 246, ..s }).advance, 6.);
    let walk = |x: f64, z: f64| {
        let placed = vec![east(x)[0], [5.5 * INCHES_TO_METERS, 0., z * INCHES_TO_METERS]];
        check_move(&statics, &st, 0, s, &terrain, &Drop { mode: ADVANCE, placed, ..Default::default() }, true)
    };
    let coherent = |x| crate::mv::gate::coherent_placement(&[[x, 0.], [5.5, 1.5]], &[0.64; 2], Default::default());
    assert!(coherent(4.));
    assert!(!coherent(0.));
    assert_eq!(walk(4., 1.5), OK);
    assert!(matches!(walk(4.5, 1.5), Check::Refused { reason } if reason.contains("4.0")));
    assert_eq!(band(0, s).advance, 4.);
    assert_eq!(st.speed_debuff[0], [SpeedDebuff(0, 1)]);
}

#[test]
fn the_rush_penalty_precedes_difficult_terrain_and_charge_counts_the_entire_trail() {
    let (st, statics, s) = marked();
    let terrain = Terrain::default();
    let forest = forest_bar_board();
    let walk = |mode, d, bend, board: &Terrain| {
        let trails = vec![trail(&[[0., 0.], [0., bend], [d, bend], [d, 0.]])];
        check_move(&statics, &st, 0, s, board, &Drop { mode, placed: east(d), trails, ..Default::default() }, true)
    };
    assert_eq!(walk(RUSH, 6., 0., &forest), OK);
    assert!(matches!(walk(RUSH, 6.5, 0., &forest), Check::Refused { .. }));
    assert_eq!(walk(RUSH, 8., 0., &terrain), OK);
    assert!(matches!(walk(RUSH, 8.5, 0., &terrain), Check::Refused { .. }));
    assert_eq!(walk(CHARGE, 6., 1., &terrain), OK);
    assert!(matches!(walk(CHARGE, 6., 1.5, &terrain), Check::Refused { .. }));
}

#[test]
fn floor_at_zero() {
    let (mut st, statics, s) = marked();
    st.bands[0].advance = 1.;
    st.bands[0].rush = 2.;
    let band = model_allowance(&statics, &st, 0, 0, s, &Terrain::default());
    assert_eq!((band.advance, band.rush), (0., 0.));
}

#[test]
fn charge_door_includes_the_penalty() {
    let (st, statics, s) = marked();
    assert_eq!(charge_vs(&statics, &st, 0, 2, 12., s.rules_epoch).charge_band, 8.);
}

#[test]
fn advance_spends_at_zero() { zero_inches(ADVANCE); }
#[test]
fn rush_spends_at_zero() { zero_inches(RUSH); }
#[test]
fn charge_spends_at_zero() { zero_inches(CHARGE); }
#[test]
fn hold_keeps_the_mark() { zero_inches(HOLD); }

fn zero_inches(kind: i64) {
    let (mut st, statics, s) = marked();
    st.positions[2] = east(2.);
    let step = |t: &[Input]| step_activation(&statics, &st, "a", &Terrain::default(), s, t, true);
    let mut action = intent(kind, None);
    if kind == CHARGE {
        let Input::Intent { charge, .. } = &mut action else { unreachable!() };
        *charge = Some("b".into());
    }
    let ActStep::Cancelled { lines } = step(&[Begin, placed(east(0.)), action.clone(), Cancel]) else { panic!("cancel") };
    assert!(lines.iter().all(|l| l.rule != "speed_debuff"));
    let advance = |state| model_allowance(&statics, state, 0, 0, s, &Terrain::default()).advance;
    assert_eq!(advance(&st), 4.);
    let answer = step(&[Begin, placed(east(0.)), action]);
    let ActStep::Done { state, lines, .. } = answer else { panic!("{answer:?}") };
    assert_eq!(state.speed_debuff[0].is_empty(), kind != HOLD, "{kind}");
    assert_eq!(lines.iter().filter(|l| l.rule == "speed_debuff").count(), usize::from(kind != HOLD));
    assert_eq!(advance(&state), if kind == HOLD { 4. } else { 6. });
}

#[test]
fn the_hero_keeps_his_own_limit_until_the_whole_block_moves_together() {
    let (mut st, statics) = squad_line();
    st.command_epoch = 249;
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.mark_speed_debuff(1, SpeedDebuff(0, 1));
    let s = Seams { hero_attach: true, rules_epoch: 249, ..seams() };
    let terrain = Terrain::default();
    let band = |st, u| model_allowance(&statics, st, u, 0, s, &terrain).advance;
    Rc::get_mut(&mut st.profiles).unwrap().list[0].game_system = "aof".into();
    assert_eq!((band(&st, 0), band(&st, 1)), (6., 4.));
    let walk = |x, y| check_move(&statics, &st, 0, s, &terrain, &Drop {
        mode: ADVANCE, placed: vec![east(x)[0], east(2. + y)[0]], ..Default::default()
    }, true);
    assert_eq!(walk(5., 4.), OK);
    assert!(matches!(walk(4., 4.5), Check::Refused { .. }));
    let profile = &mut Rc::get_mut(&mut st.profiles).unwrap().list[0];
    profile.game_system = "aofr".into();
    (profile.base_w_mm, profile.base_d_mm) = (25., 25.);
    st.regiment = vec![None; 4];
    st.regiment[0] = Some(crate::state::RegimentPose { facing_rad: 0., anchor: [0.; 3], frontage: 1, start_models: 1 });
    assert_eq!(charge_most(&statics, &st, 0, 0., s, &terrain), 8.);
    let foe = (0..st.units()).find(|&u| st.player[u] != st.player[0]).expect("an enemy");
    assert_eq!(block_charge_bands(&statics, &st, 0, foe, 0., s, &terrain).cut, [8.; 2]);
}

#[test]
fn leaving_a_transport_spends_the_advance_without_shortening_the_exit() {
    let (mut st, statics, s) = marked();
    // Disembarkation has placed the model. The exit is its Advance even if it now stands still.
    st.positions[0] = east(5.5);
    let terrain = Terrain::default();
    let advance = |state| model_allowance(&statics, state, 0, 0, s, &terrain).advance;
    assert_eq!(advance(&st), 4.);
    let t = [Begin, Input::Exited, placed(east(5.5)), intent(ADVANCE, None)];
    let step = |s| step_activation(&statics, &st, "a", &terrain, s, &t, true);
    let old = step(Seams { rules_epoch: 246, ..s });
    let ActStep::Done { state, lines, .. } = old else { panic!("{old:?}") };
    assert_eq!(state.speed_debuff[0], st.speed_debuff[0]);
    assert!(lines.iter().all(|l| l.rule != "speed_debuff"));
    let answer = step(s);
    let ActStep::Done { state, lines, .. } = answer else { panic!("{answer:?}") };
    assert_eq!(lines.iter().filter(|l| l.rule == "speed_debuff").count(), 1);
    assert!(state.speed_debuff[0].is_empty());
    assert_eq!(state.positions[0], st.positions[0]);
    assert_eq!(advance(&state), 6.);
}

#[test]
fn cancelling_the_exit_keeps_the_mark() {
    let (st, statics, s) = marked();
    let t = [Begin, Input::Exited, intent(ADVANCE, None), Cancel];
    let ActStep::Cancelled { lines } = step_activation(&statics, &st, "a", &Terrain::default(), s, &t, true) else { panic!("cancel") };
    assert!(lines.iter().all(|l| l.rule != "speed_debuff"));
    assert_eq!(st.speed_debuff[0], [SpeedDebuff(0, 1)]);
}

#[test]
fn the_table_gets_a_delta_even_when_only_a_mark_changes() {
    let (after, _, _) = marked();
    let mut before = after.clone();
    before.speed_debuff.clear();
    assert_eq!(delta_of(&before, &after)[0].speed_debuff, Some(vec![SpeedDebuff(0, 1)]));
    assert_eq!(delta_of(&after, &before)[0].speed_debuff, Some(vec![]));
    assert!(delta_of(&after, &after).is_empty());
}
