//! A picking skirmish aura's recipients (`PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS`): the bearer's unit and up to two
//! picked friendly units get X. A picked unit carries "<X> (aura)"; for the names whose bare X has no row in the
//! faction's map, and for Ravage Aura's rated grant, the recipient got nothing. From the epoch it gets the bearer's own
//! numbers; the bearer's own unit, which also carries the import's bare X, is not counted twice.
use super::*;
use crate::acts::PENDING_EPOCH_SKIRMISH_AURA_RECIPIENTS as E;

const OLD: u32 = E - 1;
// The gate is pending: no released record is stamped at it.
const _: () = assert!(E > crate::acts::CURRENT_RULES_EPOCH);

fn carrier(system: &str, faction: &str, rules: &[&str], epoch: u32) -> UnitStatic {
    let printed = rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
    let tpl = AMBUSH_FAMILY_HEADER
        .replace("\"special_rules\":[]", &format!("\"special_rules\":[{printed}]"))
        .replace("\"game_system\":\"gf\"", &format!("\"game_system\":\"{system}\""))
        .replace("\"faction_folder\":\"robot_legions\"", &format!("\"faction_folder\":\"{faction}\""))
        .replace(RIFLE_ONLY, RIFLE_AND_BLADE);
    let header = read_act_header(&tpl).expect("carrier header parses");
    let mut reg = Registries::new(&repo_root());
    UnitStatic::build_for(&mut reg, header.profiles.get("carrier").expect("carrier"), epoch)
}

/// A pure recipient (it carries only the grant) at `epoch`.
fn recipient(system: &str, faction: &str, x: &str, epoch: u32) -> UnitStatic {
    carrier(system, faction, &[&format!("{x} (aura)")], epoch)
}

#[test]
fn a_picked_unit_gets_the_aura_from_the_epoch() {
    for epoch in [OLD, E] {
        let on = i64::from(epoch >= E);
        let b = recipient("gff", "battle_brothers", "Bravery", epoch);
        assert_eq!((b.ctx.morale_bonus, b.ctx.bravery_bonus), (on, on), "Bravery at {epoch}");
        // Courage: before the epoch a silent loss - no row, no note, nothing played.
        assert_eq!(recipient("gff", "battle_brothers", "Courage", epoch).ctx.morale_bonus, on, "Courage at {epoch}");
        assert_eq!(recipient("aofs", "ogres", "Bravery", epoch).ctx.morale_bonus, on, "aofs Bravery at {epoch}");
        assert_eq!(recipient("aofs", "halflings", "Precision Fighter", epoch).ctx.melee_hit_bonus, on, "Precision Fighter at {epoch}");
        assert_eq!(recipient("gff", "alien_hives", "Increased Shooting Range", epoch).royal_legion_range_in, 6.0 * on as f64, "range at {epoch}");
        assert_eq!(recipient("aofs", "goblins", "Rapid Charge", epoch).royal_legion_charge_in, 4.0 * on as f64, "Rapid Charge at {epoch}");
        assert_eq!(recipient("gff", "wormhole_daemons_of_plague", "Ravage", epoch).ctx.ravage, on, "Ravage(+1) at {epoch}");
    }
    // Shred when Shooting has no single stamp: the recipient's build differs from a unit without the grant.
    let plain = |e| format!("{:?}", carrier("aofs", "change_disciples", &[], e));
    let shred = |e| format!("{:?}", recipient("aofs", "change_disciples", "Shred when Shooting", e));
    assert_eq!(shred(OLD), plain(OLD), "Shred when Shooting plays nothing below the epoch");
    assert_ne!(shred(E), plain(E), "Shred when Shooting reaches the recipient from the epoch");
}

/// The bearer's unit reads its aura row and also carries the import's bare X: the epoch adds nothing on top.
#[test]
fn the_bearers_own_unit_is_not_counted_twice() {
    for (system, faction, x) in [("aofs", "goblins", "Rapid Charge"), ("gff", "alien_hives", "Increased Shooting Range"),
        ("gff", "battle_brothers", "Bravery"), ("aofs", "halflings", "Precision Fighter"), ("aofs", "change_disciples", "Shred when Shooting")] {
        let aura = format!("{x} Aura");
        // The build stamps its own epoch twice; everything else must match.
        let bearer = |e: u32| format!("{:?}", carrier(system, faction, &[&aura, x, "Hero"], e)).replace(&format!("rules_epoch: {e}"), "rules_epoch: _");
        assert_eq!(bearer(E), bearer(OLD), "{system} {aura} bearer at {E}");
    }
}
