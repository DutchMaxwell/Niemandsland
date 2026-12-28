use super::*;
use crate::activation::{step_activation, ActStep, CastInput, Input};
use crate::acts::EPOCH_199_MARK_GRANTS;
use crate::io::SplitShot;
use crate::rules::Spell;
use crate::state::Kit;
use crate::terrain::Terrain;

pub(super) fn step_seams(epoch: u32) -> Seams {
    Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Default::default() }
}

/// Firefight (`gff`) Blast spill board:
/// - `a` (index 0, player 0): attacker with configurable shoot / melee weapons
/// - `ah` (index 1, player 0): unused spare far away (or joined Hero to `bh` when `hero_on_bh` is true!)
/// - `b` (index 2, player 1): declared target (3 models at Def 2+ so its saves pass)
/// - `bh` (index 3, player 1): neighbour within 1.5" of `b` (mixed models with distinct loadouts & x/z positions)
pub(super) fn spill_board(
    shoot: Vec<ShootProfile>,
    melee: Vec<ShootProfile>,
    bh_wounds: &[i64],
    hero_on_bh: bool,
) -> (State, Vec<UnitStatic>) {
    let mut st = four_unit_line();
    let keys = st.roster.keys.clone();
    st.roster = Rc::new(Roster { index: keys.iter().cloned().zip(0..).collect(), keys, profile: vec![0, 1, 2, 3] });
    let mut p = st.profiles.list[0].clone();
    p.game_system = "gff".into();
    let mut profiles = vec![p; 4];
    profiles[0].name = "Gunners".into();
    profiles[1].name = if hero_on_bh { "Hero".into() } else { "Spare".into() };
    profiles[2].name = "Target".into();
    profiles[3].name = "Neighbours".into();
    profiles[2].model_count = 3;
    profiles[2].wounds_max = vec![1, 1, 1];
    profiles[3].model_count = bh_wounds.len() as i64;
    profiles[3].wounds_max = bh_wounds.to_vec();
    st.profiles = Rc::new(Profiles { list: profiles, index: HashMap::new() });

    let r = 0.5 * IN2M;
    let at = |x: f64, z: f64| [x * IN2M, 0.0, z * IN2M];
    let n_bh = bh_wounds.len();
    let bh_pos: Vec<[f64; 3]> = (0..n_bh).map(|k| at(14.0, k as f64 * 1.2)).collect();
    st.player = vec![0, if hero_on_bh { 1 } else { 0 }, 1, 1];
    st.positions = vec![
        vec![at(0.0, 0.0)],
        if hero_on_bh { vec![at(16.5, 0.0)] } else { vec![at(-30.0, 0.0)] },
        vec![at(12.0, 0.0), at(12.0, 1.2), at(12.0, 2.4)],
        bh_pos,
    ];
    st.radii = Rc::new(vec![vec![r], vec![r], vec![r; 3], vec![r; n_bh]]);
    st.wounds = vec![vec![1], vec![3], vec![1, 1, 1], bh_wounds.to_vec()];
    st.alive = vec![1, 1, 3, n_bh as i64];
    st.attached = Rc::new(vec![vec![], vec![], vec![], if hero_on_bh { vec![1] } else { vec![] }]);
    st.attached_to = Rc::new(vec![None, if hero_on_bh { Some(3) } else { None }, None, None]);
    st.kits = vec![
        Rc::new(vec![Kit { weapons: vec![1], equipment: 0, wounds_max: 1 }]),
        Rc::new(vec![Kit { weapons: vec![9], equipment: 0, wounds_max: 3 }]),
        Rc::new(vec![Kit { weapons: vec![1], equipment: 0, wounds_max: 1 }; 3]),
        Rc::new(bh_wounds.iter().enumerate().map(|(k, &w)| Kit {
            weapons: vec![(k + 1) as u16],
            equipment: k as u16,
            wounds_max: w,
        }).collect()),
    ];

    let mut statics = vec![
        UnitStatic {
            name: "Gunners".into(), shoot, melee, model_count: 1, wounds_max: vec![1], quality: 2,
            ctx: Ctx { quality: 2, defense: 4, models: 1, tough: 1, ..Default::default() },
            ..Default::default()
        },
        UnitStatic {
            name: if hero_on_bh { "Hero".into() } else { "Spare".into() },
            model_count: 1, wounds_max: vec![3], quality: 2,
            ctx: Ctx { quality: 2, defense: 3, models: 1, tough: 3, ..Default::default() },
            ..Default::default()
        },
        UnitStatic {
            name: "Target".into(), model_count: 3, wounds_max: vec![1; 3], quality: 4,
            ctx: Ctx { quality: 4, defense: 2, models: 3, tough: 1, ..Default::default() },
            ..Default::default()
        },
        UnitStatic {
            name: "Neighbours".into(), model_count: n_bh as i64, wounds_max: bh_wounds.to_vec(), quality: 5,
            ctx: Ctx { quality: 5, defense: 6, models: n_bh as i64, tough: bh_wounds[0], ..Default::default() },
            ..Default::default()
        },
    ];
    for s in &mut statics { s.ctx.rules_epoch = EPOCH_199_MARK_GRANTS; }
    (st, statics)
}

