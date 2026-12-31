//! A joined Hero alone names the morale line from `PENDING_EPOCH_LONE_HERO_MORALE_NAME` (GF / AoF Core Rules v3.6.1 p. 2,
//! Hero). Below 255 the line replays with the fallen squad's name.
use super::*;
use super::save_lines::att_def;
use super::volley_landings::volley_line;

/// The lone-Hero morale fixture: "Cultists" (host 2) has no model left, its joined Hero "Champion" (3) stands.
fn lone(epoch: u32) -> (State, Vec<UnitStatic>, Seams) {
    let mut statics = vec![UnitStatic::default(); 4];
    let (mut st, _) = att_def(5, 1);
    (statics[0].name, statics[2].name, statics[3].name) = ("Gunners".into(), "Cultists".into(), "Champion".into());
    (statics[2].model_count, statics[2].quality, statics[2].ctx.quality, statics[3].quality) = (10, 4, 4, 3);
    (statics[3].model_count, statics[3].wounds_max) = (1, vec![1]);
    (st.positions[2], st.wounds[2], st.alive[2]) = (vec![], vec![], 0);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![], vec![], vec![3], vec![]]), Rc::new(vec![None, None, None, Some(2)]));
    (st.alive[3], st.wounds[3], st.morale_bonus[3]) = (1, vec![1], 1);
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
    (st, statics, seams)
}

/// The shooting lines from a volley at the lone hero: hit dice, saves, then the morale die.
fn shooting(epoch: u32) -> Vec<String> {
    let (mut st, mut statics) = volley_line();
    (st.positions[2], st.wounds[2], st.alive[2]) = (vec![], vec![], 0);
    Rc::make_mut(&mut st.radii)[2] = vec![];
    (st.positions[3], st.wounds[3], st.alive[3]) = (vec![[12.0 * IN2M, 0.0, 0.0]], vec![6], 1);
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    st.profiles = Rc::new(Profiles { list: vec![st.profiles.list[0].clone(); 4], index: HashMap::new() });
    (statics[0].name, statics[2].name, statics[3].name, statics[0].shoot[0].name) = ("Gunners".into(), "Cultists".into(), "Champion".into(), "Rifle".into());
    (statics[2].ctx.defense, statics[3].ctx.defense, statics[3].model_count, statics[3].wounds_max) = (6, 6, 1, vec![6]);
    (statics[2].quality, statics[3].quality, statics[2].ctx.quality) = (4, 4, 4);
    let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, hero_counts_in_size: true, ..Seams::default() };
    let mut tray = Tray::supplied(vec![vec![6; 4], vec![1, 1, 1, 6], vec![1]]);
    resolve_stochastic_tray_on_board(&statics, &st, &action, &Terrain::default(), seams, &mut GodotRng::new(0), &mut tray).unwrap();
    tray.all_lines().into_iter().map(|l| l.text).collect()
}

/// The melee outcome lines of the lone Hero at `epoch`, one failed die.
fn melee(epoch: u32) -> Vec<String> {
    let (mut st, statics, seams) = lone(epoch);
    let mut tray = Tray::supplied(vec![vec![1]]);
    tray_morale_for(&mut st, &statics, 3, true, true, None, seams, &mut tray, &mut ShootResult::default(), None, None);
    tray.all_lines().into_iter().map(|l| l.text).collect()
}

/// One Mind Control test on the lone Hero at `epoch`, one passing die.
fn control(epoch: u32) -> Vec<String> {
    let (mut st, statics, seams) = lone(epoch);
    let mut tray = Tray::supplied(vec![vec![6]]);
    control_morale_passed(&statics, &mut st, 3, ControlMoraleSource { owner: "Champion", rule: "Mind Control", on_target: true }, seams, &mut tray, &mut ShootResult::default());
    tray.all_lines().into_iter().map(|l| l.text).collect()
}

