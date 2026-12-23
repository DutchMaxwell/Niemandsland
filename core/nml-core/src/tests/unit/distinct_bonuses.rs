use super::protection_feat_once::{pf_state, pf_unit};
use super::*;
use crate::dice::Tray;

fn carrier(epoch: u32, system: &str, faction: &str, name: &str, rules: &[&str]) -> (UnitStatic, Profile) {
    let (_, mut p) = pf_unit(epoch);
    p.name = name.into();
    p.game_system = system.into();
    p.faction_folder = faction.into();
    p.special_rules = rules.iter().map(|&r| r.to_owned()).collect();
    p.quality = 5;
    p.defense = 5;
    p.weapons = vec![crate::state::Weapon {
        name: "Javelin".into(),
        range: 12.0,
        attacks: 1,
        count: 1,
        ap: 0,
        rules: vec![],
    }];
    (UnitStatic::build_for(&mut Registries::new(&repo_root()), &p, epoch), p)
}

#[test]
fn banner_and_hold_the_line() {
    for sys in ["aof", "aofs"] {
        for e in [198, 199] {
            let (us, p) = carrier(e, sys, "human_empire", "Infantrymen", &["Banner", "Hold the Line"]);
            let want = if e == 199 { 2 } else { 1 };
            assert_eq!(us.ctx.morale_bonus, want, "{sys} {e}");
            let mut reg = Registries::new(&repo_root());
            assert_eq!(capture_reads_for_epoch(&mut reg, &p, e).morale_bonus, want);
            assert_eq!(
                captured_morale(&mut reg, &TableMember { p: p.clone(), alive: 1 }, &[], e).0,
                want
            );
            if e < 199 {
                continue;
            }
            for (cause, moved) in [(None, false), (Some("Fear"), false), (None, true), (Some("Fear"), true)] {
                let mut st = pf_state(p.clone());
                st.morale_bonus[0] = want;
                if moved {
                    st.act_moved_round[0] = st.round;
                }
                let mut tray = Tray::supplied(vec![vec![6]]);
                crate::sim::tray_morale_for(
                    &mut st,
                    std::slice::from_ref(&us),
                    0,
                    false,
                    true,
                    cause,
                    crate::io::Seams {
                        rules_epoch: e,
                        ..Default::default()
                    },
                    &mut tray,
                    &mut Default::default(),
                    None,
                    None,
                );
                let lines = tray.all_lines();
                assert_eq!(
                    lines
                        .iter()
                        .any(|l| l.text.starts_with("Hold the Line:") && l.text.contains("gets +1")),
                    !moved,
                    "{lines:?}"
                );
                assert_eq!(
                    lines
                        .iter()
                        .any(|l| l.text.starts_with("Banner:") && l.text.contains("gets +1")),
                    cause.is_none()
                );
            }
        }
    }
}

#[test]
fn warbound_and_shred_when_shooting() {
    for sys in ["aof", "aofs"] {
        for e in [198, 199] {
            let (us, _) = carrier(
                e,
                sys,
                "war_disciples",
                "War Barbarian Hunters",
                &["Shred when Shooting Aura", "Warbound", "Shred when Shooting Aura"],
            );
            let def = Ctx {
                defense: 4,
                models: 1,
                tough: 1,
                ..Default::default()
            };
            for closest in [true, false] {
                let att = Ctx {
                    target_closest: closest,
                    ..us.ctx
                };
                let mut tray = Tray::supplied(vec![vec![6], vec![1]]);
                let out = crate::dice::resolve_shooting_with_tray(&us.shoot, &[0], &[1], &att, &def, 8.0, &mut tray);
                assert_eq!(
                    out.wounds,
                    1 + i64::from(closest) + i64::from(e == 199),
                    "{sys} {e} {closest}"
                );
                if e < 199 {
                    continue;
                }
                let lines = tray.all_lines();
                assert_eq!(
                    lines.iter().any(|l| l.text.starts_with("Warbound:")),
                    closest,
                    "{lines:?}"
                );
                assert!(
                    lines.iter().any(|l| l.text.starts_with("Shred when Shooting:")),
                    "{lines:?}"
                );
                let ev = crate::combat::shoot_ev(&us.shoot, &[0], &[1], &att, &def, 8.0);
                assert!((ev - (4.0 + f64::from(closest)) / 18.0).abs() < 1e-8, "{ev}");
            }
        }
    }
}