pub(super) fn shoot_intent(target: &str, split: Option<Vec<SplitShot>>) -> Input {
    Input::Intent {
        kind: HOLD,
        shoot: Some(target.into()),
        split,
        charge: None,
        no_step: false,
        no_defender_step: false,
        teleport: None,
    }
}

/// Shooting Blast(3) spills 3 hits onto a 4-model mixed neighbour at epoch 199:
/// - empty probe asks `wound_alloc:a:bh:blast:0` with `owner == "bh"` and all 4 slots, without speculative landings;
/// - answering `slot:3,slot:2,slot:1` keeps slot 0 alive (different from automatic landing which removes slots 0..2);
/// - nothing offered keeps today's automatic landing byte for byte.
#[test]
fn shooting_spill_asks_owner_of_mixed_neighbour_and_honours_pick() {
    let gun = ShootProfile { name: "Mortar".into(), attacks: 2, count: 1, range: 24, blast: 3, ..Default::default() };
    let (st, statics) = spill_board(vec![gun], vec![], &[1, 1, 1, 1], false);
    let seams = step_seams(EPOCH_199_MARK_GRANTS);
    let base_faces = vec![
        Input::Begin,
        shoot_intent("b", None),
        Input::Faces(vec![5, 5]),       // Mortar hits
        Input::Faces(vec![6, 6, 6]),    // Target "b" saves all 3
        Input::Faces(vec![1, 1, 1]),    // Neighbour "bh" fails all 3 saves
        Input::Faces(vec![6]),          // Neighbour "bh" morale
    ];

    // 1. Automatic baseline (nothing offered).
    let ActStep::Done { state: s_auto, lines: l_auto, landings: land_auto, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &base_faces, true)
    else { panic!("auto baseline should finish") };
    assert_eq!(s_auto.alive[3], 1, "3 of 4 models die");
    assert_eq!(s_auto.positions[3], vec![st.positions[3][3]], "auto kills slots 0,1,2 and leaves slot 3");

    // 2. Empty probe opens NeedChoice for neighbour owner "bh" with no speculative landing on unit 3.
    let mut t_ask = base_faces.clone();
    t_ask.insert(2, Input::Choice { id: "wound_alloc:a:bh:blast:0".into(), option: String::new() });
    let ActStep::NeedChoice { id, options, owner, lines, landings, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &t_ask, true)
    else { panic!("expected NeedChoice for Blast spill wound_alloc") };
    assert_eq!(id, "wound_alloc:a:bh:blast:0");
    assert_eq!(owner, "bh");
    assert_eq!(options, vec!["slot:0", "slot:1", "slot:2", "slot:3"]);
    assert!(lines.iter().any(|l| l.text.contains("Blast: Neighbours takes 3 hits")), "pre-choice blast line: {lines:?}");
    assert!(landings.iter().all(|l| l.unit != 3), "no speculative landing on bh before answer: {landings:?}");

    // 3. Answered choice honours the owner's picks (keeps slot 0 instead of slot 3).
    let mut t_pick = base_faces.clone();
    t_pick.insert(2, Input::Choice { id: "wound_alloc:a:bh:blast:0".into(), option: "slot:3,slot:2,slot:1".into() });
    let ActStep::Done { state: s_pick, landings: land_pick, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &t_pick, true)
    else { panic!("picked spill should finish") };
    assert_eq!(s_pick.alive[3], 1);
    assert_eq!(s_pick.positions[3], vec![st.positions[3][0]], "owner kept slot 0 alive");
    assert_ne!(s_pick.positions[3], s_auto.positions[3], "owner pick differs from automatic landing");
    let dead_slots: Vec<usize> = land_pick.iter().filter(|l| l.unit == 3)
        .flat_map(|l| l.models.iter().filter(|m| m.dead).map(|m| m.slot)).collect();
    assert_eq!(dead_slots, vec![1, 2, 3], "landing removes slots 1,2,3: {land_pick:?}");

    // 4. Nothing-offered parity check.
    let ActStep::Done { state: s_auto2, lines: l_auto2, landings: land_auto2, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &base_faces, true)
    else { panic!("auto repeat") };
    assert_eq!((s_auto2.positions, l_auto2.iter().map(|l| &l.text).collect::<Vec<_>>(), land_auto2),
        (s_auto.positions, l_auto.iter().map(|l| &l.text).collect::<Vec<_>>(), land_auto));
}

