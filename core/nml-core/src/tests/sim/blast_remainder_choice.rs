//! The odd hits of a Blast go to the units their owner names, whatever attack they come from: a spell, both halves of a melee
//! and every Blast weapon of a volley (GF / AoF 3.6.1 Firefight and Skirmish, Blast). Only the seats are set, no question is
//! probed. The hits that reach a neighbour are hits already, so its Versatile Defense is the Defense bonus.
use super::blast_spill_owner_choice::{shoot_intent, spill_board, step_seams};
use super::*;
use crate::activation::{step_activation, ActStep, CastInput, Input};
use crate::acts::EPOCH_199_MARK_GRANTS as NEW;
use crate::rules::Spell;
use crate::terrain::Terrain;

const ME: u32 = 1;
const FOE: u32 = 2;

fn blast(name: &str, range: i64) -> ShootProfile {
    ShootProfile { name: name.into(), attacks: 1, count: 1, range, blast: 3, ..Default::default() }
}

fn choice(id: &str, option: &str) -> Input {
    Input::Choice { id: id.into(), option: option.into() }
}

/// Every die the core asks for: hits hit, saves fail, morale passes.
fn drive(seats: u32, epoch: u32, board: &(State, Vec<UnitStatic>), start: &[Input], picks: &[Input]) -> ActStep {
    drive_saves(seats, epoch, board, start, picks, 1)
}

/// `drive` with `save` on every Defense die.
fn drive_saves(seats: u32, epoch: u32, (st, statics): &(State, Vec<UnitStatic>), start: &[Input], picks: &[Input], save: u8) -> ActStep {
    let mut t = [start, picks].concat();
    let seams = Seams { human_seats: seats, ..step_seams(epoch) };
    let mut statics = statics.clone();
    statics.iter_mut().for_each(|u| u.ctx.rules_epoch = epoch);
    for _ in 0..40 {
        match step_activation(&statics, st, "a", &Terrain::default(), seams, &t, true) {
            ActStep::NeedRoll { faces, kind, .. } => t.push(Input::Faces(vec![if kind.contains("defense") { save } else { 6 }; faces])),
            other => return other,
        }
    }
    panic!("no end: {t:?}")
}

/// The open question as `(id, owner, options)`, `None` when the step ran to its end.
fn asked(step: &ActStep) -> Option<(String, String, Vec<String>)> {
    match step {
        ActStep::NeedChoice { id, owner, options, .. } => Some((id.clone(), owner.clone(), options.clone())),
        ActStep::Done { .. } => None,
        other => panic!("{other:?}"),
    }
}

fn alive(step: &ActStep) -> Vec<i64> {
    let ActStep::Done { state, .. } = step else { panic!("not done: {step:?}") };
    state.alive.clone()
}

/// One spell hit with Blast(3) on `b` (3 models), `bh` (4 models) in reach.
fn spell_board() -> ((State, Vec<UnitStatic>), Vec<Input>) {
    let (mut st, mut statics) = spill_board(vec![], vec![], &[1, 1, 1, 1], false);
    st.casts = vec![2, 0, 0, 0];
    (statics[0].is_caster, statics[0].casts_per_round) = (true, 2);
    statics[0].spells = vec![Spell {
        name: "Storm".into(), status: "modeled".into(), range_in: 18.0, target_count: 1, threshold: 1,
        effect_kind: "damage".into(), effect_hits: 1, weapon_rules: vec!["Blast(3)".into()], ..Default::default()
    }];
    let hold = Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None };
    let cast = Input::Cast(CastInput { seq: 0, caster: "a".into(), spell: "Storm".into(), targets: vec!["b".into()], base: 4, threshold: 1, ..Default::default() });
    ((st, statics), vec![Input::Begin, hold, cast])
}

