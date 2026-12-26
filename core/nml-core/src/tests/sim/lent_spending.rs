//! What uses up a rule a unit has once (`lent`): the step of the game the rule changes, not any attack. GF/AoF 3.6.1, army
//! books: "once (next time the effect would apply)".
use super::lent_rules::{registries, table};
use super::v361_buff_grants::grant;
use super::*;
use crate::activation::{step_activation, ActStep, Input};
use crate::lent::uses_of;
use crate::mods::place;
use std::collections::{BTreeMap, BTreeSet};

const NEW: u32 = crate::acts::EPOCH_199_MARK_GRANTS;
const SYSTEMS: [&str; 4] = ["gf", "gff", "aof", "aofs"];

/// One activation of `a` (`own`) or of its enemy `b`: a charge from 8" or a volley from 14" (centre to centre).
#[derive(Clone, Copy)]
struct Turn {
    own: bool,
    charge: bool,
    gap: f64,
    /// The number on every die, 0 = 1 to 6 in turn.
    face: u8,
    epoch: u32,
    /// `a` stands in a strip of ruins.
    ruins: bool,
    /// The unit's player takes the step after the attack by hand.
    by_hand: bool,
    /// The shot is measured with lines of sight, as on the table: only then does lent range count.
    sighting: bool,
}

const TURNS: [Turn; 4] = [
    Turn { own: true, charge: false, gap: 14.0, face: 0, epoch: NEW, ruins: false, by_hand: false, sighting: false },
    Turn { own: true, charge: true, gap: 8.0, face: 0, epoch: NEW, ruins: false, by_hand: false, sighting: false },
    Turn { own: false, charge: false, gap: 14.0, face: 0, epoch: NEW, ruins: false, by_hand: false, sighting: false },
    Turn { own: false, charge: true, gap: 8.0, face: 0, epoch: NEW, ruins: false, by_hand: false, sighting: false },
];

/// Plays the turn with `rules` printed on both units and `lend` lent to `a`.
fn play(book: (&str, &str), rules: &[&str], lend: &str, turn: Turn, set: impl Fn(&mut State)) -> (String, Vec<String>, bool) {
    play_on(&table(book, rules, rules, turn.epoch), lend, turn, set)
}

/// The board before the turn, and its ground.
fn stand(st: &State, turn: Turn) -> (State, crate::terrain::Terrain) {
    let strip = (0..30).flat_map(|z| [14.0, 15.0].map(|x| [x, f64::from(z), f64::from(crate::terrain::RUINS)]));
    let ground = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
        cells: strip.filter(|_| turn.ruins).collect(),
        cell_params: crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    });
    let mut st = st.clone();
    (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
    (st.positions[1], st.positions[2], st.positions[3]) = (vec![[0.0, 0.0, 40.0 * IN2M]], vec![[turn.gap * IN2M, 0.0, 0.0]], vec![[60.0 * IN2M, 0.0, 0.0]]);
    st.bands = vec![crate::state::Bands { advance: 6.0, rush: 12.0, charge: None }; 4];
    (st, ground)
}

/// Where and how `a` ends, the log, and whether the lent rule is still there.
fn play_on(table: &(Vec<UnitStatic>, State), lend: &str, turn: Turn, set: impl Fn(&mut State)) -> (String, Vec<String>, bool) {
    let (state, lines) = run(table, lend, turn, set);
    let place: Vec<_> = state.positions[0].iter().map(|p| [p[0] / IN2M, p[2] / IN2M]).collect();
    (format!("{place:.2?} {:?} {:?}", state.alive, state.wounds), lines, !state.buffs[0].is_empty())
}

/// The board after the turn, and the log.
fn run((statics, st): &(Vec<UnitStatic>, State), lend: &str, turn: Turn, set: impl Fn(&mut State)) -> (State, Vec<String>) {
    let (mut st, ground) = stand(st, turn);
    if !lend.is_empty() {
        place(&mut st, 0, grant(lend));
    }
    set(&mut st);
    let (unit, target) = if turn.own { ("a", "b") } else { ("b", "a") };
    let at = |on: bool| on.then(|| target.to_string());
    let mut inputs = vec![Input::Begin, Input::Intent {
        kind: if turn.charge { CHARGE } else { HOLD }, shoot: at(!turn.charge), split: None, charge: at(turn.charge),
        no_step: turn.by_hand, no_defender_step: false, teleport: None,
    }];
    let seams = crate::io::Seams { rules_epoch: turn.epoch, tray_exact: true, movement: true, sighting: turn.sighting, ..Default::default() };
    for _ in 0..60 {
        match step_activation(statics, &st, unit, &ground, seams, &inputs, true) {
            ActStep::NeedRoll { faces, .. } => inputs.push(Input::Faces((0..faces).map(|k| if turn.face > 0 { turn.face } else { k as u8 % 6 + 1 }).collect())),
            ActStep::Done { state, lines, .. } => return (state, lines.into_iter().map(|l| l.text).collect()),
            other => panic!("{lend}: {other:?}"),
        }
    }
    panic!("{lend}: the activation does not end")
}

