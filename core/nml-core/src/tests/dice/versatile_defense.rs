use super::*;

fn target(epoch: u32) -> Ctx {
    Ctx { rules_epoch: epoch, round: 1, guarded: true, guarded_name: "Versatile Defense", ..defender(6, 10) }
}

fn shoot(def: &Ctx, groups: &[ShootProfile], shots: &[i64]) -> ShootResult {
    let att = Ctx { rules_epoch: def.rules_epoch, ..shooter(3) };
    let keep: Vec<_> = (0..groups.len()).collect();
    let guns = [Shooter { profiles: groups, keep: &keep, attacks: shots, att: &att, owner: "Striker" }];
    resolve_volley_with_tray(&guns, def, "Target", 6.0, 6.0, true, true, true, true, &mut Tray::seeded(3))
}

fn hits(result: &ShootResult) -> Vec<i64> {
    result.rolls.iter().filter(|r| r.kind == "attack").map(|r| r.target).collect()
}

#[test]
fn versatile_defense_reduces_hits_when_armour_would_still_need_a_six() {
    let guns = [ShootProfile { ap: 4, ..rifle(10) }];
    assert_eq!(hits(&shoot(&target(198), &guns, &[10])), [3]);
    let result = shoot(&target(199), &guns, &[10]);
    assert_eq!(hits(&result), [4], "{:?}", result.log);
    assert_eq!(result.log.iter().filter(|l| l.contains("Versatile Defense") && l.contains("-1")).count(), 1);
}

#[test]
fn one_pick_for_both_weapons_then_pick_again_on_the_next_attack() {
    // At Q3+ against Def3+ plain rifles favour the save, AP(4) favours the hit penalty.
    let def = Ctx { defense: 3, ..target(199) };
    let guns = [rifle(1), ShootProfile { ap: 4, ..rifle(1) }];
    let armour = shoot(&def, &guns, &[10, 1]);
    assert_eq!(hits(&armour), [3, 3]);
    assert_eq!(armour.log.iter().filter(|l| l.contains("Versatile Defense") && l.contains("+1 Defense")).count(), 1);
    let dodge = shoot(&def, &guns, &[1, 10]);
    assert_eq!(hits(&dodge), [4, 4]);
    assert_eq!(dodge.log.iter().filter(|l| l.contains("Versatile Defense")).count(), 1);
}

#[test]
fn tie_keeps_the_save_movement_loses_both_and_unstoppable_ignores_the_penalty() {
    let tie = shoot(&Ctx { defense: 5, ..target(199) }, &[rifle(8)], &[8]);
    assert_eq!(hits(&tie), [3]);
    assert!(tie.log.iter().any(|l| l.contains("+1 Defense")));
    let gun = ShootProfile { ap: 4, ..rifle(8) };
    let moved = shoot(&Ctx { act_moved_round: 1, ..target(199) }, std::slice::from_ref(&gun), &[8]);
    assert_eq!(hits(&moved), [3]);
    assert!(!moved.log.iter().any(|l| l.contains("Versatile Defense")));
    let mixed = shoot(&target(199), &[gun.clone(), ShootProfile { unstoppable: true, ..gun }], &[8, 8]);
    assert_eq!(hits(&mixed), [4, 3]);
}

#[test]
fn one_pick_per_melee_strike() {
    let att = Ctx { rules_epoch: 199, ..shooter(3) };
    let swords = [ShootProfile { ap: 4, ..blade(5) }, blade(1)];
    let strikers = [Shooter { profiles: &swords, keep: &[0, 1], attacks: &[5, 1], att: &att, owner: "Striker" }];
    let r = resolve_melee_with_tray(&strikers, &target(199), "Guard", true, true, true, &mut Tray::seeded(3));
    assert_eq!(hits(&r), [4, 4], "{:?}", r.rolls);
    assert_eq!(r.log.iter().filter(|l| l.contains("Versatile Defense")).count(), 1);
}

/// RED: the picked -1 was taken for a negative bonus, so an Unstoppable weapon kept it. It ignores the -1 and keeps a +1 that
/// stands on the target; the plain weapon beside it gets both.
#[test]
fn an_unstoppable_weapon_ignores_the_picked_penalty_and_keeps_a_bonus_on_the_target() {
    for (bonus, want) in [(0, vec![4, 3]), (1, vec![3, 2])] {
        let def = Ctx { vs_hit_mod: bonus, ..target(199) };
        let gun = ShootProfile { ap: 4, ..rifle(8) };
        let volley = shoot(&def, &[gun.clone(), ShootProfile { unstoppable: true, ..gun }], &[8, 8]);
        assert_eq!(hits(&volley), want, "shot, bonus {bonus}: {:?}", volley.log);
        let att = Ctx { rules_epoch: 199, ..shooter(3) };
        let sword = ShootProfile { ap: 4, ..blade(8) };
        let swords = [sword.clone(), ShootProfile { unstoppable: true, ..sword }];
        let strikers = [Shooter { profiles: &swords, keep: &[0, 1], attacks: &[8, 8], att: &att, owner: "Striker" }];
        let strike = resolve_melee_with_tray(&strikers, &def, "Guard", true, true, true, &mut Tray::seeded(3));
        assert_eq!(hits(&strike), want, "strike, bonus {bonus}: {:?}", strike.log);
    }
}
