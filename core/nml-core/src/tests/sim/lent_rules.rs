//! A rule a spell lends is the unit's own until its record is spent (`Profiles::lend`, `mods::sync_lent`).
use super::v361_buff_grants::grant;
use super::*;
use crate::activation::{step_activation, ActStep, CastInput, Input};
use crate::mods::{place, spend_once, Role};
use crate::rules::Registries;
use crate::state::{Profile, ProfileCache, Profiles, Roster};
use crate::unit::UnitStatic;

const NEW: u32 = crate::acts::EPOCH_199_MARK_GRANTS;

pub(super) fn registries() -> Registries {
    Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")))
}

fn profile(id: &str, (system, faction): (&str, &str), rules: &[&str], heroes: &[&[&str]]) -> Profile {
    let gun = |range: i64| serde_json::json!({"name": "Gun", "range": range, "attacks": 30, "count": 5, "ap": 1, "rules": []});
    serde_json::from_value(serde_json::json!({
        "unit_id": id, "name": id, "quality": 4, "defense": 4, "tough": 1, "wounds_max": vec![1; 5], "model_count": 5,
        "weapons": [gun(24), gun(0)], "game_system": system, "faction_folder": faction, "special_rules": rules, "caster_value": 0,
        "item_grants": [], "attached_hero_rules": heroes,
    }))
    .unwrap()
}

