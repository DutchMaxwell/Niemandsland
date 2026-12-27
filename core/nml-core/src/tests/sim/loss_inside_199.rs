//! A rule that hangs on a bearer ends when that bearer falls, not when the activation ends (GF / AoF army books 3.6.1, "<X> Aura";
//! the rules the item of one model gives). What a loss takes is `joined_auras::joined_aura_rules`'s answer.
use super::*;
use crate::losses::Row;
use crate::rules::Registries;
use crate::state::{Kit, Profile, ProfileCache, ProfileDyn, Profiles, Roster};
use crate::unit::UnitStatic;

const NEW: u32 = crate::acts::EPOCH_199_MARK_GRANTS;

fn names(rules: &[&str]) -> Vec<String> {
    rules.iter().map(|r| r.to_string()).collect()
}

/// One member: its rules, those an aura gave it, and per item its rules and the models that carry it.
#[derive(Clone, Default)]
struct Side {
    rules: Vec<String>,
    lent: Vec<String>,
    items: Vec<(Vec<String>, Vec<usize>)>,
}

fn side(rules: &[&str], lent: &[&str], items: &[(&[&str], &[usize])]) -> Side {
    Side { rules: names(rules), lent: names(lent), items: items.iter().map(|(r, slots)| (names(r), slots.to_vec())).collect() }
}

fn profile(id: &str, system: &str, models: i64, s: &Side, heroes: &[Vec<String>]) -> Profile {
    let gun = |range: i64| serde_json::json!({"name": "Gun", "range": range, "attacks": 1, "count": models, "ap": 0, "rules": []});
    serde_json::from_value(serde_json::json!({
        "unit_id": id, "name": id, "quality": 4, "defense": 4, "tough": 1, "wounds_max": vec![1; models as usize], "model_count": models,
        "weapons": [gun(24), gun(0)], "game_system": system, "faction_folder": "alien_hives", "special_rules": s.rules, "caster_value": 0,
        "item_grants": s.items.iter().flat_map(|i| i.0.clone()).collect::<Vec<_>>(), "attached_hero_rules": heroes,
    }))
    .unwrap()
}

/// As the table writes it: per item one entry for each model that carries it, whether it lives.
fn row(id: &str, models: usize, s: &Side) -> Row {
    let items = s.items.iter().map(|(r, slots)| (r.clone(), vec![true; slots.len()])).collect();
    (id.into(), models as i64, s.rules.clone(), s.lent.clone(), items)
}

/// Unit a (four models) with its joined Hero ah, against b with its Hero bh; the table names the bearers of a's unit unless `said` is false.
fn game(system: &str, squad: &Side, hero: &Side, epoch: u32, said: bool) -> (Vec<UnitStatic>, State) {
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    let keys = ["a", "ah", "b", "bh"];
    let none = Side::default();
    let list = vec![profile("a", system, 4, squad, std::slice::from_ref(&hero.rules)), profile("ah", system, 1, hero, &[]),
        profile("b", system, 4, &none, &[]), profile("bh", system, 1, &side(&["Caster(3)"], &[], &[]), &[])];
    let index: HashMap<String, usize> = keys.iter().enumerate().map(|(i, k)| (k.to_string(), i)).collect();
    let roster = Rc::new(Roster { keys: keys.map(String::from).to_vec(), index: index.clone(), profile: vec![0, 1, 2, 3] });
    let mut now: Vec<Option<ProfileDyn>> = list.iter().map(|p| Some(ProfileDyn::of(p))).collect();
    if said {
        // Read back as a recorded game is: the table's rows, no entry in the form the core keeps.
        let recorded = serde_json::json!({"joined": [row("a", 4, squad), row("ah", 1, hero)]});
        now[0].as_mut().unwrap().joined = serde_json::from_value::<ProfileDyn>(recorded).unwrap().joined;
    }
    let mut cache = ProfileCache::for_game(Rc::new(Profiles { list, index }), &mut reg, epoch);
    let table = cache.effective(&roster, &now);
    let statics = table.list.iter().map(|p| UnitStatic::build_for(&mut reg, p, epoch)).collect();
    let mut st = four_unit_line();
    (st.roster, st.profiles) = (roster, table);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
    st.positions[0] = (0..4).map(|i| [0.0, 0.0, 0.0574 * i as f64]).collect();
    (st.wounds[0], st.alive[0], Rc::make_mut(&mut st.radii)[0]) = (vec![1; 4], 4, vec![0.016; 4]);
    let kit = |n: usize| Rc::new(vec![Kit { weapons: vec![0], equipment: 0, wounds_max: 1 }; n]);
    st.kits = vec![kit(4), kit(1), kit(0), kit(0)];
    let bears = |s: &Side| Rc::new((0..4).flat_map(|m| s.items.iter().filter(move |i| i.1.contains(&m)).flat_map(move |i| i.0.iter().map(move |r| (m, crate::rules::base_rule_name(r))))).collect());
    st.bearers = vec![bears(squad), bears(hero), Rc::default(), Rc::default()];
    (statics, st)
}

