//! `EPOCH_174_SPINOFF_361` (Firefight / AoF: Skirmish army books 3.6.1): the skirmish rows of the rules gf / aof re-read at
//! `EPOCH_110_EDITION_361` take the sibling's 3.6.1 edition, because their 3.6.1 skirmish text reads word for word like the
//! sibling's. One case per primitive family, each on a gff or aofs unit, read through the REAL skirmish catalogues: at
//! `CURRENT_RULES_EPOCH` (live from 174) the 3.6.1 stamp, one epoch below 174 (and at 166) the old 3.5.3 skirmish read.
use super::*;
use crate::acts::CURRENT_RULES_EPOCH as LIVE;
use crate::acts::EPOCH_174_SPINOFF_361 as NEW;
use crate::combat::{conditional_ap_bonus_vs, CondApTarget};

const OLD: u32 = NEW - 1;

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":4,"tough":1,"wounds_max":[1,1,1,1,1],"model_count":5,"caster_value":0,
    "base_radius":0.016,"game_system":"SYS","faction_folder":"FAC",
    "special_rules":[RULES],"item_grants":[],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]}}}"#;

fn carrier(system: &str, faction: &str, rule: &str, epoch: u32) -> UnitStatic {
    let tpl = HEADER.replace("SYS", system).replace("FAC", faction).replace("RULES", &format!("\"{rule}\""));
    let header = read_act_header(&tpl).expect("HEADER parses");
    UnitStatic::build_for(&mut Registries::new(&repo_root()), header.profiles.get("carrier").expect("carrier"), epoch)
}

#[test]
fn spinoff_361_stealth_aliases_hold_while_unmoved() {
    for (sys, fac, rule) in [("gff", "change_disciples", "Changebound"), ("gff", "machine_cults", "Machine-Fog"),
                             ("gff", "wormhole_daemons_of_plague", "Screened"), ("aofs", "ghostly_undead", "Empyrean Spirit"),
                             ("aofs", "rift_daemons_of_change", "Changebound")] {
        let new = carrier(sys, fac, rule, LIVE).ctx;
        assert!(new.stealth_alias_unmoved && new.stealth_alias_penalty == 1, "{sys}/{fac} {rule} at the live epoch");
        assert!(!carrier(sys, fac, rule, OLD).ctx.stealth_alias_unmoved, "{sys}/{fac} {rule} one below");
    }
}

#[test]
fn spinoff_361_surge_aliases_need_the_closest_target() {
    for (sys, fac, rule) in [("gff", "blessed_sisters", "Devout"), ("gff", "orc_marauders", "Ferocious"),
                             ("aofs", "orcs", "Ferocious"), ("aofs", "halflings", "Lucky")] {
        let new = carrier(sys, fac, rule, LIVE).shoot[0].clone();
        assert!(new.surge && new.surge_closest, "{sys}/{fac} {rule} at the live epoch");
        assert!(!carrier(sys, fac, rule, OLD).shoot[0].surge_closest, "{sys}/{fac} {rule} one below");
    }
}

#[test]
fn spinoff_361_shred_aliases_need_the_closest_target() {
    for (sys, fac, rule) in [("gff", "infected_colonies", "Infected"), ("gff", "war_disciples", "Warbound"),
                             ("aofs", "ogres", "Destroyer"), ("aofs", "rift_daemons_of_war", "Warbound")] {
        let new = carrier(sys, fac, rule, LIVE).shoot[0].clone();
        assert!(new.shred_alias && new.shred_closest, "{sys}/{fac} {rule} at the live epoch");
        assert!(!carrier(sys, fac, rule, OLD).shoot[0].shred_closest, "{sys}/{fac} {rule} one below");
    }
}

/// (open at 3" vs the closest enemy, open at 12" vs another enemy).
fn versatile_opens(c: Ctx) -> (bool, bool) {
    (Ctx { target_closest: true, ..c }.versatile_gate_open(3.0, 9.0), Ctx { target_closest: false, ..c }.versatile_gate_open(12.0, 9.0))
}

#[test]
fn spinoff_361_versatile_pays_at_the_closest_target() {
    for (sys, fac, rule) in [("gff", "watch_brothers", "Watchborn"), ("gff", "watch_prime_brothers", "Watchborn"),
                             ("aofs", "duchies_of_vinci", "Vinci Tech")] {
        assert_eq!(versatile_opens(carrier(sys, fac, rule, LIVE).ctx), (true, false), "{sys}/{fac} {rule} at the live epoch");
        assert_eq!(versatile_opens(carrier(sys, fac, rule, OLD).ctx), (false, true), "{sys}/{fac} {rule} one below: the gap");
    }
}

/// The rifle's summed conditional AP on a shot from 12", the attacker at / not at the closest enemy.
fn shot_ap(us: &UnitStatic, closest: bool) -> i64 {
    let t = CondApTarget { attacker_closest: closest, ..CondApTarget::of(&Ctx { tough: 1, defense: 4, ..Default::default() }, 24.0) };
    us.shoot[0].cond_ap.iter().map(|c| conditional_ap_bonus_vs(c, &t, false, 12.0, false)).sum()
}

