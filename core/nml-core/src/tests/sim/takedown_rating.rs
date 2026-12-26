use super::*;

fn carrier(
    st: &State,
    system: &str,
    faction: &str,
    rules: &[&str],
    items: &[&str],
    epoch: u32,
) -> UnitStatic {
    let mut p = st.profiles.list[1].clone();
    p.name = "Hunter".into();
    p.game_system = system.into();
    p.faction_folder = faction.into();
    p.special_rules = rules.iter().map(|s| s.to_string()).collect();
    p.item_grants = items.iter().map(|s| s.to_string()).collect();
    p.weapons.clear();
    p.model_count = 1;
    p.wounds_max = vec![1];
    let mut reg = crate::rules::Registries::new(&repo_root());
    UnitStatic::build_for(&mut reg, &p, epoch)
}

#[test]
fn printed_upgraded_and_granted_ratings_make_one_group_at_the_written_value() {
    let (st, _) = buff_line();
    for (system, book, name, x) in [
        ("gf", "ratmen_clans", "Takedown Shot", 1),
        ("aof", "ogres", "Takedown Strike", 1),
        ("gff", "ratmen_clans", "Takedown Shot", 2),
        ("gff", "ratmen_clans", "Takedown Strike", 2),
        ("aofs", "dark_elves", "Takedown Strike", 2),
        ("aofs", "dark_elves", "Takedown Strike", 3),
    ] {
        let rated = format!("{name}({x})");
        for (rules, items) in [
            (vec![rated.as_str()], vec![]),
            (vec![], vec![rated.as_str()]),
            (vec![name], vec![rated.as_str()]),
        ] {
            let us = carrier(&st, system, book, &rules, &items, 199);
            let groups: Vec<_> = us
                .shoot
                .iter()
                .chain(&us.melee)
                .filter(|p| p.name == name)
                .collect();
            assert_eq!(groups.len(), 1);
            assert_eq!(groups[0].attacks, x, "{system} {rules:?} {items:?}");
        }
    }
}

fn joined_bonus(melee: bool) {
    for (epoch, count, text) in [(198, 1, "one extra attack"), (199, 2, "2 extra attacks")] {
        let (mut st, mut stats) = buff_line();
        stats[1] = if melee {
            carrier(
                &st,
                "aofs",
                "dark_elves",
                &[],
                &["Takedown Strike(2)"],
                epoch,
            )
        } else {
            carrier(
                &st,
                "gff",
                "ratmen_clans",
                &["Takedown Shot(2)"],
                &[],
                epoch,
            )
        };
        let seams = Seams {
            hero_attach: true,
            rules_epoch: epoch,
            ..Default::default()
        };
        let mut sc = Scratch::default();
        member_profiles_of(&stats, &st, 0, melee, 5.0, seams, &mut sc);
        assert_eq!(sc.attacks.last(), Some(&count), "computer estimate");
        let mut tray = Tray::supplied(vec![
            vec![1; sc.attacks[0] as usize],
            vec![1; count as usize],
        ]);
        let mut shot = ShootResult::default();
        if melee {
            st.positions[2] = vec![[1.5 * IN2M, 0.0, 0.0]; 3];
            strike_phase(
                &stats,
                &mut st,
                0,
                2,
                false,
                0.0,
                seams,
                &mut tray,
                &mut shot,
                StrikeSet::All,
                Cover::Recorded(None),
            );
        } else {
            (_, shot) = resolve_stochastic_tray_on_board(
                &stats,
                &st,
                &Action {
                    kind: HOLD,
                    ..rush_shoot("b")
                },
                &Terrain::default(),
                seams,
                &mut GodotRng::new(0),
                &mut tray,
            )
            .unwrap();
        }
        let dice: Vec<_> = shot
            .rolls
            .iter()
            .filter(|r| r.kind == "attack" && r.target == 2)
            .map(|r| r.count)
            .collect();
        assert_eq!(dice, [count]);
        let line = format!("Hunter makes {text} at Quality 2+");
        assert!(shot.log.iter().any(|l| l.contains(&line)), "{:?}", shot.log);
        assert!(tray.all_lines().iter().any(|l| l.text.contains(&line)));
    }
}

#[test]
fn firefight_hero_shot_estimate_dice_and_log() {
    joined_bonus(false);
}

#[test]
fn skirmish_hero_strike_estimate_dice_and_log() {
    joined_bonus(true);
}
