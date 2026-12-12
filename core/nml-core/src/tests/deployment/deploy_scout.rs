//! `deploy_scout`: the Scout flag the deployment doors take for one unit (`SideUnit.scout`, `deployment::deploy_order`
//! and `deployment::scouts_set_aside`). Book text: GF / AoF v3.6 Scout, "May be set aside before deployment. After all
//! other units are deployed, may be deployed" (the same line in the 3.6.1 army books). The table read it as
//! `SoloController.unit_has_scout` (own rule or item-granted); the core owns that read now.

use crate::deployment::deploy_scout;
use crate::state::Profile;

fn profile(rules: &[&str], grants: &[&str], heroes: &[&[&str]]) -> Profile {
    serde_json::from_value(serde_json::json!({"unit_id": "u", "name": "u", "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": [1], "model_count": 1, "weapons": [], "game_system": "gf", "faction_folder": "dark_brothers",
        "special_rules": rules, "item_grants": grants, "attached_hero_rules": heroes}))
    .unwrap()
}

/// The FROZEN witness of the table's read (`solo_controller.gd unit_has_scout`, origin/main 70356d22b): the base rule
/// name over the unit's own rules (`has_special_rule`) or its item grants. A joined hero is its own unit; its rules
/// never become the host's. The witness outlives the door.
fn table(p: &Profile) -> bool {
    p.special_rules.iter().any(|r| crate::rules::rule_name_matches(r, "Scout"))
        || p.item_grants.iter().any(|r| crate::rules::base_rule_is(r, "Scout"))
}

#[test]
fn the_door_answers_the_tables_scout_for_every_shape() {
    let cases = [
        ("own Scout", profile(&["Scout"], &[], &[])),
        ("own Scout, parametrised", profile(&["Scout(1)"], &[], &[])),
        ("item-granted Scout", profile(&[], &["Scout"], &[])),
        ("item-granted Scout among grants", profile(&["Fearless"], &["Shielded", "Scout"], &[])),
        ("plain unit", profile(&[], &[], &[])),
        ("a bare prefix is another rule", profile(&["Scouts"], &[], &[])),
        ("a Scout Aura is not the rule", profile(&["Scout Aura"], &[], &[])),
        ("a joined hero's Scout is not the host's", profile(&["Fearless"], &[], &[&["Scout"]])),
        ("the host's Scout stands with a hero", profile(&["Scout"], &[], &[&["Fearless"]])),
    ];
    for (tag, p) in cases {
        assert_eq!(deploy_scout(&p), table(&p), "{tag}: door {} vs table {}", deploy_scout(&p), table(&p));
    }
    assert!(deploy_scout(&profile(&["Scout"], &[], &[])), "own Scout is read");
    assert!(deploy_scout(&profile(&[], &["Scout"], &[])), "an item-granted Scout is read");
    assert!(!deploy_scout(&profile(&[], &[], &[&["Scout"]])), "a joined hero's Scout is not the host's");
    assert!(!deploy_scout(&profile(&["Scouts"], &[], &[])), "a bare prefix is not the rule");
}
