//! The played volley reads cover from sight blockers (`sight::screen_of`) from
//! `EPOCH_95_PARITY_BATCH`. The buff line with the target's hero detached and standing 2" in front of the target as a
//! short third unit: the shooters see the target's heads over it, not its feet.
use super::*;

fn screened_line() -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = buff_line();
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.positions[3] = vec![[10.0 * IN2M, 0.0, 0.0]];
    let mut radii = (*st.radii).clone();
    radii[3] = vec![0.5 * IN2M];
    st.radii = Rc::new(radii);
    st.wounds[3] = vec![1];
    st.alive[3] = 1;
    statics[0].shoot = vec![gun("Rifle", 10, 24)];
    (st, statics)
}

fn volley_said(epoch: u32) -> (ShootResult, Vec<String>) {
    let (st, statics) = screened_line();
    let seams = Seams { sighting: true, rules_epoch: epoch, ..Default::default() };
    let terrain = crate::terrain::Terrain::default();
    let (mut tray, mut rng) = (Tray::seeded(11), crate::rng::GodotRng::new(0));
    let shot = resolve_stochastic_tray_on_board(&statics, &st, &buff_action(Some("b")), &terrain, seams, &mut rng, &mut tray).unwrap().1;
    // A door's tray (supplied with the same faces) keeps the lines it is told.
    let mut door = Tray::supplied(shot.rolls.iter().map(|r| r.faces.clone()).collect());
    let mut rng = crate::rng::GodotRng::new(0);
    resolve_stochastic_tray_on_board(&statics, &st, &buff_action(Some("b")), &terrain, seams, &mut rng, &mut door).unwrap();
    (shot, door.all_lines().into_iter().map(|l| l.text).collect())
}

fn volley(epoch: u32) -> ShootResult {
    volley_said(epoch).0
}

/// The doors write the tray's lines (#3286), so the screen line is said there too, once.
/// RED before: it stood in `ShootResult.log` only.
#[test]
fn the_door_tray_says_the_screen_line() {
    let (_, said) = volley_said(crate::acts::EPOCH_95_PARITY_BATCH);
    assert_eq!(said.iter().filter(|l| *l == SCREEN).count(), 1, "the tray says it once: {said:?}");
}

const SCREEN: &str = "Cover: b is behind a sight blocker from a (3 of 3 models) - +1 Defense";
const COVER: &str = "b is in cover: +1 Defense (saves on 3+)";

/// At 95 the target behind the third unit saves one better and the log says why; at 94 the same volley has no cover at all
/// (records stamped 94 replay byte-exact). RED before the seam: `screened` was never stamped, no line, no +1.
#[test]
fn a_unit_behind_another_unit_saves_one_better_from_95_only() {
    let at95 = volley(crate::acts::EPOCH_95_PARITY_BATCH);
    assert!(at95.log.iter().any(|l| l == SCREEN), "the screen line: {:?}", at95.log);
    assert!(at95.log.iter().any(|l| l == COVER), "the save used the +1: {:?}", at95.log);
    let saves = |r: &ShootResult| r.rolls.iter().filter(|r| r.kind == "defense").map(|r| r.target).collect::<Vec<_>>();
    assert!(!saves(&at95).is_empty() && saves(&at95).iter().all(|&t| t == 3), "Defense 4+ saves on 3+: {:?}", at95.rolls);
    let at94 = volley(94);
    assert!(at94.log.iter().all(|l| !l.contains("cover") && !l.contains("Cover")), "no cover at 94: {:?}", at94.log);
    assert!(!saves(&at94).is_empty() && saves(&at94).iter().all(|&t| t == 4), "no +1 at 94: {:?}", at94.rolls);
}