/// The model in `slot` of `u` falls, in the order every attack takes it off the table.
fn fall(st: &mut State, u: usize, slot: usize) {
    if slot < st.positions[u].len() {   // a passenger has none
        st.positions[u].remove(slot);
    }
    st.wounds[u].remove(slot);
    st.kit_remove(u, slot);
    st.alive[u] -= 1;
}

fn rules_of(st: &State, u: usize) -> Vec<&str> {
    st.profile(u).special_rules.iter().map(|r| r.as_str()).collect()
}

fn aura_hero() -> Side {
    side(&["Hero", "Fearless Aura", "Fearless"], &["Fearless"], &[])
}

#[test]
fn a_lent_rule_falls_with_the_hero_that_bears_the_aura() {
    for system in ["gf", "aof"] {
        let (statics, st) = game(system, &side(&["Tough(1)", "Fearless"], &["Fearless"], &[]), &aura_hero(), NEW, true);
        assert_eq!((rules_of(&st, 0), statics[st.roster.profile[0]].ctx.fearless), (vec!["Tough(1)", "Fearless"], true), "{system}: the Hero stands");
        let mut now = st.clone();
        fall(&mut now, 0, 3);
        assert_eq!(now.roster.profile, st.roster.profile, "{system}: a model that bears nothing takes nothing with it");
        fall(&mut now, 1, 0);
        assert_eq!((rules_of(&now, 0), now.profile(0).attached_hero_rules.len()), (vec!["Tough(1)"], 0), "{system}: the Hero fell");
        assert!(!statics[now.roster.profile[0]].ctx.fearless, "{system}: every reader takes it from the entry");
        assert_eq!((rules_of(&st, 0), now.roster.profile[2..].to_vec()), (vec!["Tough(1)", "Fearless"], vec![2, 3]), "{system}: the board before, the enemy");
    }
}

/// A recorded game, and a state of a table that does not name the bearers.
#[test]
fn an_older_record_keeps_the_rule_until_the_next_activation() {
    for (epoch, said, system) in [(NEW - 1, true, "gf"), (NEW, false, "gf"), (NEW, true, "aofr")] {
        let (_, mut st) = game(system, &side(&["Fearless"], &["Fearless"], &[]), &aura_hero(), epoch, said);
        assert!(epoch >= NEW || st.profiles.index.len() == 4, "below 199 the table of the game is untouched");
        fall(&mut st, 1, 0);
        assert_eq!((rules_of(&st, 0), st.roster.profile[0]), (vec!["Fearless"], 0), "epoch {epoch}, {system}, named {said}");
    }
}

#[test]
fn the_last_of_two_bearers_takes_the_rule_with_it() {
    let banner = side(&["Fearless Aura", "Fearless"], &["Fearless"], &[(&["Fearless Aura"], &[1])]);
    // the Hero bears it too, so the table marks no carrier (`lent_auras`): the banner counts until the next activation
    let (_, mut st) = game("gf", &banner, &aura_hero(), NEW, true);
    st.bearers[0] = Rc::default();
    fall(&mut st, 1, 0);
    assert_eq!(rules_of(&st, 0), ["Fearless Aura", "Fearless"]);
    // two models of the unit with a banner each
    let two = side(&["Fearless Aura", "Fearless"], &["Fearless"], &[(&["Fearless Aura"], &[1, 2])]);
    let (_, mut st) = game("gf", &two, &side(&["Hero", "Fearless"], &["Fearless"], &[]), NEW, true);
    fall(&mut st, 0, 1);
    assert_eq!((rules_of(&st, 0), rules_of(&st, 1)), (vec!["Fearless Aura", "Fearless"], vec!["Hero", "Fearless"]));
    fall(&mut st, 0, 1);
    assert_eq!((rules_of(&st, 0), rules_of(&st, 1)), (vec![], vec!["Hero"]), "the joined Hero had it from the banner");
}

