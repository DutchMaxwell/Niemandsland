//! The Hit & Run family (GF / AoF army books v3.6.1): the step comes after shooting or being in melee, so the player's unit that
//! CHARGED has it too. From 199 the core asks for it as it asks the charged player: after the melee, morale and the move back.
use super::*;

const ID: &str = "post_melee:a:step";

/// "a" (one model with a weak blade) charges "b" 6" away; nobody dies. `rule` is the step "a" has.
fn charger(rule: &str) -> (State, Vec<UnitStatic>) {
    let (st, mut stats) = melee_line(6.0, 1, 30, vec![blade(1, 1)], 1, 30, vec![]);
    match rule {
        "Hit & Run Fighter" => stats[0].hit_and_run_fighter_active = true,
        "Hit & Run Shooter" => stats[0].hit_and_run_shooter_active = true,
        _ => stats[0].hit_and_run_active = true,
    }
    (stats[0].hit_and_run_rule, stats[0].hit_and_run_move_in) = (rule.into(), if rule.starts_with("Enhanced") { 6.0 } else { 3.0 });
    (st, stats)
}

/// The charge at `epoch`; a `player`'s charger drags its own step, a computer's leaves it to the core. `morale` = that die.
fn charge_at(epoch: u32, player: bool, morale: u8, (st, stats): &(State, Vec<UnitStatic>), answers: &[(&str, &str)]) -> ActStep {
    let mut tape = vec![Begin, Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: player,
        no_defender_step: true, teleport: None }];
    tape.extend(answers.iter().map(|(id, option)| Choice { id: (*id).into(), option: (*option).into() }));
    drive_charge_at(Seams { rules_epoch: epoch, ..melee_seams() }, stats, st, &flat_board(), tape,
        |kind, n| vec![match kind { "morale" => morale, "ravage" => 6, _ => 1 }; n])
}

fn asked(got: ActStep) -> (Vec<String>, [f64; 3]) {
    let ActStep::NeedChoice { id, owner, options, landings, .. } = got else { panic!("no question: {got:?}") };
    assert_eq!((id.as_str(), owner.as_str()), (ID, "a"));
    (options, landings.iter().rev().find(|l| l.unit == 0 && !l.moved_to.is_empty()).unwrap().moved_to[0])
}

fn done(got: ActStep) -> (State, Vec<crate::logline::LogLine>) {
    let ActStep::Done { state, lines, .. } = got else { panic!("the charge did not end: {got:?}") };
    (state, lines)
}

/// Away from the enemy, which stands to the east.
fn back(from: [f64; 3], inches: f64) -> String {
    format!("0:{},0,{}", from[0] - inches * IN2M, from[2])
}

#[test]
fn the_player_of_the_charger_is_asked_for_its_step() {
    for (rule, band) in [("Hit & Run", 3), ("Hit & Run Fighter", 3), ("Enhanced Harassing", 6)] {
        let game = charger(rule);
        let run = |answer: &str| charge_at(199, true, 6, &game, &[(ID, answer)]);
        let (options, base) = asked(run(""));
        assert_eq!(options, [band.to_string(), "step".into(), rule.into()]);
        assert!((base[0] / IN2M - 4.0).abs() < 0.02, "asked where the charger stands after its move back");
        assert!(matches!(run(&back(base, f64::from(band) + 0.5)), ActStep::Refused { reason, .. } if reason.contains(rule)));
        for (answer, inches) in [("stay".into(), 0.0), (back(base, 0.0), 0.0), (back(base, f64::from(band)), f64::from(band))] {
            let (state, lines) = done(run(&answer));
            let moved = inches > 0.0;
            assert!((base[0] - state.positions[0][0][0] - inches * IN2M).abs() < 1e-6, "{rule} {answer}");
            assert_eq!((state.hit_and_run_round[0] == game.0.round, state.moved_round[0] == game.0.round), (moved, true));
            let said: Vec<_> = lines.iter().filter(|l| l.text.starts_with(rule)).map(|l| l.text.as_str()).collect();
            assert_eq!(said, [if moved { format!("{rule}: Charger steps up to {band}\" out of the melee") } else { format!("{rule}: Charger stays put") }]);
        }
    }
}

#[test]
fn no_question_without_a_step_to_give() {
    // No question and no line either.
    let silent = |epoch, game: &(State, Vec<UnitStatic>)| {
        let (_, lines) = done(charge_at(epoch, true, 6, game, &[(ID, "")]));
        assert!(!lines.iter().any(|l| l.text.starts_with("Hit & Run")), "{epoch}: {lines:?}");
    };
    silent(198, &charger("Hit & Run")); // older games play as they were recorded
    silent(199, &charger("Hit & Run Shooter"));
    let mut used = charger("Hit & Run");
    used.0.hit_and_run_round[0] = used.0.round;
    silent(199, &used);
    let mut regiment = charger("Hit & Run");
    Rc::get_mut(&mut regiment.0.profiles).unwrap().list[0].game_system = crate::regiment::REGIMENTS.into();
    silent(199, &regiment);
    // It loses the melee and fails its test: a Shaken unit stays idle.
    let mut loses = charger("Hit & Run");
    loses.1[2].melee = vec![blade(6, 1)];
    loses.1[0].ctx.defense = 6;
    let lost = |morale| charge_at(199, true, morale, &loses, &[(ID, "")]);
    let hits = |got: ActStep| matches!(got, ActStep::NeedChoice { .. });
    assert!(hits(lost(6)), "control: it lost and stayed steady");
    let hurt = drive_charge_at(Seams { rules_epoch: 199, ..melee_seams() }, &loses.1, &loses.0, &flat_board(),
        vec![Begin, Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: true, no_defender_step: true, teleport: None },
            Choice { id: ID.into(), option: String::new() }], |kind, n| vec![if kind == "defense" || kind == "morale" { 1 } else { 6 }; n]);
    assert!(done(hurt).0.shaken[0]);
}