/// The Takedown pick (resolved as a unit of one) is in cover when the volley's screen hides THAT model,
/// in slot order after the earlier groups landed; no screen (below 95) leaves the unit flag. Three models: the launcher
/// (Tough 2, picked first) hidden behind a wall, two in the open. RED before: `hidden` was not read, the pick had no cover.
#[test]
fn the_takedown_pick_reads_its_own_screen() {
    let mut st = four_unit_line();
    st.positions[0] = vec![[4.0 * IN2M, 0.0, 0.0], [7.0 * IN2M, 0.0, 0.0], [8.0 * IN2M, 0.0, 0.0]];
    (st.wounds[0], Rc::make_mut(&mut st.radii)[0], st.alive[0]) = (vec![2, 1, 1], vec![0.016; 3], 3);
    let k = |w: u16, x: i64| crate::state::Kit { weapons: vec![w], equipment: 0, wounds_max: x };
    st.kits = vec![Rc::new(vec![k(1, 2), k(0, 1), k(0, 1)])];
    let hidden = [true, false, false];
    let at = |h: Option<&[bool]>, groups: &[i64]| {
        let (c, s, _, _) = takedown_pick_info_after(&[], &st, 0, Cover::Recorded(None), false, h, groups, None);
        c || s
    };
    assert!(at(Some(&hidden), &[]), "the launcher behind the wall is in cover of its own");
    assert!(!at(Some(&hidden), &[2]), "killed: the next pick stands in the open");
    assert!(!at(None, &[]), "no screen (below 95): the unit flag, no cover");
}

fn board_with_boxes(boxes: Vec<([f64; 2], [f64; 2], i32)>) -> crate::terrain::Terrain {
    crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
        sandbox: boxes.into_iter().map(|(c, he, kind)| crate::terrain::Obb {
            c: [c[0] * IN2M, c[1] * IN2M], he: [he[0] * IN2M, he[1] * IN2M], yaw: 0.0, kind, slabs: Vec::new(),
        }).collect(),
        ..Default::default()
    })
}

fn container_volley(weapon: ShootProfile, kind: i64, target_in_cover: bool, epoch: u32) -> (ShootResult, Vec<String>) {
    let (mut st, mut statics) = buff_line();
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.positions[0] = vec![[0.0, 0.0, 0.0], [0.0, 0.0, 1.5 * IN2M], [0.0, 0.0, 3.0 * IN2M]];
    st.positions[1] = vec![[-20.0 * IN2M, 0.0, -20.0 * IN2M]];
    st.positions[2] = [-3.0, -1.5, 0.0, 1.5, 3.0].iter().map(|&z| [12.0 * IN2M, 0.0, z * IN2M]).collect();
    st.positions[3] = vec![[30.0 * IN2M, 0.0, 20.0 * IN2M]];
    st.wounds[0] = vec![1; 3];
    st.wounds[2] = vec![1; 5];
    st.alive[0] = 3;
    st.alive[2] = 5;
    st.in_cover[2] = target_in_cover;
    let mut radii = (*st.radii).clone();
    radii[0] = vec![0.016; 3];
    radii[2] = vec![0.016; 5];
    st.radii = Rc::new(radii);
    statics[0].model_count = 3;
    statics[0].ctx.quality = 2;
    statics[0].ctx.rules_epoch = epoch;
    statics[0].shoot = vec![weapon];
    statics[2].model_count = 5;
    statics[2].ctx.models = 5;
    statics[2].ctx.rules_epoch = epoch;
    let terrain = board_with_boxes(vec![([9.0, -1.5], [0.5, 2.25], crate::terrain::CONTAINER)]);
    let action = Action { kind, dest: if kind == ADVANCE { Some([1.0 * IN2M, 0.0, 3.0 * IN2M]) } else { None }, ..buff_action(Some("b")) };
    let seams = Seams { sighting: true, shelf_sight: true, moved_shoot: true, rules_epoch: epoch, ..Default::default() };
    let (mut tray, mut rng) = (Tray::seeded(11), crate::rng::GodotRng::new(0));
    let shot = resolve_stochastic_tray_on_board(&statics, &st, &action, &terrain, seams, &mut rng, &mut tray).unwrap().1;
    let mut door = Tray::supplied(shot.rolls.iter().map(|r| r.faces.clone()).collect());
    let mut rng = crate::rng::GodotRng::new(0);
    resolve_stochastic_tray_on_board(&statics, &st, &action, &terrain, seams, &mut rng, &mut door).unwrap();
    (shot, door.all_lines().into_iter().map(|l| l.text).collect())
}

