//! "Most models in this unit have this rule" (GF / AoF 3.6.1) for No Retreat, Melee Evasion, Defensive Frenzy and Fortified
//! Growth: the living models are asked, the joined Hero is one of them, and half of them is not most.
use super::*;
use crate::io::Seams;
use crate::rules::Registries;
use crate::state::{Profile, Profiles, Roster};
use crate::unit::UnitStatic;

const NEW: u32 = crate::acts::EPOCH_199_MARK_GRANTS;

/// Unit 2 (built with five models, `left` alive, rules `host`) and its joined Hero, unit 3 (rules `hero`), of army book `book`.
struct Joined<'a> {
    book: (&'a str, &'a str),
    left: usize,
    host: &'a [&'a str],
    hero: &'a [&'a str],
}

fn board(j: &Joined, epoch: u32) -> (Vec<UnitStatic>, State) {
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    reg.set_rules_epoch(epoch);
    let hero = [&["Hero"][..], j.hero].concat();
    let profile = |id: &str, n: usize, tough: i64, rules: &[&str], heroes: Vec<Vec<&str>>| -> Profile {
        serde_json::from_value(serde_json::json!({
            "unit_id": id, "name": id, "quality": 4, "defense": 4, "tough": tough, "wounds_max": vec![tough; n], "model_count": n, "weapons": [],
            "game_system": j.book.0, "faction_folder": j.book.1, "special_rules": rules, "caster_value": 0, "item_grants": [], "attached_hero_rules": heroes,
        }))
        .unwrap()
    };
    let list = vec![profile("a", 1, 1, &[], vec![]), profile("ah", 1, 1, &[], vec![]), profile("b", 5, 1, j.host, vec![hero.clone()]), profile("bh", 1, 3, &hero, vec![])];
    let statics: Vec<UnitStatic> = list.iter().map(|p| UnitStatic::build_for(&mut reg, p, epoch)).collect();
    let mut st = four_unit_line();
    let keys: Vec<String> = ["a", "ah", "b", "bh"].iter().map(|k| k.to_string()).collect();
    let index = keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
    st.roster = Rc::new(Roster { keys, index, profile: vec![0, 1, 2, 3] });
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    (st.round, st.rounds_total, st.player) = (2, 4, vec![1, 1, 2, 2]);
    st.attached = Rc::new(vec![vec![], vec![], vec![3], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, Some(2)]);
    st.alive[2] = j.left as i64;
    st.wounds[2] = vec![1; j.left];
    st.positions[2] = (0..j.left).map(|k| [0.0, 0.0, k as f64 * 0.03]).collect();
    st.radii = Rc::new(st.positions.iter().map(|p| vec![0.0125; p.len()]).collect());
    (statics, st)
}

/// Whether `read` finds the rule on the unit in a melee, below 199 and from it.
fn holds(j: &Joined, read: impl Fn(&Ctx) -> bool) -> (bool, bool) {
    let at = |epoch: u32| {
        let (statics, st) = board(j, epoch);
        read(&ctx_live(ctx_of(&statics[2], &st, 2), &statics, &st, 2, true, epoch))
    };
    (at(NEW - 1), at(NEW))
}

const HIVES: (&str, &str) = ("gf", "alien_hives");
const OGRES: (&str, &str) = ("aof", "ogres");
const WAR: (&str, &str) = ("gf", "daemons_of_war");

#[test]
fn no_retreat_and_melee_evasion_end_at_half_of_the_living_models() {
    let no_retreat = |left, hero: &[&str]| holds(&Joined { book: HIVES, left, host: &["No Retreat"], hero }, |c| c.no_retreat);
    let evasion = |left, hero: &[&str]| holds(&Joined { book: OGRES, left, host: &["Melee Evasion"], hero }, |c| c.melee_evasion);
    assert_eq!((no_retreat(2, &[]), evasion(2, &[])), ((true, true), (true, true)), "2 of 3");
    assert_eq!((no_retreat(1, &[]), evasion(1, &[])), ((true, false), (true, false)), "1 of 2");
    assert_eq!((no_retreat(1, &["No Retreat"]), evasion(1, &["Melee Evasion"])), ((true, true), (true, true)), "2 of 2");
    assert_eq!((no_retreat(1, &["No Retreat Aura"]), evasion(1, &["Melee Evasion Aura"])), ((true, true), (true, true)), "his aura gives it to both");
}

