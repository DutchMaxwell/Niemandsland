//! Red-first tests for `EPOCH_179_CASTER_ONCE_PER_SPELL` (179, live in `CURRENT_RULES_EPOCH`): GF / GFF / AoF / AoFS / AoFR v3.6.1 Caster(X)
//! allows casting one or more spells once per activation before attacking, with only one try per spell.
use super::*;
use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_179_CASTER_ONCE_PER_SPELL};
use crate::rules::Registries;
use crate::state::Profile;
use crate::unit::UnitStatic;
use std::rc::Rc;

const ON: u32 = CURRENT_RULES_EPOCH;
const OFF: u32 = EPOCH_179_CASTER_ONCE_PER_SPELL - 1;

thread_local! {
    static REG: std::cell::RefCell<Registries> =
        std::cell::RefCell::new(Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR"))));
}

fn build(p: &Profile, epoch: u32) -> UnitStatic {
    REG.with(|r| UnitStatic::build_for(&mut r.borrow_mut(), p, epoch))
}

fn caster_profile(system: &str, faction: &str, key: &str, caster_x: i64, rules: &[&str]) -> Profile {
    let mut p: Profile = serde_json::from_value(serde_json::json!({
        "unit_id": key, "name": key, "quality": 4, "defense": 4, "tough": 3,
        "wounds_max": [3], "model_count": 1, "weapons": [], "caster_value": caster_x,
    }))
    .unwrap();
    (p.game_system, p.faction_folder) = (system.into(), faction.into());
    p.special_rules = rules.iter().map(|s| (*s).to_string()).collect();
    p
}

fn target_profile(system: &str, faction: &str, key: &str) -> Profile {
    let mut p: Profile = serde_json::from_value(serde_json::json!({
        "unit_id": key, "name": key, "quality": 4, "defense": 4, "tough": 3,
        "wounds_max": [3, 3, 3], "model_count": 3, "weapons": [],
    }))
    .unwrap();
    (p.game_system, p.faction_folder) = (system.into(), faction.into());
    p
}

fn scene(system: &str, faction: &str, epoch: u32, hero_caster: bool) -> (State, Vec<UnitStatic>) {
    let (mut st, _) = crate::sim::tests::volley_landings::volley_line();
    let i = crate::IN2M;
    st.player = vec![1, 1, 2, 2];
    st.attached = Rc::new(vec![if hero_caster { vec![1] } else { vec![] }, vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, if hero_caster { Some(0) } else { None }, None, None]);
    st.positions = vec![
        vec![[0.0, 0.0, 0.0]],
        vec![[0.0, 0.0, 1.0 * i]],
        vec![[5.0 * i, 0.0, 0.0], [5.0 * i, 0.0, 1.0 * i], [5.0 * i, 0.0, 2.0 * i]],
        vec![[20.0 * i, 0.0, 0.0]],
    ];
    st.alive = vec![1, if hero_caster { 1 } else { 0 }, 3, 1];
    st.wounds = vec![vec![3], if hero_caster { vec![3] } else { vec![] }, vec![3, 3, 3], vec![3]];
    st.radii = Rc::new(vec![vec![0.5 * i], if hero_caster { vec![0.5 * i] } else { vec![] }, vec![0.5 * i; 3], vec![0.5 * i]]);
    st.casts = vec![if hero_caster { 0 } else { 6 }, if hero_caster { 6 } else { 0 }, 0, 0];
    let profiles = vec![
        if hero_caster {
            caster_profile(system, faction, "a", 0, &[])
        } else {
            caster_profile(system, faction, "a", 3, &["Caster(3)"])
        },
        if hero_caster {
            caster_profile(system, faction, "ah", 3, &["Hero", "Caster(3)"])
        } else {
            caster_profile(system, faction, "ah", 0, &[])
        },
        target_profile(system, faction, "b"),
        target_profile(system, faction, "bh"),
    ];
    let statics: Vec<UnitStatic> = profiles.iter().map(|p| build(p, epoch)).collect();
    st.profiles = Rc::new(crate::state::Profiles { list: profiles, index: Default::default() });
    (st, statics)
}

fn seams(epoch: u32) -> Seams {
    Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, sighting: true, ..Seams::default() }
}