/// #1937 played-path proof (core resolve): a target partly behind a sight-blocking container (3 of 5 models hidden, 2 open)
/// gets +1 Defense cover; held rules-3.6 Indirect lifts sight-blocker cover while keeping terrain cover; moved Indirect does not.
#[test]
fn a_target_partly_behind_a_container_gets_cover_and_held_indirect_lifts_it() {
    let e = crate::acts::EPOCH_141_TAKEDOWN_INDIRECT_SCREEN_LIFT;
    let saves = |r: &ShootResult| r.rolls.iter().filter(|r| r.kind == "defense").map(|r| r.target).collect::<Vec<_>>();
    let plain = gun("Rifle", 10, 24);
    let (shot, said) = container_volley(plain, HOLD, false, e);
    assert!(said.iter().any(|l| l == "Cover: b is behind a sight blocker from a (3 of 5 models) - +1 Defense"), "{said:?}");
    assert!(!saves(&shot).is_empty() && saves(&shot).iter().all(|&t| t == 3), "container cover gives 3+: {:?}", shot.rolls);

    let indirect = ShootProfile { indirect: true, indirect_cover_needs_hold: true, ..gun("Mortar", 10, 24) };
    let (held_open, held_said) = container_volley(indirect.clone(), HOLD, false, e);
    assert!(held_said.iter().any(|l| l == "Indirect: Mortar ignores b's cover from sight blockers"), "{held_said:?}");
    assert!(!saves(&held_open).is_empty() && saves(&held_open).iter().all(|&t| t == 4), "held Indirect lifts container cover -> 4+: {:?}", held_open.rolls);

    let (moved_open, _) = container_volley(indirect.clone(), ADVANCE, false, e);
    assert!(!saves(&moved_open).is_empty() && saves(&moved_open).iter().all(|&t| t == 3), "moved Indirect keeps container cover -> 3+: {:?}", moved_open.rolls);

    let (held_terrain, terrain_said) = container_volley(indirect, HOLD, true, e);
    assert!(terrain_said.iter().any(|l| l == "Indirect: Mortar ignores b's cover from sight blockers"), "{terrain_said:?}");
    assert!(terrain_said.iter().any(|l| l == "Indirect: a — b's cover counts (only sight-blocker cover is ignored)"), "{terrain_said:?}");
    assert!(!saves(&held_terrain).is_empty() && saves(&held_terrain).iter().all(|&t| t == 3), "terrain cover stays under 3.6 Indirect -> 3+: {:?}", held_terrain.rolls);
}

fn takedown_container_volley(weapon: &ShootProfile, kind: i64, pick_in_forest: bool, epoch: u32) -> (ShootResult, Vec<String>) {
    let (mut st, mut statics) = buff_line();
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.positions[0] = vec![[0.0, 0.0, 3.0 * IN2M]];
    st.positions[1] = vec![[-20.0 * IN2M, 0.0, -20.0 * IN2M]];
    // Slots 0 & 1 stand in the open (unit is NOT screened); slot 2 (Tough(2) champion, picked first) hides behind the container.
    st.positions[2] = vec![[12.0 * IN2M, 0.0, 3.0 * IN2M], [12.0 * IN2M, 0.0, 1.5 * IN2M], [12.0 * IN2M, 0.0, -2.0 * IN2M]];
    st.positions[3] = vec![[30.0 * IN2M, 0.0, 20.0 * IN2M]];
    st.wounds[0] = vec![1];
    st.wounds[2] = vec![1, 1, 2];
    st.alive[0] = 1;
    st.alive[2] = 3;
    let k = |w: u16, x: i64| crate::state::Kit { weapons: vec![w], equipment: 0, wounds_max: x };
    st.kits = vec![Rc::new(vec![]), Rc::new(vec![]), Rc::new(vec![k(0, 1), k(0, 1), k(1, 2)]), Rc::new(vec![])];
    let mut radii = (*st.radii).clone();
    radii[0] = vec![0.016];
    radii[2] = vec![0.016; 3];
    st.radii = Rc::new(radii);
    statics[0].model_count = 1;
    statics[0].ctx.quality = 2;
    statics[0].ctx.rules_epoch = epoch;
    statics[0].shoot = vec![weapon.clone()];
    statics[2].model_count = 3;
    statics[2].ctx.models = 3;
    statics[2].ctx.rules_epoch = epoch;
    let mut boxes = vec![([9.0, -2.0], [0.5, 1.5], crate::terrain::CONTAINER)];
    if pick_in_forest {
        boxes.push(([12.0, -2.0], [1.0, 1.0], crate::terrain::FOREST));
    }
    let terrain = board_with_boxes(boxes);
    let action = Action { kind, dest: if kind == ADVANCE { Some([1.0 * IN2M, 0.0, 3.0 * IN2M]) } else { None }, ..buff_action(Some("b")) };
    let seams = Seams { sighting: true, shelf_sight: true, moved_shoot: true, tray_exact: true, rules_epoch: epoch, ..Default::default() };
    let (mut tray, mut rng) = (Tray::seeded(11), crate::rng::GodotRng::new(0));
    let shot = resolve_stochastic_tray_on_board(&statics, &st, &action, &terrain, seams, &mut rng, &mut tray).unwrap().1;
    let mut door = Tray::supplied(shot.rolls.iter().map(|r| r.faces.clone()).collect());
    let mut rng = crate::rng::GodotRng::new(0);
    resolve_stochastic_tray_on_board(&statics, &st, &action, &terrain, seams, &mut rng, &mut door).unwrap();
    (shot, door.all_lines().into_iter().map(|l| l.text).collect())
}