#[test]
fn spinoff_361_havocbound_needs_the_closest_target() {
    for (sys, fac) in [("gff", "havoc_brothers"), ("aofs", "havoc_dwarves"), ("aofs", "havoc_warriors")] {
        let new = carrier(sys, fac, "Havocbound", LIVE);
        assert_eq!((shot_ap(&new, true), shot_ap(&new, false)), (1, 0), "{sys}/{fac} Havocbound at the live epoch");
        let old = carrier(sys, fac, "Havocbound", OLD);
        assert_eq!((shot_ap(&old, true), shot_ap(&old, false)), (1, 1), "{sys}/{fac} Havocbound one below: the 9\" gap");
    }
}

#[test]
fn spinoff_361_targeting_visor_and_buccaneer_become_surge_at_the_closest_target() {
    for (sys, fac, rule) in [("gff", "dao_union", "Targeting Visor"), ("aofs", "sky_city_dwarves", "Buccaneer")] {
        let new = carrier(sys, fac, rule, LIVE).shoot[0].clone();
        assert!(new.surge && new.surge_closest && new.hit_bonus_over9 == 0, "{sys}/{fac} {rule} at the live epoch");
        let old = carrier(sys, fac, rule, OLD).shoot[0].clone();
        assert!(!old.surge && old.hit_bonus_over9 == 1, "{sys}/{fac} {rule} one below: +1 to hit over 9\"");
    }
}

#[test]
fn spinoff_361_knightborn_holds_while_unmoved_and_ignores_spells_on_2_plus() {
    for (sys, fac, rule) in [("gff", "knight_brothers", "Knightborn"), ("gff", "knight_prime_brothers", "Knightborn"),
                             ("aofs", "kingdom_of_angels", "Angelic Blessing")] {
        let new = carrier(sys, fac, rule, LIVE).ctx;
        assert!(new.regen_gate_unmoved && new.regen_target_spell == 2, "{sys}/{fac} {rule} at the live epoch");
        let old = carrier(sys, fac, rule, OLD).ctx;
        assert!(!old.regen_gate_unmoved && old.regen_target_spell == 4, "{sys}/{fac} {rule} one below: 4+ against spells");
    }
}

#[test]
fn spinoff_361_shrouding_holds_while_unmoved_at_the_3_6_1_numbers() {
    // The aliases already read -4" in their skirmish rows; Ranged Shrouding itself still read the 3.5.3 skirmish -6".
    for (sys, fac, rule, old_pen) in [("gff", "custodian_brothers", "Ranged Shrouding", 6.0), ("gff", "dark_brothers", "Darkborn", 4.0),
                                      ("aofs", "war_disciples", "Ranged Shrouding", 6.0), ("aofs", "shadow_stalkers", "Shadowborn", 4.0),
                                      ("aofs", "wood_elves", "Wild Veil", 4.0)] {
        let new = carrier(sys, fac, rule, LIVE).ctx;
        assert!(new.ranged_shrouding && new.ranged_shroud_unmoved, "{sys}/{fac} {rule} at the live epoch");
        assert_eq!(new.ranged_shroud_penalty_in, 4.0, "{sys}/{fac} {rule}: -4\" at the live epoch");
        let old = carrier(sys, fac, rule, OLD).ctx;
        assert!(old.ranged_shrouding && !old.ranged_shroud_unmoved, "{sys}/{fac} {rule} one below: unconditional");
        assert_eq!(old.ranged_shroud_penalty_in, old_pen, "{sys}/{fac} {rule}: its skirmish row one below");
    }
    for (sys, fac) in [("gff", "battle_brothers"), ("gff", "city_runners"), ("aofs", "orcs"), ("aofs", "treasure_hunters")] {
        assert!(carrier(sys, fac, "Melee Shrouding", LIVE).melee_shroud_unmoved, "{sys}/{fac} Melee Shrouding at the live epoch");
        assert!(!carrier(sys, fac, "Melee Shrouding", OLD).melee_shroud_unmoved, "{sys}/{fac} Melee Shrouding one below");
    }
}

#[test]
fn spinoff_361_immobile_may_not_be_moved() {
    for sys in ["gff", "aofs"] {
        assert!(carrier(sys, "jackals", "Immobile", LIVE).unmovable, "{sys} Immobile at the live epoch");
        assert!(carrier(sys, "jackals", "Immobile", crate::acts::EPOCH_174_SPINOFF_361).unmovable, "{sys} Immobile at epoch 174");
        assert!(!carrier(sys, "jackals", "Immobile", OLD).unmovable, "{sys} Immobile one below");
        assert!(!carrier(sys, "jackals", "Immobile", crate::acts::EPOCH_166_BRACE_STACKS).unmovable, "{sys} Immobile at epoch 166");
    }
}

/// GF / AoF stay as they were: the pending epoch changes no mass-battle read (their 3.6.1 edition is live from 110).
#[test]
fn spinoff_361_leaves_the_mass_battle_reads_alone() {
    for (sys, fac, rule) in [("gf", "custodian_brothers", "Ranged Shrouding"), ("gf", "knight_brothers", "Knightborn"),
                             ("aof", "havoc_dwarves", "Havocbound"), ("aof", "halflings", "Lucky")] {
        let (new, old) = (carrier(sys, fac, rule, NEW), carrier(sys, fac, rule, OLD));
        let same_epoch = Ctx { rules_epoch: OLD, ..new.ctx };   // the stamp itself differs by design
        assert_eq!(format!("{:?}{:?}", same_epoch, new.shoot), format!("{:?}{:?}", old.ctx, old.shoot), "{sys}/{fac} {rule}");
    }
}