#[test]
fn a_computers_charger_still_steps_by_itself() {
    let game = charger("Hit & Run");
    let (state, lines) = done(charge_at(199, false, 6, &game, &[]));
    assert_eq!(state.hit_and_run_round[0], game.0.round);
    assert_eq!(lines.iter().filter(|l| l.text.starts_with("Hit & Run:")).count(), 1);
}

#[test]
fn the_whole_joined_unit_steps_or_nobody() {
    let mut game = charger("Hit & Run");
    game.0.positions[1] = vec![[0.0, 0.0, -1.5 * IN2M]];
    (game.0.attached, game.0.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
    for player in [true, false] { // the computer's unit keeps its own path, which adds no line for the table here
        let (_, lines) = done(charge_at(199, player, 6, &game, &[(ID, "")]));
        assert_eq!(lines.iter().filter(|l| l.text.starts_with("Hit & Run") && l.text.contains("not every model")).count(), usize::from(player), "player {player}: {lines:?}");
    }
    game.1[1].hit_and_run_active = true;
    let ActStep::NeedChoice { landings, .. } = charge_at(199, true, 6, &game, &[(ID, "")]) else { panic!("no question") };
    let at = |u| landings.iter().rev().find(|l| l.unit == u && !l.moved_to.is_empty()).unwrap().moved_to[0];
    let drag = format!("{};1:{},0,{}", back(at(0), 1.0), at(1)[0] - IN2M, at(1)[2]);
    let (state, _) = done(charge_at(199, true, 6, &game, &[(ID, &drag)]));
    for u in [0, 1] {
        assert!((at(u)[0] - state.positions[u][0][0] - IN2M).abs() < 1e-6);
    }
}

/// Retreating Strike comes with the move back when an enemy is in reach there. Else the step can still bring it.
#[test]
fn a_ready_retreating_strike_waits_for_the_step() {
    let strike = |tough: i64| {
        let mut game = charger("Hit & Run");
        game.1[0].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec { name: "Retreating Strike".into(), rating: 2, trigger: "post_melee_move".into() }];
        game.0.wounds[2] = vec![tough];
        game
    };
    let (options, _) = asked(charge_at(199, true, 6, &strike(30), &[(ID, "")]));
    assert_eq!(options.len(), 3, "the move back has used it");

    // The enemy is destroyed and its friend stands 5" to the west: the charger holds, then steps into reach of it.
    let mut game = strike(1);
    game.1[2].ctx.defense = 6;
    game.0.positions[3] = vec![[-IN2M, 0.0, 0.0]];
    game.0.wounds[3] = vec![30];
    let kill = |answer: &str| {
        let tape = vec![Begin, Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: true, no_defender_step: true, teleport: None },
            Choice { id: "post_melee:a".into(), option: "0:0.127,0,0".into() }, Choice { id: ID.into(), option: answer.into() }];
        drive_charge_at(Seams { rules_epoch: 199, ..melee_seams() }, &game.1, &game.0, &flat_board(), tape, hit_fail_pass)
    };
    let (options, base) = asked(kill(""));
    assert_eq!(options, ["3", "step", "Hit & Run", "3"]);
    let (state, lines) = done(kill(&back(base, 3.0)));
    assert_eq!((state.retreating_strike_round[0], state.wounds[3][0]), (state.round, 28));
    let at = |text: &str| lines.iter().position(|l| l.text.starts_with(text)).unwrap_or_else(|| panic!("{text}: {lines:?}"));
    assert!(at("Hit & Run: Charger steps") < at("Retreating Strike:"));
}

/// Auto leaves the move back to the core, which strikes there when it can. The step after it strikes only if that one did not.
#[test]
fn an_auto_charge_strikes_once_and_keeps_an_unused_strike() {
    let game = |tough: i64, friend_x: f64| {
        let mut game = charger("Hit & Run");
        game.1[0].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec { name: "Retreating Strike".into(), rating: 2, trigger: "post_melee_move".into() }];
        game.1[2].ctx.defense = 6;
        (game.0.wounds[2], game.0.wounds[3], game.0.positions[3]) = (vec![tough], vec![30], vec![[friend_x * IN2M, 0.0, 0.0]]);
        game
    };
    let run = |game: &(State, Vec<UnitStatic>), answer: &str| {
        let tape = vec![Begin, Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: true, no_defender_step: true, teleport: None },
            Choice { id: "post_melee:a".into(), option: "auto".into() }, Choice { id: ID.into(), option: answer.into() }];
        drive_charge_at(Seams { rules_epoch: 199, ..melee_seams() }, &game.1, &game.0, &flat_board(), tape, hit_fail_pass)
    };
    // The enemy lives: the pull back strikes it. The enemy falls and nobody else is near: no strike yet, and none after "stay".
    for (game, sentence, strikes) in [(game(30, -12.0), false, 1), (game(1, -12.0), true, 0)] {
        let (options, base) = asked(run(&game, ""));
        assert_eq!(options.len(), if sentence { 4 } else { 3 }, "the strike is offered while it is unused");
        for answer in ["stay".to_string(), back(base, 1.0)] {
            let (state, lines) = done(run(&game, &answer));
            assert_eq!(lines.iter().filter(|l| l.text.contains("strikes while retreating")).count(), strikes, "{answer}: {lines:?}");
            assert_eq!(state.retreating_strike_round[0] == state.round, strikes == 1);
        }
    }
}