/// #1937 (`EPOCH_141_TAKEDOWN_INDIRECT_SCREEN_LIFT`): rules-3.6 Indirect lifts sight-blocker cover on Takedown picks while
/// preserving terrain cover. Below epoch 141, `takedown_pick_info_after` collapsed terrain and screen cover so Indirect
/// still left a screened Takedown pick at +1 Defense.
#[test]
fn indirect_lifts_sight_blocker_cover_on_takedown_picks_from_epoch_141() {
    use crate::acts::EPOCH_141_TAKEDOWN_INDIRECT_SCREEN_LIFT;
    let saves = |r: &ShootResult| r.rolls.iter().filter(|r| r.kind == "defense").map(|r| r.target).collect::<Vec<_>>();
    let sniper = ShootProfile { takedown: true, ..gun("Sniper", 6, 24) };
    let indirect_sniper = ShootProfile { takedown: true, indirect: true, indirect_cover_needs_hold: true, ..gun("Indirect Sniper", 6, 24) };

    // Non-Indirect Takedown keeps sight-blocker cover (+1 -> 3+).
    let (plain, _) = takedown_container_volley(&sniper, HOLD, false, EPOCH_141_TAKEDOWN_INDIRECT_SCREEN_LIFT);
    assert!(!saves(&plain).is_empty() && saves(&plain).iter().all(|&t| t == 3), "plain Takedown behind container gets 3+: {:?}", plain.log);

    // Pre-141 leg (epoch 140): Indirect Takedown kept sight-blocker cover (+1 -> 3+), byte-exact legacy replay.
    let old_ind = takedown_container_volley(&indirect_sniper, HOLD, false, EPOCH_141_TAKEDOWN_INDIRECT_SCREEN_LIFT - 1).0;
    assert!(!saves(&old_ind).is_empty() && saves(&old_ind).iter().all(|&t| t == 3), "below 141 keeps legacy Takedown cover 3+: {:?}", old_ind.log);

    // Epoch 141 leg: held Indirect Takedown lifts container cover (-> 4+) and logs the lift.
    let new_res = takedown_container_volley(&indirect_sniper, HOLD, false, EPOCH_141_TAKEDOWN_INDIRECT_SCREEN_LIFT);
    assert!(!saves(&new_res.0).is_empty() && saves(&new_res.0).iter().all(|&t| t == 4), "from 141 Indirect lifts Takedown container cover -> 4+: {:?}", new_res.0.log);
    assert!(new_res.1.iter().any(|l| l == "Indirect: Indirect Sniper ignores b's cover from sight blockers"), "{:?}", new_res.1);

    // Moved Indirect Takedown (requires Hold) keeps container cover (+1 -> 3+).
    let (moved_ind, _) = takedown_container_volley(&indirect_sniper, ADVANCE, false, EPOCH_141_TAKEDOWN_INDIRECT_SCREEN_LIFT);
    assert!(!saves(&moved_ind).is_empty() && saves(&moved_ind).iter().all(|&t| t == 3), "moved Indirect keeps Takedown cover 3+: {:?}", moved_ind.log);

    // Held Indirect Takedown when sniped model ALSO stands inside cover terrain (Forest) keeps terrain cover (+1 -> 3+).
    let (forest_ind, forest_said) = takedown_container_volley(&indirect_sniper, HOLD, true, EPOCH_141_TAKEDOWN_INDIRECT_SCREEN_LIFT);
    assert!(!saves(&forest_ind).is_empty() && saves(&forest_ind).iter().all(|&t| t == 3), "terrain cover stays on Indirect Takedown -> 3+: {:?}", forest_ind.log);
    assert!(forest_said.iter().any(|l| l == "Indirect: Indirect Sniper ignores b's cover from sight blockers"), "{forest_said:?}");
}