fn cast_in(seq: i64, caster: &str, spell: &str, threshold: i64) -> Input {
    Input::Cast(CastInput {
        seq,
        caster: caster.into(),
        spell: spell.into(),
        targets: vec!["b".into()],
        base: 4,
        threshold,
        ..Default::default()
    })
}

fn drive_cast(statics: &[UnitStatic], st: &State, epoch: u32, mut t: Vec<Input>, roll_face: u8) -> ActStep {
    let terrain = Terrain::default();
    loop {
        match step_activation(statics, st, "a", &terrain, seams(epoch), &t, true) {
            ActStep::NeedRoll { faces, kind, .. } => {
                let face = if kind == "cast" { roll_face } else { 6 };
                t.push(Input::Faces(vec![face; faces]));
            }
            other => return other,
        }
    }
}

/// Same-call duplicate cast across all five game systems (gf, gff, aof, aofs, aofr): refused at
/// `EPOCH_179_CASTER_ONCE_PER_SPELL` (179) and live `CURRENT_RULES_EPOCH`, accepted below it (178).
#[test]
fn duplicate_same_spell_in_one_call_is_refused_at_179_across_all_five_systems() {
    let cases = [
        ("gf", "change_disciples", "Sky Blaze", 1),
        ("gff", "change_disciples", "Sky Blaze", 1),
        ("aof", "goblins", "Biting Bat", 1),
        ("aofs", "goblins", "Biting Bat", 1),
        ("aofr", "goblins", "Stinging Spider", 1),
    ];
    let terrain = Terrain::default();
    for (system, faction, spell, thr) in cases {
        let (st, statics) = scene(system, faction, ON, false);
        let t = vec![Input::Begin, Input::Casts, cast_in(0, "a", spell, thr), cast_in(1, "a", spell, thr)];
        let on = step_activation(&statics, &st, "a", &terrain, seams(ON), &t, true);
        assert!(
            matches!(on, ActStep::Refused { index: 3, ref reason } if reason.contains("only one try per spell")),
            "{system}: second try of {spell} in one call must be Refused at 179, got {on:?}"
        );
        let off = step_activation(&statics, &st, "a", &terrain, seams(OFF), &t, true);
        assert!(
            matches!(off, ActStep::NeedRoll { kind: "cast", .. }),
            "{system}: pre-179 keeps accepting repeat casts, got {off:?}"
        );
    }
}

