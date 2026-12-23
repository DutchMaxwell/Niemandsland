//! Marks and picks the books place "before attacking": they happen in every activation with a legal enemy in range and sight,
//! whatever the unit then attacks, also on a Hold without a shot.
use super::*;
use crate::acts::CURRENT_RULES_EPOCH;
use crate::state::{Profile, Weapon};

/// A one-model unit of `system` whose only rule is `rule`, built off the shipped registry.
fn bearer_of(system: &str, faction: &str, rule: &str) -> UnitStatic {
    let p = Profile {
        cost: 0, unit_id: "a".into(), name: "a".into(), quality: 4, defense: 4, tough: 1, wounds_max: vec![1], model_count: 1,
        weapons: vec![Weapon { name: "Rifle".into(), range: 24.0, attacks: 2, count: 1, ap: 0, rules: vec![] }],
        special_rules: vec![rule.into()], command_picks: Vec::new(), aura_picks: Default::default(), caster_value: 0,
        base_radius: 0.0, base_shape: String::new(), base_w_mm: 0.0, base_d_mm: 0.0, game_system: system.into(),
        faction_folder: faction.into(), item_grants: vec![], attached_hero_rules: vec![], move_bands: MoveBands::default(),
    };
    let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    UnitStatic::build_for(&mut reg, &p, CURRENT_RULES_EPOCH)
}

/// "a" holds and shoots nothing; "b" is the enemy 12" away.
fn hold(st: &State, statics: &[UnitStatic]) -> (State, ShootResult) {
    let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: None, charge: None, patient: false, split: None };
    let mut tray = Tray::seeded(9);
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, tray_exact: true, ..Seams::default() };
    let terrain = crate::terrain::Terrain::default();
    resolve_stochastic_tray_on_board(statics, st, &action, &terrain, seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap()
}

#[test]
fn piercing_shooting_mark_is_placed_before_attacking_and_pays_the_next_shooter() {
    let (st, mut statics) = buff_line();
    statics[0].utility_buffs = bearer_of("aofs", "furious_tribes", "Piercing Shooting Mark").utility_buffs;
    let (after, shot) = hold(&st, &statics);
    let shooter = |s: &State| format!("{:?}", ctx_live_vs(Ctx::default(), &statics, s, 1, 2, false, CURRENT_RULES_EPOCH));
    assert_ne!(shooter(&after), shooter(&st), "a friendly shooter gains AP on the marked enemy: {:?}", shot.log);
}

#[test]
fn spell_drain_picks_before_attacking_also_on_a_hold() {
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = bearer_of("aof", "beastmen", "Spell Drain").utility_buffs;
    st.casts[2] = 3;
    let (_, shot) = hold(&st, &statics);
    assert!(shot.log.iter().any(|l| l.starts_with("Spell Drain:")), "no drain without a shot at the enemy: {:?}", shot.log);
}
