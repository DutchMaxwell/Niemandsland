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
        let (c, s, _, _, _) = takedown_pick_info_after(&[], &st, 0, Cover::Recorded(None), false, h, groups, (None, None, false));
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
    container_volley_marked(weapon, kind, target_in_cover, epoch, None, false)
}

/// `UnitStatic::build_for` on the real catalogue of a plain rifle unit (no Indirect rule) of `system`: the stamp its weapons
/// would carry as native Indirect weapons.
fn shipped_stamp(system: &str, epoch: u32) -> crate::unit::IndirectStamp {
    let header = format!(r#"{{"kind":"header","knobs":{{}},"profiles":{{"p":{{"unit_id":"p","name":"Rifles","quality":4,"defense":4,
        "tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"{system}",
        "faction_folder":"","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{{"advance":6.0,"rush":12.0}},
        "weapons":[{{"name":"Rifle","range":24,"attacks":6,"count":1,"ap":0,"rules":[]}}]}}}}}}"#);
    let header = crate::acts::read_act_header(&header).expect("header");
    let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    crate::unit::UnitStatic::build_for(&mut reg, header.profiles.get("p").expect("p"), epoch).indirect_stamp
}

/// GF / AoF Core Rules v3.6.1, Indirect: "When using Hold actions and shooting, may target enemies that are not in line of
/// sight as if in line of sight, and ignores Cover from Sight Blockers." The shipped catalogues stamp exactly that on a
/// weapon that gets Indirect: both waivers need Hold, the sight waiver is on.
#[test]
fn the_shipped_indirect_stamp_needs_hold_for_both_waivers() {
    let held = crate::unit::IndirectStamp { los_waiver_off: false, los_needs_hold: true, cover_needs_hold: true };
    for system in ["gf", "aof"] {
        assert_eq!(shipped_stamp(system, crate::acts::EPOCH_170_MARKED_TARGET_SPELLS), held, "{system}");
    }
}

thread_local! {
    /// The attackers-side records left on b after the last `container_volley_marked` volley.
    static MARKS_LEFT: std::cell::Cell<usize> = const { std::cell::Cell::new(usize::MAX) };
}