/// 199 and 254 replay the old name; 255 names the Hero in the shooting line, the lender line and the outcome.
#[test]
fn a_shooting_morale_line_names_the_lone_hero_from_255() {
    let old = [
        "Hero: Champion is the unit now — shots from Gunners at Cultists are measured and saved as the hero",
        "Gunners fires at Cultists",
        "Gunners fires Rifle at Cultists — 4 hits",
        "Champion saves on 6+",
        "Cultists takes 3 wounds (1/3)",
        "Cultists takes wounds at half strength or less (1/3 models) — morale test ({cite})",
        "Hero Champion tests on behalf of Cultists (Q4+)",
        "Cultists fails morale — Shaken",
    ];
    assert_eq!(shooting(199), old, "199 replays the old name");
    assert_eq!(shooting(254), old, "254 replays the old name");
    assert_eq!(shooting(255), [
        "Hero: Champion is the unit now — shots from Gunners at Cultists are measured and saved as the hero",
        "Gunners fires at Cultists",
        "Gunners fires Rifle at Cultists — 4 hits",
        "Champion saves on 6+",
        "Cultists takes 3 wounds (1/3)",
        "Champion takes wounds at half strength or less (1/3 models) — morale test ({cite})",
        "Hero Champion takes the morale test (Q4+)",
        "Champion fails morale — Shaken",
    ], "255 names the Hero who still stands");
}

/// The melee outcome and bonus lines switch at 255, and 254 keeps the host's name.
#[test]
fn a_melee_morale_line_names_the_lone_hero_from_255() {
    let old = [
        "Hero Champion tests on behalf of Cultists (Q3+)",
        "Banner: Cultists gets +1 to morale test rolls (passes on 2+)",
        "Cultists fails morale — Shaken",
    ];
    assert_eq!(melee(199), old, "199 replays the old name");
    assert_eq!(melee(254), old, "254 replays the old name");
    assert_eq!(melee(255), [
        "Hero Champion takes the morale test (Q3+)",
        "Banner: Champion gets +1 to morale test rolls (passes on 2+)",
        "Champion fails morale — Shaken",
    ], "255 names the Hero who still stands");
}

/// One Fatigue Debuff test on the lone Hero at `epoch`, one passing die.
fn fatigue(epoch: u32) -> Vec<String> {
    let (mut st, statics, seams) = lone(epoch);
    let mut tray = Tray::supplied(vec![vec![6]]);
    control_morale_passed(&statics, &mut st, 3, ControlMoraleSource { owner: "Champion", rule: "Fatigue Debuff", on_target: true }, seams, &mut tray, &mut ShootResult::default());
    tray.all_lines().into_iter().map(|l| l.text).collect()
}

/// The Fatigue Debuff outcome line names the lone Hero from 255.
#[test]
fn a_fatigue_debuff_morale_line_names_the_lone_hero_from_255() {
    assert_eq!(fatigue(254), [
        "Hero Champion tests on behalf of Cultists (Q3+)",
        "Banner: Cultists gets no +1 against Fatigue Debuff (only shooting or melee)",
        "Cultists passes morale",
    ], "254 replays the old name");
    assert_eq!(fatigue(255), [
        "Hero Champion takes the morale test (Q3+)",
        "Banner: Champion gets no +1 against Fatigue Debuff (only shooting or melee)",
        "Champion passes morale",
    ], "255 names the Hero who still stands");
}

/// The Mind Control outcome line names the lone Hero from 255.
#[test]
fn a_mind_control_morale_line_names_the_lone_hero_from_255() {
    assert_eq!(control(254), [
        "Hero Champion tests on behalf of Cultists (Q3+)",
        "Banner: Cultists gets no +1 against Mind Control (only shooting or melee)",
        "Cultists passes morale",
    ], "254 replays the old name");
    assert_eq!(control(255), [
        "Hero Champion takes the morale test (Q3+)",
        "Banner: Champion gets no +1 against Mind Control (only shooting or melee)",
        "Champion passes morale",
    ], "255 names the Hero who still stands");
}

/// While the squad still has a model, the morale line keeps the squad's name at 255.
#[test]
fn a_squad_with_a_model_keeps_its_name_at_255() {
    let (mut st, statics, seams) = lone(255);
    (st.positions[2], st.wounds[2], st.alive[2]) = (vec![[12.0 * IN2M, 0.0, 0.0]], vec![1], 1);
    Rc::make_mut(&mut st.radii)[2] = vec![IN2M];
    let mut tray = Tray::supplied(vec![vec![6]]);
    tray_morale_for(&mut st, &statics, 3, false, true, None, seams, &mut tray, &mut ShootResult::default(), None, None);
    let lines: Vec<String> = tray.all_lines().into_iter().map(|l| l.text).collect();
    assert_eq!(lines, [
        "Hero Champion tests on behalf of Cultists (Q3+)",
        "Banner: Cultists gets +1 to morale test rolls (passes on 2+)",
        "Cultists passes morale",
    ], "{lines:?}");
}
