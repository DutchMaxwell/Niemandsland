//! A rule that changes a move and that a unit has once (`lent::Part::Move`): the next move it changes uses it up, and nothing else.
//! GF/AoF 3.6.1, army books.
use super::lent_rules::table;
use super::v361_buff_grants::grant;
use super::*;
use crate::mods::place;

const NEW: u32 = crate::acts::EPOCH_199_MARK_GRANTS;
/// The unit's own Advance, Rush, Charge, Hold and volley, then the enemy's volley at it and charge into it.
const STEPS: [&str; 7] = ["Advance", "Rush", "Charge", "Hold", "volley", "enemy volley", "enemy charge"];

/// Army book, printed rules of the unit, the lent rule, and after which move (Advance, Rush, Charge) it is left.
type Moves = ((&'static str, &'static str), &'static [&'static str], &'static str, [bool; 3]);
/// Army book, the lent rule, the move, and the inches of the first and the second one.
type Inches = ((&'static str, &'static str), &'static str, &'static str, [f64; 2]);

/// The board for one step: the enemy stands 10" away for a charge, else out of the way at 20".
fn board(st: &State, charge: bool) -> State {
    let mut st = st.clone();
    (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
    let row = |x: f64| (0..5).map(|k| [x * IN2M, 0.0, (17.0 + f64::from(k) * 1.2) * IN2M]).collect::<Vec<_>>();
    st.positions = vec![row(0.0), vec![[-30.0 * IN2M, 0.0, 0.0]], row(if charge { 10.0 } else { 20.0 }), vec![[34.0 * IN2M, 0.0, 0.0]]];
    st.radii = Rc::new(vec![vec![0.5 * IN2M; 5], vec![0.5 * IN2M], vec![0.5 * IN2M; 5], vec![0.5 * IN2M]]);
    (st.wounds, st.alive) = (vec![vec![1; 5], vec![1], vec![1; 5], vec![1]], vec![5, 1, 5, 1]);
    st.player = vec![0, 0, 1, 1];
    st.bands = vec![crate::state::Bands { advance: 6.0, rush: 12.0, charge: None }; 4];
    st
}

/// Open ground. A charge needs a real board to land on.
fn open_ground() -> crate::terrain::Terrain {
    crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
        cell_params: crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    })
}

/// Plays one step and gives the board after it. Moves go 90" along the free side, so a unit walks all its rules allow.
/// "Teleport" = an Advance with the placement 2" to the side.
fn step(statics: &[UnitStatic], st: &State, step: &str, epoch: u32) -> State {
    let own = !step.starts_with("enemy");
    let (unit, target) = if own { ("a", "b") } else { ("b", "a") };
    let kind = match step { "Advance" | "Teleport" => ADVANCE, "Rush" => RUSH, "Charge" | "enemy charge" => CHARGE, _ => HOLD };
    let act = Action {
        kind, unit: unit.into(), dest: matches!(kind, ADVANCE | RUSH).then_some([0.0, 0.0, -90.0 * IN2M]),
        shoot: step.ends_with("volley").then(|| target.into()), charge: (kind == CHARGE).then(|| target.into()),
        patient: false, split: None, traced: None,
        teleport: (step == "Teleport").then(|| { let c = geom::centre(&st.positions[0]); [f64::from(c[0]) - 2.0 * IN2M, f64::from(c[2])] }),
    };
    let seams = Seams { rules_epoch: epoch, tray_exact: true, movement: true, ..Seams::default() };
    let (mut tray, mut rng) = (Tray::seeded(7), crate::rng::GodotRng::new(0));
    let next = resolve_stochastic_tray_on_board(statics, st, &act, &open_ground(), seams, &mut rng, &mut tray).unwrap().0;
    let fought = act.shoot.is_some() || act.charge.is_some();
    assert_eq!(next.alive[if own { 2 } else { 0 }] < 5, fought, "{step}: an attack was made and did harm");
    next
}

/// Which of the seven steps leave the rule with the unit.
fn left(book: (&str, &str), rules: &[&str], lend: &str, epoch: u32) -> [bool; 7] {
    let (statics, st) = table(book, rules, rules, epoch);
    STEPS.map(|s| {
        let mut st = board(&st, s.ends_with("harge"));
        place(&mut st, 0, grant(lend));
        step(&statics, &st, s, epoch).buffs[0].iter().any(|r| &*r.grants_rule == lend)
    })
}

