use super::{tests::intent, *};
use crate::acts::PENDING_EPOCH_AOFR_SHAKEN_PIVOT as PIVOT;
use crate::sim::tests::volley_landings::volley_line;
use crate::{regiment::block, state::RegimentPose};
use std::rc::Rc;

fn line(system: &str) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = volley_line();
    let profile = &mut Rc::get_mut(&mut st.profiles).unwrap().list[0];
    profile.game_system = system.into();
    (profile.base_w_mm, profile.base_d_mm) = (25.0, 25.0);
    statics[0].name = "Guard".into();
    statics[0].model_count = 2;
    st.shaken[0] = true;
    (st.wounds[0], st.alive[0]) = (vec![1; 2], 2);
    Rc::make_mut(&mut st.radii)[0] = vec![0.0125; 2];
    st.positions[0] = vec![[0.9875, 0.0, 0.5], [1.0125, 0.0, 0.5]];
    st.positions[1] = vec![[1.0, 0.0, 0.475]];
    st.regiment = vec![None; 4];
    st.regiment[0] = Some(RegimentPose { facing_rad: 0.0, anchor: [1.0, 0.0, 0.5125], frontage: 2, start_models: 2 });
    (st, statics)
}

fn seams(rules_epoch: u32) -> Seams {
    Seams { rules_epoch, tray_exact: true, hero_attach: true, ..Default::default() }
}

fn idle(st: &State, statics: &[UnitStatic], epoch: u32, order: Option<&str>) -> ActStep {
    let mut t = vec![Input::Begin, intent(HOLD, None)];
    if let Some(option) = order {
        t.push(Input::Choice { id: "shaken_pivot:a".into(), option: option.into() });
    }
    step_activation(statics, st, "a", &Terrain::default(), seams(epoch), &t, true)
}

#[track_caller]
fn done(step: ActStep) -> (State, Vec<LogLine>) {
    let ActStep::Done { state, lines, landings, volley_fired, .. } = step else {
        panic!("expected idle recovery, got {step:?}")
    };
    assert!(state.activated[0] && !state.shaken[0] && !volley_fired);
    // Only a turn lands, with the pose the block stands in now: the table's tray turns with it.
    let turned = lines.iter().any(|l| l.rule == "shaken" && l.text.contains(" turns "));
    let poses: Vec<_> = landings.iter().filter_map(|l| l.pose).collect();
    assert_eq!(poses, state.regiment[0].filter(|_| turned).into_iter().collect::<Vec<_>>(), "{landings:?}");
    assert!((turned || landings.is_empty()) && landings.iter().all(|l| l.models.is_empty() && l.moved_to == state.positions[l.unit]), "{landings:?}");
    (state, lines)
}

#[track_caller]
fn close(actual: [f64; 3], expected: [f64; 3]) {
    assert!(actual.into_iter().zip(expected).all(|(a, b)| (a - b).abs() < 1e-12), "{actual:?} vs {expected:?}");
}

#[test]
fn the_epoch_opens_one_signed_pivot_about_the_block_centre() {
    let (st, statics) = line("aofr");
    assert_eq!(PIVOT, 214);
    assert!(matches!(idle(&st, &statics, PIVOT - 1, Some("pivot:90")), ActStep::Refused { index: 2, .. }));
    let (old, _) = done(idle(&st, &statics, PIVOT - 1, None));
    assert_eq!((&old.positions, &old.regiment), (&st.positions, &st.regiment));
    for d in [90.0_f64, -90.0, -22.5] {
        let (after, lines) = done(idle(&st, &statics, PIVOT, Some(&format!("pivot:{d}"))));
        let b = block(&after, 0).unwrap();
        close(b.centre, [1.0, 0.0, 0.5]);
        assert!((b.facing_rad - d.to_radians()).abs() < 1e-12);
        let (s, c) = d.to_radians().sin_cos();
        close(after.positions[0][0], [1.0 - c * 0.0125, 0.0, 0.5 + s * 0.0125]);
        close(after.positions[0][1], [1.0 + c * 0.0125, 0.0, 0.5 - s * 0.0125]);
        close(after.positions[1][0], [1.0 - s * 0.025, 0.0, 0.5 - c * 0.025]);
        assert_eq!(after.positions[2..], st.positions[2..]);
        let turns: Vec<_> = lines.into_iter().filter(|l| l.rule == "shaken").map(|l| l.text).collect();
        assert_eq!(turns, [format!("Shaken: Guard turns {d} degrees and stays idle")]);
    }
}

