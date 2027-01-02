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
    silent(crate::acts::PENDING_EPOCH_REGIMENT_STEP_AFTER_MELEE - 1, &regiment);
    asked(charge_at(crate::acts::PENDING_EPOCH_REGIMENT_STEP_AFTER_MELEE, true, 6, &regiment, &[(ID, "")])); // AoF: Regiments from 262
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
    for player in [true, false] {
        let (_, lines) = done(charge_at(199, player, 6, &game, &[(ID, "")]));
        assert_eq!(lines.iter().filter(|l| l.text.starts_with("Hit & Run") && l.text.contains("not every model")).count(), 1, "player {player}: {lines:?}");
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

/// Squad "a" and its Hero "a2" charge; `rules` are the steps they have after a melee.
fn joined_charger(rules: [&str; 2]) -> (State, Vec<UnitStatic>) {
    let mut game = charger("");
    game.0.positions[1] = vec![[0.0, 0.0, -1.5 * IN2M]];
    (game.0.attached, game.0.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
    for u in [0, 1] {
        let s = &mut game.1[u];
        (s.hit_and_run_active, s.hit_and_run_fighter_active, s.hit_and_run_shooter_active) = (rules[u] == "Hit & Run", rules[u] == "Hit & Run Fighter", rules[u] == "Hit & Run Shooter");
        s.hit_and_run_rule = String::new();
    }
    game
}

/// From 249 the step out of a melee belongs to the member that has the rule: the others stand, and only his use is spent.
#[test]
fn a_member_steps_out_of_a_melee_by_his_own_rule() {
    let drags = |at: &dyn Fn(usize) -> [f64; 3], inches: [f64; 2]| [0, 1].map(|u| format!("{u}:{},0,{}", at(u)[0] - inches[u] * IN2M, at(u)[2])).join(";");
    for rule in ["Hit & Run", "Hit & Run Fighter"] {
        for (rules, may) in [([rule, ""], [true, false]), (["", rule], [false, true]), ([rule, rule], [true, true])] {
            let game = joined_charger(rules);
            let run = |answer: &str| charge_at(NEW, true, 6, &game, &[(ID, answer)]);
            let ActStep::NeedChoice { landings, options, .. } = run("") else { panic!("no question for {rules:?}") };
            // who may not step is named, so that the table can hold it: nothing is added where all may
            let mut hints = vec!["3".to_string(), "step".into(), rule.into()];
            hints.extend((0..2).find(|&u| !may[u]).map(|u| format!("stays:{}", game.0.roster.keys[u])));
            assert_eq!(options, hints);
            let at = |u: usize| landings.iter().rev().find(|l| l.unit == u && !l.moved_to.is_empty()).unwrap().moved_to[0];
            for inches in [[0.4, 0.0], [0.0, 0.4], [1.0, 1.0]] { // one of them alone stays beside the other
                let ok = (0..2).all(|u| may[u] || inches[u] == 0.0);
                match run(&drags(&at, inches)) {
                    ActStep::Refused { reason, .. } => assert!(!ok && reason.contains("may step 0.0"), "{rules:?} {inches:?}: {reason}"),
                    got => {
                        let (state, lines) = done(got);
                        assert!(ok, "{rules:?} {inches:?}");
                        assert_eq!([0, 1].map(|u| state.hit_and_run_round[u] == game.0.round), inches.map(|i| i > 0.0), "{rules:?} {inches:?}");
                        let said: Vec<_> = lines.iter().filter(|l| l.text.contains("steps up to")).map(|l| l.text.clone()).collect();
                        let want: Vec<_> = (0..2).filter(|&u| inches[u] > 0.0).map(|u| format!("{rule}: {} steps up to 3\" out of the melee", game.1[u].name)).collect();
                        assert_eq!(said, [want.join("; ")]);
                    }
                }
            }
            assert!(matches!(run(&drags(&at, [3.5, 3.5])), ActStep::Refused { .. }), "past three inches");
        }
    }
    // no step for a rule that asks for a shot, and the computer steps with who has the rule
    let silent = |player: bool, rules: [&str; 2]| done(charge_at(NEW, player, 6, &joined_charger(rules), &[(ID, "")])).1.into_iter().map(|l| l.text).filter(|t| t.contains("step")).collect::<Vec<_>>();
    assert_eq!(silent(true, ["Hit & Run Shooter", "Hit & Run Shooter"]), Vec::<String>::new());
    for (rules, who) in [(["Hit & Run", ""], 0), (["", "Hit & Run"], 1)] {
        let game = joined_charger(rules);
        assert_eq!(silent(false, rules), [format!("Hit & Run: {} steps up to 3\" after its attack", game.1[who].name)]);
        let (state, _) = done(charge_at(NEW, false, 6, &game, &[(ID, "")]));
        assert_eq!([0, 1].map(|u| state.hit_and_run_round[u] == state.round), [who == 0, who == 1]);
    }
}

const NEW: u32 = crate::acts::PENDING_EPOCH_JOINED_EXTRA_MOVES;

/// Where squad and Hero of `game` stand when the player is asked for the step.
fn stood(game: &(State, Vec<UnitStatic>)) -> [[f64; 3]; 2] {
    let ActStep::NeedChoice { landings, .. } = charge_at(NEW, true, 6, game, &[(ID, "")]) else { panic!("no question") };
    [0, 1].map(|u| landings.iter().rev().find(|l| l.unit == u && !l.moved_to.is_empty()).unwrap().moved_to[0])
}

/// Over a hundredth of an inch a member has moved: it is his step or it is refused. Below it he stands where he stood and keeps his use.
#[test]
fn a_member_who_hardly_moves_stands() {
    for (rules, inches, went) in [(["Hit & Run", ""], [0.4, 0.009], Some([true, false])), (["", "Hit & Run"], [0.009, 0.4], Some([false, true])),
        (["Hit & Run", "Hit & Run"], [0.4, 0.009], Some([true, false])), (["Hit & Run", "Hit & Run"], [0.4, 0.015], Some([true, true])),
        (["Hit & Run", ""], [0.4, 0.015], None), (["Hit & Run", ""], [0.015, 0.0], Some([true, false])), (["Hit & Run", ""], [0.009, 0.009], Some([false, false]))] {
        let game = joined_charger(rules);
        let at = stood(&game);
        let drag = [0, 1].map(|u: usize| format!("{u}:{},0,{}", at[u][0] - inches[u] * IN2M, at[u][2])).join(";");
        match (charge_at(NEW, true, 6, &game, &[(ID, &drag)]), went) {
            (ActStep::Refused { reason, .. }, None) => assert!(reason.contains("may step 0.0"), "{reason}"),
            (got, Some(went)) => {
                let (state, lines) = done(got);
                assert_eq!([0, 1].map(|u| state.hit_and_run_round[u] == state.round), went, "{rules:?} {inches:?}");
                assert_eq!([0, 1].map(|u| state.positions[u][0] != at[u]), went, "{rules:?} {inches:?}: he goes where he is said to go");
                assert_eq!(lines.iter().any(|l| l.text.ends_with("stays put")), went == [false, false]);
            }
            (got, None) => panic!("{rules:?} {inches:?}: {got:?}"),
        }
    }
}

/// A unit that stays names him who could have gone.
#[test]
fn who_stays_is_named() {
    for (rules, who) in [(["Hit & Run", ""], vec![0]), (["", "Hit & Run"], vec![1]), (["Hit & Run", "Hit & Run"], vec![0, 1])] {
        let game = joined_charger(rules);
        let (_, lines) = done(charge_at(NEW, true, 6, &game, &[(ID, "stay")]));
        let said: Vec<_> = lines.iter().filter(|l| l.text.contains("stays put")).map(|l| l.text.clone()).collect();
        assert_eq!(said, [who.iter().map(|&u| format!("Hit & Run: {} stays put", game.1[u as usize].name)).collect::<Vec<_>>().join("; ")]);
    }
}

/// The computer's squad "b" and its Hero "b2" are charged; `may` = who has Harassing. The board after it and what is said of the step.
fn charged(may: [bool; 2], enhanced: bool) -> (State, Vec<String>, Vec<UnitStatic>) {
    let mut game = joined_charger(["", ""]);
    (game.0.attached, game.0.attached_to) = (Rc::new(vec![vec![], vec![], vec![3], vec![]]), Rc::new(vec![None, None, None, Some(2)]));
    game.0.positions[1] = vec![[-20.0 * IN2M, 0.0, 20.0 * IN2M]];
    game.0.positions[3] = vec![[6.0 * IN2M, 0.0, 1.5 * IN2M]];
    for (u, p) in Rc::get_mut(&mut game.0.profiles).unwrap().list[2..4].iter_mut().enumerate() { p.special_rules = if may[u] { vec!["Harassing".into()] } else { vec![] }; }
    for u in [2, 3] { game.1[u].hit_and_run_active = may[u - 2]; }
    if enhanced { (game.1[2].hit_and_run_rule, game.1[2].hit_and_run_move_in) = ("Enhanced Harassing".into(), 6.0); }
    let tape = vec![Begin, Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: true, no_defender_step: false, teleport: None }];
    let (state, lines) = done(drive_charge_at(Seams { rules_epoch: NEW, ..melee_seams() }, &game.1, &game.0, &flat_board(), tape,
        |kind, n| vec![if kind == "morale" { 6 } else { 1 }; n]));
    (state, lines.into_iter().map(|l| l.text).filter(|t| t.contains("out of the melee")).collect(), game.1)
}

/// The computer's charged unit goes as far as its slower member may, and says so.
#[test]
fn the_computers_defender_names_the_inches_it_goes() {
    let (state, said, stats) = charged([true, true], true);
    assert_eq!(said, [format!("Enhanced Harassing / Harassing: {} steps up to 3\" out of the melee", stats[2].name)]);
    assert_eq!([2, 3].map(|u| state.hit_and_run_round[u] == state.round), [true, true]);
}

/// Where only the charged squad or only its Hero has the rule, he steps alone and the other one stands where the melee left him.
#[test]
fn a_charged_bearer_of_the_computer_steps_alone() {
    let (still, none, _) = charged([false, false], false);
    assert!(none.is_empty(), "{none:?}");
    for may in [[true, false], [false, true]] {
        let (state, said, stats) = charged(may, false);
        let who = if may[0] { 2 } else { 3 };
        assert_eq!(said, [format!("Harassing: {} steps up to 3\" out of the melee", stats[who].name)]);
        assert_eq!([2, 3].map(|u| state.hit_and_run_round[u] == state.round), may);
        assert_eq!([2, 3].map(|u| state.positions[u] != still.positions[u]), may, "{may:?}");
    }
}

/// The Hero brings the strike, the charged enemy falls, so the strike is still ready when the step is asked; `answer` is the step's.
fn strike_ready(rules: [&str; 2], epoch: u32, answer: String) -> (State, Vec<crate::logline::LogLine>, Vec<UnitStatic>) {
    let mut game = joined_charger(rules);
    game.1[1].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec { name: "Retreating Strike".into(), rating: 2, trigger: "post_melee_move".into() }];
    (game.0.command_epoch, game.1[2].ctx.defense) = (epoch, 6);
    (game.0.wounds[2], game.0.wounds[3]) = (vec![1], vec![30]);
    game.0.positions[3] = vec![[5.0 * IN2M, 0.0, -5.9 * IN2M]]; // 3.4" from the Hero, 4.9" from the squad
    let tape = vec![Begin, Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: true, no_defender_step: true, teleport: None },
        Choice { id: "post_melee:a".into(), option: "0:0.127,0,0;1:0.127,0,-0.0381".into() }, Choice { id: ID.into(), option: answer }];
    let (state, lines) = done(drive_charge_at(Seams { rules_epoch: epoch, ..melee_seams() }, &game.1, &game.0, &flat_board(), tape, hit_fail_pass));
    (state, lines, game.1)
}