/// `a` (3 models, `ah` with 3 models beside it) charges `b` (3 models, `bh` with 4 beside it).
fn melee_board(mine: Vec<ShootProfile>, theirs: Vec<ShootProfile>) -> ((State, Vec<UnitStatic>), Vec<Input>) {
    let (mut st, mut statics) = spill_board(vec![], mine, &[1, 1, 1, 1], false);
    let row = |x: f64, n: usize| (0..n).map(|k| [x * IN2M, 0.0, k as f64 * 1.2 * IN2M]).collect::<Vec<_>>();
    statics[2].melee = theirs;
    let mut profiles = st.profiles.list.clone();
    for i in [0, 1] {
        (st.alive[i], st.wounds[i], st.kits[i]) = (3, vec![1; 3], Rc::new(vec![st.kits[2][0].clone(); 3]));
        Rc::make_mut(&mut st.radii)[i] = vec![0.5 * IN2M; 3];
        (profiles[i].model_count, profiles[i].wounds_max) = (3, vec![1; 3]);
        (statics[i].model_count, statics[i].wounds_max, statics[i].ctx.models, statics[i].ctx.tough) = (3, vec![1; 3], 3, 1);
    }
    st.profiles = Rc::new(Profiles { list: profiles, index: HashMap::new() });
    st.bands[0].charge = Some(12.0);
    st.positions = vec![row(0.0, 3), row(0.0, 3), row(4.0, 3), row(6.0, 4)];
    let charge = Input::Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: false, no_defender_step: false, teleport: None };
    let start = vec![Input::Begin, Input::Placed { at: row(3.0, 3), trails: vec![], pose: None, free: false }, charge];
    st.positions[1] = row(1.0, 3);
    ((st, statics), start)
}

/// The question comes to the owner of the unit that was hit, the answer places the odd hit, "auto" leaves it on the target. No
/// question for the computer's unit and none below 199.
fn owner_places(what: &str, board: &((State, Vec<UnitStatic>), Vec<Input>), seat: u32, id: &str, (target, near): (usize, usize)) {
    let run = |seats, epoch, picks: &[Input]| drive(seats, epoch, &board.0, &board.1, picks);
    let keys = &board.0 .0.roster.keys;
    let open = run(seat, NEW, &[]);
    let options = vec![keys[target].clone(), keys[near].clone()];
    assert_eq!(asked(&open), Some((id.to_string(), keys[target].clone(), options)), "{what}");
    let before = &board.0 .0.alive;
    let lost = |step: &ActStep| [target, near].map(|u| before[u] - alive(step)[u]);
    for (option, want) in [(keys[target].as_str(), [2, 1]), (keys[near].as_str(), [1, 2]), ("auto", [2, 1])] {
        assert_eq!(lost(&run(seat, NEW, &[choice(id, option)])), want, "{what}: {option}");
    }
    for (seats, epoch) in [(0, NEW), (ME + FOE - seat, NEW), (seat, NEW - 1)] {
        assert_eq!(lost(&run(seats, epoch, &[])), [2, 1], "{what}: seats {seats}, epoch {epoch}");
    }
    for (seats, epoch) in [(seat, NEW - 1), (0, NEW - 1), (ME + FOE - seat, NEW), (0, NEW)] {
        for option in ["", keys[near].as_str()] {
            let replay = seats == 0 && epoch == NEW && !option.is_empty();
            let want = if replay { [1, 2] } else { [2, 1] };
            assert_eq!(lost(&run(seats, epoch, &[choice(id, option)])), want, "{what}: seats {seats}, epoch {epoch}, {option:?}");
        }
    }
}

#[test]
fn the_owner_places_the_odd_hit_of_a_spell() {
    owner_places("spell", &spell_board(), FOE, "blast_split:a:b:cast:0", (2, 3));
}

#[test]
fn the_owner_places_the_odd_hit_of_a_strike_back() {
    owner_places("strike back", &melee_board(vec![], vec![blast("Hammer", 0)]), ME, "blast_split:b:a:melee", (0, 1));
}

#[test]
fn the_owner_places_the_odd_hit_of_a_charge() {
    owner_places("charge", &melee_board(vec![blast("Hammer", 0)], vec![]), FOE, "blast_split:a:b:melee", (2, 3));
}

/// Each Blast weapon that leaves an odd hit is a question of its own. A table probes the first one of a shot and drops that probe
/// when the owner leaves the pick to the core; the second weapon asks all the same.
#[test]
fn every_blast_weapon_asks_for_its_own_odd_hit() {
    let shot = vec![Input::Begin, shoot_intent("b", None)];
    let guns = spill_board(vec![blast("Mortar A", 24), blast("Mortar B", 24)], vec![], &[1, 1, 1, 1], false);
    assert_eq!(asked(&drive(FOE, NEW, &guns, &shot, &[])).map(|q| q.0).as_deref(), Some("blast_split:a:b:1"));
    let volley = (guns, [shot, vec![choice("blast_split:a:b", "")]].concat());
    let melee = melee_board(vec![blast("Hammer", 0), blast("Maul", 0)], vec![]);
    for (what, board, id) in [("volley", volley, "blast_split:a:b"), ("melee", melee, "blast_split:a:b:melee")] {
        let run = |picks: &[Input]| drive(FOE, NEW, &board.0, &board.1, picks);
        let next = format!("{id}:1");
        assert_eq!(asked(&run(&[])).map(|q| q.0).as_deref(), Some(id), "{what}");
        assert_eq!(asked(&run(&[choice(id, "bh")])).map(|q| q.0), Some(next.clone()), "{what}");
        let end = run(&[choice(id, "bh"), choice(&next, "bh")]);
        assert_eq!(alive(&end)[2..], [1, 0], "{what}: 1 + 1 on the target, 2 + 2 beside it");
    }
}