/// `container_volley` with a marked-target spell's record waiting on the target `b` (`spell`, `grant`).
fn container_volley_marked(
    weapon: ShootProfile, kind: i64, target_in_cover: bool, epoch: u32, mark: Option<(&str, &str)>, hidden: bool,
) -> (ShootResult, Vec<String>) {
    let (mut st, mut statics) = buff_line();
    if let Some((spell, grant)) = mark {
        st.buffs[2].push(crate::mods::LiveMod {
            hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: 0,
            grants_rule: Rc::from(grant), scope: Rc::from("shooting"), model: false, attackers: true, once: true, game: false,
            name: Rc::from(spell),
        });
    }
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
    // the stamp the shipped catalogue gives a plain gf rifle unit: the waivers need Hold
    statics[0].indirect_stamp = shipped_stamp("gf", epoch);
    // `hidden`: a longer container hides every model of b from every model of a
    let terrain = board_with_boxes(vec![if hidden { ([9.0, 0.0], [0.5, 6.0], crate::terrain::CONTAINER) } else { ([9.0, -1.5], [0.5, 2.25], crate::terrain::CONTAINER) }]);
    let action = Action { kind, dest: if kind == ADVANCE { Some([1.0 * IN2M, 0.0, 3.0 * IN2M]) } else { None }, ..buff_action(Some("b")) };
    let seams = Seams { sighting: true, shelf_sight: true, moved_shoot: true, rules_epoch: epoch, ..Default::default() };
    let (mut tray, mut rng) = (Tray::seeded(11), crate::rng::GodotRng::new(0));
    let (after, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &terrain, seams, &mut rng, &mut tray).unwrap();
    MARKS_LEFT.with(|m| m.set(after.buffs[2].iter().filter(|r| r.attackers).count()));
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

/// GF v3.6.1 DAO Union, Coordinated Aggression ("... which friendly units get AP(1) on their weapons when shooting against
/// once"): from the pending epoch a volley at the marked unit saves one worse and the log names the spell; one below, the
/// record waits and nothing changes.
#[test]
fn coordinated_aggression_hands_the_next_volley_ap_one() {
    let e = crate::acts::EPOCH_170_MARKED_TARGET_SPELLS;
    let live = crate::acts::CURRENT_RULES_EPOCH;
    let saves = |r: &ShootResult| r.rolls.iter().filter(|r| r.kind == "defense").map(|r| r.target).collect::<Vec<_>>();
    let mark = Some(("Coordinated Aggression", crate::spell::MARK_AP_SHOOTING));
    let (before, before_said) = container_volley_marked(gun("Rifle", 10, 24), HOLD, false, e - 1, mark, false);
    let (after, said) = container_volley_marked(gun("Rifle", 10, 24), HOLD, false, live, mark, false);
    assert!(!saves(&before).is_empty() && saves(&before).iter().all(|&t| t == 3), "{:?}", before.rolls);
    assert!(!saves(&after).is_empty() && saves(&after).iter().all(|&t| t == 4), "AP(+1): 3+ becomes 4+: {:?}", after.rolls);
    assert!(said.iter().any(|l| l == "Coordinated Aggression: a shoots with AP(+1) against b (once)"), "{said:?}");
    assert_eq!(MARKS_LEFT.with(|m| m.get()), 0, "the volley spends the mark (once)");
    assert!(!before_said.iter().any(|l| l.contains("Coordinated Aggression")), "{before_said:?}");
}

/// AoF v3.6.1 Dragon Empire, Ancestral Guidance ("... which friendly units get Indirect on their weapons against once"),
/// read with GF v3.6.1 Indirect ("When using Hold actions and shooting, may target enemies that are not in line of sight as
/// if in line of sight, and ignores Cover from Sight Blockers"): from `EPOCH_170_MARKED_TARGET_SPELLS` a plain rifle fires
/// at the marked unit exactly as a native Indirect weapon of the unit — held, it shoots a unit no model sees and ignores
/// the sight blocker's cover; moved, neither, and no to-hit penalty (3.6.1 prints none) — and the log names the spell.
/// One below, the rifle fires as a rifle.
#[test]
fn ancestral_guidance_makes_the_next_volley_indirect() {
    let e = crate::acts::EPOCH_170_MARKED_TARGET_SPELLS;
    let live = crate::acts::CURRENT_RULES_EPOCH;
    let saves = |r: &ShootResult| r.rolls.iter().filter(|r| r.kind == "defense").map(|r| r.target).collect::<Vec<_>>();
    let hits = |r: &ShootResult| r.rolls.iter().filter(|r| r.kind == "attack").map(|r| (r.count, r.target)).collect::<Vec<_>>();
    let mark = Some(("Ancestral Guidance", crate::spell::MARK_INDIRECT_WEAPONS));
    let native = ShootProfile { indirect: true, indirect_ignores_los: Some(true), indirect_los_needs_hold: true,
        indirect_cover_needs_hold: true, ..gun("Mortar", 10, 24) };
    let rifle = || gun("Rifle", 10, 24);
    let run = |w: ShootProfile, kind: i64, epoch: u32, m: Option<(&str, &str)>, hidden: bool| {
        container_volley_marked(w, kind, false, epoch, m, hidden)
    };
    // sight: no model of b is seen
    let (plain_hidden, _) = run(rifle(), HOLD, e - 1, mark, true);
    let (guided_hidden, said) = run(rifle(), HOLD, live, mark, true);
    let (native_hidden, _) = run(native.clone(), HOLD, live, None, true);
    assert!(hits(&plain_hidden).is_empty(), "one below: a rifle cannot shoot an unseen unit: {:?}", plain_hidden.rolls);
    assert!(!hits(&guided_hidden).is_empty(), "held: the guided rifle shoots the unseen unit: {:?}", guided_hidden.rolls);
    assert_eq!((hits(&guided_hidden), saves(&guided_hidden)), (hits(&native_hidden), saves(&native_hidden)));
    assert!(said.iter().any(|l| l == "Ancestral Guidance: a's weapons shoot as Indirect against b (once)"), "{said:?}");
    let (moved_hidden, _) = run(rifle(), ADVANCE, live, mark, true);
    assert!(hits(&moved_hidden).is_empty(), "moved: no sight waiver without Hold: {:?}", moved_hidden.rolls);
    let (_, _) = run(rifle(), HOLD, live, mark, true);
    assert_eq!(MARKS_LEFT.with(|m| m.get()), 0, "the volley spends the mark (once)");
    // cover: 3 of 5 models behind the blocker
    let (plain_held, _) = run(rifle(), HOLD, e - 1, mark, false);
    let (guided_held, _) = run(rifle(), HOLD, live, mark, false);
    let (native_held, _) = run(native.clone(), HOLD, live, None, false);
    assert!(!saves(&plain_held).is_empty() && saves(&plain_held).iter().all(|&t| t == 3), "{:?}", plain_held.rolls);
    assert!(!saves(&guided_held).is_empty() && saves(&guided_held).iter().all(|&t| t == 4), "held: cover goes: {:?}", guided_held.rolls);
    assert_eq!(saves(&guided_held), saves(&native_held));
    // moved: the waivers need Hold, so the blocker's cover stays — as for the native weapon
    let (guided_moved, _) = run(rifle(), ADVANCE, live, mark, false);
    let (native_moved, _) = run(native, ADVANCE, live, None, false);
    assert!(!saves(&guided_moved).is_empty() && saves(&guided_moved).iter().all(|&t| t == 3), "{:?}", guided_moved.rolls);
    assert_eq!((hits(&guided_moved), saves(&guided_moved)), (hits(&native_moved), saves(&native_moved)));
}

/// GF v3.6.1 Robot Legions, Triangulation Bots (and Indirect Mark, Nature's Guidance: the same "Indirect" record), read with
/// GF v3.6.1 Indirect ("When using Hold actions and shooting, may target enemies that are not in line of sight as if in line
/// of sight, and ignores Cover from Sight Blockers"): from `EPOCH_173_INDIRECT_MARK_HOLD` a plain rifle fires at the marked
/// unit exactly as a native Indirect weapon of the unit — held, it shoots a unit no model sees and ignores the sight
/// blocker's cover; moved, neither — and the log names the spell. One below, the mark waives both for a moved volley too.
#[test]
fn an_indirect_mark_needs_hold_from_epoch_173() {
    let e = crate::acts::EPOCH_173_INDIRECT_MARK_HOLD;
    let live = crate::acts::CURRENT_RULES_EPOCH;
    let saves = |r: &ShootResult| r.rolls.iter().filter(|r| r.kind == "defense").map(|r| r.target).collect::<Vec<_>>();
    let hits = |r: &ShootResult| r.rolls.iter().filter(|r| r.kind == "attack").map(|r| (r.count, r.target)).collect::<Vec<_>>();
    let mark = Some(("Triangulation Bots", "Indirect"));
    let native = ShootProfile { indirect: true, indirect_ignores_los: Some(true), indirect_los_needs_hold: true,
        indirect_cover_needs_hold: true, ..gun("Mortar", 10, 24) };
    let run = |w: ShootProfile, kind: i64, epoch: u32, m: Option<(&str, &str)>, hidden: bool| {
        container_volley_marked(w, kind, false, epoch, m, hidden)
    };
    // one below: a moved volley still fires at the unseen marked unit and its sight-blocker cover goes
    let (old_moved_hidden, _) = run(gun("Rifle", 10, 24), ADVANCE, e - 1, mark, true);
    let (old_moved_cover, _) = run(gun("Rifle", 10, 24), ADVANCE, e - 1, mark, false);
    assert!(!hits(&old_moved_hidden).is_empty(), "one below: the mark waives sight for a moved volley: {:?}", old_moved_hidden.rolls);
    assert!(!saves(&old_moved_cover).is_empty() && saves(&old_moved_cover).iter().all(|&t| t == 4), "{:?}", old_moved_cover.rolls);
    // sight: held as the native weapon, moved not at all
    let (held_hidden, said) = run(gun("Rifle", 10, 24), HOLD, live, mark, true);
    let (native_hidden, _) = run(native.clone(), HOLD, live, None, true);
    assert!(!hits(&held_hidden).is_empty(), "held: the marked rifle shoots the unseen unit: {:?}", held_hidden.rolls);
    assert_eq!((hits(&held_hidden), saves(&held_hidden)), (hits(&native_hidden), saves(&native_hidden)));
    assert!(said.iter().any(|l| l == "Triangulation Bots: a's weapons shoot as Indirect against b (once)"), "{said:?}");
    assert_eq!(MARKS_LEFT.with(|m| m.get()), 0, "the volley spends the mark (once)");
    let (moved_hidden, _) = run(gun("Rifle", 10, 24), ADVANCE, live, mark, true);
    assert!(hits(&moved_hidden).is_empty(), "moved: no sight waiver without Hold: {:?}", moved_hidden.rolls);
    let rifle = gun("Rifle", 10, 24);
    let moved_173 = run(rifle, ADVANCE, crate::acts::EPOCH_173_INDIRECT_MARK_HOLD, mark, true).0;
    assert_eq!(hits(&moved_173), vec![], "moved at EPOCH_173_INDIRECT_MARK_HOLD: no sight waiver without Hold");
    // cover: held, the blocker's cover goes; moved, it stays — as for the native weapon
    let (held_cover, _) = run(gun("Rifle", 10, 24), HOLD, live, mark, false);
    assert!(!saves(&held_cover).is_empty() && saves(&held_cover).iter().all(|&t| t == 4), "held: cover goes: {:?}", held_cover.rolls);
    let (moved_cover, _) = run(gun("Rifle", 10, 24), ADVANCE, live, mark, false);
    let (native_moved, _) = run(native, ADVANCE, live, None, false);
    assert!(!saves(&moved_cover).is_empty() && saves(&moved_cover).iter().all(|&t| t == 3), "moved: cover stays: {:?}", moved_cover.rolls);
    assert_eq!((hits(&moved_cover), saves(&moved_cover)), (hits(&native_moved), saves(&native_moved)));
}