#[test]
fn refuses_an_excessive_or_invalid_turn() {
    let (st, statics) = line("aofr");
    for answer in ["pivot:91", "pivot:-90.01", "pivot:360", "pivot:NaN", "pivot:inf", "pivot:no", "move:10"] {
        let step = idle(&st, &statics, PIVOT, Some(answer));
        assert!(matches!(&step, ActStep::Refused {index: 2, reason} if reason.contains("90")), "{answer} {step:?}");
    }
}

#[test]
fn immobile_does_not_stop_the_turn_on_the_spot() {
    let (mobile, mobile_statics) = line("aofr");
    let by_default = done(idle(&mobile, &mobile_statics, PIVOT, None)).0;
    assert_ne!(by_default.regiment, mobile.regiment, "the computer turns this block");
    for source in ["flag", "printed", "grant"] {
        let (mut st, mut statics) = line("aofr");
        let profile = &mut Rc::get_mut(&mut st.profiles).unwrap().list[0];
        match source {
            "printed" => profile.special_rules.push("Immobile".into()),
            "grant" => profile.item_grants.push("Immobile".into()),
            _ => statics[0].unmovable = true,
        }
        let (ordered, _) = done(idle(&st, &statics, PIVOT, Some("pivot:45")));
        assert_eq!(block(&ordered, 0).unwrap().facing_rad, 45.0_f64.to_radians(), "{source}");
        assert_eq!(done(idle(&st, &statics, PIVOT, None)).0.regiment, by_default.regiment, "{source}");
        let step = idle(&st, &statics, PIVOT, Some("pivot:91"));
        assert!(matches!(&step, ActStep::Refused {index: 2, reason} if reason.contains("90")), "{source} {step:?}");
    }
}

#[test]
fn other_systems_keep_the_same_recovery_and_refusal() {
    for sys in ["gf", "gff", "aof", "aofs"] {
        let (st, statics) = line(sys);
        let run = |epoch, order| idle(&st, &statics, epoch, order);
        assert_eq!(done(run(PIVOT - 1, None)), done(run(PIVOT, None)));
        let refused = |epoch| match run(epoch, Some("pivot:60")) {
            ActStep::Refused { index, reason } => (index, reason),
            other => panic!("{sys} {other:?}"),
        };
        assert_eq!(refused(PIVOT - 1), refused(PIVOT));
    }
}

#[test]
fn the_default_faces_the_nearest_living_enemy_unless_the_owner_declines() {
    let (mut st, statics) = line("aofr");
    st.positions[2] = vec![[0.5, 0.0, 0.0]; 2];
    let run = |st: &State| done(idle(st, &statics, PIVOT + 1, None));
    for (x, z, said) in [(1.5, 0.75, "63.4"), (0.75, 1.0, "-26.6"), (1.25, 0.75, "45")] {
        st.positions[3] = vec![[x, 0.0, z]];
        let (after, lines) = run(&st);
        let turn = lines.iter().find(|l| l.rule == "shaken").unwrap();
        assert_eq!(turn.text, format!("Shaken: Guard turns {said} degrees and stays idle"));
        assert!((block(&after, 0).unwrap().facing_rad - (x - 1.0_f64).atan2(z - 0.5)).abs() < 1e-9);
    }
    let (declined, lines) = done(idle(&st, &statics, PIVOT, Some("pivot:0")));
    assert_eq!(declined.regiment, st.regiment);
    assert!(!lines.iter().any(|l| l.rule == "shaken"));
    st.alive[3] = 0;
    assert_eq!(block(&run(&st).0, 0).unwrap().facing_rad.to_degrees(), -90.0);
    st.alive[2] = 0;
    assert_eq!(run(&st).0.regiment, st.regiment);
}

#[test]
fn only_the_recovering_block_can_answer_and_it_cannot_move_or_attack() {
    let (mut st, statics) = line("aofr");
    let step = |st: &State, t: &[Input]| step_activation(&statics, st, "a", &Terrain::default(), seams(PIVOT), t, true);
    let choice = |owner: &str| Input::Choice { id: format!("shaken_pivot:{owner}"), option: "pivot:30".into() };
    let mut at = st.positions[0].clone();
    at.iter_mut().for_each(|p| p[2] += 0.1);
    for t in [
        vec![Input::Begin, Input::Placed { pose: None, free: false, at: at.clone(), trails: vec![] }, intent(HOLD, None), choice("a")],
        vec![Input::Begin, Input::Placed { pose: None, free: false, at: at.clone(), trails: vec![] }, intent(RUSH, None), choice("a")],
        vec![Input::Begin, intent(HOLD, Some("b")), choice("a")],
    ] {
        assert!(matches!(step(&st, &t), ActStep::Refused {reason, ..} if reason.contains("idle")));
    }
    let turn = |st: &State, owner| step(st, &[Input::Begin, intent(HOLD, None), choice(owner)]);
    assert!(matches!(turn(&st, "b"), ActStep::Refused { index: 2, .. }));
    assert!(matches!(idle(&st, &statics, PIVOT, Some("")), ActStep::NeedChoice {id, owner, ..}
        if id == "shaken_pivot:a" && owner == "a"));
    st.shaken[0] = false;
    assert!(matches!(turn(&st, "a"), ActStep::Refused { index: 2, .. }));
    st.shaken[0] = true;
    st.regiment[0] = None;
    assert!(matches!(turn(&st, "a"), ActStep::Refused { index: 2, .. }));
}