#[test]
fn only_the_move_a_rule_changes_uses_it_up() {
    let book = |system, faction| (system, faction);
    let cases: [Moves; 10] = [
        (book("aof", "wood_elves"), &[], "Rapid Advance", [false, true, true]),
        (book("aof", "dragon_empire"), &[], "Rapid Rush", [true, false, true]),
        (book("aof", "dwarves"), &[], "Rapid Charge", [true, true, false]),
        (book("aofs", "ratmen"), &["Scurry"], "Enhanced Scurry", [false; 3]),
        (book("gff", "city_runners"), &["Runner"], "Enhanced Runner", [false; 3]),
        (book("aofs", "lust_disciples"), &["Lustbound"], "Enhanced Lustbound", [false; 3]),
        (book("gf", "eternal_dynasty"), &[], "Flying", [false; 3]),
        (book("aofs", "trade_federations"), &[], "Flying", [false; 3]),
        (book("aof", "dwarves"), &["Slow"], "Swift", [false; 3]),
        (book("aof", "dwarves"), &[], "Swift", [true; 3]), // nothing to ignore: the rule waits for a unit that is Slow
    ];
    let mut wrong = Vec::new();
    // Range for a shot and a charge: the shot or the charge uses it up, no other step does.
    for (book, base, lend) in [(book("aof", "high_elves"), "Highborn", "Enhanced Highborn"), (book("aof", "mummified_undead"), "Royal Legion", "Enhanced Royal Legion")] {
        assert_eq!(left(book, &[base], lend, NEW), [true, true, false, true, false, true, true], "{lend}: {STEPS:?}");
    }
    for (book, rules, lend, [advance, rush, charge]) in cases {
        let (want, got) = ([advance, rush, charge, true, true, true, true], left(book, rules, lend, NEW));
        for (s, (w, g)) in STEPS.iter().zip(want.iter().zip(got)).filter(|(_, (w, g))| *w != g) {
            wrong.push(format!("{lend} on {rules:?}, {s}: left {g}, not {w}"));
        }
    }
    assert!(wrong.is_empty(), "{wrong:#?}");
}

/// The first move has the rule's inches, the second one does not. Before 199 the rule stayed for every move until an attack.
#[test]
fn the_second_move_finds_nothing_left() {
    let mut slow = grant("Slow");
    slow.once = false;
    let cases: [Inches; 5] = [
        (("aof", "wood_elves"), "Rapid Advance", "Advance", [10.0, 6.0]),
        (("aof", "dragon_empire"), "Rapid Rush", "Rush", [18.0, 12.0]),
        (("gf", "voidspace_stalkers"), "Rapid Rush", "Rush", [18.0, 12.0]),
        (("gff", "voidspace_stalkers"), "Rapid Rush", "Rush", [18.0, 12.0]),
        (("aof", "dwarves"), "Swift", "Advance", [6.0, 4.0]), // with a Slow that stays
    ];
    for (book, lend, kind, inches) in cases {
        // The Voidspace Stalkers' book has a row for the rule since 199 only.
        let before = if book.1 == "voidspace_stalkers" { inches[1] } else { inches[0] };
        for (epoch, want) in [(NEW, inches), (NEW - 1, [before; 2])] {
            let (statics, st) = table(book, &[], &[], epoch);
            let mut st = board(&st, false);
            if lend == "Swift" {
                place(&mut st, 0, slow.clone());
            }
            place(&mut st, 0, grant(lend));
            let walked = [0, 1].map(|_| {
                let before = st.positions[0][0][2];
                st = step(&statics, &st, kind, epoch);
                ((before - st.positions[0][0][2]) / IN2M * 100.0).round() / 100.0
            });
            assert_eq!(walked, want, "{lend} at {epoch}");
        }
    }
}

/// Teleport goes with the placement itself: a unit that moves, shoots or is attacked without it keeps the rule.
#[test]
fn only_the_placement_uses_a_lent_teleport_up() {
    for book in [("gf", "soul_snatcher_cults"), ("aofs", "vampiric_undead")] {
        assert_eq!(left(book, &[], "Teleport", NEW), [true; 7], "{book:?}: {STEPS:?}");
        let (statics, st) = table(book, &[], &[], NEW);
        let mut st = board(&st, false);
        place(&mut st, 0, grant("Teleport"));
        let next = step(&statics, &st, "Teleport", NEW);
        assert!(next.teleport_used[0] && next.buffs[0].is_empty(), "{book:?}: placed {}, left {}", next.teleport_used[0], next.buffs[0].len());
    }
}

