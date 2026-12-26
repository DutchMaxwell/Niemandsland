//! Z4a (Regiments 3.6.1): pins of the shared 3.6.1 setup, movement and terrain rules as they reach an AoF: Regiments
//! (`aofr`) unit at `CURRENT_RULES_EPOCH`. Book: AoF: Regiments Advanced Rules v3.6.1 (ADV, the print-friendly text's
//! line numbers cited per test).
use super::*;
use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_178_CONSOLIDATE_DANGEROUS_UNIT};
use crate::mv::step::MoveRules;
use crate::mv::FAST_PLANNER_GUARD as GUARD;
use crate::rules::Registries;
use crate::state::Profile;

const NOW: u32 = CURRENT_RULES_EPOCH;

fn registries() -> Registries {
    Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")))
}

fn aofr(rules: &[&str]) -> Profile {
    serde_json::from_value(serde_json::json!({"unit_id": "u", "name": "u", "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": [1], "model_count": 1, "weapons": [], "game_system": "aofr", "faction_folder": "goblins",
        "special_rules": rules, "item_grants": []}))
    .unwrap()
}

/// The `aofr` registry entry `name` resolves to for an AoF: Regiments unit (faction row, else the common row).
fn entry(name: &str) -> crate::rules::Entry {
    registries().rules_for("aofr").lookup("goblins", name).unwrap_or_else(|| panic!("aofr has no {name} row")).clone()
}

/// The school table (6x4 ft, 3" grid) with ONE painted cell of `kind`: x in [-3", 0"), z in [0", 3").
fn one_cell(kind: i32) -> crate::terrain::Terrain {
    cell_at(14.0, kind)
}

/// The same table with its one painted cell at grid column `ix` (row 15).
fn cell_at(ix: f64, kind: i32) -> crate::terrain::Terrain {
    crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
        cells: vec![[ix, 15.0, kind as f64]],
        cell_params: crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0,
            grid_size_inches: 3.0, inches_to_meters: IN2M },
        ..Default::default()
    })
}

/// One four-model aofr unit with 1" bases in a column at x = `x_in` (z 1" to 2.5", inside the painted cell's z band),
/// every model Tough(`tough`) and unwounded, carrying `rules`.
fn column(x_in: f64, tough: i64, rules: &[&str]) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = dangerous_line();
    Rc::make_mut(&mut st.attached)[0].clear();
    Rc::make_mut(&mut st.attached_to)[1] = None;
    for u in 1..4 {
        st.positions[u].clear();
        Rc::make_mut(&mut st.radii)[u].clear();
        st.alive[u] = 0;
    }
    st.positions[0] = (0..4).map(|k| [x_in * IN2M, 0.0, (1.0 + 0.5 * k as f64) * IN2M]).collect();
    Rc::make_mut(&mut st.radii)[0] = vec![IN2M; 4];
    st.wounds[0] = vec![tough; 4];
    let mut list = st.profiles.list.clone();
    list[0].wounds_max = vec![tough; 4];
    list[0].game_system = "aofr".into();
    list[0].special_rules = rules.iter().map(|r| r.to_string()).collect();
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    statics[0].wounds_max = vec![tough; 4];
    (st, statics)
}

/// The same unit re-tagged with `system` for the shared Dangerous test.
fn with_system(mut st: State, statics: Vec<UnitStatic>, system: &str) -> (State, Vec<UnitStatic>) {
    let mut list = st.profiles.list.clone();
    list[0].game_system = system.into();
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    (st, statics)
}

/// The dice the core's Dangerous Terrain Test rolls for unit 0 standing where it is (`sim::dangerous_dice`, no route);
/// `models_only` is the flag the consolidation move passes (sim.rs `consolidate_after_melee`).
fn standing_dice_at(st: &State, statics: &[UnitStatic], t: &crate::terrain::Terrain, models_only: bool, epoch: u32) -> i64 {
    let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
    dangerous_dice(statics, st, st, 0, seams, None, Cover::Board(t), &mut crate::dice::ShootResult::default(), models_only)
}

fn standing_dice(st: &State, statics: &[UnitStatic], t: &crate::terrain::Terrain, models_only: bool) -> i64 {
    standing_dice_at(st, statics, t, models_only, NOW)
}

/// The longest single-model arc (inches, `Landing::arc_in`) of a `run_in` move along +x across `t`: what the move spent.
fn run_in(st: &State, t: &crate::terrain::Terrain, run_in: f64) -> f64 {
    let c = crate::geom::centre(&st.positions[0]);
    let dest = [c[0] as f32 + (run_in * IN2M) as f32, 0.0, c[2] as f32];
    MoveRules { rules_epoch: NOW }.plain_move(st, t, 0, dest, run_in, false, true, GUARD).expect("a real board").arc_in
}

/// ADV 557-574: on round 1 the deployment roll-off winner gets the first turn; on each new round the player that
/// finished activating first on the last round does. With two players that is the side that did NOT take the last
/// activation of the round.
#[test]
fn the_side_that_finished_first_opens_the_next_round() {
    assert_eq!((crate::deployment::arrival_opener(1), crate::deployment::arrival_opener(2)), (2, 1));
}