#[test]
fn shielded_and_grounded_defense() {
    for e in [198, 199] {
        let (us, p) = carrier(
            e,
            "aofs",
            "merchant_unions",
            "Merchant Master Armorer",
            &["Shielded", "Grounded Defense Aura"],
        );
        let mut st = pf_state(p);
        for near in [false, true] {
            st.in_cover[0] = near;
            let live = crate::sim::ctx_live(
                crate::sim::ctx_of(&us, &st, 0),
                std::slice::from_ref(&us),
                &st,
                0,
                false,
                e,
            );
            assert_eq!(live.shielded_bonus(), 1 + i64::from(near && e == 199), "{e} {near}");
            let mut tray = Tray::supplied(vec![]);
            crate::dice::say_shielded(&mut tray, &live, &us.name);
            let lines = tray.all_lines();
            let ev = crate::spell::spell_damage_ev(6, &live, &Default::default());
            assert!((ev - if near && e == 199 { 3.0 } else { 4.0 }).abs() < 1e-8, "{ev}");
            assert!(lines.iter().any(|l| l.text.contains("Shielded: +1")));
            assert_eq!(
                lines.iter().any(|l| l.text.contains("Grounded Defense: +1")),
                near && e == 199
            );
        }
    }
}

#[test]
fn warbound_breaks_a_tie_between_two_equal_targets() {
    use crate::menu::{best_shoot, best_shoot_from, ranked_shoots, Tuning};
    let (hunter, p) = carrier(199, "aof", "war_disciples", "War Barbarian Hunters",
        &["Warbound", "Shred when Shooting Aura"]);
    let mut board = crate::io::plain_of(&pf_state(p.clone()));
    let mut enemy = board["units"]["pf"].clone();
    enemy["player"] = 2.into();
    board["units"]["x"] = enemy.clone();
    board["units"]["y"] = enemy;
    let index = ["pf", "x", "y"].into_iter().map(|n| (n.to_owned(), 0)).collect();
    let mut pc = crate::state::ProfileCache::new(std::rc::Rc::new(crate::state::Profiles { list: vec![p], index }));
    let mut st = crate::io::state_from_json(&board.to_string(), &mut pc, &mut None).unwrap();
    st.positions[1][0][0] = 0.25;
    st.positions[2][0][0] = -0.15;
    let army = &[hunter];
    let (mut sc, t) = (crate::sim::Scratch::default(), Tuning::default());
    assert_eq!(ranked_shoots(&st, army, 0, &mut sc, t, 199), [2, 1]);
    assert_eq!(best_shoot(&st, army, 0, &mut sc, t, 199, None), Some(2));
    for (x, expected) in [(0.0, 2), (0.1, 1)] {
        assert_eq!(best_shoot_from(&st, army, 0, &[[x, 0.0, 0.0]], &mut sc, t), Some(expected));
    }
}