/// Units a (it gets the rules), ah (its joined Hero), b (the enemy) and bh (a Caster of the same army book as `a`).
pub(super) fn table(book: (&str, &str), rules: &[&str], hero: &[&str], epoch: u32) -> (Vec<UnitStatic>, State) {
    let mut reg = registries();
    let keys = ["a", "ah", "b", "bh"];
    let list = vec![profile("a", book, rules, &[hero]), profile("ah", book, hero, &[]), profile("b", book, &[], &[]), profile("bh", book, &["Caster(3)"], &[])];
    let index: HashMap<String, usize> = keys.iter().enumerate().map(|(i, k)| (k.to_string(), i)).collect();
    let cache = ProfileCache::for_game(Rc::new(Profiles { list, index: index.clone() }), &mut reg, epoch);
    let statics = cache.game().list.iter().map(|p| UnitStatic::build_for(&mut reg, p, epoch)).collect();
    let mut st = four_unit_line();
    st.roster = Rc::new(Roster { keys: keys.map(String::from).to_vec(), index, profile: vec![0, 1, 2, 3] });
    st.profiles = Rc::clone(cache.game());
    (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
    (statics, st)
}

fn rules_of(st: &State, i: usize) -> &[String] {
    &st.profile(i).special_rules
}

/// Every rule a spell of the four games lends without a scope: the unit reads exactly like one the table wrote the rule on,
/// and like before once the record is spent. A unit that has the rule already keeps its entry.
#[test]
fn every_lent_rule_is_the_units_own_until_it_is_spent() {
    let mut seen = 0;
    for system in ["gf", "gff", "aof", "aofs"] {
        let path = format!("{}/../../assets/solo/spells_mechanics_{system}.json", env!("CARGO_MANIFEST_DIR"));
        let spells: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
        for (faction, _) in spells["factions"].as_object().unwrap() {
            let (statics, st) = table((system, faction), &["Scout"], &["Hero"], NEW);
            let books = crate::mods::lent_by_spells(&mut registries(), &st.profiles, NEW);
            for rule in books.iter().flatten() {
                let mut lent = st.clone();
                place(&mut lent, 0, grant(rule));
                let written = format!("{rule} (spell)");
                assert_eq!((rules_of(&lent, 0), rules_of(&lent, 1)), (&["Scout".to_string(), written.clone()][..], &["Hero".to_string(), written.clone()][..]));
                let p = profile("a", (system, faction), &["Scout", &written], &[&["Hero", &written]]);
                let own = UnitStatic::build_for(&mut registries(), &p, NEW);
                assert_eq!(format!("{:?}", statics[lent.roster.profile[0]]), format!("{own:?}"), "{system} {faction} {rule}");
                assert_eq!(st.roster.profile, [0, 1, 2, 3], "the board before the spell");
                spend_once(&mut lent, 0, &[Role::Grant], false);
                assert_eq!(lent.roster.profile, [0, 1, 2, 3], "{rule} is spent");
                seen += 1;
            }
        }
    }
    assert!(seen > 200, "the spells of all four games: {seen}");
}

#[test]
fn a_rule_the_unit_has_is_not_lent_again() {
    let (_, mut st) = table(("gf", "blood_brothers"), &["Evasive"], &["Hero"], NEW);
    place(&mut st, 0, grant("Evasive"));
    assert_eq!(rules_of(&st, 0), ["Evasive"]);
    assert_eq!(rules_of(&st, 1), ["Hero", "Evasive (spell)"], "the joined Hero lacks it");
}

/// Two rules at once, in any order; each goes when its own record goes.
#[test]
fn two_lent_rules_come_and_go_one_by_one() {
    let (_, mut st) = table(("gf", "blood_brothers"), &[], &[], NEW);
    for rule in ["Evasive", "Enhanced Bloodborn"] {
        place(&mut st, 0, grant(rule));
    }
    assert_eq!(rules_of(&st, 0), ["Enhanced Bloodborn (spell)", "Evasive (spell)"]);
    st.buffs[0].remove(0);
    crate::mods::sync_lent(&mut st, 1);
    assert_eq!(rules_of(&st, 0), ["Enhanced Bloodborn (spell)"]);
}

/// `a` Holds and shoots `b`, after it cast `spell` on itself when there is one. Each attack die shows `face(k)`, all others 6.
/// Answers the board after it and the Defense rolls: (dice, target).
fn shoot(rules: &[&str], target: &[&str], spell: Option<&str>, epoch: u32, face: impl Fn(usize) -> u8, lend: &str) -> (State, Vec<(i64, i64)>) {
    let book = if target.is_empty() { ("gff", "berserker_clans") } else { ("gff", "dwarf_guilds") };
    let (mut statics, mut st) = table(book, rules, &[], epoch);
    (st.attached, st.attached_to, st.casts) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]), vec![3, 0, 0, 0]);
    st.positions[3] = vec![[0.0, 0.0, 4.0 * IN2M]]; // closer than `b`: Berserker asks for the closest enemy, its Enhanced form for none
    if !target.is_empty() {
        let mut list = st.profiles.list[..4].to_vec();
        list[2] = profile("b", book, target, &[]);
        let cache = ProfileCache::for_game(Rc::new(Profiles { list, index: st.roster.index.clone() }), &mut registries(), epoch);
        statics = cache.game().list.iter().map(|p| UnitStatic::build_for(&mut registries(), p, epoch)).collect();
        st.profiles = Rc::clone(cache.game());
    }
    if !lend.is_empty() {
        place(&mut st, 2, grant(lend));
    }
    let intent = Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None };
    let cast = |s: &str| Input::Cast(CastInput { caster: "a".into(), spell: s.into(), targets: vec!["a".into()], base: 4, threshold: 3, once: true, ..Default::default() });
    let mut t = [Input::Begin, intent].into_iter().chain(spell.map(cast)).collect::<Vec<_>>();
    let seams = crate::io::Seams { rules_epoch: epoch, tray_exact: true, ..Default::default() };
    let mut saves = Vec::new();
    loop {
        match step_activation(&statics, &st, "a", &crate::terrain::Terrain::default(), seams, &t, true) {
            ActStep::NeedRoll { faces, kind, target, .. } => {
                if kind == "defense" { saves.push((faces as i64, target)); }
                t.push(Input::Faces((0..faces).map(|k| if kind == "attack" { face(k) } else { 6 }).collect()));
            }
            ActStep::Done { state, .. } => return (state, saves),
            other => panic!("{other:?}"),
        }
    }
}

/// Clan Power lends Enhanced Berserker to the unit that shoots next in the same activation: as many hits as with the printed
/// rule. The rule is gone after the volley, also after one that missed.
#[test]
fn a_volley_after_the_spell_has_the_lent_rule() {
    let ladder = |k: usize| k as u8 % 6 + 1;
    let (plain, enhanced) = (["Berserker", "Caster(3)"], ["Berserker", "Caster(3)", "Enhanced Berserker"]);
    let hits = |rules: &[&str], spell, epoch| shoot(rules, &[], spell, epoch, ladder, "").1.iter().map(|s| s.0).sum::<i64>();
    let (without, printed) = (hits(&plain, None, NEW), hits(&enhanced, None, NEW));
    assert!(printed > without, "{printed} hits with the printed rule, {without} without");
    assert_eq!([hits(&plain, Some("Clan Power"), NEW - 1), hits(&plain, Some("Clan Power"), NEW)], [without, printed], "below 199, from 199");
    for (say, face) in [("hits", 6), ("misses", 1)] {
        let (after, _) = shoot(&plain, &[], Some("Clan Power"), NEW, |_| face, "");
        assert_eq!((after.roster.profile.as_slice(), after.buffs[0].len()), (&[0, 1, 2, 3][..], 0), "a volley that {say}");
    }
}