/// ADV 1456-1460, Scout: set aside, then deployed fully within 9" of the deployment zone, over 9" away from non-Scout
/// enemy units.
#[test]
fn a_scout_deploys_within_9_of_its_zone_and_over_9_from_non_scouts() {
    use crate::deployment::{deploy_scout, scout_band_in, scout_gap_in};
    assert!(deploy_scout(&aofr(&["Scout"])) && !deploy_scout(&aofr(&[])));
    entry("Scout");
    assert_eq!((scout_band_in(NOW), scout_gap_in(NOW)), (9.0, 9.0));
}

/// ADV 1120-1128: one model in Dangerous terrain makes the entire unit test, rolling as many dice as the wounds it
/// would take to destroy the unit. Four Tough(2) models, all standing in the cell: 8 dice, not 4 (one per model).
#[test]
fn a_dangerous_test_rolls_the_whole_units_remaining_wounds() {
    let (st, statics) = column(-1.5, 2, &[]);
    assert_eq!(standing_dice(&st, &statics, &one_cell(crate::terrain::DANGEROUS), false), 8);
}

/// ADV 1120-1128 and the Consolidation Moves section (a consolidation is a move like any other): from
/// `EPOCH_178_CONSOLIDATE_DANGEROUS_UNIT` (live in `CURRENT_RULES_EPOCH`) the consolidating unit takes the whole-unit test (8 dice for four
/// Tough(2) models), in both game systems; below it the old per-model count stays byte-identical (4 dice). From 199 only a
/// model that moved counts.
#[test]
fn a_consolidation_dangerous_test_rolls_the_whole_units_remaining_wounds() {
    for system in ["aofr", "gf"] {
        let (st, statics) = column(-1.5, 2, &[]);
        let (st, statics) = with_system(st, statics, system);
        let t = one_cell(crate::terrain::DANGEROUS);
        assert_eq!(standing_dice_at(&st, &statics, &t, true, EPOCH_178_CONSOLIDATE_DANGEROUS_UNIT - 1), 4,
            "{system}: below epoch 178 one die per affected model");
        assert_eq!(standing_dice_at(&st, &statics, &t, true, EPOCH_178_CONSOLIDATE_DANGEROUS_UNIT), 8,
            "{system}: from epoch 178 the whole unit's remaining wounds");
        let mut after = st.clone();
        after.positions[0][0][0] += 0.5 * IN2M;
        let moved = |next: &State| dangerous_dice(&statics, &st, next, 0, Seams { rules_epoch: CURRENT_RULES_EPOCH, hero_attach: true, ..Seams::default() }, None,
            Cover::Board(&t), &mut crate::dice::ShootResult::default(), true);
        assert_eq!((moved(&after), moved(&st)), (8, 0),
            "{system}: at live CURRENT_RULES_EPOCH the whole unit's remaining wounds once one model moved, nothing for a unit that stays put");
    }
}

/// ADV 1209-1212: if any model moves in or through Difficult terrain, no model of the unit moves more than 6".
#[test]
fn a_move_through_difficult_terrain_is_capped_at_6() {
    let (st, _) = column(-5.0, 1, &[]);
    let got = run_in(&st, &one_cell(crate::terrain::FOREST), 8.0);
    assert!(got <= 6.0 + 1e-6 && got > 5.0, "moved {got}\"");
}

/// ADV 1370-1375 (Flying, 3.6.1): may move through units and terrain and ignores the effects of Difficult and Dangerous
/// terrain. Its 8" move across the Difficult cell goes exactly as far as the same move over open ground (past the 6"
/// cap), and a flier standing in Dangerous terrain rolls no test.
#[test]
fn flying_ignores_difficult_and_dangerous_terrain() {
    let (st, _) = column(-5.0, 1, &["Flying"]);
    let open = run_in(&st, &cell_at(0.0, crate::terrain::FOREST), 8.0); // the forest far off at the table edge
    let got = run_in(&st, &one_cell(crate::terrain::FOREST), 8.0);
    assert!((open - 8.0).abs() < 1e-3 && (got - open).abs() < 1e-3, "moved {got}\" across the forest, {open}\" in the open");
    let (st, statics) = column(-1.5, 2, &["Flying"]);
    assert_eq!(standing_dice(&st, &statics, &one_cell(crate::terrain::DANGEROUS), false), 0);
}

/// ADV 1357 (Immobile: may not move, only Hold) and 1325-1327 (Cumbersome: only Hold or Advance, no shot after
/// moving), applied to the action an aofr unit picked.
#[test]
fn immobile_holds_and_cumbersome_keeps_an_advance_without_its_shot() {
    use crate::sim::{ADVANCE, HOLD, RUSH};
    let mut reg = registries();
    let gate = |reg: &mut Registries, rule: &str, action: i64| {
        let g = crate::unit::action_gate(reg, &aofr(&[rule]), NOW, action, true, true, true, false);
        (g.action, g.shoot, g.rule)
    };
    assert_eq!(gate(&mut reg, "Immobile", RUSH), (HOLD, true, "Immobile".to_string()));
    assert_eq!(gate(&mut reg, "Cumbersome", RUSH), (HOLD, true, "Cumbersome".to_string()));
    assert_eq!(gate(&mut reg, "Cumbersome", ADVANCE), (ADVANCE, false, "Cumbersome".to_string()));
}