fn joined_morale(system: &str, name: &str, count: i64, rule: &str, banner: bool) {
    let faction = if banner { "human_empire" } else { "alien_hives" };
    let mut reg = Registries::new(&repo_root());
    for e in [198, 199] {
        let (_, mut p) = carrier(e, system, faction, name, if banner { &["Banner"] } else { &[] });
        p.model_count = count;
        p.wounds_max = vec![1; count as usize];
        let host = TableMember { p: p.clone(), alive: count };
        let (_, hero) = carrier(e, system, faction, "Hero", &[rule]);
        p.attached_hero_rules.push(hero.special_rules.clone());
        let heroes = [TableMember { p: hero, alive: 1 }];
        let us = UnitStatic::build_for(&mut reg, &p, e);
        let mut st = pf_state(p.clone());
        st.alive[0] = count;
        st.morale_bonus[0] = capture_reads_for_epoch(&mut reg, &p, e).morale_bonus;
        let mut tray = Tray::supplied(vec![vec![4]]);
        let mut shot = crate::dice::ShootResult::default();
        crate::sim::tray_morale_for(
            &mut st,
            std::slice::from_ref(&us),
            0,
            false,
            false,
            None,
            crate::io::Seams { rules_epoch: e, ..Default::default() },
            &mut tray,
            &mut shot,
            None,
            None,
        );
        let share = i64::from(e < 199);
        let bonus = share.max(i64::from(banner));
        let table = captured_morale(&mut reg, &host, &heroes, e);
        let live = table_unit_facts(&mut reg, &host, &heroes, false, e);
        assert_eq!(
            (shot.rolls[0].target, us.ctx.morale_bonus, us.ctx.valiant_bonus, table.0, live.valiant_bonus),
            (5 - bonus, bonus, share, bonus, share),
            "{system} {name} {e}"
        );
        if e == 199 {
            assert_eq!(table.1, "Banner");
            assert_eq!(us.morale_family, "Banner");
            let lines = tray.all_lines();
            assert!(!lines.iter().any(|l| l.text.contains(rule)), "{lines:?}");
            assert_eq!(lines.iter().any(|l| l.text.starts_with("Banner:") && l.text.contains("gets +1")), banner);
            let dead = TableMember { alive: 0, ..host };
            assert_eq!(captured_morale(&mut reg, &dead, &heroes, e), (1, rule.into()));
            assert_eq!(table_unit_facts(&mut reg, &dead, &heroes, false, e).valiant_bonus, 1);

            // Reverse the carriers. The host outvotes the hero unless it is a single model.
            p.special_rules.push(rule.into());
            p.attached_hero_rules[0].clear();
            let majority = UnitStatic::build_for(&mut reg, &p, e);
            assert_eq!(majority.ctx.morale_bonus, i64::from(count > 1) + i64::from(banner));
            assert_eq!(majority.ctx.valiant_bonus, i64::from(count > 1));
        }
    }
}

#[test]
fn hive_bond_majority_spores() {
    joined_morale("gf", "Spores", 5, "Hive Bond", false);
}

#[test]
fn hive_bond_majority_firefight() {
    joined_morale("gff", "Spores", 3, "Hive Bond", false);
}

#[test]
fn hive_bond_majority_tie() {
    joined_morale("gff", "Massive Spore", 1, "Hive Bond", false);
}

#[test]
fn hold_the_line_majority_keeps_the_banner() {
    for sys in ["aof", "aofs"] {
        joined_morale(sys, "Infantrymen", 5, "Hold the Line", true);
    }
}

#[test]
fn captured_battle_hardened_needs_a_majority() {
    let mut reg = Registries::new(&repo_root());
    for sys in ["gff", "aofs"] {
        for e in [198, 199] {
            let (_, host) = carrier(e, sys, "mercenaries", "Squad", &[]);
            let (_, hero) = carrier(e, sys, "mercenaries", "Hero", &["Hero", "Battle-Hardened"]);
            let heroes = [TableMember { p: hero, alive: 1 }];
            let mut host = TableMember { p: host, alive: 3 };
            assert_eq!(table_unit_facts(&mut reg, &host, &heroes, false, e).valiant_bonus, 0);
            let want = if e < 199 { (1, "Battle-Hardened".into()) } else { (0, "Banner".into()) };
            assert_eq!(captured_morale(&mut reg, &host, &heroes, e), want, "{sys} {e}");
            host.alive = 0;
            assert_eq!(captured_morale(&mut reg, &host, &heroes, e), (1, "Battle-Hardened".into()));
        }
    }
}
