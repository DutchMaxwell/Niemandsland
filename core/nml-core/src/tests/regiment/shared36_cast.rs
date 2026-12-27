//! Z4c (Regiments 3.6.1): pins of the shared 3.6.1 casting rules as they reach an AoF: Regiments (`aofr`) unit at
//! `CURRENT_RULES_EPOCH`. Book: AoF: Regiments Advanced Rules v3.6.1 (ADV, the print-friendly text's line numbers cited
//! per test).
use super::*;
use super::shared36_support::*;
use crate::activation::{order_check, step_activation, ActStep, CastInput, Input};
use crate::rules::Registries;
use crate::spell::{cast_target, CAST_BASE_TARGET};
use crate::terrain::Terrain;

/// ADV 1255-1277, Caster(X): +X tokens per round capped at 6 (including while waiting in reserve/Ambush), must cast
/// before attacking, base 4+ target, +/-1 per token from models within 18" (excluded past 18").
#[test]
fn caster_refills_to_cap_6_even_in_reserve_casts_before_attacking_and_uses_18_in_aura() {
    let main_caster = aofr_profile("a", 4, 4, 1, 3, vec![], &["Caster(3)"], 3, vec![]);
    let ally_caster = aofr_profile("ah", 4, 4, 1, 3, vec![], &["Caster(2)"], 2, vec![]);
    let foe_caster = aofr_profile("b", 4, 4, 1, 3, vec![], &["Caster(2)"], 2, vec![]);
    let (mut st, statics) = board(
        [main_caster, ally_caster, foe_caster, empty_profile("bh")],
        [vec![[0.0, 0.0]], vec![[18.95, 0.0]], vec![[18.95, 0.0]], vec![]],
        false,
        false,
    );

    // Round refill + cap 6 + reserve (dormant) still refills.
    st.casts = vec![0, 0, 0, 0];
    st.dormant[1] = true; // ally waiting in Ambush/reserve
    crate::round::begin_round(&statics, &mut st, Some(1));
    assert_eq!((st.casts[0], st.casts[1]), (3, 2), "round refill grants X tokens on-table and in reserve");
    crate::round::begin_round(&statics, &mut st, Some(1));
    assert_eq!(st.casts[0], 6, "second refill reaches cap 6");
    crate::round::begin_round(&statics, &mut st, Some(1));
    assert_eq!(st.casts[0], 6, "tokens never exceed 6");

    // Must cast before attacking (first die).
    let cast_in = CastInput { seq: 0, caster: "a".into(), spell: "Stinging Spider".into(), targets: vec!["b".into()], base: 4, threshold: 1, ..Default::default() };
    let bad = order_check(
        "a",
        &[
            Input::Begin,
            Input::Intent { kind: HOLD, shoot: Some("b".into()), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None },
            Input::Faces(vec![4]),
            Input::Cast(cast_in),
        ],
    );
    assert_eq!(bad, Err((3, "a cast after the first die".to_string())), "casting after attacking is refused");

    // Base 4+ and +/-1 per token clamped to [2, 6].
    assert_eq!((cast_target(CAST_BASE_TARGET, 0, 0), cast_target(4, 2, 0), cast_target(4, 0, 2)), (4, 2, 6));

    // 18" friendly boost and enemy interference aura (base-edge gap: x=19" with 0.5" radii == exact 18.0").
    st.dormant[1] = false;
    let los = vec![true; 4];
    assert_eq!(caster_boost_pool(&statics, &st, 0, 0, &los, seams_now()).len(), 1, "friendly caster at 18\" is in boost pool");
    assert_eq!(interference_pool(&statics, &st, 0, 0, &los, seams_now()).len(), 1, "enemy caster at 18\" is in interference pool");

    // Move both to 19" edge gap (> 18"): both excluded.
    st.positions[1] = vec![[20.0 * IN2M, 0.0, 0.0]];
    st.positions[2] = vec![[20.0 * IN2M, 0.0, 0.0]];
    assert!(caster_boost_pool(&statics, &st, 0, 0, &los, seams_now()).is_empty(), "friendly caster past 18\" excluded");
    assert!(interference_pool(&statics, &st, 0, 0, &los, seams_now()).is_empty(), "enemy caster past 18\" excluded");
}

