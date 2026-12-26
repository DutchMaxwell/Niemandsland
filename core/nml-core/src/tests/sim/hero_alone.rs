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

/// Teleport and Ethereal place the unit from where its Hero stands; the unit's own dead models do not count.
#[test]
fn a_hero_alone_teleports() {
    let to = [3.0 * IN2M, 0.0];
    let run = |system: &str, faction: &str, rule: &str, epoch: u32, own: bool, both: bool| {
        let (mut st, mut statics) = buff_line();
        statics[1] = hero(system, faction, &[rule], epoch);
        if both { statics[0].teleport = statics[1].teleport.clone(); }
        st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
        st.attached_to = Rc::new(vec![None, Some(0), None, None]);
        st.positions[1] = vec![[1.0 * IN2M, 0.0, 0.0]];
        if !own { (st.alive[0], st.wounds[0], st.positions[0]) = (0, vec![], vec![]); }
        let action = Action { kind: ADVANCE, teleport: Some(to), ..buff_action(None) };
        let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
        let mut shot = ShootResult::default();
        let placed = teleport_beat(&statics, &mut st, 0, &action, seams, Some(&mut (&mut Tray::seeded(1), &mut shot)), Cover::Recorded(None));
        (placed, st.positions[1][0][0], shot.log.join("|"))
    };
    for (system, faction, rule) in [("gf", "eternal_dynasty", "Teleport"), ("aof", "ghostly_undead", "Ethereal")] {
        let (placed, x, log) = run(system, faction, rule, EPOCH_199_MARK_GRANTS, false, false);
        assert!(placed && (x - to[0]).abs() < 1e-6, "{rule}: the Hero is placed at its landing: {placed} {x}");
        assert!(log.contains(&format!("{rule}: ah repositions")), "the line names the Hero: {log}");
        assert!(!run(system, faction, rule, EPOCH_198_GRANT_SCOPE, false, true).0, "{rule}: an older record keeps its result");
        assert!(!run(system, faction, rule, EPOCH_199_MARK_GRANTS, true, false).0, "{rule}: living models without the rule stay put");
        assert!(run(system, faction, rule, EPOCH_199_MARK_GRANTS, true, true).0, "{rule}: the whole unit has it");
    }
}

/// Only living members count for "the whole unit has the rule".
#[test]
fn dead_models_do_not_make_a_unit_mixed() {
    let mixed = |own: bool, epoch: u32| {
        let (mut st, mut statics) = buff_line();
        statics[1] = hero("gf", "human_inquisition", &["Hit & Run"], epoch);
        st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
        if !own { (st.alive[0], st.wounds[0], st.positions[0]) = (0, vec![], vec![]); }
        hit_and_run_mixed(&statics, &st, 0, true, epoch)
    };
    assert!(mixed(true, EPOCH_199_MARK_GRANTS), "living models without the rule");
    assert!(!mixed(false, EPOCH_199_MARK_GRANTS) && !mixed(false, EPOCH_198_GRANT_SCOPE), "the Hero alone has it");
}

