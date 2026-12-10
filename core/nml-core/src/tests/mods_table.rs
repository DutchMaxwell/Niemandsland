//! `table_matches`, the table's `AiSpell.mods_for` reading (the door `spell_mods_for`), against `matches`, the core's
//! recorded reading: equal where the table record can say the same thing, apart on the three arms the doc names.
use super::*;

fn rec(scope: &str, attackers: bool) -> TableMod {
    TableMod { scope: scope.into(), attackers, ..Default::default() }
}

fn live(r: &TableMod) -> LiveMod {
    LiveMod {
        hit_mod: r.hit_mod,
        casting_mod: r.casting_mod,
        morale_mod: r.morale_mod,
        ap_mod: 0,
        def_mod: r.def_mod,
        defense_mod: 0,
        move_mod: 0,
        range_in: r.range_in,
        grants_rule: Rc::from(if r.grants { "Furious" } else { "" }),
        scope: Rc::from(r.scope.as_str()),
        attackers: r.attackers,
        once: true,
        game: false,
        name: Rc::from("x"),
    }
}

const ROLES: [&str; 9] = ["attacker_own", "vs_target", "defense", "casting", "morale", "range", "speed", "grant", "grant_vs"];

#[test]
fn the_table_reading_equals_the_core_reading_off_its_three_arms() {
    let mut n = 0;
    for scope in ["", "melee", "shooting", "charging", "attacking"] {
        for attackers in [false, true] {
            for knob in 0..7 {
                let mut r = rec(scope, attackers);
                match knob {
                    0 => r.hit_mod = -1,
                    1 => r.def_mod = 1,
                    2 => r.casting_mod = 2,
                    3 => r.morale_mod = 1,
                    4 => r.range_in = 6,
                    5 => r.grants = true,
                    _ => {}
                }
                for name in ROLES.iter().filter(|n| **n != "speed") {
                    let role = table_role(name).expect("a table role");
                    for melee in [false, true] {
                        assert_eq!(table_matches(&r, role, melee, false), matches(&live(&r), role, melee), "{scope} {attackers} {knob} {name} {melee}");
                        n += 1;
                    }
                }
            }
        }
    }
    assert_eq!(n, 5 * 2 * 7 * 8 * 2);
}

#[test]
fn defense_reads_def_mod_alone_and_speed_the_records_own_inches() {
    let mut r = rec("", false);
    assert!(!table_matches(&r, Role::Defense, false, false), "a table record without def_mod is no defense record");
    r.def_mod = -1;
    assert!(table_matches(&r, Role::Defense, false, false));
    let mut s = rec("", true);
    s.rush_in = -4;
    assert!(table_matches(&s, Role::Speed, false, false), "speed reads rush_in, whoever benefits");
    s.rush_in = 0;
    s.advance_in = 2;
    assert!(table_matches(&s, Role::Speed, true, false));
    assert!(!matches(&live(&s), Role::Speed, false), "the core's own Speed arm reads move_mod, zero on a table row");
    assert!(!table_matches(&r, Role::Ap, false, false), "the table has no ap role");
}

#[test]
fn a_spell_hit_drops_every_attack_scoped_record_whatever_melee_says() {
    for melee in [false, true] {
        for (scope, kept) in [("", true), ("melee", false), ("shooting", false), ("charging", false), ("attacking", true)] {
            let mut r = rec(scope, false);
            r.def_mod = 1;
            assert_eq!(table_matches(&r, Role::Defense, melee, true), kept, "{scope} {melee}");
        }
    }
}

#[test]
fn the_roles_are_the_tables_strings() {
    for name in ROLES {
        assert!(table_role(name).is_some(), "{name}");
    }
    for name in ["ap", "Defense", "", "attacking"] {
        assert!(table_role(name).is_none(), "{name}");
    }
}
