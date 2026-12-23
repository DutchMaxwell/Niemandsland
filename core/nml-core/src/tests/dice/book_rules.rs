use super::*;

#[test]
fn book_199_skirmish_zashya_gains_good_fighter_in_melee_only() {
    let header = read_act_header(C2_HEADER).unwrap();
    let mut p = header.profiles.get("good_fighter").unwrap().clone();
    p.name = "Zashya".into();
    p.game_system = "aofs".into();
    p.faction_folder = "human_empire".into();
    p.quality = 5;
    let mut reg = Registries::new(&repo_root());
    for (epoch, target) in [(198, 5), (199, 4)] {
        let us = UnitStatic::build_for(&mut reg, &p, epoch);
        let def = defender(4, 5);
        let strikers = [striker(&us.melee, &[0], &[2], &us.ctx)];
        for charging in [false, true] {
            let out = resolve_melee_with_tray(
                &strikers, &def, "Target", charging, true, true, &mut Tray::seeded(27),
            );
            assert_eq!(out.rolls[0].target, target, "epoch {epoch}, charging {charging}");
        }
        let shot = resolve_shooting_with_tray(
            &us.shoot, &[0], &[1], &us.ctx, &def, 12.0, &mut Tray::seeded(27),
        );
        assert_eq!(shot.rolls[0].target, 5, "no shooting bonus at {epoch}");
    }
}

#[test]
fn book_199_shielded_still_improves_each_save_by_exactly_one() {
    let header = read_act_header(C2_HEADER).unwrap();
    let mut p = header.profiles.get("plain").unwrap().clone();
    p.special_rules.push("Shielded".into());
    let mut reg = Registries::new(&repo_root());
    for (system, book, name, defense) in [
        ("aof", "deep_sea_elves", "Giant Crabs", 4),
        ("aofs", "deep_sea_elves", "Giant Crab", 4),
        ("aofs", "merchant_unions", "Merchant Master Armorer", 5),
    ] {
        p.game_system = system.into();
        p.faction_folder = book.into();
        p.name = name.into();
        p.defense = defense;
        for epoch in [198, 199] {
            let us = UnitStatic::build_for(&mut reg, &p, epoch);
            let out = resolve_shooting_with_tray(
                &[rifle(16)], &[0], &[16], &shooter(4), &us.ctx, 12.0, &mut Tray::seeded(27),
            );
            assert_eq!(out.rolls[1].target, defense - 1, "{name} at {epoch}");
        }
    }
}