#[test]
fn planning_and_seeded_recovery_turn_relative_to_the_current_facing_without_dice() {
    let (mut st, statics) = line("aofr");
    st.regiment[0].as_mut().unwrap().facing_rad = std::f64::consts::FRAC_PI_2;
    st.regiment[0].as_mut().unwrap().anchor = [1.0125, 0.0, 0.5];
    st.positions[0] = vec![[1.0, 0.0, 0.5125], [1.0, 0.0, 0.4875]];
    st.positions[1] = vec![[0.975, 0.0, 0.5]];
    st.positions[2] = vec![[0.75, 0.0, 0.75]; 2];
    let action = crate::menu::Candidate::hold("a").action();
    let terrain = Terrain::default();
    let (mut rng, mut tray) = (GodotRng::new(0), Tray::seeded(0));
    let planned = crate::sim::resolve_on_board(&statics, &st, &action, &terrain, seams(PIVOT)).unwrap();
    let (seeded, shot) =
        resolve_stochastic_tray_on_board(&statics, &st, &action, &terrain, seams(PIVOT), &mut rng, &mut tray).unwrap();
    let (stepped, _) = done(idle(&st, &statics, PIVOT, None));
    for after in [&planned, &seeded, &stepped] {
        assert_eq!(block(after, 0).unwrap().facing_rad, 0.0);
        assert_eq!(after.positions, stepped.positions);
        assert!(after.activated[0] && !after.shaken[0]);
    }
    assert!(shot.rolls.is_empty());
    assert!(shot.log.iter().any(|text| text == "Shaken: Guard turns -90 degrees and stays idle"));

    // Already facing the enemy along +X. Round-off in the local frame must not invent a turn.
    st.positions[2] = vec![[1.5, 0.0, 0.5]; 2];
    st.alive[3] = 0;
    let (unchanged, lines) = done(idle(&st, &statics, PIVOT, None));
    assert_eq!(unchanged.positions, st.positions);
    assert!(!lines.iter().any(|l| l.rule == "shaken"));
}

/// The nearest enemy is the one with the smallest gap between the bases, not between the centres: a 25 mm base 5" straight
/// ahead is 4.02" away, a 50 mm base 5.25" to the side only 3.77". The computer turns to the second, in planning and in
/// play; an owner who says so stays.
#[test]
fn the_nearest_enemy_is_measured_from_base_to_base() {
    let (mut st, statics) = line("aofr");
    let inch = crate::IN2M;
    let list = &mut Rc::get_mut(&mut st.profiles).unwrap().list;
    for (v, mm) in [(2, 25.0), (3, 50.0)] {
        (list[v].base_w_mm, list[v].base_d_mm) = (mm, mm);
        Rc::make_mut(&mut st.radii)[v] = vec![mm / 2000.0; 2];
    }
    (st.positions[0], st.alive[0], st.wounds[0]) = (vec![[1.0, 0.0, 0.5]], 1, vec![1]);
    (st.positions[1], st.alive[1]) = (vec![[0.2, 0.0, 0.2]], 1);
    st.regiment[0] = Some(RegimentPose { facing_rad: 0.0, anchor: [1.0, 0.0, 0.5125], frontage: 1, start_models: 1 });
    (st.positions[2], st.alive[2]) = (vec![[1.0, 0.0, 0.5 + 5.0 * inch]], 1);
    (st.positions[3], st.alive[3]) = (vec![[1.0 + 5.25 * inch, 0.0, 0.5]], 1);
    let (stepped, lines) = done(idle(&st, &statics, PIVOT, None));
    let action = crate::menu::Candidate::hold("a").action();
    let planned = crate::sim::resolve_on_board(&statics, &st, &action, &Terrain::default(), seams(PIVOT)).unwrap();
    for after in [&stepped, &planned] {
        assert!((block(after, 0).unwrap().facing_rad.to_degrees() - 90.0).abs() < 1e-6, "{:?}", block(after, 0));
    }
    assert!(lines.iter().any(|l| l.text == "Shaken: Guard turns 90 degrees and stays idle"), "{lines:?}");
    let (stayed, _) = done(idle(&st, &statics, PIVOT, Some("pivot:0")));
    assert_eq!(stayed.regiment, st.regiment);
}