/// Melee Blast(3) spills 3 hits onto a 4-model mixed neighbour at epoch 199:
/// opens `wound_alloc:a:bh:blast:0` with `owner == "bh"` and honours the owner's pick.
#[test]
fn melee_spill_asks_owner_of_mixed_neighbour_and_honours_pick() {
    let hammer = ShootProfile { name: "Hammer".into(), attacks: 2, count: 1, blast: 3, ..Default::default() };
    let (mut st, mut statics) = spill_board(vec![], vec![hammer], &[1, 1, 1, 1], false);
    let at = |x: f64, z: f64| [x * IN2M, 0.0, z * IN2M];
    st.bands[0].charge = Some(12.0);
    st.positions[2] = vec![at(3.0, 0.0), at(3.0, 1.2), at(3.0, 2.4)];
    st.positions[3] = (0..4).map(|k| at(5.0, k as f64 * 1.2)).collect();
    let seams = step_seams(EPOCH_199_MARK_GRANTS);
    let charge = Input::Intent {
        kind: CHARGE, shoot: None, split: None, charge: Some("b".into()),
        no_step: false, no_defender_step: false, teleport: None,
    };
    let base = vec![
        Input::Begin,
        Input::Placed { at: vec![at(2.0, 0.0)], trails: vec![], pose: None, free: false },
        charge,
        Input::Faces(vec![5, 5]),       // Hammer hits
        Input::Faces(vec![6, 6, 6]),    // Target "b" saves all 3
        Input::Faces(vec![1, 1, 1]),    // Neighbour "bh" fails all 3 saves
        Input::Faces(vec![6]),          // Neighbour "bh" morale
    ];

    let mut protect = base[..6].to_vec();
    let feat = "feat:protection:melee:bh";
    protect.insert(3, Input::Choice { id: feat.into(), option: String::new() });
    statics[3].ctx.regen_feat = 5;
    let ActStep::NeedChoice { id, owner, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &protect, true)
    else { panic!("the neighbour chooses Protection before allocating wounds") };
    assert_eq!((id.as_str(), owner.as_str()), (feat, "bh"));
    statics[3].ctx.regen_feat = 0;

    let mut t_ask = base.clone();
    t_ask.insert(3, Input::Choice { id: "wound_alloc:a:bh:blast:0".into(), option: String::new() });
    let step_m = step_activation(&statics, &st, "a", &Terrain::default(), seams, &t_ask, true);
    let ActStep::NeedChoice { id, options, owner, .. } = step_m
    else { panic!("expected NeedChoice for melee Blast spill, got {step_m:?}") };
    assert_eq!((id.as_str(), owner.as_str()), ("wound_alloc:a:bh:blast:0", "bh"));
    assert_eq!(options, vec!["slot:0", "slot:1", "slot:2", "slot:3"]);

    let mut t_pick = base;
    t_pick.insert(3, Input::Choice { id: "wound_alloc:a:bh:blast:0".into(), option: "slot:3,slot:2,slot:1".into() });
    let ActStep::Done { state: s_pick, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &t_pick, true)
    else { panic!("melee picked spill should finish") };
    assert_eq!(s_pick.positions[3], vec![st.positions[3][0]], "melee spill honours owner pick");
}

