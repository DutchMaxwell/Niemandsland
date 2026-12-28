use std::rc::Rc;

use super::*;
use crate::io::Seams;
use crate::sim::tests::volley_landings::volley_line;
use crate::state::State;
use crate::terrain::Terrain;
use crate::unit::UnitStatic;
use Input::{Begin, Faces};

fn seams() -> Seams {
    Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, tray_exact: true, ..Seams::default() }
}

fn token_drain_line() -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = volley_line();
    (statics[0].name, statics[1].name, statics[2].name, statics[3].name) =
        ("Mystic".into(), "Hero".into(), "Foe".into(), "Guard".into());
    statics[0].is_caster = true;
    statics[2].is_caster = true;
    statics[3].is_caster = true;
    st.casts = vec![3, 0, 1, 2];
    (st, statics)
}

fn util_spell(name: &str) -> crate::rules::Spell {
    crate::rules::Spell {
        name: name.into(),
        status: "castable".into(),
        effect_kind: "utility".into(),
        threshold: 1,
        range_in: 18.0,
        target_count: 1,
        ..Default::default()
    }
}

/// 3.6.1 utility token-drain spells on the live table (`step_activation` / `tray_cast`):
/// Shifting Form, Aether-Cloud Rune, Burn the Heretic drain up to 2 spell tokens across the
/// target unit (host first, then living joined heroes in join order, floor 0), name who lost
/// how many in the battle log, leave no lingering buff record, and preserve pre-drain behavior
/// below `EPOCH_168_SPELL_TOKEN_DRAIN`.
#[test]
fn token_drain_tray_cast_drains_unit_chain_logs_and_gates_on_pending_epoch() {
    let pending = crate::acts::EPOCH_168_SPELL_TOKEN_DRAIN;
    for spell_name in ["Shifting Form", "Aether-Cloud Rune", "Burn the Heretic"] {
        let (st, mut statics) = token_drain_line();
        statics[0].spells.push(util_spell(spell_name));
        let cast = CastInput {
            seq: 0,
            caster: "a".into(),
            spell: spell_name.into(),
            targets: vec!["b".into()],
            base: 4,
            threshold: 1,
            ..Default::default()
        };
        let t = vec![Begin, Input::Casts, Input::Cast(cast.clone()), Faces(vec![6])];

        // At the live epoch: drains host first then living joined hero, logs both, no fake buff.
        let got = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t, true);
        let ActStep::Done { state, lines, .. } = got else { panic!("{spell_name}: expected Done, got {got:?}") };
        let delta = unit_deltas(&st, &state, None, None);
        assert_eq!((state.casts[2], state.casts[3]), (0, 1), "{spell_name}: host loses 1, joined hero loses 1");
        assert!(
            lines.iter().any(|l| l.text.contains(spell_name)
                && l.text.contains("Foe loses 1 spell token")
                && l.text.contains("Guard loses 1 spell token")),
            "{spell_name}: battle log names each drained member: {:?}",
            lines.iter().map(|l| &l.text).collect::<Vec<_>>()
        );
        assert!(
            delta.iter().all(|d| d.buffs_gained.is_empty()),
            "{spell_name}: instantaneous token drain leaves no lingering buffs_gained: {delta:?}"
        );

        // Failed cast die (face 1 vs 4+): target keeps its tokens.
        let t_fail = vec![Begin, Input::Casts, Input::Cast(cast), Faces(vec![1])];
        let got_fail = step_activation(&statics, &st, "a", &Terrain::default(), Seams { rules_epoch: pending, ..seams() }, &t_fail, true);
        let ActStep::Done { state: st_fail, .. } = got_fail else { panic!("{spell_name} fail: {got_fail:?}") };
        assert_eq!((st_fail.casts[2], st_fail.casts[3]), (1, 2), "{spell_name}: failed roll leaves tokens untouched");

        // Below EPOCH_168_SPELL_TOKEN_DRAIN: old effect-less utility behavior (no token loss, buffs_gained carries spell).
        let got_old = step_activation(&statics, &st, "a", &Terrain::default(), Seams { rules_epoch: pending - 1, ..seams() }, &t, true);
        let ActStep::Done { state: st_old, .. } = got_old else { panic!("{spell_name} old: {got_old:?}") };
        let delta_old = unit_deltas(&st, &st_old, None, None);
        assert_eq!((st_old.casts[2], st_old.casts[3]), (1, 2), "{spell_name}: below pending epoch tokens stay untouched");
        assert!(
            delta_old.iter().any(|d| d.key == "b" && d.buffs_gained.iter().any(|b| b == spell_name)),
            "{spell_name}: below pending epoch preserves effect-less buff landing: {delta_old:?}"
        );
    }
}