/// A charge that falls short names the rule that would have moved the unit after the melee, also when the spell of the same
/// activation lent it (Terror Seeker lends Hit & Run Fighter).
#[test]
fn the_activation_goes_on_with_the_rule_its_spell_lent() {
    let lines = |rules: &[&str], spell: Option<&str>| {
        let (statics, mut st) = table(("gf", "alien_hives"), rules, &[], NEW);
        (st.attached, st.attached_to, st.casts) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]), vec![3, 0, 0, 0]);
        st.positions[2] = vec![[40.0 * IN2M, 0.0, 0.0]];
        let charge = Input::Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: false, no_defender_step: false, teleport: None };
        let cast = |s: &str| Input::Cast(CastInput { caster: "a".into(), spell: s.into(), targets: vec!["a".into()], base: 4, threshold: 3, once: true, ..Default::default() });
        let mut t = [Input::Begin, charge].into_iter().chain(spell.map(cast)).collect::<Vec<_>>();
        let seams = crate::io::Seams { rules_epoch: NEW, tray_exact: true, movement: true, ..Default::default() };
        loop {
            match step_activation(&statics, &st, "a", &crate::terrain::Terrain::default(), seams, &t, true) {
                ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![6; faces])),
                ActStep::Done { lines, .. } => return lines.into_iter().map(|l| l.text).filter(|l| l.contains("Hit & Run")).collect::<Vec<_>>(),
                other => panic!("{other:?}"),
            }
        }
    };
    let printed = lines(&["Caster(3)", "Hit & Run Fighter"], None);
    assert_eq!((printed.len(), lines(&["Caster(3)"], None).len()), (1, 0), "{printed:?}");
    assert_eq!(lines(&["Caster(3)"], Some("Terror Seeker")), printed);
}

/// An Enhanced form takes the place of its base rule: Armor Rune on a unit with Sturdy gives +1 to Defense rolls, not +2.
#[test]
fn a_lent_enhanced_form_takes_the_place_of_its_base() {
    let save = |target: &[&str], lend: &str, epoch| shoot(&[], target, None, epoch, |_| 6, lend).1[0].1;
    let printed = save(&["Sturdy", "Enhanced Sturdy"], "", NEW);
    assert!(printed < save(&["Scout"], "", NEW), "+1 to Defense rolls");
    assert_eq!(save(&["Sturdy"], "Enhanced Sturdy", NEW), printed);
}

/// Below 199, and in a game without a Caster, the table is the one that came in.
#[test]
fn older_games_and_games_without_a_caster_keep_their_table() {
    let (_, mut st) = table(("gf", "blood_brothers"), &[], &[], NEW - 1);
    assert_eq!(st.profiles.list.len(), 4);
    place(&mut st, 0, grant("Evasive"));
    assert_eq!(st.roster.profile, [0, 1, 2, 3]);
    let printed = Rc::new(Profiles { list: vec![profile("a", ("gf", "blood_brothers"), &[], &[])], index: HashMap::from([("a".to_string(), 0)]) });
    assert_eq!(ProfileCache::for_game(Rc::clone(&printed), &mut registries(), NEW).game(), &printed);
}

/// The inches of a move come from the bands the table wrote and from the live records on top, so a lent rule moves the unit as
/// far as before 199: every rule a spell of the five games lends, with and without a lent Slow, for Advance, Rush and Charge.
#[test]
fn a_lent_rule_moves_the_unit_as_far_as_before() {
    let budget = |book: (&str, &str), rule: &str, slow: bool, epoch: u32| {
        let (statics, mut st) = table(book, &[], &[], epoch);
        for lent in std::iter::once(rule).filter(|r| !r.is_empty()).chain(slow.then_some("Slow")) {
            place(&mut st, 0, grant(lent));
        }
        let seams = crate::io::Seams { rules_epoch: epoch, ..Default::default() };
        let a = crate::activation::allowance(&statics, &st, 0, seams, &crate::terrain::Terrain::default());
        ([a.advance, a.rush, a.charge], live_bands_of(&statics, &st, 0))
    };
    let (mut seen, mut wrong, mut further) = (0, Vec::new(), std::collections::BTreeSet::new());
    for system in ["gf", "gff", "aof", "aofs", "aofr"] {
        let path = format!("{}/../../assets/solo/spells_mechanics_{system}.json", env!("CARGO_MANIFEST_DIR"));
        let spells: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
        for (faction, _) in spells["factions"].as_object().unwrap() {
            let own = registries().spells_for(system, faction).iter().filter(|s| s.beneficiary != "attackers" && !s.grants_rule.is_empty())
                .map(|s| crate::rules::movement_rule_base_name(&s.grants_rule).to_string()).collect::<std::collections::BTreeSet<_>>();
            for (rule, slow) in own.iter().flat_map(|r| [(r, false), (r, true)]) {
                let (before, now) = (budget((system, faction), rule, slow, NEW - 1), budget((system, faction), rule, slow, NEW));
                if before != now {
                    wrong.push(format!("{system} {faction} {rule}, Slow {slow}: {before:?} -> {now:?}"));
                }
                if before != budget((system, faction), "", slow, NEW - 1) {
                    further.insert(rule.clone());
                }
                seen += 1;
            }
        }
    }
    assert!(wrong.is_empty(), "{wrong:#?}");
    assert!(seen > 500 && further.iter().eq(["Rapid Advance", "Rapid Rush", "Swift"]), "{seen} {further:?}");
}