/// The rules the four games lend a unit of the own side once, by a spell or by a printed Buff rule, with their army books;
/// `true` = a spell of the book lends it for every kind of attack, so the unit gets it as a rule of its own (`Profiles::lend`).
fn lent_by_the_books() -> BTreeMap<String, BTreeMap<(&'static str, String), bool>> {
    let read = |file: String| -> serde_json::Value {
        serde_json::from_str(&std::fs::read_to_string(format!("{}/../../assets/solo/{file}.json", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap()
    };
    let mut out = BTreeMap::<String, BTreeMap<(&str, String), bool>>::new();
    for system in SYSTEMS {
        for (faction, book) in read(format!("spells_mechanics_{system}"))["factions"].as_object().unwrap() {
            for effect in book["spells"].as_array().or(book.as_array()).unwrap().iter().map(|s| &s["effect"]) {
                if effect["duration"] == "once" && effect["beneficiary"] != "attackers" {
                    let rule = effect["grants_rule"].as_str().unwrap_or("");
                    let own = effect["scope"].as_str().unwrap_or("").is_empty();
                    *out.entry(rule.into()).or_default().entry((system, faction.clone())).or_default() |= own;
                }
            }
        }
        let book = read(format!("rules_mechanics_{system}"));
        let books = book["factions"].as_object().unwrap();
        // A Buff of the common list stands for a book that has the rule it gives.
        let of = |rule: &str| books.iter().find(|(_, rules)| rules.get(rule).is_some()).or(books.iter().next()).unwrap().0.clone();
        for (faction, rules) in books.iter().map(|(f, r)| (Some(f), r)).chain([(None, &book["common"])]) {
            for (_, buff) in rules.as_object().unwrap().iter().filter(|(name, r)| name.ends_with(" Buff") && r["primitive"] == "Utility Buff") {
                let rule = buff["params"]["grants_rule"].as_str().unwrap_or("");
                out.entry(rule.into()).or_default().entry((system, faction.cloned().unwrap_or_else(|| of(rule)))).or_default();
            }
        }
    }
    out.remove("");
    out
}

/// The step that uses up each of them, read from the rule's data. The groups are the army books' own sentences (3.6.1). A new
/// lent rule has to be entered here.
const STEPS: [(&str, &str); 33] = [
    ("Attack", "Bane, Enhanced Badlands Hunter, Enhanced Berserker, Enhanced Bestial, Enhanced Bloodborn, Enhanced Clan Warrior, \
        Enhanced Crazed, Enhanced Destroyer, Enhanced Devout, Enhanced Exotic Gear, Enhanced Ferocious, Enhanced Havocbound, \
        Enhanced Infected, Enhanced Lucky, Enhanced Mischievous, Enhanced Primal, Enhanced Psychotic, Enhanced Raider, \
        Enhanced Royal Warrior, Enhanced Savage, Enhanced Scrapper, Enhanced Vinci Tech, Enhanced Warbound, Enhanced Watchborn, \
        Primal Boost, Shred, Unstoppable"),
    ("Attack in melee", "Piercing Fighter, Unpredictable Fighter"),
    ("Attack in melee, charging", "Furious, Piercing Assault, Piercing Charge, Thrust"),
    ("Attack in melee, charging, Tough 3", "Melee Slayer"),
    ("Attack in melee, charging, Tough 9", "Melee Slayer"),
    ("Attack, near terrain", "Grounded Precision"),
    ("Attack, charging, over 9", "Versatile Attack"),
    ("Attack shooting", "Bane when Shooting, Enhanced Buccaneer, Enhanced Cyber-Eyes, Enhanced Targeting Visor, Unpredictable Shooter"),
    ("Attack shooting, over 9", "Piercing Marksman, Relentless"),
    ("Attacked", "Enhanced Ballistic Vest, Enhanced Changebound, Enhanced Empyrean Spirit, Enhanced Gloom-Mist, Enhanced Guardian, Enhanced Machine-Fog, Enhanced Ossified, \
        Enhanced Safety Gear, Enhanced Sturdy, Enhanced Tenacious, Enhanced Warden, Evasive, Fortified, Shielded"),
    ("Attacked in melee", "Melee Evasion"),
    ("Attacked, near terrain", "Grounded Defense"),
    ("Attacked, charging", "Enhanced Darkborn, Enhanced Shadow Operative, Enhanced Shadowborn, Enhanced Wild Veil"),
    ("Attacked, not activated and moved", "Guarded"),
    ("Attacked shooting, over 9", "Stealth"),
    ("Attacked shooting, over 12, not moved", "Entrenched"),
    ("Wounded", "Angelic Blessing Boost, Cursed Undead Boost, Enhanced Angelic Blessing, Enhanced Cursed Undead, Enhanced Knightborn, \
        Enhanced Plaguebound, Enhanced Self-Repair, Regeneration, Spell Resistance"),
    ("Wounded, near terrain", "Grounded Protection"),
    ("Charged in melee", "Counter in Melee"),
    ("Step", "Enhanced Harassing"),
    ("Step in melee", "Hit & Run Fighter, Hit & Run Fighter Aura"),
    ("Step shooting", "Hit & Run Shooter"),
    ("Attack, charging", "Enhanced Highborn, Enhanced Royal Legion"),
    ("Move on Advance", "Rapid Advance"),
    ("Move on Rush", "Rapid Rush"),
    ("Move in melee on Charge, charging", "Rapid Charge"),
    ("Move on Advance, Rush, Charge", "Enhanced Lustbound, Enhanced Rapid Blink, Enhanced Runner, Enhanced Scurry, Enhanced Wave-Step, Enhanced Wolfborn, Fast, Flying"),
    ("Move on Advance, Rush, Charge, Slow", "Swift"),
    ("Place", "Teleport"),
    ("Morale, morale die", "Enhanced Hive Bond, Enhanced Hold the Line, Hold the Line Boost"),
    ("Morale, fearless die", "Fearless"),
    ("Morale, no_retreat die", "No Retreat"),
    ("Recovery", "Enhanced Vale Oath, Steadfast"),
];

#[test]
fn every_rule_the_books_lend_has_its_step() {
    let mut reg = registries();
    reg.set_rules_epoch(NEW);
    let mut steps = BTreeMap::<String, BTreeSet<String>>::new();
    for (rule, books) in lent_by_the_books() {
        for (system, faction) in books.into_keys() {
            let step = uses_of(reg.rules_for(system), &faction).get(&rule).map_or("none".to_string(), |u| {
                [
                    (true, format!("{:?}{}", u.part, u.melee.map_or("", |m| if m { " in melee" } else { " shooting" }))),
                    (u.part == crate::lent::Part::Move, format!(" on {}", ["Advance", "Rush", "Charge"].iter().zip(u.moves).filter(|m| m.1).map(|m| *m.0).collect::<Vec<_>>().join(", "))),
                    (u.slow, ", Slow".into()), (u.part == crate::lent::Part::Morale, format!(", {} die", u.die)),
                    (u.charge && u.melee != Some(false), ", charging".into()), (u.over_in > 0.0, format!(", over {}", u.over_in)), (u.terrain, ", near terrain".into()),
                    (u.unmoved, ", not activated and moved".into()), (u.still, ", not moved".into()), (u.tough > 0, format!(", Tough {}", u.tough)),
                ].into_iter().filter(|(on, _)| *on).map(|(_, word)| word).collect()
            });
            steps.entry(step).or_default().insert(rule.clone());
        }
    }
    let want: BTreeMap<_, BTreeSet<_>> = STEPS.iter().map(|(step, rules)| (step.to_string(), rules.split(", ").map(String::from).collect())).collect();
    for step in steps.keys().chain(want.keys()).collect::<BTreeSet<_>>() {
        assert_eq!(steps.get(step), want.get(step), "{step}");
    }
}

/// A rule that is lent does what the printed rule does for the whole activation, the strike back and the move after the attack
/// included. The log of two rules says it in other words.
#[test]
fn a_lent_rule_does_what_the_printed_rule_does_in_the_whole_activation() {
    let mut wrong = Vec::new();
    for (rule, books) in lent_by_the_books() {
        let base = rule.strip_prefix("Enhanced ").unwrap_or("Scout").to_string();
        let written = format!("{rule} (spell)");
        for ((system, faction), _) in books.iter().filter(|(_, own)| **own) {
            let book = (*system, faction.as_str());
            let (printed, bare) = (table(book, &[&base, &written], &[&base, &written], NEW), table(book, &[&base], &[&base], NEW));
            for turn in TURNS.into_iter().flat_map(|t| [0, 1, 6].map(|face| Turn { face, ..t })) {
                let (printed, lent) = (play_on(&printed, "", turn, |_| ()), play_on(&bare, &rule, turn, |_| ()));
                let words = ["Enhanced Primal", "Enhanced Shadowborn"].contains(&rule.as_str());
                if printed.0 != lent.0 || (!words && printed.1 != lent.1) {
                    let only = |a: &[String], b: &[String]| a.iter().filter(|l| !b.contains(l)).cloned().collect::<Vec<_>>();
                    wrong.push(format!("{rule} {book:?} own {} charge {} face {}: end {} printed {:?} lent {:?}", turn.own, turn.charge, turn.face,
                        printed.0 == lent.0, only(&printed.1, &lent.1), only(&lent.1, &printed.1)));
                }
            }
        }
    }
    let rules: BTreeSet<_> = wrong.iter().map(|w| w.split(" (\"").next().unwrap()).collect();
    assert!(wrong.is_empty(), "{} turns differ, {} rules: {rules:?}\n{}", wrong.len(), rules.len(), wrong[0]);
}

/// Whether `rule` is still there after each of the four turns (`TURNS`: its volley, its charge, the enemy's volley and charge).
fn left(book: (&str, &str), rules: &[&str], rule: &str, epoch: u32, set: impl Fn(&mut State)) -> [bool; 4] {
    TURNS.map(|t| play(book, rules, rule, Turn { epoch, face: 1, ..t }, &set).2)   // every die misses, so nobody dies
}

/// The step a rule changes uses it up, and nothing else does.
#[test]
fn only_the_step_a_rule_changes_uses_it_up() {
    let gf = ("gf", "machine_cults");
    let plain = |_: &mut State| ();
    let mut wrong = Vec::new();
    for (rule, rules, book, want) in [
        ("Shred", &[] as &[&str], gf, [false, false, true, false]),   // the strike back is an attack of its own
        ("Bane when Shooting", &[], gf, [false, true, true, true]),
        ("Furious", &[], gf, [true, false, true, true]),
        ("Unpredictable Fighter", &[], ("gf", "alien_hives"), [true, false, true, false]),
        ("Shielded", &[], ("gf", "battle_brothers"), [true, false, false, false]),   // the enemy strikes back
        ("Stealth", &[], gf, [true, true, false, true]),   // shot from over 9"; the rule says nothing about a charge
        ("Enhanced Changebound", &["Changebound"], ("gf", "change_disciples"), [true, false, false, false]),   // no condition, so struck back too
        ("Enhanced Gloom-Mist", &["Gloom-Mist"], ("aofs", "hidden_syndicates"), [true, false, false, false]),
        ("Relentless", &[], gf, [false, true, true, true]),   // shooting only
        ("Guarded", &[], ("gf", "blessed_sisters"), [true, true, false, false]),   // a unit that charged this round is not guarded
        ("Melee Evasion", &[], ("gf", "jackals"), [true, false, true, false]),
        ("Counter in Melee", &[], ("gf", "elven_jesters"), [true, true, true, false]),
        ("Hit & Run Shooter", &[], gf, [false, true, true, true]),
        ("Hit & Run Fighter", &[], ("gf", "alien_hives"), [true, false, true, false]),
        ("Enhanced Harassing", &["Harassing"], ("gf", "dark_elf_raiders"), [false, false, true, false]),
    ] {
        for (epoch, want) in [(NEW, want.to_vec()), (NEW - 1, vec![want[0], want[1], false, false])] {
            let got = left(book, rules, rule, epoch, plain);
            // An older game loses the rule to any attack on the unit.
            if got[if epoch == NEW { 0 } else { 2 }..] != want[if epoch == NEW { 0 } else { 2 }..] {
                wrong.push(format!("{rule} at {epoch}: {got:?}, not {want:?}"));
            }
        }
    }
    assert!(wrong.is_empty(), "{wrong:#?}");
}

/// A rule whose condition the step does not meet had no effect to apply: it stays.
#[test]
fn a_rule_that_had_no_effect_stays() {
    let none = |_: &mut State| ();
    let shot = |gap: f64, face: u8| Turn { gap, face, ..TURNS[2] };
    let mut wrong = Vec::new();
    let mut check = |why: &str, book: (&str, &str), base: &[&str], rule: &str, turn: Turn, set: &dyn Fn(&mut State), stays: bool| {
        if play(book, base, rule, turn, set).2 != stays {
            wrong.push(format!("{rule}, {why}: should {}", if stays { "stay" } else { "be used up" }));
        }
    };
    let (gf, army, plague) = (("gf", "machine_cults"), ("gf", "human_defense_force"), ("gf", "plague_disciples"));
    check("shot from 8 inches, the rule asks for more than 9", gf, &[], "Stealth", shot(8.0, 0), &none, true);
    check("shot from more than 9 inches", gf, &[], "Stealth", shot(12.0, 0), &none, false);
    check("the unit has activated and moved", ("gf", "blessed_sisters"), &[], "Guarded", TURNS[2], &|st| st.act_moved_round[0] = st.round, true);
    check("something moved the unit this round", army, &[], "Entrenched", shot(18.0, 0), &|st| st.moved_round[0] = st.round, true);
    check("not moved, shot from more than 12 inches", army, &[], "Entrenched", shot(18.0, 0), &none, false);
    check("no hit, so no wound to ignore", plague, &["Plaguebound"], "Enhanced Plaguebound", shot(14.0, 1), &none, true);
    check("every hit saved, so no wound to ignore", plague, &["Plaguebound"], "Enhanced Plaguebound", shot(14.0, 6), &none, true);
    check("wounds come in", plague, &["Plaguebound"], "Enhanced Plaguebound", shot(14.0, 0), &none, false);
    check("the target has no Tough", ("gf", "dwarf_guilds"), &[], "Melee Slayer", TURNS[1], &none, true);
    check("no terrain near the unit", ("gf", "soul_snatcher_cults"), &[], "Grounded Defense", TURNS[2], &none, true);
    check("the round's one step is gone", gf, &[], "Hit & Run Shooter", TURNS[0], &|st| st.hit_and_run_round[0] = st.round, true);
    let hand = |turn: Turn| Turn { by_hand: true, ..turn };
    check("its player may step after the volley, the offer is open", gf, &[], "Hit & Run Shooter", hand(TURNS[0]), &none, true);
    check("its player may step out of the melee", ("gf", "alien_hives"), &[], "Hit & Run Fighter", hand(TURNS[1]), &none, false);
    check("its player fought, the rule is for shooting", gf, &[], "Hit & Run Shooter", hand(TURNS[1]), &none, true);
    assert!(wrong.is_empty(), "{wrong:#?}");
}

/// The three Grounded rules a spell can lend (nothing else gives Grounded Precision and Protection to a unit without them): near
/// terrain the lent rule plays like the printed one and is used up, in the open it does nothing and stays.
#[test]
fn a_lent_grounded_rule_plays_like_the_printed_one_near_terrain() {
    for (rule, book, turn) in [
        ("Grounded Precision", ("aofs", "merchant_unions"), TURNS[0]), ("Grounded Precision", ("gff", "worker_unions"), TURNS[0]),
        ("Grounded Protection", ("aof", "volcanic_dwarves"), TURNS[2]), ("Grounded Protection", ("aofs", "volcanic_dwarves"), TURNS[3]),
        ("Grounded Defense", ("gf", "soul_snatcher_cults"), TURNS[2]),
    ] {
        let near = Turn { ruins: true, ..turn };
        let (printed, lent, without) = (play(book, &[rule], "", near, |_| ()), play(book, &[], rule, near, |_| ()), play(book, &[], "", near, |_| ()));
        let lines = |p: &(String, Vec<String>, bool)| p.1.iter().map(|l| l.replace(" (spell)", "")).collect::<Vec<_>>();
        assert_eq!((&printed.0, lines(&printed)), (&lent.0, lines(&lent)), "{rule} {book:?}: near terrain");
        assert_ne!((&without.0, lines(&without)), (&lent.0, lines(&lent)), "{rule} {book:?}: the rule shows");
        assert!(!lent.2, "{rule} {book:?}: used up");
        let (open, bare) = (play(book, &[], rule, turn, |_| ()), play(book, &[], "", turn, |_| ()));
        let other = |p: &(String, Vec<String>, bool)| p.1.iter().filter(|l| !l.contains("in the open")).cloned().collect::<Vec<_>>();
        assert_eq!((&open.0, other(&open), open.2), (&bare.0, other(&bare), true), "{rule} {book:?}: nothing in the open, and it stays");
    }
}

/// The move after a volley is offered to its player: the rule stays and the delta names it once. The offer outlives the
/// activations of the other units, as a printed rule does, and ends with the round or when the unit starts again. A copy lent
/// meanwhile stays. A unit that ends its attack Shaken gets no offer.
#[test]
fn an_offered_step_keeps_the_lent_rule_until_the_offer_ends() {
    let rule = "Hit & Run Shooter";
    let table = table(("gf", "machine_cults"), &[], &[], NEW);
    let next = |st: &State, turn: Turn, set: &dyn Fn(&mut State)| run(&(table.0.clone(), st.clone()), "", turn, set);
    let row = |before: &State, after: &State| crate::activation::delta_of(before, after).into_iter().find(|d| d.key == "a")
        .map_or((0, 0), |d| (d.buffs_offered.len(), d.buffs_spent.len()));
    let round = |st: &State| {
        let mut st = st.clone();
        let out = crate::round::begin_round(&table.0, &mut st, None);
        (out.expired_buffs.iter().map(|(_, gone)| gone.len()).sum::<usize>(), st.buffs[0].len(), st.step_offered.len())
    };
    let (offered, _) = run(&table, rule, Turn { by_hand: true, ..TURNS[0] }, |_| ());
    assert_eq!((row(&table.1, &offered), offered.buffs[0].len()), ((1, 0), 1), "the volley offers the step");
    assert_eq!(round(&offered), (1, 0, 0), "the round ends the offer");

    let (enemy, _) = next(&offered, TURNS[3], &|_| ());
    assert_eq!((row(&offered, &enemy), enemy.buffs[0].len()), ((0, 0), 1), "the enemy's activation leaves it open");
    assert_eq!(round(&enemy), (1, 0, 0), "and the round still ends it");
    let (again, log) = next(&offered, TURNS[0], &|_| ());
    assert_eq!((row(&offered, &again), again.buffs[0].len(), again.step_offered.len()), ((0, 1), 0, 0), "the unit starts again");
    assert!(!log.iter().any(|l| l.contains("Hit & Run")), "without the lent rule: {log:#?}");

    // A copy lent while the offer is open.
    let twice = |st: &mut State| place(st, 0, st.buffs[0][0].clone());
    let (two, _) = next(&offered, TURNS[3], &twice);
    assert_eq!(round(&two), (1, 1, 0), "the round takes the offered copy only");
    let (own, _) = next(&offered, Turn { by_hand: true, ..TURNS[0] }, &twice);
    assert_eq!((row(&two, &own), own.buffs[0].len()), ((1, 1), 1), "the unit starts again with the new copy and gets its own offer");

    // The offer as the table's board holds it.
    let ledger = |offered: bool| serde_json::from_value::<crate::io::PlainLedger>(serde_json::json!({"buffs": [
        {"spell": "Lent", "grants_rule": rule, "duration": "once", "offered": offered}]})).unwrap();
    for (mark, end) in [(true, (1, 0, 0)), (false, (0, 1, 0))] {
        let mut board = table.1.clone();
        crate::io::fold_ledger(&mut board, 0, &ledger(mark), NEW, table.1.alive[0], false, -1);
        assert_eq!(round(&board), end, "read from the table, offered {mark}");
    }

    let mut fighter = self::table(("gf", "alien_hives"), &[], &[], NEW);
    fighter.0[2].ctx.fear = 300; // `a` loses the melee whatever it does
    let (shaken, log) = run(&fighter, "Hit & Run Fighter", Turn { by_hand: true, ..TURNS[1] }, |st| {
        (st.alive[0], st.wounds[0], st.wounds[2]) = (5, vec![200; 5], vec![900; st.positions[2].len()]);
        st.positions[0] = (0..5).map(|m| [0.0, 0.0, f64::from(m) * 1.3 * IN2M]).collect();
        st.radii = Rc::new(st.radii.iter().zip(&st.positions).map(|(r, p)| vec![r[0]; p.len()]).collect());
    });
    assert!(shaken.shaken[0] && shaken.alive[0] == 5, "the unit loses and is Shaken: {log:#?}");
    assert_eq!(shaken.buffs[0].len(), 1, "no step, so the rule stays");
}

/// The hits `b` lands on `a` without a roll to hit: 0 Breath Attack, 1 Storm, 2 Surprise Attack (each before it Holds), 3 its
/// Self-Destruct. Answers how `a` ends with every roll and its target, and whether the lent rule is still there.
fn hit((statics, st): &(Vec<UnitStatic>, State), door: usize, lend: &str, turn: Turn) -> (String, bool) {
    let (mut statics, (mut st, ground)) = (statics.clone(), stand(st, turn));
    match door {
        0 => statics[2].breath_attack_active = true,
        1 => statics[2].storm = vec![crate::unit::StormSpec { name: "Storm of War".into(), dice: 3, trigger: 2, range_in: 12.0, hits: 3, facet: crate::unit::StormFacet::Ap1 }],
        2 => statics[2].surprise_attack = Some(crate::unit::SurpriseAttackSpec { dice: 3, trigger: 2, range_in: 12.0, ap: 1, needs_los: false }),
        _ => statics[2].ctx.self_destruct_rating = 2,
    }
    if !lend.is_empty() {
        place(&mut st, 0, grant(lend));
    }
    let seams = crate::io::Seams { rules_epoch: turn.epoch, tray_exact: true, movement: true, ..Default::default() };
    let mut rolls = String::new();
    let end = if door == 3 {
        mark_near_terrain(&statics, &mut st, Cover::Board(&ground), seams);
        let mut shot = ShootResult::default();
        self_destruct_post_melee(&statics, &mut st, 2, 0, seams, &mut crate::dice::Tray::seeded(i64::from(turn.face)), &mut shot);
        rolls = shot.rolls.iter().map(|r| format!("{} {} ", r.kind, r.target)).collect();
        st
    } else {
        let mut inputs = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
        loop {
            match step_activation(&statics, &st, "b", &ground, seams, &inputs, true) {
                ActStep::NeedRoll { faces, kind, target, .. } => {
                    rolls += &format!("{kind} {target} ");
                    // The hits land on a 2+; the defender's dice show the number of the turn.
                    inputs.push(Input::Faces(vec![if inputs.len() == 2 { 6 } else { turn.face }; faces]));
                }
                ActStep::Done { state, .. } => break state,
                other => panic!("{lend} {door}: {other:?}"),
            }
        }
    };
    assert!(!rolls.is_empty(), "door {door} lands no hit");
    (format!("{rolls}{:?} {:?}", end.alive, end.wounds), !end.buffs[0].is_empty())
}

/// Hits that need no roll to hit use up a lent rule when they meet it, and only then: it is gone after them exactly when it
/// changed a save or a wound for some number on the dice. The unit has no printed form of the rule, which could hide the lent
/// one. A Self-Destruct has no AP: a rule against AP meets its hits all the same, as it meets a volley without AP.
#[test]
fn hits_without_a_roll_use_up_what_changed_them() {
    let (mut wrong, mut used) = (Vec::new(), BTreeMap::<String, BTreeSet<usize>>::new());
    for (rule, books) in lent_by_the_books() {
        let against_ap = ["Enhanced Ballistic Vest", "Enhanced Guardian", "Enhanced Ossified", "Enhanced Warden", "Fortified"].contains(&rule.as_str());
        for ((system, faction), _) in books.iter().filter(|(_, own)| **own) {
            let tables = table((*system, faction.as_str()), &[], &[], NEW);
            for (door, ruins) in (0..4).flat_map(|d| [(d, false), (d, true)]) {
                let turns = (1..=6).map(|face| Turn { face, ruins, gap: 5.0, ..TURNS[2] });
                let (changed, gone) = turns.map(|t| (hit(&tables, door, "", t).0, hit(&tables, door, &rule, t)))
                    .fold((false, false), |(c, g), (bare, lent)| (c || bare != lent.0, g || !lent.1));
                if (changed || (against_ap && door == 3)) != gone {
                    wrong.push(format!("{rule} {system} {faction} door {door} ruins {ruins}: changed {changed}, gone {gone}"));
                }
                if gone {
                    used.entry(rule.clone()).or_default().insert(door);
                }
            }
        }
    }
    let rules: BTreeSet<_> = wrong.iter().map(|w| w.split(" ruins").next().unwrap().replace(" gf ", "|").replace(" gff ", "|").replace(" aof ", "|").replace(" aofs ", "|")).collect();
    assert!(wrong.is_empty(), "{} cases: {rules:#?}\n{}", wrong.len(), wrong[0]);
    assert!(used.len() > 10, "{used:?}");
}

/// These two rules have no condition (GF / AoFS 3.6.1, army books), so a strike back and a Counter meet them too and use them up.
#[test]
fn a_rule_that_is_always_on_is_used_up_by_a_strike_back_and_by_a_counter() {
    let mut stayed = Vec::new();
    for (rule, base, book) in [
        ("Enhanced Changebound", "Changebound", ("gf", "change_disciples")), ("Enhanced Gloom-Mist", "Gloom-Mist", ("aofs", "hidden_syndicates")),
    ] {
        for counter in [false, true] {
            let mut table = table(book, &[base], &[base], NEW);
            table.0.iter_mut().flat_map(|us| us.melee.iter_mut()).for_each(|w| w.counter = counter);
            let (_, log, stays) = play_on(&table, rule, Turn { face: 6, ..TURNS[1] }, |_| ());
            let line = |words: &str| log.iter().position(|l| l.contains(words));
            assert_eq!(counter, line("b strikes with") < line("a strikes with"), "{rule}: who strikes first {log:#?}");
            assert!(line(&format!("To-hit vs a: {rule} -1")).is_some(), "{rule}, counter {counter}: it counts {log:#?}");
            if stays { stayed.push(format!("{rule}, {}", if counter { "Counter" } else { "strike back" })); }
        }
    }
    assert!(stayed.is_empty(), "it counts and is not used up: {stayed:?}");
}

/// Shred for one kind of attack (Dark Assault: in melee; Blessed Ammo, Cursed Arrows: when shooting) pays like the rule printed
/// on the weapon, and only that kind of attack uses it up.
#[test]
fn a_scoped_shred_waits_for_its_kind_of_attack() {
    for (scope, book, want) in [
        ("melee", ("gf", "havoc_brothers"), [true, false, true, false]), // charged, the unit strikes back
        ("shooting", ("gf", "battle_brothers"), [false, true, true, true]),
        ("shooting", ("aofs", "mummified_undead"), [false, true, true, true]),
    ] {
        let (statics, st) = table(book, &[], &[], NEW);
        let mut printed = statics.clone();
        let a = &mut printed[0];
        a.shoot.iter_mut().chain(&mut a.melee).for_each(|w| w.shred = true);
        let tough = |s: &mut State| (s.wounds[0], s.wounds[2]) = (vec![99], vec![99]); // nobody dies, so every wound counts
        let lend = |s: &mut State| {
            tough(s);
            let mut r = grant("Shred");
            r.scope = scope.into();
            place(s, 0, r);
        };
        for (turn, stays) in TURNS.into_iter().zip(want) {
            let turn = Turn { face: 0, ..turn };
            let (end, _, left) = play_on(&(statics.clone(), st.clone()), "", turn, lend);
            let bare = play_on(&(statics.clone(), st.clone()), "", turn, tough).0;
            assert_eq!(left, stays, "{book:?} own {} charge {}", turn.own, turn.charge);
            let like = if stays { bare.clone() } else { play_on(&(printed.clone(), st.clone()), "", turn, tough).0 };
            assert_eq!(end, like, "{book:?} own {} charge {}", turn.own, turn.charge);
            assert!(stays || end != bare, "{book:?} own {} charge {}: no effect, {end}", turn.own, turn.charge);
        }
    }
}

/// A joined Hero and its unit share a lent rule (`mods::sync_lent`): whichever of them carries the record, the same turns use it
/// up, and with a record on both, both go. Every rule the books lend. Below 199 the Hero's record stays, as it was recorded.
#[test]
fn a_lent_rule_goes_for_the_unit_and_its_joined_hero_alike() {
    let (mut wrong, mut used) = (Vec::new(), 0);
    for (rule, books) in lent_by_the_books() {
        let Some((system, faction)) = books.keys().next().filter(|_| !rule.is_empty()) else { continue };
        for (n, turn) in TURNS.iter().enumerate() {
            let left = |on: &[usize], epoch: u32| {
                let (st, _) = run(&table((*system, faction), &[], &["Hero"], epoch), "", Turn { epoch, ..*turn }, |st| {
                    (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
                    (st.positions[1], st.command_epoch) = (vec![[0.0, 0.0, -2.0 * IN2M]], epoch);
                    on.iter().for_each(|&u| place(st, u, grant(&rule)));
                });
                [0, 1].map(|u| st.buffs[u].len())
            };
            let unit = left(&[0], NEW)[0];
            used += 1 - unit;
            if (left(&[1], NEW), left(&[0, 1], NEW)) != ([0, unit], [unit; 2]) {
                wrong.push(format!("{rule}, turn {n}: {unit} left on the unit, on its Hero {:?}, on both {:?}", left(&[1], NEW), left(&[0, 1], NEW)));
            }
            if !turn.own && left(&[1], NEW - 1) != [0, 1] {
                wrong.push(format!("{rule}, turn {n}: gone from the Hero below 199"));
            }
        }
    }
    assert!(wrong.is_empty() && used > 20, "{used} used up, {wrong:#?}");
}

/// What a spell gives to whoever attacks the unit goes from its joined Hero as well: a rule for the attackers, and more range.
#[test]
fn what_the_attackers_get_goes_from_the_joined_hero_too() {
    for (what, record) in [("a rule", crate::mods::LiveMod { attackers: true, ..grant("Shred") }), ("range", crate::mods::LiveMod { attackers: true, range_in: 6, ..grant("") })] {
        let left = |on: usize, epoch: u32| {
            let turn = Turn { epoch, ..TURNS[2] };
            let (st, _) = run(&table(("gf", "robot_legions"), &[], &["Hero"], epoch), "", turn, |st| {
                (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
                (st.positions[1], st.command_epoch) = (vec![[0.0, 0.0, -2.0 * IN2M]], epoch);
                place(st, on, record.clone());
            });
            st.buffs[on].len()
        };
        assert_eq!([left(0, NEW), left(1, NEW), left(1, NEW - 1)], [0, 0, 1], "{what}: on the unit, on its Hero, on its Hero below 199");
    }
}

/// More range that a spell gives a joined Hero (Battle Rune, GF) counts for every shot of the unit, so the unit's volley uses it up,
/// also when the Hero has no gun to shoot with. More range for the attackers is not the unit's own: its volley neither has nor spends it.
#[test]
fn more_range_on_the_joined_hero_goes_with_the_units_volley() {
    let rune = crate::mods::LiveMod { range_in: 6, scope: "shooting".into(), ..grant("") };
    let mark = crate::mods::LiveMod { attackers: true, ..rune.clone() };
    let left = |record: &crate::mods::LiveMod, on: usize, gap: f64, epoch: u32| {
        let (mut statics, st) = table(("gf", "dwarf_guilds"), &[], &["Hero"], epoch);
        statics[1].shoot.clear();
        let (st, _) = run(&(statics, st), "", Turn { gap, epoch, sighting: true, ..TURNS[0] }, |st| {
            (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
            (st.positions[1], st.command_epoch) = (vec![[0.0, 0.0, -2.0 * IN2M]], epoch);
            place(st, on, record.clone());
        });
        assert_eq!(st.alive[2], 0, "the volley hits at {gap} inches");
        st.buffs[on].len()
    };
    assert_eq!([0, 1].map(|on| left(&rune, on, 28.0, NEW)), [0, 0], "4 inches past the guns: on the unit, on its Hero");
    assert_eq!([0, 1].map(|on| left(&mark, on, 14.0, NEW)), [1, 1], "for the attackers: on the unit, on its Hero");
    assert_eq!(left(&rune, 1, 28.0, NEW - 1), 1, "on the Hero below 199");
}

/// The step after a volley is offered with the Hero's record too: the table hears of it, and the next activation ends the offer.
#[test]
fn an_offered_step_names_the_record_on_the_joined_hero() {
    let table = table(("gf", "machine_cults"), &[], &["Hero"], NEW);
    let volley = Turn { by_hand: true, ..TURNS[0] };
    let mut before = table.1.clone();
    let (offered, _) = run(&table, "", volley, |st| {
        (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
        st.positions[1] = vec![[0.0, 0.0, -2.0 * IN2M]];
        place(st, 1, grant("Hit & Run Shooter"));
    });
    before.buffs[1] = offered.buffs[1].clone();
    let hero = crate::activation::delta_of(&before, &offered).into_iter().find(|d| d.key == "ah").map_or(0, |d| d.buffs_offered.len());
    assert_eq!((hero, offered.buffs[1].len()), (1, 1), "offered, and it stays while the offer is open");
    let mut next = offered.clone();
    crate::lent::end_offers(&mut next, 0);
    assert_eq!((next.buffs[1].len(), next.step_offered.len()), (0, 0), "the unit starts again");
}

#[test]
fn the_charged_player_spends_a_lent_step_only_by_moving() {
    let (stats, st) = table(("gf", "alien_hives"), &[], &[], NEW);
    let (mut st, ground) = stand(&st, TURNS[3]);
    place(&mut st, 0, grant("Hit & Run Fighter"));
    let seams = crate::io::Seams { rules_epoch: NEW, tray_exact: true, movement: true, ..Default::default() };
    for (answer, stays) in [("stay", true), ("0:-0.0254,0,0", false)] {
        let mut inputs = vec![Input::Begin, Input::Intent {
            kind: CHARGE, shoot: None, split: None, charge: Some("a".into()),
            no_step: false, no_defender_step: true, teleport: None,
        }, Input::Choice { id: "post_melee:a:step".into(), option: answer.into() }];
        loop {
            match step_activation(&stats, &st, "b", &ground, seams, &inputs, true) {
                ActStep::NeedRoll { faces, .. } => inputs.push(Input::Faces(vec![1; faces])),
                ActStep::Done { state, lines, .. } => {
                    assert!(lines.iter().any(|l| l.text.starts_with("Hit & Run Fighter:")));
                    assert_eq!(state.hit_and_run_round[0] != st.round, stays);
                    assert_eq!(!state.buffs[0].is_empty(), stays);
                    break;
                }
                other => panic!("{other:?}"),
            }
        }
    }
}

#[test]
fn the_charging_player_spends_a_lent_step_only_by_moving() {
    let (stats, st) = table(("gf", "alien_hives"), &[], &[], NEW);
    let (mut st, ground) = stand(&st, TURNS[1]);
    place(&mut st, 0, grant("Hit & Run Fighter"));
    let seams = crate::io::Seams { rules_epoch: NEW, tray_exact: true, movement: true, ..Default::default() };
    let run = |answer: &str| {
        let mut inputs = vec![Input::Begin, Input::Intent {
            kind: CHARGE, shoot: None, split: None, charge: Some("b".into()),
            no_step: true, no_defender_step: false, teleport: None,
        }, Input::Choice { id: "post_melee:a:step".into(), option: answer.into() }];
        loop {
            match step_activation(&stats, &st, "a", &ground, seams, &inputs, true) {
                ActStep::NeedRoll { faces, .. } => inputs.push(Input::Faces(vec![1; faces])),
                end => return end,
            }
        }
    };
    let ActStep::NeedChoice { landings, .. } = run("") else { panic!("no question") };
    let at = landings.iter().rev().find(|l| l.unit == 0 && !l.moved_to.is_empty()).unwrap().moved_to[0];
    for (answer, stays) in [("stay".to_string(), true), (format!("0:{},0,{}", at[0] - IN2M, at[2]), false)] {
        let ActStep::Done { state, lines, .. } = run(&answer) else { panic!("{answer} is refused") };
        assert_eq!(lines.iter().filter(|l| l.text.starts_with("Hit & Run Fighter:")).count(), 1);
        assert_eq!((state.hit_and_run_round[0] != st.round, !state.buffs[0].is_empty()), (stays, stays));
    }
}