/// Neighbour hit by Blast spill with a living joined Hero: asks `hero_morale:bh` (`owner == "bh"`),
/// `"unit"` tests on host Quality 5+ (fails on 3 -> Shaken), `"hero"` tests on Hero Quality 2+ (passes on 3).
#[test]
fn spill_hero_morale_asks_owner_and_honours_hero_vs_unit() {
    let gun = ShootProfile { name: "Mortar".into(), attacks: 2, count: 1, range: 24, blast: 3, ..Default::default() };
    let (st, statics) = spill_board(vec![gun], vec![], &[1, 1, 1, 1], true);
    let seams = step_seams(EPOCH_199_MARK_GRANTS);
    let base = vec![
        Input::Begin,
        shoot_intent("b", None),
        Input::Faces(vec![5, 5]),       // 2 hits * Blast(3) -> 3 on b, 3 spilled on bh
        Input::Faces(vec![6, 6, 6]),    // b saves
        Input::Faces(vec![1, 1, 1]),    // bh loses 3 of 4 host models (combined 5 -> 2 <= half -> morale!)
        Input::Faces(vec![3]),          // morale roll: passes Hero Q2+, fails host Q5+
    ];

    let mut t_ask = base.clone();
    t_ask.insert(2, Input::Choice { id: "hero_morale:bh".into(), option: String::new() });
    let ActStep::NeedChoice { id, options, owner, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &t_ask, true)
    else { panic!("expected NeedChoice for hero_morale on Blast-spilled neighbour") };
    assert_eq!((id.as_str(), owner.as_str()), ("hero_morale:bh", "bh"));
    assert_eq!(options, vec!["hero", "unit"]);

    let mut t_unit = base.clone();
    t_unit.insert(2, Input::Choice { id: "hero_morale:bh".into(), option: "unit".into() });
    let step_unit = step_activation(&statics, &st, "a", &Terrain::default(), seams, &t_unit, true);
    let ActStep::Done { state: s_unit, .. } = step_unit else { panic!("unit morale: {step_unit:?}") };
    assert!(s_unit.shaken[3], "face 3 fails host Q5+ -> Shaken");

    let mut t_hero = base;
    t_hero.insert(2, Input::Choice { id: "hero_morale:bh".into(), option: "hero".into() });
    let ActStep::Done { state: s_hero, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &t_hero, true)
    else { panic!("hero morale") };
    assert!(!s_hero.shaken[3], "face 3 passes Hero Q2+ -> not Shaken");
}

/// A person plays the hit neighbour's seat: the core asks who tests by itself, no transcript has to name the question. `auto` (nobody
/// answered) is the core's own pick, the Hero. The computer's seat and every game below 199 are asked nothing.
#[test]
fn the_core_asks_a_persons_seat_who_tests_by_itself() {
    let gun = ShootProfile { name: "Mortar".into(), attacks: 2, count: 1, range: 24, blast: 3, ..Default::default() };
    let (st, statics) = spill_board(vec![gun], vec![], &[1, 1, 1, 1], true);
    let run = |epoch: u32, seats: u32, answer: Option<&str>| {
        let mut t = vec![Input::Begin, shoot_intent("b", None), Input::Faces(vec![5, 5]), Input::Faces(vec![6, 6, 6]), Input::Faces(vec![1, 1, 1]),
            Input::Faces(vec![3])];
        if let Some(option) = answer { t.push(Input::Choice { id: "hero_morale:bh".into(), option: option.into() }); }
        step_activation(&statics, &st, "a", &Terrain::default(), Seams { human_seats: seats, ..step_seams(epoch) }, &t, true)
    };
    let ActStep::NeedChoice { id, options, owner, .. } = run(EPOCH_199_MARK_GRANTS, 1 << 1, None) else { panic!("the owner is not asked") };
    assert_eq!((id.as_str(), owner.as_str(), options), ("hero_morale:bh", "bh", vec!["hero".to_string(), "unit".to_string()]));
    for (epoch, seats, answer, shaken) in [(199, 1 << 1, Some("unit"), true), (199, 1 << 1, Some("hero"), false), (199, 1 << 1, Some("auto"), false),
        (199, 1 << 0, None, false), (199, 0, None, false), (198, 1 << 1, None, false)] {
        let step = run(epoch, seats, answer);
        let ActStep::Done { state, .. } = step else { panic!("{epoch} {seats} {answer:?}: {step:?}") };
        assert_eq!(state.shaken[3], shaken, "{epoch} {seats} {answer:?}");
    }
    let mut tired = st.clone();
    tired.shaken[3] = true;   // it fails without a die: nothing to choose
    let t = [Input::Begin, shoot_intent("b", None), Input::Faces(vec![5, 5]), Input::Faces(vec![6, 6, 6]), Input::Faces(vec![1, 1, 1])];
    let step = step_activation(&statics, &tired, "a", &Terrain::default(), Seams { human_seats: 1 << 1, ..step_seams(199) }, &t, true);
    assert!(matches!(step, ActStep::Done { .. }), "{step:?}");
}