/// A picked aura ends with its bearer for the unit, not for the entry it has at that moment: spending the spell does not bring
/// the aura back, to the unit or to its Hero.
#[test]
fn a_fallen_aura_does_not_come_back_when_the_spell_is_spent() {
    let grant_of = |s: &str| format!("{s}{}", crate::rules::AURA_GRANT_MARK);
    let (_, mut st) = table(("gff", "berserker_clans"), &[&grant_of("Relentless")], &[&grant_of("Relentless")], NEW);
    place(&mut st, 0, grant("Enhanced Berserker"));
    let picks = [("b".to_string(), [("Relentless Aura".to_string(), vec!["a".to_string(), "ah".to_string()])].into())].into();
    assert_eq!(crate::rules::drop_fallen_aura_grants(&mut st, &picks).len(), 2);
    assert_eq!(rules_of(&st, 0), ["Enhanced Berserker (spell)"]);
    spend_once(&mut st, 0, &[Role::Grant], false);
    assert_eq!((rules_of(&st, 0), rules_of(&st, 1), &st.profile(0).attached_hero_rules[0]), (&[][..], &[][..], &vec![]));
}

/// An activation that rewrites a unit's rules gets its lent entries from the rewritten ones.
#[test]
fn the_table_of_an_activation_has_lent_entries_of_its_own() {
    let book = ("gf", "blood_brothers");
    let index: HashMap<String, usize> = [("a".to_string(), 0), ("c".to_string(), 1)].into();
    let printed = Rc::new(Profiles { list: vec![profile("a", book, &[], &[]), profile("c", book, &["Caster(3)"], &[])], index: index.clone() });
    let mut cache = ProfileCache::for_game(printed, &mut registries(), NEW);
    let now = crate::state::ProfileDyn::of(&profile("a", book, &["Evasive (spell)"], &[]));
    let table = cache.effective(&Roster { keys: vec!["a".into(), "c".into()], index, profile: vec![0, 1] }, &[Some(now), None]);
    assert_eq!(table.lent_entry(0, "Evasive"), None, "the table wrote it on the unit already");
    let e = table.lent_entry(0, "Enhanced Bloodborn").unwrap();
    assert_eq!(table.list[e].special_rules, ["Evasive (spell)", "Enhanced Bloodborn (spell)"]);
    assert_eq!((cache.base().list.len(), table.index["a"], table.index["c"]), (2, 0, 1));
}