/// Two rules end in one activation, one of an aura and one of an item, in either order; Vengeance is counted when the game begins.
#[test]
fn two_rules_of_one_unit_may_end_in_the_same_activation() {
    let squad = side(&["Fearless", "Fear(1)", "Vengeance"], &["Fearless"], &[(&["Fear(1)"], &[2]), (&["Vengeance"], &[0])]);
    let (_, st) = game("gf", &squad, &aura_hero(), NEW, true);
    let after = |falls: &[(usize, usize)]| {
        let mut now = st.clone();
        falls.iter().for_each(|&(u, slot)| fall(&mut now, u, slot));
        (rules_of(&now, 0).join(", "), now.profile(0).item_grants.join(", "))
    };
    let is = |rules: &str, items: &str| (rules.to_string(), items.to_string());
    assert_eq!(after(&[]), is("Fearless, Fear(1), Vengeance", "Fear(1), Vengeance"));
    assert_eq!(after(&[(1, 0)]), is("Fear(1), Vengeance", "Fear(1), Vengeance"));
    assert_eq!(after(&[(0, 2)]), is("Fearless, Vengeance", "Vengeance"));
    assert_eq!(after(&[(1, 0), (0, 2)]), is("Vengeance", "Vengeance"));
    assert_eq!(after(&[(0, 2), (1, 0)]), is("Vengeance", "Vengeance"));
    assert_eq!(after(&[(0, 0)]), is("Fearless, Fear(1), Vengeance", "Fear(1), Vengeance"), "the model that had Vengeance");
    assert_eq!(after(&[(0, 0), (0, 1), (1, 0)]), is("Vengeance", "Vengeance"), "the carrier moved up two slots");
}