#[test]
fn only_the_first_shooting_remainder_accepts_an_old_probe_or_answer() {
    let shot = [Input::Begin, shoot_intent("b", None)];
    let guns = spill_board(vec![blast("Mortar A", 24), blast("Mortar B", 24)], vec![], &[1, 1, 1, 1], false);
    let first = "blast_split:a:b";
    let next = "blast_split:a:b:1";
    for (seats, epoch) in [(FOE, NEW - 1), (0, NEW - 1), (ME, NEW), (0, NEW)] {
        let run = |picks: &[Input]| drive(seats, epoch, &guns, &shot, picks);
        assert_eq!(asked(&run(&[choice(first, "")])).map(|q| q.0).as_deref(), Some(first));
        for option in ["", "bh"] {
            let end = run(&[choice(first, "bh"), choice(next, option)]);
            let replay = seats == 0 && epoch == NEW && !option.is_empty();
            assert_eq!(alive(&end)[2..], if replay { [1, 0] } else { [0, 1] }, "seats {seats}, epoch {epoch}, {option:?}");
        }
    }
}

/// A poor shot against good armour: the penalty to hit is the better pick for the target, but the hits that spill have hit.
#[test]
fn a_neighbours_versatile_defense_helps_against_hits_that_have_hit() {
    let guard = |statics: &mut Vec<UnitStatic>, i: usize| {
        (statics[i].ctx.guarded, statics[i].ctx.guarded_name, statics[i].ctx.defense) = (true, "Versatile Defense", 4);
    };
    for seats in [0, FOE] {
        let mut board = spill_board(vec![blast("Mortar", 24)], vec![], &[1, 1, 1, 1], false);
        (board.1[0].quality, board.1[0].ctx.quality) = (5, 5);
        guard(&mut board.1, 3);
        let step = drive_saves(seats, NEW, &board, &[Input::Begin, shoot_intent("b", None)], &[choice("blast_split:a:b", "bh")], 3);
        let ActStep::Done { lines, state, .. } = &step else { panic!("{step:?}") };
        let said: Vec<_> = lines.iter().filter(|l| l.text.contains("Versatile Defense")).map(|l| l.text.as_str()).collect();
        assert_eq!(said.len(), 1, "{said:?}");
        assert!(said[0].contains("+1 Defense"), "seats {seats}: {said:?}");
        assert_eq!(state.alive[3], 4, "seats {seats}: a 3 saves at 4+ with the bonus");
    }
}

/// Split fire: the Mortar spills onto the neighbour, then the Rifle shoots at it. The pick its owner made is for the Rifle.
#[test]
fn a_spill_leaves_the_pick_for_the_neighbours_own_shot() {
    let rifle = ShootProfile { name: "Rifle".into(), attacks: 1, count: 1, range: 24, ..Default::default() };
    let mut board = spill_board(vec![blast("Mortar", 24), rifle], vec![], &[1, 1, 1, 1], false);
    (board.1[3].ctx.guarded, board.1[3].ctx.guarded_name) = (true, "Versatile Defense");
    let group = |weapon: &str, target: &str| crate::io::SplitShot { member: "Gunners".into(), weapon: weapon.into(), target: target.into() };
    let start = [Input::Begin, shoot_intent("b", Some(vec![group("Mortar", "b"), group("Rifle", "bh")]))];
    let ActStep::Done { lines, .. } = drive(FOE, NEW, &board, &start, &[choice("versatile_defense:bh", "hit")]) else { panic!("not done") };
    let said: Vec<_> = lines.iter().filter(|l| l.text.contains("Versatile Defense)")).map(|l| l.text.rsplit(": ").next().unwrap()).collect();
    assert_eq!(said, ["+1 Defense", "enemy gets -1 to hit"]);
}
