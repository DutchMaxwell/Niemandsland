//! The steps of a unit's own activation are moves (GF / AoF army books v3.6.1: Hit & Run, Guerrilla, Harassing, Dash; Guarded, Screened,
//! Ranged Shrouding ask for a unit that has not moved during its activation). A lead ruling had read them as no moves
//! (`edition361_act_moved`); older games keep that reading.
use super::joined_allowance::{joined, seams};
use super::joined_step_after::unit;
use super::*;
use crate::acts::PENDING_EPOCH_STEPS_ARE_MOVES as NEW;

/// Squad and Hero: [has moved this round, has moved in his own activation].
fn marks(st: &State) -> [[bool; 2]; 2] { [0, 1].map(|u| [st.moved_round[u] == st.round, st.act_moved_round[u] == st.round]) }

/// The computer holds and fires at the unit 12" away, every die a 1.
fn volley((st, statics): &(State, Vec<UnitStatic>), epoch: u32) -> State {
    resolve_stochastic_tray_on_board(statics, st, &buff_action(Some("b")), &super::lent_moves::open_ground(), seams(epoch),
        &mut crate::rng::GodotRng::new(0), &mut Tray::supplied_with(vec![], true)).unwrap().0
}

/// Squad and Hero with this Dash each, and a marker to go to.
fn dashers(epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = joined("gf", "custodian_brothers", &["Dash"], &["Dash"], epoch);
    let mut list = st.profiles.list.clone();
    list.iter_mut().for_each(|p| p.faction_folder = "custodian_brothers".into());
    let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    reg.set_rules_epoch(epoch);
    for u in [0, 1] { statics[u].dash_place = crate::unit::dash_place_pick(&mut reg, &list[u], epoch); }
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    st.objectives = vec![crate::state::Objective { pos: [10.0 * IN2M, 0.0, 0.0], owner: 0 }];
    st.positions[2] = [0.0, 2.1, 4.2].map(|z| [12.0 * IN2M, 0.0, z * IN2M]).to_vec();
    (st, statics)
}

#[test]
fn a_step_after_its_own_shot_is_a_move_of_the_activation() {
    let run = |rules: &[&str], epoch| { let game = unit([rules, rules], [true, true], epoch); (volley(&game, epoch).positions[0] != game.0.positions[0], marks(&volley(&game, epoch))) };
    assert_eq!(run(&["Harassing"], NEW), (true, [[true, true]; 2]));
    assert_eq!(run(&["Harassing"], NEW - 1), (true, [[true, false]; 2]), "older games");
    assert_eq!(run(&[], NEW), (false, [[false, false]; 2]), "who holds and fires has not moved");
}

/// Only who steps has moved: the others of the unit stand.
#[test]
fn a_step_of_the_bearers_alone_is_their_own_move() {
    let run: &[&str] = &["Harassing"];
    for (rules, who) in [([run, &[]], 0), ([&[], run], 1)] {
        let went = |epoch| marks(&volley(&unit(rules, [true, true], epoch), epoch));
        let mut want = [[false, false]; 2];
        want[who] = [true, true];
        assert_eq!(went(NEW), want, "{rules:?}");
        want[who] = [true, false];
        assert_eq!(went(NEW - 1), want, "{rules:?}, older games");
    }
}

/// The step of a unit that was charged is made in the enemy's activation.
#[test]
fn a_step_out_of_the_enemys_charge_is_none() {
    let (mut st, statics) = har_line();
    let far = Seams { rules_epoch: NEW, ..Seams::default() };
    assert!(tray_hit_and_run(&statics, &mut st, 0, far, Cover::Recorded(None), false).is_some(), "fixture: it steps");
    assert_eq!(marks(&st)[0], [true, false]);
}

#[test]
fn a_dash_is_a_move_of_the_activation_for_all_who_go() {
    let run = |epoch| { let game = dashers(epoch); let end = volley(&game, epoch); ([0, 1].map(|u| end.positions[u] != game.0.positions[u]), marks(&end)) };
    assert_eq!(run(NEW), ([true, true], [[true, true]; 2]));
    assert_eq!(run(NEW - 1), ([true, true], [[true, false], [false, false]]), "older games");
}

/// The table writes what the core's two doors say, and nothing where nobody went. The step door answers for a unit without a Hero: the
/// members of a joined one step with the shot itself.
#[test]
fn the_doors_name_the_marks() {
    let ground = super::lent_moves::open_ground();
    let both = |mark| [(0, mark, 1), (1, mark, 1)];
    let own = |mark| (0, mark, 1);
    for epoch in [NEW, NEW - 1] {
        let (mut st, statics) = unit([&["Harassing"], &["Harassing"]], [true, true], epoch);
        (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
        let step = |st: &State| hit_and_run_step(&statics, st, 0, seams(epoch), Cover::Board(&ground), true, true).unwrap().marks;
        assert_eq!(step(&st), if epoch == NEW { vec![own("moved_round"), own("act_moved_round")] } else { vec![own("moved_round")] });
        st.moved_round[0] = 1;
        assert_eq!(step(&st), if epoch == NEW { vec![own("act_moved_round")] } else { vec![] }, "a mark it has is not told again");
        st.hit_and_run_round = vec![1; 4];
        assert_eq!(step(&st), [], "no step, no mark");
        let (st, statics) = dashers(epoch);
        let dash = dash_step(&statics, &st, 0, seams(epoch), Cover::Board(&ground), &mut crate::rng::GodotRng::new(7)).unwrap();
        assert_eq!(dash.marks, if epoch == NEW { [both("moved_round"), both("act_moved_round")].concat() } else { vec![(0, "moved_round", 1)] });
    }
}

/// What follows from it: Ranged Shrouding takes six inches off the enemy's guns until the unit has stepped.
#[test]
fn the_step_ends_the_protection_of_a_unit_that_stands() {
    let reach = |rules: &[&str], epoch| {
        let (st, mut statics) = unit([rules, rules], [true, true], epoch);
        for s in &mut statics[..2] { (s.ctx.ranged_shrouding, s.ctx.ranged_shroud_unmoved, s.ctx.ranged_shroud_penalty_in) = (true, true, 6.0); }
        let end = volley(&(st, statics.clone()), epoch);
        [0, 1].map(|u| sight_def(&statics, &end, u, epoch).ranged_shrouding)
    };
    assert_eq!([reach(&[], NEW), reach(&["Harassing"], NEW - 1), reach(&["Harassing"], NEW)], [[true; 2], [true; 2], [false; 2]]);
}