/// The morale test reads its own context.
#[test]
fn the_morale_test_asks_the_living_models_for_no_retreat() {
    let at = |left: usize, epoch: u32| {
        let (statics, st) = board(&Joined { book: HIVES, left, host: &["No Retreat"], hero: &[] }, epoch);
        let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
        live_morale_ctx(&statics, &st, 2, false, false, false, seams, &mut ShootResult::default(), &mut Tray::seeded(1)).no_retreat
    };
    assert_eq!([at(2, NEW - 1), at(2, NEW), at(1, NEW - 1), at(1, NEW)], [true, true, true, false]);
}

/// The tokens of the unit and of its Hero after `place` ran once.
fn tokens(j: &Joined, epoch: u32, place: impl Fn(&[UnitStatic], &mut State, Seams)) -> (i64, i64) {
    let (statics, mut st) = board(j, epoch);
    place(&statics, &mut st, Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() });
    (st.growth_markers[2], st.growth_markers[3])
}

fn kill(statics: &[UnitStatic], st: &mut State, seams: Seams) {
    growth_credit_kill(statics, st, 2, seams, &mut Tray::seeded(1));
}

fn round_start(statics: &[UnitStatic], st: &mut State, seams: Seams) {
    growth_round_start(statics, st, 2, false);
    growth_round_start_heroes(statics, st, 2, false, seams);
}

/// Defensive Frenzy after a kill and Fortified Growth at the round start: 2 of 3, 2 of 2, 1 of 2, and the Hero alone (1 of 4).
#[test]
fn the_token_needs_most_living_models() {
    type Place = fn(&[UnitStatic], &mut State, Seams);
    for (rule, book, place) in [("Defensive Frenzy", WAR, kill as Place), ("Fortified Growth", ("gf", "daemons_of_plague"), round_start as Place)] {
        let of = |left, host: &[&str], hero: &[&str]| {
            let j = Joined { book, left, host, hero };
            (tokens(&j, NEW - 1, place), tokens(&j, NEW, place))
        };
        let has: &[&str] = &[rule];
        let got = [of(2, has, &[]), of(1, has, has), of(1, has, &[]), of(3, &[], has)];
        assert_eq!(got, [((1, 0), (1, 0)), ((1, 1), (1, 1)), ((1, 0), (0, 0)), ((0, 1), (0, 0))], "{rule}");
    }
}

/// These four have no such words: one carrier is enough, the unit's last model or the Hero alone.
#[test]
fn precision_and_piercing_tokens_need_one_carrier() {
    for (rule, book, on_kill) in [
        ("Precision Growth", "infected_colonies", false), ("Piercing Growth", "alien_hives", false),
        ("Precision Frenzy", "dwarf_guilds", true), ("Piercing Frenzy", "dark_elf_raiders", true),
    ] {
        let of = |left, host: &[&str], hero: &[&str]| tokens(&Joined { book: ("gf", book), left, host, hero }, NEW, if on_kill { kill } else { round_start });
        assert_eq!((of(1, &[rule], &[]), of(3, &[], &[rule])), ((1, 0), (0, 1)), "{rule}");
    }
}

/// The Hero as the last living model is most of the unit.
#[test]
fn the_last_living_hero_is_most_of_the_unit() {
    let alone = |rule, book| tokens(&Joined { book, left: 0, host: &[], hero: &[rule] }, NEW, |s, st, _| growth_on_kill(s, st, 3, &mut Tray::seeded(1)));
    assert_eq!(alone("Defensive Frenzy", WAR), (0, 1));
}

/// Enhanced Machine-Fog and Enhanced Empyrean Spirit: the -1 ends once the carriers are no longer most of the living models.
#[test]
fn an_enhanced_evasive_form_ends_at_half_of_the_living_models() {
    for (book, base, form) in [(("gf", "machine_cults"), "Machine-Fog", "Enhanced Machine-Fog"),
        (("aof", "ghostly_undead"), "Empyrean Spirit", "Enhanced Empyrean Spirit")]
    {
        let evasive = |left: usize, hero: &[&str], hero_alive: bool| {
            let (statics, mut st) = board(&Joined { book, left, host: &[base, form], hero }, NEW);
            st.alive[3] = i64::from(hero_alive);
            let c = ctx_live(ctx_of(&statics[2], &st, 2), &statics, &st, 2, true, NEW);
            (c.evasive, c.evasive_alias)
        };
        assert_eq!(evasive(2, &[], true), (true, true), "{form}: 2 of 3");
        assert_eq!(evasive(1, &[], true), (false, false), "{form}: 1 of 2");
        assert_eq!(evasive(1, &[], false), (true, true), "{form}: the Hero fell, 1 of 1");
        assert_eq!(evasive(1, &[base, form], true), (true, true), "{form}: the Hero carries both");
    }
}