/// Interference reservation on the live table (`cast_break` for planned interference AND `tray_cast` for
/// open human interference): reserves only the 2 spell tokens at risk; the target may still interfere
/// with excess tokens beyond 2, and other enemy casters interfere normally.
#[test]
fn token_drain_tray_cast_enforces_interference_reservation_planned_and_open() {
    let pending = crate::acts::EPOCH_168_SPELL_TOKEN_DRAIN;
    let (mut st, mut statics) = token_drain_line();
    statics[0].spells.push(util_spell("Shifting Form"));
    statics[3].name = "Other Caster".into();
    // Detach "bh" so "b" (target) and "bh" (other enemy caster) are separate units.
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);

    let ask = |state: &State, rules_epoch: u32, t: &[Input]| {
        step_activation(&statics, state, "a", &Terrain::default(), Seams { rules_epoch, ..seams() }, t, true)
    };
    let base_cast = CastInput {
        seq: 0,
        caster: "a".into(),
        spell: "Shifting Form".into(),
        targets: vec!["b".into()],
        base: 4,
        threshold: 1,
        ..Default::default()
    };

    // 1) Planned interference (`cast_break`): target "b" holds 2 tokens -> spending 1 is REFUSED at pending,
    //    ACCEPTED below pending.
    st.casts = vec![3, 0, 2, 2];
    let illegal_plan = CastInput {
        interference: 1,
        interference_sources: vec![("b".into(), 1)],
        ..base_cast.clone()
    };
    let t_illegal = vec![Begin, Input::Casts, Input::Cast(illegal_plan)];
    assert!(matches!(ask(&st, pending, &t_illegal), ActStep::Refused { index: 2, .. }),
        "target holding 2 tokens may not spend 1 on planned interference");
    assert!(matches!(ask(&st, pending - 1, &t_illegal), ActStep::NeedRoll { target: 5, .. }),
        "below pending epoch planned interference stays unchanged");

    // 2) Planned interference: target "b" holds 3 tokens -> spending 1 excess is ACCEPTED (target 5+, on roll 5 -> 3-1-2 = 0),
    //    spending 2 is REFUSED.
    st.casts = vec![3, 0, 3, 0];
    let legal_excess = CastInput {
        interference: 1,
        interference_sources: vec![("b".into(), 1)],
        ..base_cast.clone()
    };
    let t_excess = vec![Begin, Input::Casts, Input::Cast(legal_excess), Faces(vec![5])];
    let ActStep::Done { state: st_excess, .. } = ask(&st, pending, &t_excess) else { panic!("expected Done for 1 excess") };
    assert_eq!(st_excess.casts[2], 0, "target spent 1 excess + lost 2 to drain = 0");

    let over_excess = CastInput {
        interference: 2,
        interference_sources: vec![("b".into(), 2)],
        ..base_cast.clone()
    };
    assert!(matches!(ask(&st, pending, &[Begin, Input::Casts, Input::Cast(over_excess)]), ActStep::Refused { index: 2, .. }),
        "target holding 3 tokens may not spend 2 (must keep 2 reserved)");

    // 3) Planned interference: another enemy caster "bh" (holding 2) interferes normally while target "b" holds 2.
    st.casts = vec![3, 0, 2, 2];
    let other_inter = CastInput {
        interference: 2,
        interference_sources: vec![("bh".into(), 2)],
        ..base_cast.clone()
    };
    let t_other = vec![Begin, Input::Casts, Input::Cast(other_inter), Faces(vec![6])];
    let ActStep::Done { state: st_other, .. } = ask(&st, pending, &t_other) else { panic!("other enemy caster interferes normally") };
    assert_eq!((st_other.casts[2], st_other.casts[3]), (0, 0), "other caster spent 2 on interference, target lost 2 to drain");

    // 4) Open human interference (`c.open = true`):
    //    (a) Target "b" holds 2 tokens alone in pool -> NO NeedChoice at pending (goes straight to NeedRoll 4+ and logs why),
    //        while below pending it DOES ask NeedChoice ["0", "1", "2"].
    st.casts = vec![3, 0, 2, 0];
    let open_solo = CastInput {
        open: true,
        pools: vec![(1, vec![("b".into(), 2)])],
        ..base_cast.clone()
    };
    let probe = Input::Choice { id: "interference:0:a:1".into(), option: String::new() };
    let t_open_solo = vec![Begin, Input::Casts, Input::Cast(open_solo), probe.clone()];
    let got_open_2 = ask(&st, pending, &t_open_solo);
    let ActStep::NeedRoll { target: 4, lines: open_lines, .. } = got_open_2 else {
        panic!("target holding 2 alone must skip NeedChoice at pending, got {got_open_2:?}");
    };
    assert!(
        open_lines.iter().any(|l| l.text.contains("no interference")),
        "open skip logs no interference: {:?}",
        open_lines.iter().map(|l| &l.text).collect::<Vec<_>>()
    );
    let got_open_old = ask(&st, pending - 1, &t_open_solo);
    assert!(
        matches!(got_open_old, ActStep::NeedChoice { ref options, .. } if options == &["0", "1", "2"]),
        "below pending epoch target holding 2 still gets NeedChoice 0..=2: {got_open_old:?}"
    );

    //    (b) Target "b" holds 3 tokens alone in pool -> NeedChoice offers ONLY ["0", "1"] (1 excess token);
    //        answering "1" spends 1 (target 5+), rolling 5 drains the remaining 2 -> 0.
    st.casts = vec![3, 0, 3, 0];
    let open_3 = CastInput {
        open: true,
        pools: vec![(1, vec![("b".into(), 3)])],
        ..base_cast.clone()
    };
    let t_open_3 = vec![Begin, Input::Casts, Input::Cast(open_3.clone()), probe.clone()];
    let got_open_3 = ask(&st, pending, &t_open_3);
    assert!(
        matches!(got_open_3, ActStep::NeedChoice { ref options, .. } if options == &["0", "1"]),
        "target holding 3 gets NeedChoice capped to 1 excess token: {got_open_3:?}"
    );
    let t_open_3_ans = vec![
        Begin, Input::Casts, Input::Cast(open_3),
        Input::Choice { id: "interference:0:a:1".into(), option: "1".into() },
        Faces(vec![5]),
    ];
    let ActStep::Done { state: st_open_3, .. } = ask(&st, pending, &t_open_3_ans) else { panic!("expected Done") };
    assert_eq!(st_open_3.casts[2], 0, "target spent 1 excess via open choice and lost 2 to drain");

    //    (c) Target "b" holds 2 + other enemy caster "bh" holds 2 -> NeedChoice offers ["0", "1", "2"],
    //        answering "2" spends ONLY from "bh" (target "b" keeps 2 until drain, then loses 2 on hit).
    st.casts = vec![3, 0, 2, 2];
    let open_both = CastInput {
        open: true,
        pools: vec![(1, vec![("b".into(), 2), ("bh".into(), 2)])],
        ..base_cast
    };
    let t_open_both = vec![Begin, Input::Casts, Input::Cast(open_both.clone()), probe];
    let got_open_both = ask(&st, pending, &t_open_both);
    assert!(
        matches!(got_open_both, ActStep::NeedChoice { ref options, .. } if options == &["0", "1", "2"]),
        "pool with target(2)+other(2) offers only other's 2 tokens: {got_open_both:?}"
    );
    let t_open_both_fail = vec![
        Begin, Input::Casts, Input::Cast(open_both),
        Input::Choice { id: "interference:0:a:1".into(), option: "2".into() },
        Faces(vec![1]),
    ];
    let ActStep::Done { state: st_both_fail, .. } = ask(&st, pending, &t_open_both_fail) else { panic!("expected Done") };
    assert_eq!((st_both_fail.casts[2], st_both_fail.casts[3]), (2, 0),
        "interference drew 2 from Other Caster (bh), leaving target (b) untouched on failed cast");
}