/// The line block with one enemy behind it: clear of it as it stands, within 1" of it turned a quarter.
fn hemmed() -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = line("aofr");
    Rc::make_mut(&mut st.radii)[2] = vec![0.0125; 2];
    st.positions[2] = vec![[1.0, 0.0, 0.444]; 2];
    st.positions[3] = vec![[0.0, 0.0, 0.0]];
    (st, statics)
}

#[test]
fn a_turn_that_would_not_end_on_a_legal_place_is_no_turn() {
    let (st, statics) = hemmed();
    let (after, lines) = done(idle(&st, &statics, PIVOT, None));
    assert_eq!((&after.regiment, &after.positions), (&st.regiment, &st.positions), "the computer stays");
    assert!(!lines.iter().any(|l| l.rule == "shaken"));
    let step = idle(&st, &statics, PIVOT, Some("pivot:90"));
    assert!(matches!(&step, ActStep::Refused { index: 2, reason } if reason.contains("within 1\"")), "{step:?}");
}

#[test]
fn a_turn_never_takes_a_base_off_the_table() {
    let (mut st, statics) = line("aofr");
    // the same block 0.3" inside the far edge of a 4 ft table: turned a quarter, its flank would be beyond it
    st.positions.iter_mut().take(2).flatten().for_each(|p| (p[0], p[2]) = (p[0] - 0.6, p[2] + 0.09));
    let pose = st.regiment[0].as_mut().unwrap();
    (pose.anchor[0], pose.anchor[2]) = (pose.anchor[0] - 0.6, pose.anchor[2] + 0.09);
    let board = crate::mv::step::tests::board(vec![]);
    let order = [Input::Begin, intent(HOLD, None), Input::Choice { id: "shaken_pivot:a".into(), option: "pivot:90".into() }];
    let step = step_activation(&statics, &st, "a", &board, seams(PIVOT), &order, true);
    assert!(matches!(&step, ActStep::Refused { index: 2, reason } if reason.contains("leave the table")), "{step:?}");
}

/// The table declares Advance at every Start: an End of a unit that did not move is idle, whatever was declared.
#[test]
fn a_declared_move_that_moved_nothing_is_idle() {
    let (st, statics) = line("aofr");
    let held = done(idle(&st, &statics, PIVOT, None));
    for declared in [ADVANCE, RUSH] {
        let order = [Input::Begin, intent(declared, None)];
        let step = step_activation(&statics, &st, "a", &Terrain::default(), seams(PIVOT), &order, true);
        assert_eq!(done(step), held, "{declared}");
    }
}

/// The table sends one trail for each model, an empty one for a model that did not walk. A drop within `DROP_FLOOR_IN` is no
/// move either (`effective_kind`): a Hold leaves the block exactly where it stood.
#[test]
fn a_block_that_was_not_walked_is_idle() {
    let (st, statics) = line("aofr");
    let held = done(idle(&st, &statics, PIVOT, None));
    let inch = INCHES_TO_METERS;
    let step = |declared: i64, off: f64, trails: Vec<Vec<[f64; 2]>>| {
        let at = st.positions[0].iter().map(|p| [p[0], p[1], p[2] + off * inch]).collect();
        let t = [Input::Begin, Input::Placed { pose: None, free: false, at, trails }, intent(declared, None)];
        step_activation(&statics, &st, "a", &Terrain::default(), seams(PIVOT), &t, true)
    };
    let way = |out: f64| st.positions[0].iter().map(|p| vec![[p[0], p[2]], [p[0], p[2] + out * inch], [p[0], p[2]]]).collect::<Vec<_>>();
    for declared in [HOLD, ADVANCE, RUSH] {
        for (off, trails) in [(0.0, vec![vec![]; 2]), (0.05, vec![vec![]; 2]), (0.0, way(0.0)), (0.0, vec![])] {
            assert_eq!(done(step(declared, off, trails.clone())), held, "{declared} {off} {trails:?}");
        }
        for (off, trails) in [(0.2, vec![vec![]; 2]), (0.0, way(1.0)), (0.0, vec![vec![], way(1.0).remove(1)])] {
            assert!(matches!(step(declared, off, trails), ActStep::Refused { reason, .. } if reason.contains("idle")), "{declared} {off}");
        }
    }
}