/// A unit's rules are read through `Roster::profile`, which names its entry of the moment. This holds the two ways around it:
/// the key of a unit names its printed entry (the loaders, the Spawn templates and `sync_lent` may ask), and an entry kept in
/// a variable grows old when a rule is lent or spent. A new line of either kind has to be looked at.
#[test]
fn no_code_keeps_or_looks_up_an_old_entry() {
    let src = format!("{}/src", env!("CARGO_MANIFEST_DIR"));
    let mut found = Vec::new();
    let mut dirs = vec![std::path::PathBuf::from(&src)];
    while let Some(dir) = dirs.pop() {
        for f in std::fs::read_dir(dir).unwrap().map(|f| f.unwrap().path()) {
            if f.is_dir() {
                if !f.ends_with("tests") { dirs.push(f); }
            } else if f.extension().is_some_and(|e| e == "rs") {
                let text = std::fs::read_to_string(&f).unwrap();
                let path = |s: &str| s.chars().all(|c| c.is_alphanumeric() || "_.&*".contains(c));
                let kept = |l: &&str| l.split_once(" = ").and_then(|(_, r)| r.split_once("roster.profile[")).is_some_and(|(from, i)| path(from) && i.ends_with("];"));
                let hits = (text.matches("profiles.index.get(").count(), text.lines().filter(kept).count());
                if hits != (0, 0) { found.push((f.strip_prefix(&src).unwrap().display().to_string(), hits)); }
            }
        }
    }
    found.sort();
    let known = [("dangerous.rs", (0, 5)), ("io.rs", (1, 0)), ("losses.rs", (1, 0)), ("rollout.rs", (1, 1)), ("rules.rs", (0, 1)), ("safe_memo.rs", (0, 1)), ("sim.rs", (0, 10))];
    assert_eq!(found, known.map(|(f, n)| (f.to_string(), n)), "(file, (looked up by key, kept in a variable))");
}

/// Every rule a printed "... Buff" of the four games gives a friendly unit without a scope is the taker's own too, like a
/// spell's, once a unit of the game carries that Buff; without the carrier it has no entry of its own.
#[test]
fn a_printed_buffs_rule_is_the_units_own_until_it_is_spent() {
    let mut seen = 0;
    for system in ["gf", "gff", "aof", "aofs"] {
        let path = format!("{}/../../assets/solo/rules_mechanics_{system}.json", env!("CARGO_MANIFEST_DIR"));
        let book: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
        for (faction, rows) in book["factions"].as_object().unwrap() {
            for (buff, row) in rows.as_object().unwrap() {
                let mut row = row;
                while let Some(next) = row.get("next").filter(|n| n["since_epoch"].as_u64().is_some_and(|e| e <= NEW as u64)) {
                    row = next;
                }
                let p = &row["params"];
                let text = |k: &str| p[k].as_str().unwrap_or("");
                let rule = text("grants_rule");
                if row["primitive"] != "Utility Buff" || !buff.ends_with(" Buff") || rule.is_empty() || !text("scope").is_empty()
                    || text("target") == "enemy" || p["vs_target"] == true || ["Swift", "Rapid Advance", "Rapid Rush", "Fast"].contains(&rule)
                {
                    continue;
                }
                let lends = |rules: &[&str]| {
                    let (_, st) = table((system, faction), rules, &["Hero"], NEW);
                    crate::mods::lent_by_spells(&mut registries(), &st.profiles, NEW).iter().flatten().any(|r| r == rule)
                };
                if lends(&["Scout"]) {
                    continue; // a spell of this book lends it already
                }
                assert!(lends(&["Scout", buff]), "{system} {faction} {buff}: {rule} has no entry");
                let (statics, st) = table((system, faction), &["Scout", buff], &["Hero"], NEW);
                let mut lent = st.clone();
                place(&mut lent, 0, grant(rule));
                let written = format!("{rule} (spell)");
                assert_eq!(rules_of(&lent, 0), ["Scout".to_string(), buff.clone(), written.clone()], "{system} {faction} {buff}");
                let own = profile("a", (system, faction), &["Scout", buff, &written], &[&["Hero", &written]]);
                let own = UnitStatic::build_for(&mut registries(), &own, NEW);
                assert_eq!(format!("{:?}", statics[lent.roster.profile[0]]), format!("{own:?}"), "{system} {faction} {buff}");
                spend_once(&mut lent, 0, &[Role::Grant], false);
                assert_eq!(st.roster.profile, lent.roster.profile, "{buff}: spent");
                seen += 1;
            }
        }
    }
    assert!(seen > 20, "the Buff rows of all four games: {seen}");
}

/// Army books 3.6.1, Kingdom of Angels: the Buff gives Versatile Warrior (the closest target), not the old Versatile Attack.
#[test]
fn the_versatile_warrior_buff_lends_versatile_warrior_from_199() {
    for system in ["aof", "aofs"] {
        let (statics, st) = table((system, "kingdom_of_angels"), &["Versatile Warrior Buff"], &[], NEW);
        let lent = crate::mods::lent_by_spells(&mut registries(), &st.profiles, NEW);
        assert!(lent.iter().flatten().any(|r| r == "Versatile Warrior"), "{system}: {lent:?}");
        let mut given = st.clone();
        place(&mut given, 0, grant("Versatile Warrior"));
        assert!(statics[given.roster.profile[0]].ctx.versatile_closest, "{system}: the 3.6 condition");
    }
}
