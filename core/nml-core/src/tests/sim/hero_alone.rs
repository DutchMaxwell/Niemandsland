//! A joined Hero whose unit has no own model left is the unit: its rules that happen before attacking, and its spells, go on.
use super::*;
use crate::acts::{EPOCH_199_MARK_GRANTS, EPOCH_198_GRANT_SCOPE};
use crate::state::Weapon;

/// A one-model Hero named "ah" of `system` with `rules`, built off the shipped registry.
fn hero(system: &str, faction: &str, rules: &[&str], epoch: u32) -> UnitStatic {
    let p = Profile {
        cost: 0, unit_id: "ah".into(), name: "ah".into(), quality: 4, defense: 4, tough: 3, wounds_max: vec![3], model_count: 1,
        weapons: vec![Weapon { name: "Rifle".into(), range: 24.0, attacks: 2, count: 1, ap: 0, rules: vec![] }],
        special_rules: std::iter::once("Hero").chain(rules.iter().copied()).map(String::from).collect(),
        command_picks: Vec::new(), aura_picks: Default::default(), caster_value: 0,
        base_radius: 0.0, base_shape: String::new(), base_w_mm: 0.0, base_d_mm: 0.0, game_system: system.into(),
        faction_folder: faction.into(), item_grants: vec![], attached_hero_rules: vec![], move_bands: MoveBands::default(),
    };
    let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    UnitStatic::build_for(&mut reg, &p, epoch)
}

/// "a" activates and holds: its Hero "ah" stands `gap` inches from the enemy "b" (base centre to centre). `own` keeps the
/// unit's own models alive, else they are gone.
fn activate(ah: UnitStatic, epoch: u32, own: bool, gap: f64, prep: impl Fn(&mut State)) -> (State, State, ShootResult) {
    let (mut st, mut statics) = buff_line();
    statics[1] = ah;
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.round = 1;
    st.positions[1] = vec![[12.0 * IN2M - gap * IN2M, 0.0, 0.0]];
    (st.alive[1], st.wounds[1]) = (1, vec![1]);
    if !own {
        (st.alive[0], st.wounds[0], st.positions[0]) = (0, vec![], vec![]);
        Rc::make_mut(&mut st.radii)[0] = vec![];
    }
    prep(&mut st);
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, cast_fold: true, cast: true, ..Seams::default() };
    let terrain = crate::terrain::Terrain::default();
    let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &buff_action(None), &terrain, seams,
        &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
    (st, after, shot)
}

/// What `rule` did, for a Hero with own models beside it, alone from 199, and alone in an older record.
fn three(system: &str, faction: &str, rule: &str, gap: f64, did: impl Fn(&State, &State, &ShootResult) -> bool) -> [bool; 3] {
    [(EPOCH_199_MARK_GRANTS, true), (EPOCH_199_MARK_GRANTS, false), (EPOCH_198_GRANT_SCOPE, false)].map(|(epoch, own)| {
        let (before, after, shot) = activate(hero(system, faction, &[rule], epoch), epoch, own, gap, |_| {});
        did(&before, &after, &shot)
    })
}

#[test]
fn a_hero_alone_mends() {
    assert_eq!(three("aof", "saurians", "Mend", 12.0, |b, a, _| a.wounds[1][0] > b.wounds[1][0]), [true, true, false]);
}

#[test]
fn a_hero_alone_makes_its_surprise_attack() {
    let did = |_: &State, a: &State, s: &ShootResult| a.surprise_attack_used[1] && s.rolls.iter().any(|r| r.owner == "ah");
    assert_eq!(three("gf", "human_inquisition", "Surprise Attack(2)", 6.0, did), [true, true, false]);
}

#[test]
fn a_hero_alone_places_its_precision_debuff() {
    let did = |_: &State, a: &State, _: &ShootResult| a.buffs[2].iter().any(|b| &*b.name == "Precision Debuff");
    assert_eq!(three("gf", "alien_hives", "Precision Debuff", 12.0, did), [true, true, false]);
}

#[test]
fn a_hero_alone_uses_its_mind_control() {
    let did = |_: &State, _: &State, s: &ShootResult| s.log.iter().any(|l| l.contains("Mind Control"));
    assert_eq!(three("gf", "jackals", "Mind Control", 12.0, did), [true, true, false]);
}

/// The Hero casts its own list with its own tokens: the reach runs from the Hero, and a friendly spell lands on the Hero.
#[test]
fn a_hero_alone_casts_from_where_it_stands() {
    let spell = |kind: &str| crate::rules::Spell {
        name: "own spell".into(), status: "modeled".into(), threshold: 1, range_in: 12.0, target_count: 1, effect_kind: kind.into(),
        effect_hits: 3, grants_rule: if kind == "buff" { "Regeneration".into() } else { String::new() }, ..Default::default()
    };
    let cast = |kind: &str, epoch: u32, gap: f64| {
        let mut ah = hero("gf", "alien_hives", &["Caster(2)"], epoch);
        (ah.is_caster, ah.spells) = (true, vec![spell(kind)]);
        let (_, after, _) = activate(ah, epoch, false, gap, |st| st.casts[1] = 2);
        (after.casts[1], after.cast_events.len(), after.buffs[0].len(), after.buffs[1].len())
    };
    let (left, events, _, _) = cast("damage", EPOCH_199_MARK_GRANTS, 10.0);
    assert!(left < 2 && events > 0, "the Hero casts and pays: {left} left, {events} events");
    assert_eq!(cast("damage", EPOCH_199_MARK_GRANTS, 20.0), (2, 0, 0, 0), "out of the Hero's reach");
    assert_eq!(cast("damage", EPOCH_198_GRANT_SCOPE, 10.0), (2, 0, 0, 0), "an older record keeps its result");
    let (left, _, unit, own) = cast("buff", EPOCH_199_MARK_GRANTS, 10.0);
    assert!(left < 2 && unit == 0 && own > 0, "the friendly spell lands on the Hero: {left} left, unit {unit}, Hero {own}");
}