/// Four by four feet of open ground.
pub(super) fn bare_board() -> crate::terrain::Terrain {
    use crate::terrain::{CellParams, PlainTerrain, Terrain};
    Terrain::build(&PlainTerrain {
        cell_params: CellParams { table_size_feet: [4.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    })
}

/// The unit "a" that is only its Hero, `gap` inches from "b", and what the rules know of them. The dead models were Slow.
pub(super) fn alone_and_slow() -> (State, Vec<UnitStatic>) {
    let (mut st, statics) = buff_line();
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    (st.alive[0], st.wounds[0], st.positions[0]) = (0, vec![], vec![]);
    Rc::make_mut(&mut st.radii)[0] = vec![];
    st.bands[0] = crate::state::Bands { advance: 4.0, rush: 8.0, charge: Some(8.0) };
    st.bands[1] = crate::state::Bands { advance: 6.0, rush: 12.0, charge: Some(12.0) };
    (st, statics)
}

/// The Hero alone moves by its own move rules, and its drop is measured. An older record keeps the dead models' distance and
/// measures nothing.
#[test]
fn a_hero_alone_moves_its_own_distance() {
    use crate::activation::{allowance, check_move, Check, Drop};
    let (st, statics) = alone_and_slow();
    let t = crate::terrain::Terrain::default();
    let seams = |rules_epoch| Seams { rules_epoch, hero_attach: true, ..Seams::default() };
    let far = |epoch: u32| allowance(&statics, &st, 0, seams(epoch), &t).advance;
    assert_eq!((far(EPOCH_199_MARK_GRANTS), far(EPOCH_198_GRANT_SCOPE)), (6.0, 4.0));
    let goes = |inches: f64, epoch: u32| {
        let p = st.positions[1][0];
        let drop = Drop { mode: ADVANCE, placed: vec![[p[0], p[1], p[2] + inches * IN2M]], ..Default::default() };
        matches!(check_move(&statics, &st, 0, seams(epoch), &t, &drop, true), Check::Ok { .. })
    };
    assert!(goes(5.9, EPOCH_199_MARK_GRANTS) && !goes(8.0, EPOCH_199_MARK_GRANTS), "6 inches");
    assert!(goes(8.0, EPOCH_198_GRANT_SCOPE), "an older record");
    // Its own Ethereal, noted on the unit: 4 inches walked, placed 5 inches on.
    let (mut st, mut statics) = (st.clone(), statics.clone());
    statics[1].teleport = Some(crate::unit::TeleportSpec { name: "Ethereal".into(), standalone_reposition: true });
    let hops = |st: &State| {
        let p = st.positions[1][0];
        let trails = vec![vec![[p[0], p[2]], [p[0], p[2] + 4.0 * IN2M]]];
        let drop = Drop { mode: ADVANCE, placed: vec![[p[0], p[1], p[2] + 9.0 * IN2M]], trails, ..Default::default() };
        matches!(check_move(&statics, st, 0, seams(EPOCH_199_MARK_GRANTS), &t, &drop, true), Check::Ok { .. })
    };
    let said = |epoch: u32| crate::activation::activation_bands(&statics, &st, 0, None, 0.0, [0.0; 2], 0.0, seams(epoch), &t).lines;
    assert!(said(EPOCH_199_MARK_GRANTS).iter().any(|l| l.starts_with("Ethereal")) && said(EPOCH_198_GRANT_SCOPE).is_empty());
    assert!(!hops(&st), "not placed by the rule");
    st.teleport_used[0] = true;
    assert!(hops(&st));
}

/// The computer's own menu for that unit, when nobody asks for its Hero: it holds. An older record counts the moves from the
/// dead models' place, the middle of the table.
#[test]
fn a_hero_alone_leaves_its_units_menu_on_hold() {
    use crate::menu::{candidates_tuned, Tuning};
    let (mut st, mut statics) = alone_and_slow();
    st.objectives = vec![crate::state::Objective { pos: [0.0, 0.0, 9.0 * IN2M], owner: 0 }];
    let mut kinds = |epoch| {
        statics[0].rules_epoch = epoch;
        let menu = candidates_tuned(&st, &crate::terrain::Terrain::default(), &statics, 0, &mut Scratch::default(), Tuning::default());
        menu.iter().map(|c| c.kind).collect::<Vec<_>>()
    };
    assert_eq!(kinds(EPOCH_199_MARK_GRANTS), [HOLD]);
    assert_eq!(kinds(EPOCH_198_GRANT_SCOPE), [HOLD, RUSH]);
}

/// Mind Control finds a unit that is only its joined Hero: the Hero tests on its own Quality and is moved.
#[test]
fn a_hero_alone_is_mind_controlled() {
    let moved_before = |epoch: u32, own: bool, moved: bool| {
        let (mut st, mut statics) = buff_line();
        statics[0] = hero("gf", "jackals", &["Mind Control"], epoch);
        st.attached = Rc::new(vec![vec![1], vec![], vec![3], vec![]]); // "ah" stands in the line of sight: it belongs to the bearer
        st.attached_to = Rc::new(vec![None, Some(0), None, Some(2)]);
        (statics[2].quality, statics[3].quality) = (3, 6);
        st.positions[3] = vec![[10.0 * IN2M, 0.0, 0.0]];
        (st.alive[3], st.wounds[3]) = (1, vec![1]);
        Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
        st.round = 1;
        if !own {
            (st.alive[2], st.wounds[2], st.positions[2]) = (0, vec![], vec![]);
            Rc::make_mut(&mut st.radii)[2] = vec![];
        }
        if moved { st.mind_control_moved_round[2] = st.round; }
        let from = st.positions[3][0];
        let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
        let (mut tray, mut shot) = (Tray::supplied(vec![vec![5]]), ShootResult::default());
        tray_mind_control(&statics, &mut st, 0, seams, &mut tray, &mut shot, Cover::Board(&crate::terrain::Terrain::default()));
        (shot.rolls.iter().map(|r| r.target).collect::<Vec<_>>(), st.shaken[3], st.positions[3][0] != from)
    };
    let run = |epoch: u32, own: bool| moved_before(epoch, own, false);
    assert_eq!(run(EPOCH_199_MARK_GRANTS, false), (vec![6], true, true));
    assert_eq!(moved_before(EPOCH_199_MARK_GRANTS, false, true), (vec![6], true, false), "its unit was moved earlier this round: a test, no move");
    assert_eq!(run(EPOCH_198_GRANT_SCOPE, false), (vec![], false, false));
    assert_eq!(run(EPOCH_199_MARK_GRANTS, true).0.len(), 1, "with its host it is one unit and one test");
}

/// The step after a melee whose fight left only the Hero of the unit "a", in base contact with "b": it steps back an inch, with "b"
/// gone it consolidates, and it steps back from a Hero that is all that is left of "b". An older record steps nowhere.
#[test]
fn a_hero_alone_steps_after_the_melee() {
    let board = bare_board();
    let step = |foe: &str, epoch: u32| {
        let (mut st, statics) = buff_line();
        st.attached = Rc::new(vec![vec![1], vec![], vec![3], vec![]]);
        st.attached_to = Rc::new(vec![None, Some(0), None, Some(2)]);
        st.objectives = vec![crate::state::Objective { pos: [0.0, 0.0, 12.0 * IN2M], owner: -1 }];
        let (dead, one) = ((0, vec![], vec![], vec![]), |x: f64| (1, vec![1], vec![[x * IN2M, 0.0, 0.0]], vec![IN2M]));
        let units = [dead.clone(), one(0.0), if foe == "unit" { one(2.0) } else { dead.clone() }, if foe == "hero" { one(2.0) } else { dead }];
        for (u, (alive, wounds, at, radii)) in units.into_iter().enumerate() {
            (st.alive[u], st.wounds[u], st.positions[u]) = (alive, wounds, at);
            Rc::make_mut(&mut st.radii)[u] = radii;
        }
        let seams = Seams { movement: true, rules_epoch: epoch, hero_attach: true, ..Seams::default() };
        let (mut tray, mut shot) = (Tray::supplied(vec![]), ShootResult::default());
        consolidate_after_melee(&mut st, &statics, Cover::Board(&board), seams, 0, 2, Some((&mut tray, &mut shot)));
        let at = st.positions[1][0];
        ((at[0] / IN2M).round(), (at[2] / IN2M).round(), tray.all_lines().first().map_or(String::new(), |l| l.text.clone()))
    };
    let told = |foe: &str, moved: (f64, f64), words: &str| {
        let (x, z, line) = step(foe, EPOCH_199_MARK_GRANTS);
        assert_eq!((x, z), moved, "{foe}: {line}");
        assert!(line.contains("ah") && line.contains(words), "{foe}: {line}");
        assert_eq!(step(foe, EPOCH_198_GRANT_SCOPE), (0.0, 0.0, String::new()), "{foe}: an older record");
    };
    told("unit", (-1.0, 0.0), "moves back");
    told("hero", (-1.0, 0.0), "moves back");
    told("nobody", (0.0, 3.0), "consolidates");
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

/// Hit & Run of a unit that is only its Hero: after a shot the Hero steps, by its own rule and by its player's drag alike, and the
/// one step of the round is shared with the unit it belongs to. An older record refuses.
#[test]
fn a_hero_alone_steps_after_its_shot() {
    let (mut st, mut statics) = alone_and_slow();
    st.positions[1] = vec![[8.0 * IN2M, 0.0, 0.0]];
    statics[1] = UnitStatic { hit_and_run_active: true, ..hero("gf", "", &[], EPOCH_199_MARK_GRANTS) };
    let hero_row = &mut Rc::get_mut(&mut st.profiles).unwrap().list[1];
    (hero_row.name, hero_row.special_rules) = ("ah".into(), vec!["Hit & Run".into()]);
    let mut reg = crate::rules::Registries::new("");
    let mut drag = |s: &State, epoch| hit_and_run_proposal(&mut reg, s, 0, epoch, 3.0, s.round, false);
    let drags = drag(&st, EPOCH_199_MARK_GRANTS);
    assert!(!drags.refused && drags.log.contains("ah steps up to"), "{}", drags.log);
    assert!(drag(&st, EPOCH_198_GRANT_SCOPE).refused);
    // The Enhanced form gives its 6 inches by the Hero's row too.
    let far = boost_carrier("gf", "rebel_guerrillas", &["Guerrilla", "Enhanced Guerrilla"]);
    let plain = std::mem::replace(&mut Rc::get_mut(&mut st.profiles).unwrap().list[1], far);
    let mut books = crate::rules::Registries::new(&repo_root());
    let a = hit_and_run_proposal(&mut books, &st, 0, EPOCH_199_MARK_GRANTS, 6.0, st.round, false);
    assert_eq!((a.refused, a.move_in, a.rule.as_str()), (false, 6.0, "Enhanced Guerrilla"));
    Rc::get_mut(&mut st.profiles).unwrap().list[1] = plain;
    let stepped = |st: &State, epoch: u32| {
        let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
        let board = bare_board();
        let door = hit_and_run_step(&statics, st, 0, seams, Cover::Board(&board), true, true).unwrap();
        let (after, shot) = resolve_stochastic_tray_on_board(&statics, st, &buff_action(Some("b")), &board, seams,
            &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
        let said = shot.log.iter().any(|l| l.contains("Hit & Run: ah steps up to 3\""));
        (door.units.iter().map(|(u, at)| (*u, (at[0][0] / IN2M).round())).collect::<Vec<_>>(), (after.positions[1][0][0] / IN2M).round(), said)
    };
    assert_eq!(stepped(&st, EPOCH_199_MARK_GRANTS), (vec![(1, 5.0)], 5.0, true));
    assert_eq!(stepped(&st, EPOCH_198_GRANT_SCOPE), (vec![], 8.0, false));
    for row in [0, 1] {
        let mut used = st.clone();
        used.hit_and_run_round[row] = used.round;
        assert!(drag(&used, EPOCH_199_MARK_GRANTS).refused, "row {row}: the round's one step is used");
        assert_eq!(stepped(&used, EPOCH_199_MARK_GRANTS), (vec![], 8.0, false), "row {row}");
    }
}

/// The charged unit's step after the melee, and the choice of its Retreating Strike, when only its Hero is left: the question
/// carries the unit's name, the Hero steps. The winner's consolidation asks for its strike the same way.
#[test]
fn a_charged_hero_alone_steps_and_strikes() {
    let board = bare_board();
    let (mut st, mut statics) = alone_and_slow();
    st.positions = vec![vec![], vec![[0.0; 3]], vec![[2.0 * IN2M, 0.0, 0.0]], vec![[2.0 * IN2M, 0.0, 3.0 * IN2M]]];
    (st.alive, st.wounds, st.radii) = (vec![0, 1, 1, 1], vec![vec![], vec![1], vec![1], vec![1]], Rc::new(vec![vec![], vec![IN2M], vec![IN2M], vec![IN2M]]));
    statics[1].hit_and_run_active = true;
    let seams = |epoch| Seams { movement: true, rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
    let own = |st: &State, epoch: u32| {
        let (mut st, mut tray) = (st.clone(), Tray::supplied(vec![]));
        defender_step(&statics, &mut st, (2, 0), seams(epoch), Cover::Board(&board), &mut tray, &mut ShootResult::default());
        (st.positions[1] != [[0.0; 3]], tray.all_lines().first().map_or(String::new(), |l| l.text.clone()))
    };
    assert_eq!(own(&st, EPOCH_199_MARK_GRANTS), (true, "Hit & Run: ah steps up to 3\" out of the melee".into()));
    assert_eq!(own(&st, EPOCH_198_GRANT_SCOPE), (false, String::new()));
    let mut used = st.clone();
    used.hit_and_run_round[0] = used.round;
    assert_eq!(own(&used, EPOCH_199_MARK_GRANTS), (false, String::new()), "the unit stepped earlier this round");

    statics[1].retreating_strikes = vec![crate::unit::RetreatingStrikeSpec { name: "Retreating Strike".into(), rating: 3, trigger: "post_melee_move".into() }];
    let asked = |step: &str, act: &dyn Fn(&mut State, &mut Tray, &mut ShootResult)| {
        let (mut st, mut tray) = (st.clone(), Tray::supplied(vec![]));
        tray.hold_defender_step(true);
        tray.offer_free(step.into(), Some(format!("0:{},0,0", -IN2M)));
        tray.offer_free("post_melee:a:target".into(), None);
        act(&mut st, &mut tray, &mut ShootResult::default());
        let free = &tray.feed().unwrap().free_choices;
        assert!(free[0].bad.is_none(), "{:?}", free[0].bad);
        ((st.positions[1][0][0] / IN2M).round(), free[1].reached.as_ref().map(|r| r.1.clone()), free[1].hints.clone())
    };
    let chosen = (-1.0, Some("a".to_string()), vec!["b".to_string(), "bh".to_string()]);
    assert_eq!(asked("post_melee:a:step", &|st, tray, shot| defender_step(&statics, st, (2, 0), seams(EPOCH_199_MARK_GRANTS), Cover::Board(&board), tray, shot)), chosen);
    assert_eq!(asked("post_melee:a", &|st, tray, shot| consolidate_after_melee(st, &statics, Cover::Board(&board), seams(EPOCH_199_MARK_GRANTS), 0, 2, Some((tray, shot)))), chosen);
}

/// One Rush of the unit "a", far from everybody: the inches it made, the rows left on "a" and on its Hero, and what was said.
/// `own` keeps a model of the unit beside the Hero; `on` carries `row`.
fn rush(epoch: u32, own: bool, on: usize, row: &crate::mods::LiveMod) -> (f64, usize, Vec<String>) {
    let (mut st, mut statics) = alone_and_slow();
    st.command_epoch = epoch;
    st.round = 1;
    (statics[1].wounds_max, statics[1].ctx.tough) = (vec![9], 9);
    statics[1].lent_uses = hero("gf", "battle_brothers", &[], epoch).lent_uses;
    (st.wounds[1], st.positions[1]) = (vec![9], vec![[0.0, 0.0, 2.2 * IN2M]]);
    st.positions[2] = (0..3).map(|i| [20.0 * IN2M, 0.0, (10.0 + 2.2 * f64::from(i)) * IN2M]).collect();
    if own {
        (statics[0].wounds_max, statics[0].ctx.tough) = (vec![9], 9);
        (st.alive[0], st.wounds[0], st.positions[0]) = (1, vec![9], vec![[0.0; 3]]);
        Rc::make_mut(&mut st.radii)[0] = vec![IN2M];
        st.bands[0] = st.bands[1];
    }
    st.buffs[on] = vec![row.clone()];
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, movement: true, ..Seams::default() };
    let action = Action { kind: RUSH, dest: Some([-22.0 * IN2M, 0.0, 2.2 * IN2M]), ..buff_action(None) };
    let mut tray = Tray::supplied(vec![vec![6; if own { 18 } else { 9 }]]); // no wound from a Dangerous Terrain test
    let (after, _) = resolve_stochastic_tray_on_board(&statics, &st, &action, &bare_board(), seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
    let who = usize::from(!own);
    (((st.positions[who][0][0] - after.positions[who][0][0]) / IN2M).round(), after.buffs[0].len() + after.buffs[1].len(),
        tray.all_lines().iter().map(|l| l.text.clone()).collect())
}

/// An effect that counts once is used up by the move of a Hero alone, whether the Hero carries it or its unit did.
#[test]
fn a_hero_alone_uses_up_what_counts_once() {
    use crate::mods::{LiveMod, DANGEROUS_TERRAIN_GRANT, DIFFICULT_TERRAIN_GRANT};
    let row = |name: &str, move_mod: i64, grants: &str| LiveMod { hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0,
        move_mod, range_in: 0, grants_rule: grants.into(), scope: "".into(), attackers: false, model: false, once: true, game: false, name: name.into() };
    let (slow, hard, danger) = (row("Speed Debuff", -2, ""), row("Hex", 0, DIFFICULT_TERRAIN_GRANT), row("Curse", 0, DANGEROUS_TERRAIN_GRANT));
    assert!(slow.speed_debuff());
    for (own, on, who) in [(true, 0, "a"), (false, 0, "ah"), (false, 1, "ah")] {
        for (what, inches, says) in [(&slow, 8.0, "Speed Debuff: "), (&hard, 6.0, "Hex: "), (&danger, 12.0, "Curse: ")] {
            let (went, left, said) = rush(EPOCH_199_MARK_GRANTS, own, on, what);
            assert_eq!((went, left), (inches, 0), "{} on {on}, own {own}: {said:?}", what.name);
            assert_eq!(said.iter().filter(|l| l.starts_with(&format!("{says}{who} "))).count(), 1, "{} on {on}, own {own}: {said:?}", what.name);
        }
    }
    assert_eq!(rush(EPOCH_199_MARK_GRANTS, false, 1, &row("Boost", 0, "Fast")).1, 0, "a lent rule, by the Hero's own book");
    assert_eq!(rush(EPOCH_198_GRANT_SCOPE, false, 1, &hard).1, 1, "an older record keeps it");
}

/// Dash moves a Hero alone and notes it on the Hero; the Hero's own Shaken flag stops it.
#[test]
fn a_hero_alone_dashes() {
    let (mut st, mut statics) = alone_and_slow();
    st.round = 1;
    st.objectives = vec![crate::state::Objective { pos: [-10.0 * IN2M, 0.0, 0.0], owner: 0 }];
    statics[1].dash_place = Some(crate::unit::PlaceSpec { name: "Dash".into(), dice: 1, plus: 1.0 });
    let dash = |st: &State, epoch: u32| {
        let mut st = st.clone();
        let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
        let gone = tray_dash(&statics, &mut st, 0, seams, Cover::Board(&bare_board()), Some(&mut crate::rng::GodotRng::new(0)), None);
        (gone.is_some(), st.moved_round[1] == st.round)
    };
    assert_eq!(dash(&st, EPOCH_199_MARK_GRANTS), (true, true));
    assert_eq!(dash(&st, EPOCH_198_GRANT_SCOPE), (false, false));
    st.shaken[1] = true;
    assert_eq!(dash(&st, EPOCH_199_MARK_GRANTS), (false, false), "Shaken");
}

/// "a" and its Hero "ah" against "b" at 12 inches, whose Hero "bh" stands there with it, or alone when `own` is false.
fn against(st: &mut State, own: bool, epoch: u32) {
    st.command_epoch = epoch;
    st.attached = Rc::new(vec![vec![1], vec![], vec![3], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, Some(2)]);
    (st.alive[3], st.wounds[3], st.positions[3]) = (1, vec![1], vec![[12.0 * IN2M, 0.0, 0.0]]);
    let (mut models, mut radii) = (vec![[12.0 * IN2M, 0.0, 1.0 * IN2M]; 3], vec![IN2M; 3]);
    if !own { (models, radii) = (vec![], vec![]); }
    (st.alive[2], st.wounds[2]) = (models.len() as i64, vec![1; models.len()]);
    st.positions[2] = models;
    let all = Rc::make_mut(&mut st.radii);
    (all[2], all[3]) = (radii, vec![IN2M]);
}

/// Whoever looks for an enemy unit finds a Hero that is all that is left of one, from 199, and finds a whole unit once.
#[test]
fn a_hero_alone_is_found_as_a_unit() {
    let found = |own: bool, epoch: u32| {
        let (mut st, _) = buff_line();
        against(&mut st, own, epoch);
        let board = crate::terrain::Terrain::default();
        let seams = Seams { rules_epoch: epoch, hero_attach: true, tray_exact: true, ..Seams::default() };
        let debuff = hero("gf", "alien_hives", &["Precision Debuff"], epoch).utility_buffs[0].clone();
        let at = geom::centre(&[[12.0 * IN2M, 0.0, 0.0]]);
        // each list by the unit's row: a step's anchor, a strike's targets, a pick's targets, and who holds a marker there
        (
            nearest_enemy_of(&st, 0).into_iter().collect::<Vec<_>>(),
            enemy_gaps(&st, 0).map(|(u, _)| u).collect::<Vec<_>>(),
            precision_candidates(&st, 0, &debuff, seams, Some(&board)).into_iter().map(|(_, u)| u).collect::<Vec<_>>(),
            (units_controlling(&st, st.player[2], at), holders_at(&st, 0, at, false, None)),
        )
    };
    assert_eq!(found(false, EPOCH_199_MARK_GRANTS), (vec![3], vec![3], vec![3], (1, 1)));
    assert_eq!(found(true, EPOCH_199_MARK_GRANTS), (vec![2], vec![2], vec![2], (1, 1)), "a whole unit is found once");
    assert_eq!(found(false, EPOCH_198_GRANT_SCOPE), (vec![], vec![], vec![], (0, 0)));
}

/// The rules that strike an enemy unit in reach, used by a Hero alone, strike a Hero alone, and a whole unit once.
#[test]
fn a_hero_alone_is_struck() {
    let struck = |system: &str, faction: &str, rule: &str, gap: f64| [(false, EPOCH_199_MARK_GRANTS), (true, EPOCH_199_MARK_GRANTS), (false, EPOCH_198_GRANT_SCOPE)].map(|(own, epoch)| {
        let (_, _, shot) = activate(hero(system, faction, &[rule], epoch), epoch, false, gap, |st| against(st, own, epoch));
        shot.rolls.iter().filter(|r| r.owner == "ah").count()
    });
    for (system, faction, rule, gap) in [("gf", "human_inquisition", "Surprise Attack(2)", 5.0), ("gf", "alien_hives", "Breath Attack", 5.0), ("gf", "daemons_of_war", "Storm of War", 5.0)] {
        let n = struck(system, faction, rule, gap);
        assert!(n[0] == 1 && n[1] == 1 && n[2] == 0, "{rule}: {n:?}");
    }
}

/// Instinctive looks for the closest enemy: a Hero alone nearer than the target takes the bonus away.
#[test]
fn a_hero_alone_is_the_closest_enemy() {
    let closest = |own: bool, epoch: u32| {
        let (mut st, _) = buff_line();
        against(&mut st, own, epoch);
        // "ah" is an enemy of its own here, farther away than "b"
        st.attached = Rc::new(vec![vec![], vec![], vec![3], vec![]]);
        st.attached_to = Rc::new(vec![None, None, None, Some(2)]);
        (st.player[1], st.positions[1]) = (st.player[2], vec![[20.0 * IN2M, 0.0, 0.0]]);
        (instinctive_applies(&st, 0, 1, epoch), closest_valid_target(&st, 0, 1, epoch, |_| true))
    };
    assert_eq!(closest(false, EPOCH_199_MARK_GRANTS), (false, false));
    assert_eq!(closest(true, EPOCH_199_MARK_GRANTS), (false, false));
    assert_eq!(closest(false, EPOCH_198_GRANT_SCOPE), (true, true));
}

/// A marker at the round's end: the Hero alone seizes it, in every epoch, and a unit with its Hero counts as one side.
#[test]
fn a_hero_alone_seizes_a_marker() {
    for (own, epoch) in [(false, EPOCH_199_MARK_GRANTS), (true, EPOCH_199_MARK_GRANTS), (false, EPOCH_198_GRANT_SCOPE)] {
        let (mut st, _) = buff_line();
        against(&mut st, own, epoch);
        st.objectives = vec![crate::state::Objective { pos: [13.0 * IN2M, 0.0, 0.0], owner: 0 }];
        let mut owners = vec![0];
        crate::mission::playout_seize(&mut st, &mut owners);
        assert_eq!(owners, [st.player[2]], "own models {own}, epoch {epoch}");
    }
}

/// GF Human Inquisition v3.6.1, Inquisitorial Agent: the Hero alone takes the second activation by its own rule, unless the unit
/// used it before its last model fell. The board and the rows the table packs answer the same.
#[test]
fn a_hero_alone_uses_second_wind() {
    for (own, used, epoch, takes) in [(false, false, EPOCH_199_MARK_GRANTS, true), (false, true, EPOCH_199_MARK_GRANTS, false),
        (true, false, EPOCH_199_MARK_GRANTS, false), (false, false, EPOCH_198_GRANT_SCOPE, false)] {
        let (mut st, mut statics) = buff_line();
        against(&mut st, true, epoch);
        statics[1].second_wind_active = true;
        (st.alive[0], st.activated[0], st.activated[1], st.second_wind_used[0]) = (i64::from(own), true, true, used);
        let found = second_wind_candidate(&statics, &st, st.player[0], epoch);
        assert_eq!(found, takes.then_some(1), "own models {own}, used {used}, epoch {epoch}");
        let rows = [[i64::from(own), 0, 0, 1, i64::from(used)], [1, 0, 1, 1, 0], [3, 0, 0, 0, 0]];
        assert_eq!(second_wind_host(epoch, &rows, 1), (own || epoch < EPOCH_199_MARK_GRANTS, used));
        assert_eq!(second_wind_host(epoch, &rows, 0), (false, used));
        if let Some(hero) = found {
            spend_second_wind(&mut st, hero, epoch);
            assert!(st.can_activate(hero, st.player[0], true, epoch) && st.second_wind_used[hero]);
        }
    }
}