/// No Retreat's self-wound after the volley's morale test: the owner of two different models is asked which one falls, and told how many.
/// `auto` leaves it to the core's order; the computer's seat, a game below 199 and a unit of equal models are asked nothing.
#[test]
fn the_core_asks_a_persons_seat_where_the_no_retreat_wound_lands() {
    let gun = ShootProfile { name: "Mortar".into(), attacks: 2, count: 1, range: 24, blast: 3, ..Default::default() };
    let (mut st, mut statics) = spill_board(vec![gun], vec![], &[1, 1, 1, 1], false);
    statics[3].ctx.no_retreat = true;
    let run = |st: &State, epoch: u32, seats: u32, answer: Option<&str>| {
        let mut t = vec![Input::Begin, shoot_intent("b", None), Input::Faces(vec![5, 5]), Input::Faces(vec![6, 6, 6]), Input::Faces(vec![1, 1, 6]),
            Input::Faces(vec![1]), Input::Faces(vec![1, 6])];
        if let Some(option) = answer { t.push(Input::Choice { id: "wound_alloc:morale:bh:0".into(), option: option.into() }); }
        step_activation(&statics, st, "a", &Terrain::default(), Seams { human_seats: seats, ..step_seams(epoch) }, &t, true)
    };
    let ActStep::NeedChoice { id, options, owner, wounds, .. } = run(&st, EPOCH_199_MARK_GRANTS, 1 << 1, None) else { panic!("the owner is not asked") };
    assert_eq!((id.as_str(), owner.as_str(), options.len(), wounds), ("wound_alloc:morale:bh:0", "bh", 2, 1));
    let left = |step: ActStep| { let ActStep::Done { state, .. } = step else { panic!("{step:?}") }; state.positions[3].clone() };
    let (first, second) = (left(run(&st, 199, 1 << 1, Some(&options[0]))), left(run(&st, 199, 1 << 1, Some(&options[1]))));
    assert!(first.len() == 1 && second.len() == 1 && first != second, "the picked model falls: {first:?} {second:?}");
    let own = left(run(&st, 199, 0, None));
    assert_eq!(left(run(&st, 199, 1 << 1, Some("auto"))), own, "nobody answered: the core's order");
    assert_eq!(left(run(&st, 198, 1 << 1, None)), own);
    let mut block = st.clone();
    let mut profiles = block.profiles.list.clone();
    profiles[3].game_system = "aofr".into();
    block.profiles = Rc::new(Profiles { list: profiles, index: HashMap::new() });
    block.regiment = vec![None, None, None, Some(crate::state::RegimentPose { facing_rad: 0.0, anchor: block.positions[3][0], frontage: 5, start_models: 4 })];
    assert_eq!(left(run(&block, 199, 1 << 1, None)).len(), 1, "a regiment loses its back row: nothing to ask");
    let same = st.kits[3][0].clone();
    st.kits[3] = Rc::new(vec![same; 4]);
    assert_eq!(left(run(&st, 199, 1 << 1, None)).len(), 1, "equal models: nothing to ask");
}

/// One activation can put a unit through two tests: each allocation has its own number, and an answered one keeps its answer.
#[test]
fn each_no_retreat_allocation_of_an_activation_has_its_own_number() {
    let mut tray = Tray::supplied(vec![]);
    tray.offer_wound_alloc("wound_alloc:morale:bh:0".into(), Some(vec![1]));
    let first = tray.ask_next_wound_alloc("wound_alloc:morale:bh:", 1);
    assert_eq!((first.as_str(), tray.wound_alloc(&first, vec![0, 1], "bh")), ("wound_alloc:morale:bh:0", Some(vec![1])));
    let second = tray.ask_next_wound_alloc("wound_alloc:morale:bh:", 1);
    assert_eq!((second.as_str(), tray.wound_alloc(&second, vec![0, 2], "bh")), ("wound_alloc:morale:bh:1", None));
}