/// ADV 1261-1263, Caster(X): may try casting one or more spells per activation, but only one try per spell.
#[test]
fn caster_may_only_try_each_spell_once_per_activation() {
    let caster = aofr_profile("a", 4, 4, 1, 3, vec![], &["Caster(3)"], 3, vec![]);
    let target = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let (mut st, statics) = aofr_duel(caster, target, 5.0);
    st.casts[0] = 4;
    let open = Terrain::default();
    let cast = |seq: i64| {
        Input::Cast(CastInput {
            seq,
            caster: "a".into(),
            spell: "Stinging Spider".into(),
            targets: vec!["b".into()],
            base: 4,
            threshold: 1,
            ..Default::default()
        })
    };
    let step = step_activation(&statics, &st, "a", &open, seams_now(), &[Input::Begin, Input::Casts, cast(0), cast(1)], true);
    assert!(
        matches!(step, ActStep::Refused { index: 3, .. }),
        "second try of the same spell in one activation must be Refused, got {step:?}"
    );
}

/// ADV 1475-1476, Spell Amplifier: weapon-borne Spell Amplifier grants +1 to casting rolls (4+ -> 3+).
#[test]
fn spell_amplifier_grants_plus_one_to_casting_rolls() {
    let caster = aofr_profile(
        "a",
        4,
        4,
        1,
        3,
        vec![weapon("Shaman Staff", 0.0, 1, 1, 0, &["Spell Amplifier"])],
        &["Caster(2)"],
        2,
        vec![],
    );
    let target = aofr_profile("b", 4, 4, 5, 1, vec![], &[], 0, vec![]);
    let (mut st, statics) = aofr_duel(caster, target, 5.0);
    st.casts[0] = 2;
    assert_eq!(statics[0].spell_amplifier_casting_mod, 1, "Spell Amplifier stamps +1 casting mod");

    let c = CastInput {
        seq: 0,
        caster: "a".into(),
        spell: "Stinging Spider".into(),
        targets: vec!["b".into()],
        base: 4,
        threshold: 1,
        ..Default::default()
    };
    // Forced cast die [3] succeeds at 3+ (4+ lowered by +1 Spell Amplifier); 3 damage hits saved by [4, 4, 4].
    let mut tray = Tray::supplied(vec![vec![3], vec![4, 4, 4]]);
    let mut shot = ShootResult::default();
    let end = tray_cast(&statics, &mut st, 0, &c, &[("a".into(), 1)], Cover::Recorded(None), seams_now(), &mut tray, &mut shot);
    assert_eq!(end, CastEnd::Landed, "roll of 3 lands at 3+ with Spell Amplifier");
    assert_eq!(shot.rolls[0].target, 3, "cast roll target lowered from 4+ to 3+");
}

/// The 3.6.1 spell map at `PENDING_EPOCH_AOFR_SPELLS` (217) must win on a warm cache in either
/// direction: old then new and new then old on the same `Registries` instance.
#[test]
fn aofr_spell_cache_switches_in_both_orders() {
    let ep = crate::acts::PENDING_EPOCH_AOFR_SPELLS;
    let root = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    let kind = |reg: &mut Registries, epoch: u32| {
        reg.set_rules_epoch(epoch);
        reg.spells_for("aofr", "change_disciples")
            .iter()
            .find(|s| s.name == "Shifting Form")
            .expect("Shifting Form")
            .effect_kind
            .clone()
    };
    let mut old_first = Registries::new(&root);
    assert_eq!(kind(&mut old_first, ep - 1), "debuff", "old cache first");
    assert_eq!(kind(&mut old_first, ep), "utility", "then 3.6.1");
    let mut new_first = Registries::new(&root);
    assert_eq!(kind(&mut new_first, ep), "utility", "3.6.1 cache first");
    assert_eq!(kind(&mut new_first, ep - 1), "debuff", "then old");
}