/// What the table's sight question counts for a unit that is only its joined Hero: the Hero, from 199. The question for the
/// unit's own models alone finds none.
#[test]
fn a_hero_alone_sees_for_its_unit() {
    use crate::sight::{sighted_in_snapshot, SightAsk, SnapModel};
    let model = |x: f64, member: usize| SnapModel { p: [x * IN2M, 0.0, 0.0], r: 0.016, member, ..SnapModel::default() };
    let count = |chain: &[SnapModel], rules_epoch: u32, own_models_only: bool| {
        let ask = SightAsk { reach_in: 12.0, rules_epoch, own_models_only, ..SightAsk::default() };
        sighted_in_snapshot(chain, &[model(10.0, 0)], &ask, &[], &[], |_| false, None)
    };
    let alone = [model(0.0, 1)];
    assert_eq!([199, 198].map(|epoch| count(&alone, epoch, false)), [1, 0]);
    assert_eq!(count(&alone, 199, true), 0, "the unit's own models");
    assert_eq!(count(&[model(0.0, 0), model(0.0, 0), model(0.0, 1)], 199, false), 2, "beside own models the Hero adds nothing");
}

/// A unit that is only its joined Hero is a spell target from 199; one without any base is none.
#[test]
fn a_hero_alone_is_a_spell_target() {
    use crate::combat::ContactBase;
    let unit = |side: i64, x: f64, alive: bool, bases: usize| SpellUnit { side, alive,
        bases: vec![ContactBase { at: [x * IN2M, 0.0, 0.0], foot: crate::geom::Footprint::Round(0.016) }; bases], ..Default::default() };
    let rows = [unit(1, 0.0, true, 1), unit(2, 8.0, false, 1), unit(2, 9.0, false, 0), unit(1, 5.0, false, 1)];
    let targets = |friendly: bool, epoch: u32| table_spell_targets(&rows,
        &TableCast { caster: 0, own: 1, other: 2, friendly, range_in: 12.0, needs_los: true, epoch }, |_, _| true);
    assert_eq!([199, 198].map(|epoch| targets(false, epoch)), [vec![1], vec![]]);
    assert_eq!([199, 198].map(|epoch| targets(true, epoch)), [vec![0, 3], vec![0]]);
}

/// The table's cast at a unit that is only its joined Hero is a cast at the Hero: it saves on its own Defense, takes the wounds,
/// tests on its own Quality and gets the blessing. An older record fizzles.
#[test]
fn a_cast_reaches_a_hero_alone() {
    let cast = |kind: &str, epoch: u32| {
        let (mut st, mut statics) = buff_line();
        (st.attached, st.attached_to) = (Rc::new(vec![vec![1], vec![], vec![], vec![]]), Rc::new(vec![None, Some(0), None, None]));
        (st.alive[0], st.wounds[0], st.positions[0], st.wounds[1]) = (0, vec![], vec![], vec![3]);
        Rc::make_mut(&mut st.radii)[0] = vec![];
        (statics[0].ctx.defense, statics[1].ctx.defense, statics[1].ctx.tough) = (6, 2, 3);
        (statics[0].quality, statics[1].quality) = (6, 3);
        statics[2].spells = vec![crate::rules::Spell {
            name: if kind == "utility" { "Deep Hypnosis" } else { "Bolt" }.into(), status: "modeled".into(), threshold: 1, range_in: 24.0, target_count: 1, effect_kind: kind.into(),
            effect_hits: 2, grants_rule: if kind == "buff" { "Regeneration".into() } else { String::new() }, ..Default::default()
        }];
        let key = |u: usize| st.roster.keys[u].to_string();
        let c = CastInput { caster: key(2), spell: statics[2].spells[0].name.clone(), targets: vec![key(0)], base: 4, threshold: 1, ..Default::default() };
        let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, cast_fold: true, cast: true, ..Seams::default() };
        let dice = if kind == "utility" { vec![vec![6], vec![3]] } else { vec![vec![6], vec![1, 1]] };
        let (mut tray, mut shot) = (Tray::supplied(dice), ShootResult::default());
        let end = tray_cast(&statics, &mut st, 2, &c, &[], Cover::Recorded(None), seams, &mut tray, &mut shot);
        let needs: Vec<i64> = shot.rolls.iter().filter(|r| r.kind != "cast").map(|r| r.target).collect();
        (end, needs, st.wounds[1].clone(), st.buffs[1].len(), st.shaken[1])
    };
    assert_eq!(cast("damage", 199), (CastEnd::Landed, vec![2], vec![1], 0, false));
    assert_eq!(cast("buff", 199), (CastEnd::Landed, vec![], vec![3], 1, false));
    let (end, needs, wounds, _, shaken) = cast("utility", 199);
    assert_eq!((end, needs, wounds, shaken), (CastEnd::Landed, vec![3], vec![3], false), "a 3 passes on the Hero's Quality");
    assert_eq!(cast("damage", 198), (CastEnd::Fizzled, vec![], vec![3], 0, false));
}