/// Two Blast weapons onto the same neighbour get distinct IDs (`:blast:0`, `:blast:1`) preserving capture slots,
/// and split fire targeting both `b` (spilling onto `bh`) and `bh` directly never collides (`:blast:0` vs `:1`).
#[test]
fn two_blast_weapons_and_split_fire_onto_same_neighbour_never_collide() {
    let seams = step_seams(EPOCH_199_MARK_GRANTS);
    let w0 = ShootProfile { name: "Mortar A".into(), attacks: 1, count: 1, range: 24, blast: 3, ..Default::default() };
    let w1 = ShootProfile { name: "Mortar B".into(), attacks: 1, count: 1, range: 24, blast: 3, ..Default::default() };
    let (mut st, statics) = spill_board(vec![w0.clone(), w1], vec![], &[1, 1, 1, 1], false);
    // Shrink target "b" to 2 models so each Blast(3) hit sends 2 to "b" and 1 spilled hit to "bh".
    st.alive[2] = 2;
    st.wounds[2] = vec![1, 1];
    st.positions[2].truncate(2);
    st.kits[2] = Rc::new(vec![Kit { weapons: vec![1], equipment: 0, wounds_max: 1 }; 2]);
    let base_two = vec![
        Input::Begin,
        shoot_intent("b", None),
        Input::Faces(vec![5]),          // Mortar A hits -> 2 on b, 1 on bh
        Input::Faces(vec![6, 6]),       // b saves Mortar A
        Input::Faces(vec![5]),          // Mortar B hits -> 2 on b, 1 on bh
        Input::Faces(vec![6, 6]),       // b saves Mortar B
        Input::Faces(vec![1]),          // bh fails Mortar A spill
        Input::Faces(vec![1]),          // bh fails Mortar B spill
        Input::Faces(vec![6]),          // bh morale (2 left <= half)
    ];

    let mut t1 = base_two.clone();
    t1.insert(2, Input::Choice { id: "wound_alloc:a:bh:blast:0".into(), option: String::new() });
    t1.insert(3, Input::Choice { id: "wound_alloc:a:bh:blast:1".into(), option: String::new() });
    let ActStep::NeedChoice { id, options, owner, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &t1, true)
    else { panic!("expected :blast:0") };
    assert_eq!((id.as_str(), owner.as_str()), ("wound_alloc:a:bh:blast:0", "bh"));
    assert_eq!(options, vec!["slot:0", "slot:1", "slot:2", "slot:3"]);

    t1[2] = Input::Choice { id: "wound_alloc:a:bh:blast:0".into(), option: "slot:2".into() };
    let ActStep::NeedChoice { id, options, owner, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &t1, true)
    else { panic!("expected :blast:1") };
    assert_eq!((id.as_str(), owner.as_str()), ("wound_alloc:a:bh:blast:1", "bh"));
    assert_eq!(options, vec!["slot:0", "slot:1", "slot:3"]);

    t1[3] = Input::Choice { id: "wound_alloc:a:bh:blast:1".into(), option: "slot:3".into() };
    let ActStep::Done { state: s_two, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &t1, true)
    else { panic!("both weapons answered should finish") };
    assert_eq!(s_two.positions[3], vec![st.positions[3][0], st.positions[3][1]]);

    // Split fire: group 0 fires Mortar A at "b" (spills 1 onto "bh" -> :blast:0),
    // group 1 fires Rifle directly at "bh" (declared target -> :1). Zero collision!
    let rifle = ShootProfile { name: "Rifle".into(), attacks: 1, count: 1, range: 24, ..Default::default() };
    let (mut st_sp, statics_sp) = spill_board(vec![w0, rifle], vec![], &[1, 1, 1, 1], false);
    st_sp.alive[2] = 2;
    st_sp.wounds[2] = vec![1, 1];
    st_sp.positions[2].truncate(2);
    st_sp.kits[2] = Rc::new(vec![Kit { weapons: vec![1], equipment: 0, wounds_max: 1 }; 2]);
    let split = vec![
        SplitShot { member: "Gunners".into(), weapon: "Mortar A".into(), target: "b".into() },
        SplitShot { member: "Gunners".into(), weapon: "Rifle".into(), target: "bh".into() },
    ];
    let t_split = vec![
        Input::Begin,
        shoot_intent("b", Some(split)),
        Input::Choice { id: "wound_alloc:a:bh:blast:0".into(), option: "slot:3".into() },
        Input::Choice { id: "wound_alloc:a:bh:1".into(), option: "slot:1".into() },
        Input::Faces(vec![5]),          // group 0 Mortar A hits b -> 2 on b, 1 on bh
        Input::Faces(vec![6, 6]),       // b saves
        Input::Faces(vec![1]),          // bh fails spill -> removes slot:3
        Input::Faces(vec![5]),          // group 1 Rifle hits bh
        Input::Faces(vec![1]),          // bh fails Rifle -> removes slot:1
        Input::Faces(vec![6]),          // bh morale
    ];
    let step_sp = step_activation(&statics_sp, &st_sp, "a", &Terrain::default(), seams, &t_split, true);
    let ActStep::Done { state: s_sp, .. } = step_sp
    else { panic!("split fire spill + direct should finish, got {step_sp:?}") };
    assert_eq!(s_sp.positions[3], vec![st_sp.positions[3][0], st_sp.positions[3][2]],
        "spill took slot 3 and direct group 1 took slot 1");
}