/// ADV 1270-1271, Musician: this model and its unit move +1" on move actions (both bands, the recorded-band add).
#[test]
fn a_musician_moves_its_unit_one_inch_further() {
    let e = entry("Musician");
    assert_eq!(crate::unit::musician_move_bonus_in(&["Musician".to_string()], false, &e), 1.0);
    let raw = crate::state::Bands { advance: 6.0, rush: 12.0, charge: None };
    assert_eq!(crate::activation::simulation_bands(raw, 1.0), Some([7.0, 13.0, 13.0]));
}

/// ADV 1340 (Fast: +2" Advance, +4" Rush/Charge) and 1471-1473 (Slow: -2" / -4"), folded by the core's registry band
/// pass onto the 6"/12" bands.
#[test]
fn fast_and_slow_move_two_and_four_inches_either_way() {
    let bands = |name: &str| {
        crate::activation::registry_move_bands(crate::activation::PrintedMovement::default(), [(name.to_string(), entry(name))],
            0, 0, NOW, [0, 0], |_| None).bands
    };
    assert_eq!(bands("Fast"), [8, 16, 16]);
    assert_eq!(bands("Slow"), [4, 8, 8]);
}

/// ADV 883 (Shaken units can't seize or contest objectives) and 1285-1286 (units that deploy via Ambush can't seize or
/// contest on the round they deploy): the round-end holder set.
#[test]
fn shaken_units_and_this_rounds_ambushers_cannot_seize_or_contest() {
    use crate::score::can_hold_marker;
    let mut st = four_unit_line();
    let round = st.round;
    st.ambush_arrived_round[0] = -1;
    assert!(can_hold_marker(&st, 0, round), "a plain unit holds");
    st.shaken[0] = true;
    assert!(!can_hold_marker(&st, 0, round), "Shaken");
    st.shaken[0] = false;
    st.ambush_arrived_round[0] = round;
    assert!(!can_hold_marker(&st, 0, round), "arrived from Ambush this round");
    assert!(can_hold_marker(&st, 0, round + 1), "the next round it may");
}

/// ADV 290-291 (MARKERS: all measurements are made from/to the centre of markers), 435-436 (a unit within 3" of a
/// marker), 345 (models measure from/to the closest point of their bases): the seize gap runs from the marker's CENTRE
/// to the model's base edge. A 25 mm base whose edge is exactly 3" from the marker centre is in.
#[test]
fn a_marker_is_held_within_3_of_its_centre_from_the_base_edge() {
    use crate::score::control_gap_in;
    let mut st = four_unit_line();
    let r = 0.0125;
    st.positions[0] = vec![[0.0, 0.0, 0.0]];
    Rc::make_mut(&mut st.radii)[0] = vec![r];
    let marker = [3.0 * IN2M + r, 0.0, 0.0];
    let gap = control_gap_in(&st, 0, marker);
    assert!((gap - 3.0).abs() < 1e-9, "gap {gap}\"");
    assert!(gap <= crate::OBJECTIVE_CONTROL_IN + crate::CONTROL_EPS);
}

/// AoF: Regiments 3.6.1 (`PENDING_EPOCH_AOFR_JOINED_AURA`): a joined Hero's aura reaches its regiment under the aura's
/// name where the book knows the rule only there, and ends with its last bearer; below the gate the old reading stays.
#[test]
fn a_joined_hero_aura_reaches_its_regiment_from_the_new_epoch() {
    use crate::acts::{EPOCH_199_MARK_GRANTS, PENDING_EPOCH_AOFR_JOINED_AURA as NEW};
    use crate::joined_auras::{joined_aura_rules, Member};
    let names = |rules: &[&str]| rules.iter().map(|r| r.to_string()).collect::<Vec<_>>();
    let read = |alive: bool, epoch: u32| {
        let own = names(&["Tough(3)", "Rapid Charge"]);
        let members = [
            Member { alive: true, rules: own.clone(), lent: names(&["Rapid Charge"]), ..Default::default() },
            Member { alive, rules: names(&["Hero", "Rapid Charge Aura", "Rapid Charge"]), lent: names(&["Rapid Charge"]), ..Default::default() },
        ];
        joined_aura_rules(&mut registries(), "aofr", "goblins", &own, 0, &members, epoch)
            .into_iter().flatten().collect::<Vec<_>>()
    };
    assert_eq!(read(true, NEW), names(&["Tough(3)", "Rapid Charge Aura"]), "a living bearer gives the long name");
    assert_eq!(read(false, NEW), names(&["Tough(3)"]), "the bearer's fall takes the rule along");
    assert_eq!(read(true, NEW - 1), names(&["Tough(3)", "Rapid Charge"]), "a recorded game keeps its reading");
    assert_eq!(read(true, EPOCH_199_MARK_GRANTS), names(&["Tough(3)", "Rapid Charge"]));
}