/// What a spell lends stays on the unit while a bearer falls, and a loss stays when the spell is spent.
#[test]
fn a_loss_and_a_rule_a_spell_lends_keep_out_of_each_others_way() {
    use crate::mods::{place, spend_once, Role};
    let (_, mut st) = game("gf", &side(&["Fearless"], &["Fearless"], &[]), &aura_hero(), NEW, true);
    let books = crate::mods::lent_by_spells(&mut Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR"))), &st.profiles, NEW);
    let rule = books[0].iter().find(|r| *r != "Fearless").unwrap().clone();
    let written = [rule.as_str(), " (spell)"].concat();
    place(&mut st, 0, super::v361_buff_grants::grant(&rule));
    assert_eq!(rules_of(&st, 0), ["Fearless", &written]);
    fall(&mut st, 1, 0);
    assert_eq!(rules_of(&st, 0), [&written]);
    spend_once(&mut st, 0, &[Role::Grant], false);
    assert!(rules_of(&st, 0).is_empty(), "{:?}", rules_of(&st, 0));
}

/// A body that comes back has no kit: nobody knows who carries what, so the unit reads its own rules until the next activation.
#[test]
fn a_unit_without_kits_loses_nothing_of_its_items() {
    let (_, mut st) = game("gf", &side(&["Fear(1)"], &[], &[(&["Fear(1)"], &[0])]), &side(&["Hero"], &[], &[]), NEW, true);
    fall(&mut st, 0, 0);
    assert!(rules_of(&st, 0).is_empty());
    st.positions[0].push([0.0, 0.0, 0.3]);
    st.kits_drop(0);
    assert_eq!(rules_of(&st, 0), ["Fear(1)"]);
}

/// A passenger has wounds and kits but no place on the table (GF Core Rules v3.6.1 p. 2, Transport): a model that falls in the wreck
/// and a spell that ends take no rule from a unit whose bearers live; the bearer takes it with it there too.
#[test]
fn a_unit_inside_a_transport_keeps_the_rules_of_its_living_bearers() {
    use crate::mods::{place, spend_once, Role};
    let squad = side(&["Fearless", "Fear(1)"], &["Fearless"], &[(&["Fear(1)"], &[2])]);
    let (_, mut st) = game("gf", &squad, &aura_hero(), NEW, true);
    (st.positions[0], st.positions[1]) = (vec![], vec![]);
    let books = crate::mods::lent_by_spells(&mut Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR"))), &st.profiles, NEW);
    let mut lent = st.clone();
    place(&mut lent, 0, super::v361_buff_grants::grant(books[0].iter().find(|r| *r != "Fearless").unwrap()));
    spend_once(&mut lent, 0, &[Role::Grant], false);
    assert_eq!(rules_of(&lent, 0), ["Fearless", "Fear(1)"], "a spell came and went");
    fall(&mut st, 0, 0);
    assert_eq!(rules_of(&st, 0), ["Fearless", "Fear(1)"], "a model that bears nothing");
    fall(&mut st, 0, 1);
    assert_eq!(rules_of(&st, 0), ["Fearless"], "the model with the item");
    fall(&mut st, 1, 0);
    assert!(rules_of(&st, 0).is_empty(), "the Hero: {:?}", rules_of(&st, 0));
}

#[test]
fn a_recorded_row_and_a_live_one_give_the_same_entries() {
    // The live hand-over settles the table's rows itself; a recording holds them as the table wrote them.
    let banner = side(&["Fearless Aura", "Fearless", "Furious"], &["Fearless"], &[(&["Fearless Aura"], &[1]), (&["Furious"], &[0, 1, 2, 3])]);
    let hero = side(&["Hero", "Fearless"], &["Fearless"], &[]);
    let written = vec![row("a", 4, &banner), row("ah", 1, &hero)];
    let live: Vec<Row> = written.iter().cloned().map(crate::losses::settled).collect();
    let recorded: ProfileDyn = serde_json::from_value(serde_json::json!({"joined": written})).unwrap();
    assert_eq!(recorded.joined, live);
    assert_eq!(live[0].4.iter().map(|i| i.1.clone()).collect::<Vec<_>>(), [vec![true, false], vec![true]], "one of four, and every one");
    for system in ["gf", "aof"] {
        let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
        let mut table = |rows: &[Row]| {
            let list = vec![profile("a", system, 4, &banner, std::slice::from_ref(&hero.rules)), profile("ah", system, 1, &hero, &[])];
            let mut t = Profiles { list, index: HashMap::from([("a".to_string(), 0), ("ah".to_string(), 1)]) };
            crate::losses::enter(&mut t, &mut reg, NEW, rows);
            t
        };
        let (a, b) = (table(&recorded.joined), table(&live));
        assert!(a.list.len() > 2, "{system}: the fall of the carrier has an entry");
        assert_eq!((&a.list, &a.index), (&b.list, &b.index), "{system}");
        assert_ne!(table(&written).index, a.index, "{system}: the row as written follows the wrong bearers");
    }
}

/// The Musician's inch reaches the whole joined unit and ends for it with the model that carries him, not with another one.
#[test]
fn the_musicians_inch_ends_with_his_bearer() {
    use crate::acts::PENDING_EPOCH_JOINED_MOVEMENT;
    let squad = side(&["Musician"], &[], &[(&["Musician"], &[3])]);
    let (statics, mut st) = game("aof", &squad, &side(&["Hero"], &[], &[]), PENDING_EPOCH_JOINED_MOVEMENT, true);
    st.bands[1] = crate::state::Bands { advance: 6.0, rush: 12.0, charge: Some(12.0) };
    let seams = Seams { rules_epoch: PENDING_EPOCH_JOINED_MOVEMENT, ..Seams::default() };
    let hero = |st: &State| {
        let a = crate::activation::allowance(&statics, st, 1, seams, &crate::terrain::Terrain::default());
        [a.advance, a.rush, a.charge]
    };
    assert_eq!(hero(&st), [7.0, 13.0, 13.0], "he plays");
    fall(&mut st, 0, 0);
    assert_eq!(hero(&st), [7.0, 13.0, 13.0], "another model fell");
    fall(&mut st, 0, 2);
    assert_eq!(hero(&st), [6.0, 12.0, 12.0], "he fell");
}