/// The table sends ONE cast per `step_activation` call (`CoreActivation.human_cast`), storing the returned `State`
/// handle for the rest of the activation. A tried spell (whether its cast roll succeeded OR failed) is recorded in
/// `State`, reported by `tried_spells`, refused on a second call, while a DIFFERENT spell in the same activation
/// succeeds. Below 179 `tried_spells` stays empty and a repeat is accepted.
#[test]
fn separate_calls_refuse_repeat_after_success_or_failure_and_allow_different_spell() {
    let terrain = Terrain::default();
    for (label, roll_face) in [("succeeded", 5u8), ("failed", 1u8)] {
        let (st, statics) = scene("gf", "change_disciples", ON, false);
        let ActStep::Done { state: after1, .. } =
            drive_cast(&statics, &st, ON, vec![Input::Begin, Input::Casts, cast_in(0, "a", "Sky Blaze", 1)], roll_face)
        else {
            panic!("{label}: first cast must complete");
        };
        assert_eq!(tried_spells(&after1, "a", ON), &["Sky Blaze".to_string()], "{label}: tried_spells reports Sky Blaze");
        assert!(tried_spells(&after1, "a", OFF).is_empty(), "{label}: pre-179 reports no tried spells");

        // Second call trying the SAME spell: refused before any die or token spend.
        let repeat = step_activation(
            &statics,
            &after1,
            "a",
            &terrain,
            seams(ON),
            &[Input::Begin, Input::Casts, cast_in(0, "a", "Sky Blaze", 1)],
            true,
        );
        assert!(
            matches!(repeat, ActStep::Refused { index: 2, ref reason } if reason.contains("only one try per spell")),
            "{label}: repeat Sky Blaze on session state must be Refused, got {repeat:?}"
        );

        // Pre-179 on the same state: accepted for replay compatibility.
        let repeat_old = step_activation(
            &statics,
            &after1,
            "a",
            &terrain,
            seams(OFF),
            &[Input::Begin, Input::Casts, cast_in(0, "a", "Sky Blaze", 1)],
            true,
        );
        assert!(
            matches!(repeat_old, ActStep::NeedRoll { kind: "cast", .. }),
            "{label}: pre-179 accepts repeat, got {repeat_old:?}"
        );

        // Second call trying a DIFFERENT spell: succeeds and appends to tried_spells.
        let ActStep::Done { state: after2, .. } =
            drive_cast(&statics, &after1, ON, vec![Input::Begin, Input::Casts, cast_in(0, "a", "Power Bolt", 2)], 5)
        else {
            panic!("{label}: different spell Power Bolt must succeed");
        };
        assert_eq!(
            tried_spells(&after2, "a", ON),
            &["Sky Blaze".to_string(), "Power Bolt".to_string()],
            "{label}: both tried spells remembered"
        );
    }
}

/// Mid-activation moved cast (`[Begin, Placed, Casts, Cast]`): `spells_tried` survives the `back_to_start` unwind
/// so a subsequent cast after moving still refuses repeats.
#[test]
fn placed_mid_activation_cast_preserves_tried_spells_across_back_to_start() {
    let (st, statics) = scene("aof", "goblins", ON, false);
    let moved_pos = vec![[2.0 * crate::IN2M, 0.0, 0.0]];
    let placed = Input::Placed { pose: None, free: false, at: moved_pos.clone(), trails: vec![vec![[0.0, 0.0], [2.0 * crate::IN2M, 0.0]]] };
    let ActStep::Done { state: after1, .. } = drive_cast(
        &statics,
        &st,
        ON,
        vec![Input::Begin, placed.clone(), Input::Casts, cast_in(0, "a", "Biting Bat", 1)],
        5,
    ) else {
        panic!("placed cast must complete");
    };
    assert_eq!(after1.positions[0], st.positions[0], "positions returned to start");
    assert_eq!(tried_spells(&after1, "a", ON), &["Biting Bat".to_string()]);
    let repeat = step_activation(
        &statics,
        &after1,
        "a",
        &Terrain::default(),
        seams(ON),
        &[Input::Begin, placed, Input::Casts, cast_in(0, "a", "Biting Bat", 1)],
        true,
    );
    assert!(
        matches!(repeat, ActStep::Refused { index: 3, .. }),
        "repeat after placed cast must be Refused at caller index 3, got {repeat:?}"
    );
}

/// A joined Caster Hero records and enforces tried spells under its own roster key while activating with its host.
#[test]
fn joined_hero_caster_tracks_and_refuses_repeat_spell() {
    let (st, statics) = scene("aofr", "goblins", ON, true);
    let ActStep::Done { state: after1, .. } = drive_cast(
        &statics,
        &st,
        ON,
        vec![Input::Begin, Input::Casts, cast_in(0, "ah", "Stinging Spider", 1)],
        5,
    ) else {
        panic!("joined hero cast must complete");
    };
    assert_eq!(tried_spells(&after1, "ah", ON), &["Stinging Spider".to_string()]);
    assert!(tried_spells(&after1, "a", ON).is_empty(), "host did not cast");
    let repeat = step_activation(
        &statics,
        &after1,
        "a",
        &Terrain::default(),
        seams(ON),
        &[Input::Begin, Input::Casts, cast_in(0, "ah", "Stinging Spider", 1)],
        true,
    );
    assert!(
        matches!(repeat, ActStep::Refused { index: 2, .. }),
        "joined hero repeat cast must be Refused, got {repeat:?}"
    );
}

