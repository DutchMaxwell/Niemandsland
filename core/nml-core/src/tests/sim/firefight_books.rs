use super::*;
use crate::combat::{conditional_ap_bonus_vs, CondApTarget};

pub(super) fn carrier(faction: &str, rules: &[&str], weapon: &[&str], epoch: u32) -> UnitStatic {
    let p = profile(faction, rules, weapon);
    UnitStatic::build_for(&mut crate::rules::Registries::new(&repo_root()), &p, epoch)
}

fn profile(faction: &str, rules: &[&str], weapon: &[&str]) -> Profile {
    let mut p = four_unit_line().profiles.list[0].clone();
    p.game_system = "gff".into();
    p.faction_folder = faction.into();
    p.model_count = 2;
    p.wounds_max = vec![1, 1];
    p.special_rules = rules.iter().map(|s| s.to_string()).collect();
    p.weapons = vec![crate::state::Weapon {
        name: "Rifle".into(), range: 24.0, attacks: 1, count: 2, ap: 0,
        rules: weapon.iter().map(|s| s.to_string()).collect(),
    }];
    p
}

fn bonus(u: &UnitStatic, tough: i64, above_half_strength: bool) -> i64 {
    let def = crate::unit::Ctx { tough, above_half_strength, ..Default::default() };
    let target = CondApTarget::of(&def, 24.0);
    u.shoot[0].cond_ap.iter().map(|c| conditional_ap_bonus_vs(c, &target, false, 8.0, false)).sum()
}

#[test]
fn book_199_shortling_destructive_only_above_half() {
    for (epoch, ap) in [(198, 0), (199, 1)] {
        let u = carrier("shortling_federations", &[], &["Destructive"], epoch);
        assert_eq!(bonus(&u, 1, false), 0);
        assert_eq!(bonus(&u, 1, true), ap);
    }
}

#[test]
fn book_199_badland_disintegrate_ignores_regeneration_and_pierces_tough_nine() {
    for (epoch, ap) in [(198, 0), (199, 2)] {
        let u = carrier("badland_nomads", &[], &["Disintegrate"], epoch);
        assert_eq!(bonus(&u, 8, true), 0);
        assert_eq!(bonus(&u, 9, true), ap);
        assert_eq!(u.shoot[0].regen_bypass_rule, if epoch == 199 { "Disintegrate" } else { "" });
    }
}

#[test]
fn book_199_shadow_leagues_get_one_redeployment_in_the_ambush_family() {
    let p = profile("shadow_leagues", &["Ambush Re-Deployment"], &[]);
    assert_eq!(crate::deployment::ambush_redeploy_return_round(&p, true, false, false, false, 1), 2);
    for epoch in [198, 199] {
        let u = UnitStatic::build_for(&mut crate::rules::Registries::new(&repo_root()), &p, epoch);
        assert_eq!(u.ambush_family.re_reserve, epoch == 199);
        assert_eq!(u.ambush_family.re_reserve_uses, i64::from(epoch == 199));
    }
}

#[test]
fn book_199_direct_firefight_weapon_rules_keep_their_effects() {
    for epoch in [198, 199] {
        let goblins = carrier("goblin_reclaimers", &[], &["Hazardous"], epoch);
        assert!(goblins.shoot[0].hazardous);
        assert_eq!(goblins.shoot[0].ap, 4);
        let daemons = carrier("wormhole_daemons_of_change", &[], &["Lacerate"], epoch);
        assert!(daemons.shoot[0].bane);
        assert!(!daemons.shoot[0].bypass_regen);
    }
}