/// Retreating Strike measures from the unit, so from the Hero too when he alone has stepped into its reach.
#[test]
fn the_strike_reaches_from_the_member_who_stepped() {
    let run = |inches: f64| {
        let (state, ..) = strike_ready(["", "Hit & Run"], NEW, format!("1:0.127,0,{}", -0.0381 - inches * IN2M));
        (state.hit_and_run_round[1] == state.round, 30 - state.wounds[3][0])
    };
    assert_eq!((run(0.2), run(0.45)), ((true, 0), (true, 2)));
}

/// With the strike ready the one line of a stay says that there is none, and by whom: again only who could have gone. Nothing is spent.
#[test]
fn who_stays_has_no_strike() {
    for (rules, who) in [(["Hit & Run", ""], vec![0]), (["", "Hit & Run"], vec![1]), (["Hit & Run", "Hit & Run"], vec![0, 1])] {
        for epoch in [NEW, NEW - 1] {
            if epoch < NEW && rules[0] != rules[1] { continue; } // below 249 a unit with one bearer has no step
            let (state, lines, stats) = strike_ready(rules, epoch, "stay".into());
            let named: Vec<usize> = if epoch < NEW { vec![0] } else { who.clone() };
            let names = named.iter().map(|&u| stats[u].name.clone()).collect::<Vec<_>>().join(" / ");
            let said: Vec<_> = lines.iter().filter(|l| l.text.contains("stays put")).map(|l| l.text.clone()).collect();
            assert_eq!(said, [format!("Retreating Strike: {names} stays put \u{2014} no strike")], "{rules:?} at {epoch}");
            for u in [0, 1] { assert!(state.hit_and_run_round[u] != state.round && state.retreating_strike_round[u] != state.round, "{rules:?} at {epoch}"); }
        }
    }
}