/// The table asks before it lets a unit recover without the core: only a Shaken block turns, and only from the epoch on.
#[test]
fn only_a_shaken_block_recovers_as_one() {
    let ((mut st, _), (loose, _)) = (line("aofr"), line("aof"));
    let ask = |st: &State, epoch: u32| recovers_as_block(st, 0, epoch);
    assert_eq!([ask(&st, PIVOT), ask(&st, PIVOT - 1), ask(&loose, PIVOT)], [true, false, false]);
    st.shaken[0] = false;
    assert!(!ask(&st, PIVOT));
}

/// A player's drag or wheel turn of the block: about its centre by `deg`, then `east` inches to the side. Every model
/// where that puts it, and the pose the table reads off the tray.
fn by_hand(st: &State, deg: f64, east: f64) -> (Vec<[f64; 3]>, BlockPose) {
    let from = block(st, 0).unwrap();
    let centre = [from.centre[0] + east * INCHES_TO_METERS, from.centre[1], from.centre[2]];
    let to = crate::regiment::Block { centre, facing_rad: from.facing_rad + deg.to_radians(), ..from };
    let at = st.positions[0].iter().map(|p| to.to_world(from.to_local(*p))).collect();
    (at, BlockPose { anchor: to.to_world([0.0, to.half_extents[1]]), facing_rad: to.facing_rad, ranks: None, walk: None })
}

/// The drop, then End: the table declares Advance at every Start.
fn hand_turn(st: &State, statics: &[UnitStatic], epoch: u32, deg: f64, east: f64) -> (Check, ActStep) {
    let (at, pose) = by_hand(st, deg, east);
    let drop = Drop { mode: ADVANCE, placed: at.clone(), pose: Some(pose), ..Default::default() };
    let check = check_move(statics, st, 0, seams(epoch), &Terrain::default(), &drop, true);
    let order = [Input::Begin, Input::Placed { pose: Some(pose), at, trails: vec![], free: false }, intent(ADVANCE, None)];
    (check, step_activation(statics, st, "a", &Terrain::default(), seams(epoch), &order, true))
}

/// RG-25: turning a Shaken block by hand is its pivot. End takes that turn, asks nothing, and says what it says for an answer.
#[test]
fn a_turn_by_hand_is_the_shaken_pivot() {
    let (st, statics) = line("aofr");
    for d in [19.0_f64, -90.0, 90.0] {
        let (check, step) = hand_turn(&st, &statics, PIVOT, d, 0.0);
        assert!(matches!(check, Check::Ok { .. }), "{d}: {check:?}");
        let (after, lines) = done(step);
        assert!((block(&after, 0).unwrap().facing_rad - d.to_radians()).abs() < 1e-9, "{d}");
        for (a, b) in after.positions[0].iter().zip(by_hand(&st, d, 0.0).0) {
            assert!((a[0] - b[0]).hypot(a[2] - b[2]) < 1e-6, "{d}: {a:?} {b:?}");
        }
        let turns: Vec<_> = lines.into_iter().filter(|l| l.rule == "shaken").map(|l| l.text).collect();
        assert_eq!(turns, [format!("Shaken: Guard turns {d} degrees and stays idle")]);
    }
}

#[test]
fn a_shaken_block_turned_by_hand_may_not_move_or_turn_further() {
    let (st, statics) = line("aofr");
    for (deg, east) in [(90.5, 0.0), (-135.0, 0.0), (0.0, 2.0), (30.0, 1.0)] {
        let (check, step) = hand_turn(&st, &statics, PIVOT, deg, east);
        assert!(matches!(&check, Check::Refused { reason } if reason.contains("only turn on the spot, up to 90 degrees")),
            "{deg} {east}: {check:?}");
        assert!(matches!(&step, ActStep::Refused { reason, .. } if reason.contains("idle")), "{deg} {east}: {step:?}");
        let below = format!("{:?}", hand_turn(&st, &statics, PIVOT - 1, deg, east).0);
        assert!(!below.contains("Shaken"), "one epoch below: {below}");
    }
}

#[test]
fn a_turn_by_hand_to_no_legal_end_is_refused_at_the_drop() {
    let (st, statics) = hemmed();
    let (check, step) = hand_turn(&st, &statics, PIVOT, 90.0, 0.0);
    assert!(matches!(&check, Check::Refused { reason } if reason.contains("within 1\"")), "{check:?}");
    assert!(matches!(&step, ActStep::Refused { .. }), "{step:?}");
}