/// Steadfast waits for the recovery die at the start of a round: no move and no attack uses it up.
#[test]
fn no_step_of_an_activation_uses_steadfast_up() {
    assert_eq!(left(("aof", "saurians"), &[], "Steadfast", NEW), [true; 7], "{STEPS:?}");
}

/// The free move at the start of an activation: the activation that has it uses the lent form up, an attack without a move does not.
#[test]
fn the_free_move_uses_its_lent_form_up() {
    for (book, base) in [(("gf", "elven_jesters"), "Rapid Blink"), (("aof", "deep_sea_elves"), "Wave-Step"), (("gff", "wolf_brothers"), "Wolfborn")] {
        assert_eq!(left(book, &[base], &format!("Enhanced {base}"), NEW), [false, false, false, true, true, true, true], "{base}: {STEPS:?}");
    }
}

/// A player's activation in steps: a move out of a transport is an Advance; a rule cast on the unit after its move waits for the
/// next one, also where the unit had the same rule for this move.
#[test]
fn a_players_activation_uses_up_what_its_move_had() {
    use crate::activation::{step_activation, ActStep, CastInput, Input};
    use crate::rules::Spell;
    let seams = Seams { rules_epoch: NEW, tray_exact: true, movement: true, ..Seams::default() };
    let play = |statics: &[UnitStatic], st: &State, inputs: &[Input]| match step_activation(statics, st, "a", &open_ground(), seams, inputs, true) {
        ActStep::Done { state, .. } => state,
        other => panic!("{other:?}"),
    };
    let names = |st: &State| st.buffs[0].iter().map(|r| r.grants_rule.to_string()).collect::<Vec<_>>();
    let end = |kind: i64| Input::Intent { kind, shoot: None, split: None, charge: None, no_step: true, no_defender_step: false, teleport: None };
    let lent = |st: &State, rules: &[&str]| {
        let mut st = st.clone();
        rules.iter().for_each(|r| place(&mut st, 0, mods::LiveMod { name: format!("s {r}").into(), ..grant(r) }));
        st
    };
    for (book, rule, stays) in [(("aof", "wood_elves"), "Rapid Advance", false), (("aof", "dragon_empire"), "Rapid Rush", true)] {
        let (statics, st) = table(book, &[], &[], NEW);
        let out = play(&statics, &lent(&board(&st, false), &[rule]), &[Input::Begin, Input::Exited, end(HOLD)]);
        assert_eq!(!names(&out).is_empty(), stays, "{rule} out of a transport");
    }
    let (mut statics, st) = table(("aof", "dragon_empire"), &[], &[], NEW);
    statics[0].spells = vec![Spell { name: "s Rapid Rush".into(), effect_kind: "buff".into(), threshold: 1, target_count: 1, grants_rule: "Rapid Rush".into(), ..Default::default() }];
    let mut st = board(&st, false);
    st.casts[0] = 3;
    let at = Input::Placed { pose: None, at: st.positions[0].iter().map(|p| [p[0], p[1], p[2] - 12.0 * IN2M]).collect(), trails: Vec::new() };
    let cast = |before: &State| {
        let c = CastInput { caster: "a".into(), spell: "s Rapid Rush".into(), targets: vec!["a".into()], base: 4, threshold: 1, once: true, ..Default::default() };
        let mut next = play(&statics, before, &[Input::Begin, at.clone(), Input::Casts, Input::Cast(c), Input::Faces(vec![6])]);
        next.spells_tried = before.spells_tried.clone();
        next
    };
    for (what, had) in [("cast after the move", &[] as &[&str]), ("a second one after the move", &["Rapid Rush"])] {
        let after = play(&statics, &cast(&lent(&st, had)), &[Input::Begin, at.clone(), end(RUSH)]);
        assert_eq!(names(&after), ["Rapid Rush"], "{what}: it waits");
        assert!(names(&play(&statics, &after, &[Input::Begin, end(HOLD)])) == ["Rapid Rush"], "{what}: a unit that stays keeps it");
        assert!(names(&step(&statics, &after, "Rush", NEW)).is_empty(), "{what}: the next move uses it up");
    }
}