/// Deadly Blast spill keeps one model per Deadly group (no carry-over) and honours owner picks.
#[test]
fn deadly_blast_spill_keeps_one_model_per_group_and_honours_picks() {
    let gun = ShootProfile { name: "Rocket".into(), attacks: 1, count: 1, range: 24, blast: 3, deadly: 2, ..Default::default() };
    let (mut st, statics) = spill_board(vec![gun], vec![], &[2, 2, 2], false);
    st.alive[2] = 1;
    st.wounds[2] = vec![1];
    st.positions[2].truncate(1);
    st.kits[2] = Rc::new(vec![Kit { weapons: vec![1], equipment: 0, wounds_max: 1 }]);
    let seams = step_seams(EPOCH_199_MARK_GRANTS);
    let t_deadly = vec![
        Input::Begin,
        shoot_intent("b", None),
        Input::Choice { id: "wound_alloc:a:bh:blast:0".into(), option: "slot:2,slot:1".into() },
        Input::Faces(vec![5]),          // Rocket hits
        Input::Faces(vec![6]),          // b saves
        Input::Faces(vec![1, 1]),       // bh fails both Deadly(2) saves
        Input::Faces(vec![6]),          // bh morale
    ];
    let ActStep::Done { state: s_d, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &t_deadly, true)
    else { panic!("deadly blast spill should finish") };
    assert_eq!(s_d.alive[3], 1, "2 Deadly(2) groups kill 2 Tough(2) models");
    assert_eq!(s_d.positions[3], vec![st.positions[3][0]], "slots 2 and 1 killed, slot 0 untouched");
    assert_eq!(s_d.wounds[3], vec![2], "no carry-over onto slot 0");
}

/// Damage spell with Blast(3) spreading to a mixed neighbour already opens `wound_alloc:<caster>:<nj>:cast:<seq>`
/// via `tray_spell_damage` recursion and honours the neighbour owner's pick.
#[test]
fn spell_blast_spill_asks_owner_via_cast_alloc_id() {
    let (mut st, mut statics) = spill_board(vec![], vec![], &[1, 1, 1, 1], false);
    st.casts = vec![2, 0, 0, 0];
    statics[0].is_caster = true;
    statics[0].casts_per_round = 2;
    statics[0].spells = vec![Spell {
        name: "Storm".into(), status: "modeled".into(), range_in: 18.0, target_count: 1,
        threshold: 1, effect_kind: "damage".into(), effect_hits: 2,
        weapon_rules: vec!["Blast(3)".into()], ..Default::default()
    }];
    let seams = step_seams(EPOCH_199_MARK_GRANTS);
    let cast = Input::Cast(CastInput {
        seq: 0, caster: "a".into(), spell: "Storm".into(), targets: vec!["b".into()],
        base: 4, threshold: 1, ..Default::default()
    });
    let hold = Input::Intent {
        kind: HOLD, shoot: None, split: None, charge: None,
        no_step: false, no_defender_step: false, teleport: None,
    };
    let base = vec![
        Input::Begin,
        hold,
        cast,
        Input::Faces(vec![5]),          // cast succeeds -> 2 hits * Blast(3) = 6 -> 3 on b, 3 spilled on bh
        Input::Faces(vec![6, 6, 6]),    // b saves all 3
        Input::Faces(vec![1, 1, 1]),    // bh fails all 3 spilled saves
        Input::Faces(vec![6]),          // bh morale
    ];

    let mut protect = base[..6].to_vec();
    let feat = "feat:protection:cast0:bh";
    protect.insert(3, Input::Choice { id: feat.into(), option: String::new() });
    statics[3].ctx.regen_feat = 5;
    let ActStep::NeedChoice { id, owner, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &protect, true)
    else { panic!("the neighbour chooses Protection before allocating wounds") };
    assert_eq!((id.as_str(), owner.as_str()), (feat, "bh"));
    statics[3].ctx.regen_feat = 0;

    let mut t_ask = base.clone();
    t_ask.insert(3, Input::Choice { id: "wound_alloc:a:bh:cast:0".into(), option: String::new() });
    let ActStep::NeedChoice { id, options, owner, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &t_ask, true)
    else { panic!("expected NeedChoice for spell Blast spill") };
    assert_eq!((id.as_str(), owner.as_str()), ("wound_alloc:a:bh:cast:0", "bh"));
    assert_eq!(options, vec!["slot:0", "slot:1", "slot:2", "slot:3"]);

    let mut t_pick = base;
    t_pick.insert(3, Input::Choice { id: "wound_alloc:a:bh:cast:0".into(), option: "slot:3,slot:2,slot:1".into() });
    let ActStep::Done { state: s_pick, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &t_pick, true)
    else { panic!("picked spell spill should finish") };
    assert_eq!(s_pick.positions[3], vec![st.positions[3][0]], "spell Blast spill honours owner pick");
}