/// Co-op C6: `State::owner` isolates token ownership across partners sharing side 1, while
/// staying empty (falling back to `player`) on non-co-op boards and pre-epoch replays.
#[test]
fn coop_owner_isolates_token_lenders_and_old_replays_default_empty() {
    let (mut st, mut statics) = token_drain_line();
    // Side 2 = AI ("a" owner 3), Side 1 = P1 ("b" owner 1) + P2 ("bh" owner 2), separate units.
    st.attached = Rc::new(vec![Vec::new(); 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.player = vec![2, 2, 1, 1];
    st.owner = vec![3, 3, 1, 2];
    st.casts = vec![2, 0, 0, 2];
    statics[2].is_caster = true;
    statics[3].is_caster = true;
    statics[3].spell_accumulator = true;
    statics[3].lends_per_round = 2;
    st.lends = vec![0, 0, 0, 2];
    st.shaken = vec![false, false, false, true];

    // P1 ("b", owner 1, 0 tokens) cannot pay a threshold-1 spell from P2's Spell Accumulator ("bh", owner 2).
    assert!(
        crate::sim::cast_payers(&statics, &st, 2, 1, seams()).is_none(),
        "P1 mandatory spell price must not draw from partner P2's Spell Accumulator"
    );
    // Shaken batteries are filtered by owner seat: P1 has none, P2 has "bh".
    assert!(crate::sim::shaken_spell_lenders(&statics, &st, 1).is_empty());
    assert_eq!(crate::sim::shaken_spell_lenders(&statics, &st, 2), vec![3]);

    // Open AI interference with pools [(1, []), (2, [("bh", 2)])]:
    // slot 1 has no caster tokens of its own (no false "no caster of P1" line), only slot 2 is asked.
    st.shaken[3] = false;
    statics[0].spells.push(util_spell("Bolt"));
    let open = CastInput {
        seq: 0,
        caster: "a".into(),
        spell: "Bolt".into(),
        targets: vec!["b".into()],
        base: 4,
        threshold: 1,
        open: true,
        pools: vec![(1, vec![]), (2, vec![("bh".into(), 2)])],
        ..Default::default()
    };
    let probe_p2 = Input::Choice { id: "interference:0:a:2".into(), option: String::new() };
    let t_probe = vec![Begin, Input::Casts, Input::Cast(open.clone()), probe_p2];
    let got_probe = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t_probe, true);
    assert!(
        matches!(got_probe, ActStep::NeedChoice { ref id, ref options, .. } if id == "interference:0:a:2" && options == &["0", "1", "2"]),
        "only P2 slot 2 is prompted for interference: {got_probe:?}"
    );
    let t_decline = vec![
        Begin, Input::Casts, Input::Cast(open),
        Input::Choice { id: "interference:0:a:2".into(), option: "0".into() },
        Faces(vec![5]),
    ];
    let ActStep::Done { state: after, lines, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t_decline, true)
    else {
        panic!("expected Done on declined co-op interference");
    };
    assert_eq!(after.casts[3], 2, "declining leaves P2's tokens untouched");
    assert!(
        !lines.iter().any(|l| l.text.contains("no caster of P1")),
        "P1 owns no casters, so slot 1 must not log 'no caster of P1': {:?}",
        lines.iter().map(|l| &l.text).collect::<Vec<_>>()
    );

    // Pre-epoch replay proof: PlainState without any "owner" field deserializes with owner.is_empty()
    // and reads owner_of(u) == player[u] identically below EPOCH_199_MARK_GRANTS.
    let raw = serde_json::json!({
        "round": 1, "rounds_total": 4,
        "units": {
            "a": {"player": 1, "alive": 1, "casts": 2, "positions": [[0.0, 0.0, 0.0]], "wounds": [1], "radii": [0.016]},
            "b": {"player": 2, "alive": 1, "casts": 1, "positions": [[0.3, 0.0, 0.0]], "wounds": [1], "radii": [0.016]}
        },
        "objectives": []
    });
    let plain: crate::io::PlainState = serde_json::from_value(raw).unwrap();
    let mut profs = crate::state::Profiles::default();
    for (i, k) in ["a", "b"].iter().enumerate() {
        let p: crate::state::Profile = serde_json::from_value(serde_json::json!({
            "unit_id": k, "name": k, "quality": 4, "defense": 4, "tough": 1,
            "wounds_max": [1], "model_count": 1, "weapons": []
        })).unwrap();
        profs.index.insert((*k).into(), i);
        profs.list.push(p);
    }
    let old_epoch = crate::acts::EPOCH_199_MARK_GRANTS - 1;
    let profs = Rc::new(profs);
    let mut cache = None;
    let roster = crate::io::roster_of(&plain, &profs, &mut cache).unwrap();
    let replayed = crate::io::state_of(plain, &profs, roster, old_epoch);
    assert!(replayed.owner.is_empty(), "old replay without owner key must keep State::owner empty");
    assert_eq!((replayed.owner_of(0), replayed.owner_of(1)), (1, 2));
}

/// Co-op C6 cure (d): a unit of player 2 written by `io::plain_of` and read again by `io::state_of`
/// keeps owner 2, and a summon minted for player 2 via `mint_template_slot` keeps owner 2.
#[test]
fn coop_owner_survives_plain_of_roundtrip_and_mint_template_slot() {
    let (mut st, statics) = token_drain_line();
    st.attached = Rc::new(vec![Vec::new(); 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.player = vec![2, 2, 1, 1];
    st.owner = vec![3, 3, 1, 2];

    // 1) io::plain_of -> io::state_of roundtrip keeps P2's owner seat (2) and AI's owner seat (3).
    let raw = crate::io::plain_of(&st);
    let plain: crate::io::PlainState = serde_json::from_value(raw).unwrap();
    let reread = crate::io::state_of(plain, &st.profiles, st.roster.clone(), crate::acts::CURRENT_RULES_EPOCH);
    assert_eq!(reread.owner_of(3), 2, "P2 unit written by io::plain_of and reread must still belong to P2");
    assert_eq!(reread.owner_of(0), 3, "AI seat 3 unit written by io::plain_of and reread must still belong to seat 3");
    assert_eq!(reread.owner_of(2), 1, "P1 unit keeps owner 1");

    // 2) mint_template_slot for P2 carrier (index 3) appends owner 2 onto st.owner.
    let spawned = crate::rollout::mint_template_slot(&statics, &mut st, 3, 0, "Spawn");
    assert_eq!(st.owner.len(), st.units(), "mint_template_slot must keep st.owner aligned with st.units()");
    assert_eq!(st.owner_of(spawned), 2, "summon of player 2 must belong to player 2, not side 1");
}

/// Co-op C6 cure 2: `NeedChoice.payers` carries the exact post-reservation payers in debit order
/// (including across two casts in one activation), matching the tokens debited when answered.
#[test]
fn need_choice_payers_match_actual_debits_across_two_casts_with_reservation() {
    let (mut st, mut statics) = token_drain_line();
    st.attached = Rc::new(vec![Vec::new(); 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    st.player = vec![2, 2, 1, 1];
    st.owner = vec![3, 3, 1, 1];
    // Cast 0: ordinary spell ("Bolt") targeting "b"; Cast 1: token-drain ("Burn the Heretic") targeting "b".
    // P1 has A ("b") = 3 tokens, B ("bh") = 1 token. Raw pool frozen before cast 0 is [("b", 3), ("bh", 1)].
    st.casts = vec![2, 0, 3, 1];
    statics[0].spells.push(util_spell("Bolt"));
    statics[0].spells.push(util_spell("Burn the Heretic"));
    let raw_pool = vec![("b".into(), 3), ("bh".into(), 1)];
    let c0 = CastInput {
        seq: 0, caster: "a".into(), spell: "Bolt".into(), targets: vec!["b".into()],
        base: 4, threshold: 1, open: true, pools: vec![(1, raw_pool.clone())], ..Default::default()
    };
    let c1 = CastInput {
        seq: 1, caster: "a".into(), spell: "Burn the Heretic".into(), targets: vec!["b".into()],
        base: 4, threshold: 1, open: true, pools: vec![(1, raw_pool)], ..Default::default()
    };
    let p0 = Input::Choice { id: "interference:0:a:1".into(), option: String::new() };
    let p1 = Input::Choice { id: "interference:1:a:1".into(), option: String::new() };
    // Ask cast 0: A has 3 free, B has 1 free.
    let step0 = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &[Begin, Input::Casts, Input::Cast(c0.clone()), Input::Cast(c1.clone()), p0, p1.clone()], true);
    let ActStep::NeedChoice { id: id0, payers: payers0, .. } = step0 else { panic!("expected cast 0 NeedChoice, got {step0:?}") };
    assert_eq!(id0, "interference:0:a:1");
    assert_eq!(payers0, vec![("b".into(), 3), ("bh".into(), 1)]);

    // Answer cast 0 with "1" (A drops 3 -> 2), roll face 1 (Bolt fails), now ask cast 1 (Burn the Heretic reserves 2 on "b"):
    // Only "bh" (1 free token) remains eligible! `NeedChoice.payers` must name [("bh", 1)] alone.
    let t1 = vec![
        Begin, Input::Casts, Input::Cast(c0.clone()), Input::Cast(c1.clone()),
        Input::Choice { id: "interference:0:a:1".into(), option: "1".into() },
        Faces(vec![1]),
        p1,
    ];
    let step1 = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t1, true);
    let ActStep::NeedChoice { id: id1, payers: payers1, .. } = step1 else { panic!("expected cast 1 NeedChoice, got {step1:?}") };
    assert_eq!(id1, "interference:1:a:1");
    assert_eq!(payers1, vec![("bh".into(), 1)], "Burn the Heretic reserves A's remaining 2, so NeedChoice.payers names only B");

    // Answer cast 1 with "1" and fail cast 1 die: actual debits match payers0[0] ("b": 3->2) + payers1[0] ("bh": 1->0).
    let t_done = vec![
        Begin, Input::Casts, Input::Cast(c0), Input::Cast(c1),
        Input::Choice { id: "interference:0:a:1".into(), option: "1".into() },
        Faces(vec![1]),
        Input::Choice { id: "interference:1:a:1".into(), option: "1".into() },
        Faces(vec![1]),
    ];
    let ActStep::Done { state: end, .. } = step_activation(&statics, &st, "a", &Terrain::default(), seams(), &t_done, true) else { panic!("expected Done") };
    assert_eq!((end.casts[2], end.casts[3]), (2, 0), "actual debits match NeedChoice.payers across both casts");
}