/// A player's unit casts a move rule on itself before it moves, with every such spell of the four games' books: this move has the
/// inches, as the table's bands have them from the next activation on. A unit that has the rule already gets no more. A rule for the start of
/// the activation comes too late for this one: it stays with the unit, and one line says so.
#[test]
fn a_move_rule_cast_before_the_move_counts_for_it() {
    use crate::activation::{allowance, step_activation, ActStep, CastInput, Input};
    let mut seen = std::collections::BTreeSet::new();
    for system in ["gf", "gff", "aof", "aofs"] {
        let path = format!("{}/../../assets/solo/spells_mechanics_{system}.json", env!("CARGO_MANIFEST_DIR"));
        let all: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
        for faction in all["factions"].as_object().unwrap().keys() {
            let spells = super::lent_rules::registries().spells_for(system, faction).to_vec();
            // On a Slow unit too for Swift, and on a unit that has the rule printed.
            let units = |s| [(s, false, false), (s, true, false), (s, false, true)];
            for (spell, slow, has) in spells.iter().flat_map(units).filter(|(s, slow, _)| !slow || s.grants_rule == "Swift") {
                let (inches, start) = match spell.grants_rule.as_str() {
                    _ if spell.beneficiary == "attackers" => continue,
                    "Rapid Advance" => ([4.0, 0.0, 0.0], false),
                    "Rapid Rush" => ([0.0, 6.0, 0.0], false),
                    "Rapid Charge" => ([0.0, 0.0, 4.0], false),
                    "Enhanced Lustbound" | "Enhanced Runner" | "Enhanced Scurry" => ([1.0, 2.0, 2.0], false),
                    "Swift" if slow => ([2.0, 4.0, 4.0], false),
                    "Swift" => ([0.0; 3], false),
                    "Flying" => ([0.0; 3], false),
                    "Enhanced Rapid Blink" | "Enhanced Wave-Step" | "Enhanced Wolfborn" => ([0.0; 3], true),
                    _ => continue,
                };
                let what = format!("{system} {faction} {}: {}, Slow: {slow}, printed: {has}", spell.name, spell.grants_rule);
                let printed = [spell.grants_rule.as_str()];
                let (mut statics, st) = table((system, faction), if slow { &["Slow"] } else if has { &printed } else { &[] }, &[], NEW);
                let mut st = board(&st, false);
                statics.iter_mut().for_each(|s| s.spells = vec![spell.clone()]); // the entry with the lent rule too
                st.casts[0] = 6;
                let seams = Seams { rules_epoch: NEW, tray_exact: true, movement: true, bands_prefolded: true, ..Seams::default() };
                let bands = |st: &State| { let a = allowance(&statics, st, 0, seams, &open_ground()); [a.advance, a.rush, a.charge] };
                let play = |st: &State, inputs: &[Input]| match step_activation(&statics, st, "a", &open_ground(), seams, inputs, true) {
                    ActStep::Done { state, lines, .. } => (state, lines.iter().filter(|l| l.text.ends_with("it counts for the next one")).count()),
                    other => panic!("{what}: {other:?}"),
                };
                let cast = |st: &State| {
                    let c = CastInput { caster: "a".into(), spell: spell.name.clone(), targets: vec!["a".into()], base: 4, threshold: spell.threshold, once: true, ..Default::default() };
                    play(st, &[Input::Begin, Input::Casts, Input::Cast(c), Input::Faces(vec![6])])
                };
                let plain = bands(&st);
                let wide: Vec<f64> = plain.iter().zip(inches).map(|(p, i)| if has { *p } else { p + i }).collect();
                let (after, said) = cast(&st);
                assert_eq!(bands(&after), wide[..], "{what}");
                assert_eq!(said, usize::from(start), "{what}: the line");
                let mut twice = st.clone();
                place(&mut twice, 0, mods::LiveMod { name: "Another spell".into(), ..grant(&spell.grants_rule) }); // the table's bands have it
                assert_eq!(bands(&cast(&twice).0), plain, "{what}: from another spell already");
                let mut again = after.clone();
                again.spells_tried = st.spells_tried.clone();
                assert_eq!(bands(&cast(&again).0), wide[..], "{what}: a second time");
                let go = Input::Intent { kind: ADVANCE, shoot: None, split: None, charge: None, no_step: true, no_defender_step: false, teleport: None };
                let at = Input::Placed { pose: None, at: st.positions[0].iter().map(|p| [p[0], p[1], p[2] - 3.0 * IN2M]).collect(), trails: Vec::new() };
                let (end, _) = play(&after, &[Input::Begin, at, go]);
                assert_eq!(!end.buffs[0].is_empty(), start || inches[0] == 0.0 && spell.grants_rule != "Flying", "{what}: after an Advance");
                seen.insert(spell.grants_rule.to_string());
            }
        }
    }
    assert_eq!(seen.len(), 11, "{seen:?}");
}