/// Completing the activation (`finish_activation`) and starting a new round (`begin_round`) clear per-activation
/// `spells_tried` so a new activation (e.g. next round or Second Wind) may try the spell again.
#[test]
fn finishing_activation_and_new_round_clear_tried_spells() {
    let (st, statics) = scene("gf", "change_disciples", ON, false);
    let ActStep::Done { state: after_cast, .. } =
        drive_cast(&statics, &st, ON, vec![Input::Begin, Input::Casts, cast_in(0, "a", "Sky Blaze", 1)], 5)
    else {
        panic!("first cast must complete");
    };
    assert_eq!(tried_spells(&after_cast, "a", ON), &["Sky Blaze".to_string()]);

    // Completing the activation with a Hold intent clears tried_spells.
    let terrain = Terrain::default();
    let ActStep::Done { state: after_act, .. } = step_activation(
        &statics,
        &after_cast,
        "a",
        &terrain,
        seams(ON),
        &[
            Input::Begin,
            Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None },
        ],
        true,
    ) else {
        panic!("Hold completion must finish activation");
    };
    assert!(tried_spells(&after_act, "a", ON).is_empty(), "finish_activation clears tried spells");

    // Round refresh also clears tried_spells directly.
    let mut next_round = after_cast.clone();
    crate::round::begin_round(&statics, &mut next_round, Some(1));
    assert!(tried_spells(&next_round, "a", ON).is_empty(), "begin_round clears tried spells");
}

/// Casting Buff picks a model: both the host and its joined Hero cast, the +1 (4+ becomes 3+) lies on one of them. A die
/// showing 3 fails for the other one and leaves the record; the picked model's 3 succeeds and uses it up. A grant for the
/// whole unit, as the control, counts for both.
#[test]
fn a_model_casting_bonus_is_read_and_used_up_by_its_own_model() {
    for (holder, model) in [(0, true), (1, true), (0, false)] {
        let (mut st, mut statics) = scene("gf", "change_disciples", ON, true);
        statics[0] = build(&caster_profile("gf", "change_disciples", "a", 3, &["Caster(3)"]), ON);
        st.casts[0] = 6;
        st.buffs[holder] = vec![crate::mods::LiveMod {
            hit_mod: 0, casting_mod: 1, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: 0,
            grants_rule: Rc::from(""), scope: Rc::from(""), model, attackers: false, once: true, game: false,
            name: Rc::from("Casting Buff"),
        }];
        let (owner, other) = if holder == 0 { ("a", "ah") } else { ("ah", "a") };
        let cast = |st: &State, seq, caster: &str| {
            let t = vec![Input::Begin, Input::Casts, cast_in(seq, caster, "Sky Blaze", 1)];
            let ActStep::Done { state, lines, .. } = drive_cast(&statics, st, ON, t, 3) else { panic!("the cast completes") };
            let roll = lines.iter().find(|l| l.text.contains("cast roll 3")).map(|l| l.text.clone()).unwrap_or_default();
            (state, roll)
        };
        let (first, roll) = cast(&st, 0, other);
        if model {
            assert!(roll.ends_with("vs 4+ — FAILED"), "{owner}: {other} rolls without the bonus: {roll}");
            assert_eq!(first.buffs[holder].len(), 1, "{owner}: the record stands");
            let (second, roll) = cast(&first, 1, owner);
            assert!(roll.ends_with("vs 3+ — SUCCESS"), "{owner} rolls with the bonus: {roll}");
            assert!(second.buffs[holder].is_empty(), "{owner}: used up");
        } else {
            assert!(roll.ends_with("vs 3+ — SUCCESS"), "a unit grant counts for the joined Hero: {roll}");
        }
    }
}