/// Epoch 198 control: never asks `wound_alloc:...` on Blast spill even when probed, and matches no-probe byte for byte.
#[test]
fn epoch_198_control_never_asks_on_spill_and_matches_auto() {
    let gun = ShootProfile { name: "Mortar".into(), attacks: 2, count: 1, range: 24, blast: 3, ..Default::default() };
    let (st, mut statics) = spill_board(vec![gun], vec![], &[1, 1, 1, 1], false);
    for s in &mut statics { s.ctx.rules_epoch = EPOCH_199_MARK_GRANTS - 1; }
    let seams = step_seams(EPOCH_199_MARK_GRANTS - 1);
    let base = vec![
        Input::Begin,
        shoot_intent("b", None),
        Input::Faces(vec![5, 5]),
        Input::Faces(vec![6, 6, 6]),
        Input::Faces(vec![1, 1, 1]),
        Input::Faces(vec![6]),
    ];
    let ActStep::Done { state: s_auto, lines: l_auto, landings: land_auto, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &base, true)
    else { panic!("198 auto") };

    let mut t_probed = base;
    t_probed.insert(2, Input::Choice { id: "wound_alloc:a:bh:blast:0".into(), option: String::new() });
    let ActStep::Done { state: s_probed, lines: l_probed, landings: land_probed, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &t_probed, true)
    else { panic!("198 must not open spill wound_alloc even when probed") };
    assert_eq!(s_probed.positions, s_auto.positions);
    assert_eq!(l_probed.iter().map(|l| &l.text).collect::<Vec<_>>(), l_auto.iter().map(|l| &l.text).collect::<Vec<_>>());
    assert_eq!(land_probed, land_auto);
}

#[test]
fn two_spills_share_the_neighbours_protection_answer() {
    let mortar = |name: &str| ShootProfile { name: name.into(), attacks: 1, count: 1, range: 24, blast: 3, ..Default::default() };
    let (st, mut stats) = spill_board(vec![mortar("A"), mortar("B")], vec![], &[1; 4], false);
    stats[3].ctx.regen_feat = 5;
    let id = "feat:protection:shoot:bh";
    let resolve = |answer: &str, epoch| {
        let mut stats = stats.clone();
        for s in &mut stats { s.ctx.rules_epoch = epoch; }
        let mut input = vec![Input::Begin, shoot_intent("b", None)];
        if answer != "auto" { input.push(Input::Choice { id: id.into(), option: answer.into() }); }
        for _ in 0..2 {
            input.extend([Input::Faces(vec![5]), Input::Faces(vec![6; 2])]);
        }
        for _ in 0..2 {
            input.push(Input::Faces(vec![1]));
            if matches!(answer, "use" | "auto") { input.push(Input::Faces(vec![5])); }
        }
        if answer == "keep" { input.push(Input::Faces(vec![6])); }
        step_activation(&stats, &st, "a", &Terrain::default(), step_seams(epoch), &input, true)
    };
    let legacy = resolve("auto", 198);
    let ActStep::Done { state, .. } = legacy else { panic!("legacy spill: {legacy:?}") };
    assert_eq!(state.alive[3], 4);
    assert!(state.feats_used[3].is_empty());
    let ActStep::NeedChoice { id: ask, owner, .. } = resolve("", 199) else { panic!("missing neighbour choice") };
    assert_eq!((ask.as_str(), owner.as_str()), (id, "bh"));
    for answer in ["use", "auto", "keep"] {
        let result = resolve(answer, 199);
        let ActStep::Done { state, lines, .. } = result else { panic!("spill did not finish: {answer} {result:?}") };
        assert_eq!(state.alive[3], if answer == "keep" { 2 } else { 4 }, "{answer}");
        assert_eq!(state.feats_used[3].len(), usize::from(answer != "keep"));
        if answer == "use" {
            assert_eq!(lines.iter().filter(|l| l.text.contains("uses Protection Feat")).count(), 1);
        }
    }
}
