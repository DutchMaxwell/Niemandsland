use super::*;

#[test]
fn book_199_hidden_syndicates_get_one_redeployment_in_the_ambush_family() {
    let p = boost_carrier("aofs", "hidden_syndicates", &["Ambush Re-Deployment"]);
    assert_eq!(crate::deployment::ambush_redeploy_return_round(&p, true, false, false, false, 1), 2);
    for epoch in [198, 199] {
        let u = UnitStatic::build_for(&mut crate::rules::Registries::new(&repo_root()), &p, epoch);
        assert_eq!(u.ambush_family.re_reserve, epoch == 199);
        assert_eq!(u.ambush_family.re_reserve_uses, i64::from(epoch == 199));
    }
}

#[test]
fn book_199_crazed_zealots_keep_their_ravage_dice() {
    let p = boost_carrier("aofs", "crazed_zealots", &["Ravage(2)"]);
    for epoch in [198, 199] {
        let u = UnitStatic::build_for(&mut crate::rules::Registries::new(&repo_root()), &p, epoch);
        assert_eq!(u.ctx.ravage, 2);
    }
}

#[test]
fn book_199_aofs_keeps_direct_weapon_rules() {
    let mut reg = crate::rules::Registries::new(&repo_root());
    let mut goblin = boost_carrier("aofs", "goblins", &[]);
    goblin.weapons[0].rules.push("Hazardous".into());
    let mut daemon = boost_carrier("aofs", "rift_daemons_of_change", &[]);
    daemon.weapons[0].rules.push("Lacerate".into());
    for epoch in [198, 199] {
        let gun = &UnitStatic::build_for(&mut reg, &goblin, epoch).shoot[0];
        assert!(gun.hazardous);
        assert_eq!(gun.ap, 4);
        let claw = &UnitStatic::build_for(&mut reg, &daemon, epoch).shoot[0];
        assert!(claw.bane);
        assert!(!claw.bypass_regen);
    }
}
