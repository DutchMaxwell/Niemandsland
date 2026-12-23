use super::*;
use crate::activation::{step_activation, ActStep, CastInput, Input};
use crate::acts::EPOCH_199_MARK_GRANTS;
use crate::rules::Spell;
use crate::state::Kit;
use crate::terrain::Terrain;

fn model_spell_board(
    system: &str,
    hits: i64,
    rules: &[&str],
    host_toughs: &[i64],
    host_def: i64,
    hero: Option<(i64, i64, i64)>, // (tough, def, regen_target)
) -> (State, Vec<UnitStatic>) {
    let mut st = four_unit_line();
    let n_host = host_toughs.len();
    let mut profiles = vec![st.profiles.list[0].clone(); 4];
    for p in &mut profiles {
        p.game_system = system.into();
    }
    profiles[0].name = "Caster".into();
    profiles[2].name = "Target".into();
    profiles[2].defense = host_def;
    profiles[2].tough = host_toughs[0];
    profiles[2].model_count = n_host as i64;
    profiles[2].wounds_max = host_toughs.to_vec();
    if let Some((ht, hd, _)) = hero {
        profiles[3].name = "Hero".into();
        profiles[3].defense = hd;
        profiles[3].tough = ht;
        profiles[3].model_count = 1;
        profiles[3].wounds_max = vec![ht];
    }
    st.profiles = Rc::new(Profiles { list: profiles, index: HashMap::new() });
    let mut idx = HashMap::new();
    for (i, k) in st.roster.keys.iter().enumerate() {
        idx.insert(k.clone(), i);
    }
    st.roster = Rc::new(Roster { keys: st.roster.keys.clone(), index: idx, profile: vec![0, 1, 2, 3] });

    st.casts = vec![3, 0, 0, 0];
    st.alive = vec![1, 0, n_host as i64, if hero.is_some() { 1 } else { 0 }];
    st.positions[0] = vec![[0.0, 0.0, 0.0]];
    st.positions[1] = vec![];
    st.positions[2] = (0..n_host).map(|i| [8.0 * IN2M, 0.0, (i as f64) * 1.2 * IN2M]).collect();
    st.positions[3] = if hero.is_some() { vec![[8.0 * IN2M, 0.0, (n_host as f64) * 1.2 * IN2M]] } else { vec![] };
    st.wounds = vec![
        vec![6],
        vec![],
        host_toughs.to_vec(),
        hero.map_or_else(Vec::new, |(ht, _, _)| vec![ht]),
    ];
    st.radii = Rc::new(vec![
        vec![0.5 * IN2M],
        vec![],
        vec![0.5 * IN2M; n_host],
        if hero.is_some() { vec![0.5 * IN2M] } else { vec![] },
    ]);
    st.kits = vec![
        Rc::new(vec![Kit { weapons: vec![], equipment: 0, wounds_max: 6 }]),
        Rc::new(vec![]),
        Rc::new(host_toughs.iter().map(|&w| Kit { weapons: vec![], equipment: 0, wounds_max: w }).collect()),
        Rc::new(hero.map_or_else(Vec::new, |(ht, _, _)| vec![Kit { weapons: vec![], equipment: 0, wounds_max: ht }])),
    ];
    st.attached = Rc::new(vec![vec![], vec![], if hero.is_some() { vec![3] } else { vec![] }, vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, if hero.is_some() { Some(2) } else { None }]);

    let mut statics: Vec<UnitStatic> = (0..4).map(|_| UnitStatic::default()).collect();
    statics[0].name = "Caster".into();
    statics[0].model_count = 1;
    statics[0].wounds_max = vec![6];
    statics[0].ctx = Ctx { defense: 4, quality: 4, tough: 6, ..Default::default() };
    statics[0].spells = vec![Spell {
        name: "Snipe Spell".into(),
        status: "modeled".into(),
        threshold: 1,
        range_in: 18.0,
        target_count: 1,
        target_kind: "model".into(),
        effect_kind: "damage".into(),
        effect_hits: hits,
        weapon_rules: rules.iter().map(|r| r.to_string()).collect(),
        ..Default::default()
    }];
    statics[2].name = "Target".into();
    statics[2].model_count = n_host as i64;
    statics[2].wounds_max = host_toughs.to_vec();
    statics[2].quality = 4;
    statics[2].ctx = Ctx { defense: host_def, quality: 4, tough: host_toughs[0], ..Default::default() };
    if let Some((ht, hd, regen)) = hero {
        statics[3].name = "Hero".into();
        statics[3].model_count = 1;
        statics[3].wounds_max = vec![ht];
        statics[3].quality = 3;
        statics[3].ctx = Ctx {
            defense: hd,
            quality: 3,
            tough: ht,
            regeneration: regen > 0,
            regen_target: regen,
            regen_target_spell: regen,
            regen_named: regen > 0,
            ..Default::default()
        };
    }
    (st, statics)
}

fn cast_input() -> Input {
    Input::Cast(CastInput {
        caster: "a".into(),
        spell: "Snipe Spell".into(),
        targets: vec!["b".into()],
        base: 4,
        threshold: 1,
        ..CastInput::default()
    })
}

fn step_seams(epoch: u32) -> Seams {
    Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() }
}

fn hold_intent() -> Input {
    Input::Intent { kind: HOLD, shoot: None, charge: None, split: None, teleport: None, no_step: false, no_defender_step: false }
}

#[test]
fn model_spell_opens_takedown_choice_and_lands_on_picked_host_slot_with_no_carryover() {
    for sys in ["gf", "aof", "gff", "aofs"] {
        let (st, statics) = model_spell_board(sys, 4, &["AP(1)"], &[1, 1, 1], 4, Some((3, 3, 0)));
        let t_probe = vec![
            Input::Begin,
            hold_intent(),
            cast_input(),
            Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: String::new() },
            Input::Faces(vec![4]),
        ];
        match step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t_probe, true) {
            ActStep::NeedChoice { id, options, owner, .. } => {
                assert_eq!(id, "takedown_model:a:b:cast:0", "{sys} choice id");
                assert_eq!(owner, "a", "{sys} owner must be caster");
                assert_eq!(options, ["slot:0", "slot:1", "slot:2", "hero:bh"], "{sys} options");
            }
            other => panic!("{sys} 199 must open NeedChoice, got {other:?}"),
        }

        // Answer slot:1, fail all 4 saves -> ONLY slot 1 dies, zero carry-over, no defender wound_alloc!
        let mut t = vec![
            Input::Begin,
            hold_intent(),
            cast_input(),
            Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "slot:1".into() },
            Input::Choice { id: "wound_alloc:a:b:cast:0".into(), option: String::new() },
            Input::Faces(vec![4]),
            Input::Faces(vec![1, 1, 1, 1]),
        ];
        let step = step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t, true);
        let ActStep::Done { state, lines, landings, .. } = step else {
            panic!("{sys} 199 must finish without defender wound_alloc, got {step:?}");
        };
        assert_eq!(state.alive[2], 2, "{sys} 199: 4 unsaved hits on slot:1 must kill only 1 model (no carry-over)");
        assert_eq!(state.wounds[2], vec![1, 1], "{sys} 199: remaining host models untouched");
        assert_eq!(state.alive[3], 1, "{sys} 199: joined Hero untouched");
        assert_eq!(state.wounds[3], vec![3], "{sys} 199: joined Hero wounds untouched");
        assert_eq!(state.positions[2], vec![st.positions[2][0], st.positions[2][2]], "{sys} 199: slot 1 removed, slots 0 and 2 kept");
        assert!(crate::landing::landing_gaps(&st, &state, &landings).is_empty(), "{sys} 199 landing gaps");
        assert!(lines.iter().any(|l| l.text.contains("Snipe Spell")), "{sys} 199 log lines: {lines:?}");

        // 198: legacy whole-unit landing kills all 3 host models (and spills 1 wound onto Hero).
        t.retain(|x| !matches!(x, Input::Choice { .. }));
        let step_old = step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS - 1), &t, true);
        // May ask morale after losing 3 models; feed a passing morale roll if needed.
        let end_old = match step_old {
            ActStep::NeedRoll { kind: "spell_morale", .. } => {
                t.push(Input::Faces(vec![6]));
                match step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS - 1), &t, true) {
                    ActStep::Done { state, .. } => state,
                    other => panic!("{sys} 198 after morale: {other:?}"),
                }
            }
            ActStep::Done { state, .. } => state,
            other => panic!("{sys} 198: {other:?}"),
        };
        assert_eq!(end_old.alive[2], 0, "{sys} 198 legacy must still wipe all 3 host models");
    }
}

#[test]
fn model_spell_picked_joined_hero_uses_own_defense_tough_regen_and_no_carryover() {
    // Host Def 5+, Tough 1, no Regen. Joined Hero Def 3+, Tough 3, Regen 5+.
    // (1) Disintegrate (ignores Regen) in gf vs gff: checks Hero's OWN Def 3+ and Tough 3!
    for (sys, want_save) in [("gf", 5), ("aof", 5), ("gff", 3), ("aofs", 3)] {
        let (st, statics) = model_spell_board(sys, 2, &["Disintegrate"], &[1, 1], 5, Some((3, 3, 5)));
        let t = vec![
            Input::Begin,
            hold_intent(),
            cast_input(),
            Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "hero:bh".into() },
            Input::Faces(vec![4]),
        ];
        match step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t, true) {
            ActStep::NeedRoll { kind, count, target, .. } => {
                assert_eq!((kind, count, target), ("spell_defense", 2, want_save),
                    "{sys}: Hero Def 3+ + Disintegrate vs Hero Tough(3) must roll {want_save}+");
            }
            other => panic!("{sys} expected spell_defense roll, got {other:?}"),
        }
    }

    // (2) Non-bypassing spell on joined Hero: Hero's own Regen (5+) ignores 1 of 3 unsaved wounds -> Hero at 1/3, host untouched.
    let (st, statics) = model_spell_board("gf", 3, &[], &[1, 1], 5, Some((3, 3, 5)));
    let t_part = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "hero:bh".into() },
        Input::Faces(vec![4]),          // cast succeeds
        Input::Faces(vec![1, 1, 1]),    // 3 failed saves on Hero Def 3+
        Input::Faces(vec![5, 1, 1]),    // Hero Regen 5+: 1 ignored, 2 land -> Hero 1/3
    ];
    let step = step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t_part, true);
    let ActStep::Done { state, landings, .. } = step else { panic!("hero regen: {step:?}") };
    assert_eq!(state.wounds[3], vec![1], "Hero took 2 of 3 wounds after Regen");
    assert_eq!(state.alive[2], 2, "Host untouched");
    assert!(crate::landing::landing_gaps(&st, &state, &landings).is_empty(), "Hero wound landing must have no gaps");

    // (3) Overkill (5 unsaved wounds on Tough(3) Hero, no Regen): Hero dies, ZERO carry-over to host!
    let (st_ok, statics_ok) = model_spell_board("gf", 5, &[], &[1, 1], 5, Some((3, 3, 0)));
    let t_ok = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "hero:bh".into() },
        Input::Faces(vec![4]),
        Input::Faces(vec![1, 1, 1, 1, 1]),
    ];
    let step_ok = step_activation(&statics_ok, &st_ok, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t_ok, true);
    let ActStep::Done { state: s_ok, landings: l_ok, .. } = step_ok else { panic!("hero overkill: {step_ok:?}") };
    assert_eq!(s_ok.alive[3], 0, "Hero killed");
    assert_eq!(s_ok.alive[2], 2, "Overkill must NOT carry over to host");
    assert!(crate::landing::landing_gaps(&st_ok, &s_ok, &l_ok).is_empty(), "Hero kill landing must have no gaps");
}

#[test]
fn model_spell_host_pick_uses_picked_models_own_tough_and_above_half() {
    // Mixed-kit host: slot 0 Tough(1) (1/1 = above half), slot 1 Tough(3) wounded to 1/3 (below half).
    let (mut st, statics) = model_spell_board("gf", 2, &["Disintegrate", "Decimate"], &[1, 3], 4, None);
    st.wounds[2] = vec![1, 1];

    // Pick slot 1 (Tough 3, 1/3 wounds): Disintegrate triggers (+2 AP -> save 6+), Decimate OFF (not above half -> no re-roll on 6).
    let t1 = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "slot:1".into() },
        Input::Faces(vec![4]),
        Input::Faces(vec![6, 6]),
    ];
    let s1 = step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t1, true);
    assert!(matches!(s1, ActStep::Done { ref state, .. } if state.wounds[2] == vec![1, 1]),
        "slot 1 (1/3 Tough 3): 6+ saved both and Decimate must not re-roll 6s: {s1:?}");

    // Verify save target was 6+ on slot 1 and 4+ on slot 0 (with Decimate re-rolling 6s on slot 0!).
    let t1_ask = &t1[..5];
    match step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), t1_ask, true) {
        ActStep::NeedRoll { target, .. } => assert_eq!(target, 6, "slot 1 Tough(3) gets Disintegrate +2 AP -> 6+"),
        other => panic!("slot 1 save target: {other:?}"),
    }
    let t0_ask = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "slot:0".into() },
        Input::Faces(vec![4]),
    ];
    match step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t0_ask, true) {
        ActStep::NeedRoll { target, .. } => assert_eq!(target, 4, "slot 0 Tough(1) does not trigger Disintegrate -> 4+"),
        other => panic!("slot 0 save target: {other:?}"),
    }
    let mut t0_roll = t0_ask;
    t0_roll.push(Input::Faces(vec![6, 6]));
    match step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t0_roll, true) {
        ActStep::NeedRoll { kind, count, target, .. } => {
            assert_eq!((kind, count, target), ("spell_defense", 2, 4), "slot 0 (1/1) triggers Decimate re-roll of 6s");
        }
        other => panic!("slot 0 Decimate reroll: {other:?}"),
    }
}

#[test]
fn model_spell_without_choice_uses_takedown_pick_and_unit_morale_checks_chain() {
    // 2 host models: slot 0 Tough(1), slot 1 Tough(3). Without Choice, AI auto-picks slot 1 (Tough 3).
    // 4 unsaved wounds kill slot 1 (Tough 3) with NO carry-over to slot 0, dropping unit to 1/2 -> triggers unit morale!
    let (st, statics) = model_spell_board("gf", 4, &["AP(1)"], &[1, 3], 4, None);
    let mut t = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Faces(vec![4]),
        Input::Faces(vec![1, 1, 1, 1]),
    ];
    match step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t, true) {
        ActStep::NeedRoll { kind, .. } => assert_eq!(kind, "spell_morale", "dropping to 1/2 must trigger unit morale"),
        other => panic!("expected spell_morale after auto-pick kill, got {other:?}"),
    }
    t.push(Input::Faces(vec![1])); // fail morale -> Shaken
    let ActStep::Done { state, .. } = step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t, true) else {
        panic!("expected Done after morale");
    };
    assert_eq!(state.alive[2], 1, "only Tough(3) model killed, slot 0 untouched");
    assert_eq!(state.wounds[2], vec![1], "slot 0 (Tough 1) survived untouched");
    assert!(state.shaken[2], "unit morale check shook the unit");
}

#[test]
fn model_spell_single_model_target_does_not_open_choice() {
    let (st, statics) = model_spell_board("gf", 2, &["AP(1)"], &[3], 4, None);
    let t = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: String::new() },
        Input::Faces(vec![4]),
        Input::Faces(vec![1, 6]),
    ];
    let step = step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t, true);
    let ActStep::Done { state, .. } = step else { panic!("1-model target must not open NeedChoice: {step:?}") };
    assert_eq!(state.wounds[2], vec![2], "1 unsaved wound landed on the sole model");
}

#[test]
fn model_spell_picked_joined_hero_reads_unit_protection_feat_majority_and_one_use() {
    // (1) Unit HAS Protection Feat majority (2 host with Protection Feat, 1 plain Hero):
    // picking the joined Hero uses the UNIT's Protection Feat (5+ ignores the wound) and spends the unit's one use.
    let (st, mut statics) = model_spell_board("aof", 1, &[], &[1, 1], 5, Some((3, 3, 0)));
    statics[2].ctx.regen_feat = 5;
    let t = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "hero:bh".into() },
        Input::Choice { id: "feat:protection:cast0:b".into(), option: "use".into() },
        Input::Faces(vec![4]), // cast succeeds
        Input::Faces(vec![1]), // Hero fails Def 3+ save
        Input::Faces(vec![5]), // Unit's Protection Feat 5+ ignores the wound
    ];
    let step = step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t, true);
    let ActStep::Done { state, .. } = step else { panic!("unit protection feat on hero: {step:?}") };
    assert_eq!(state.wounds[3], vec![3], "unit Protection Feat 5+ ignored the wound on the picked Hero");
    assert_eq!(state.feats_used[2], [PROTECTION_FEAT], "spent on the unit carrier");
    assert!(state.feats_used[3].is_empty(), "plain Hero carries no separate feat");

    // Second cast after the unit already spent its one use: no Protection Feat roll, Hero takes the wound.
    let t2 = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "hero:bh".into() },
        Input::Choice { id: "feat:protection:cast0:b".into(), option: String::new() },
        Input::Faces(vec![4]),
        Input::Faces(vec![1]),
    ];
    let step2 = step_activation(&statics, &state, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t2, true);
    let ActStep::Done { state: s2, .. } = step2 else { panic!("spent protection feat on hero: {step2:?}") };
    assert_eq!(s2.wounds[3], vec![2], "already spent: Hero takes the wound with no second Protection Feat roll");

    // (2) Unit does NOT have Protection Feat majority (2 plain host, 1 Hero WITH Protection Feat = 1/3):
    // picking the Hero must NOT get Protection Feat because Protection Feat checks unit majority.
    let (st_min, mut statics_min) = model_spell_board("aof", 1, &[], &[1, 1], 5, Some((3, 3, 0)));
    statics_min[3].ctx.regen_feat = 5;
    let t_min = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "hero:bh".into() },
        Input::Choice { id: "feat:protection:cast0:b".into(), option: String::new() },
        Input::Faces(vec![4]),
        Input::Faces(vec![1]),
    ];
    let step_min = step_activation(&statics_min, &st_min, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t_min, true);
    let ActStep::Done { state: s_min, .. } = step_min else { panic!("minority protection feat must not ask: {step_min:?}") };
    assert_eq!(s_min.wounds[3], vec![2], "1/3 Hero minority has no unit Protection Feat: takes 1 wound");
    assert!(s_min.feats_used[3].is_empty(), "Hero feat stays unused");
}

#[test]
fn model_spell_deadly_emits_deadly_log_and_tray_twin() {
    let (st, statics) = model_spell_board("gf", 1, &["Deadly(3)"], &[6, 6], 4, None);
    let t = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "slot:1".into() },
        Input::Faces(vec![4]),
        Input::Faces(vec![1]),
    ];
    let step = step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t, true);
    let ActStep::Done { state, lines, .. } = step else { panic!("deadly model spell: {step:?}") };
    assert_eq!(state.wounds[2], vec![6, 3], "Deadly(3) deals 3 wounds to picked slot:1 alone");
    assert!(lines.iter().any(|l| l.text.contains("Deadly(3)") && l.text.contains("3 wounds dealt")),
        "tray must log Deadly(3) line on model-targeted spell: {lines:?}");
}

#[test]
fn model_spell_picked_joined_hero_auto_protection_feat_names_and_spends_on_carriers() {
    // No feat:* probe (automatic play): 1 plain host + 2 Protection-Feat Hero models (majority 2/3), spell picks Hero.
    let (mut st, mut statics) = model_spell_board("aof", 1, &[], &[1], 5, Some((3, 3, 0)));
    st.alive[3] = 2;
    st.wounds[3] = vec![3, 3];
    st.positions[3] = vec![[8.0 * IN2M, 0.0, 1.2 * IN2M], [8.0 * IN2M, 0.0, 2.4 * IN2M]];
    Rc::make_mut(&mut st.radii)[3] = vec![0.5 * IN2M, 0.5 * IN2M];
    st.kits[3] = Rc::new(vec![Kit { weapons: vec![], equipment: 0, wounds_max: 3 }; 2]);
    statics[3].ctx.regen_feat = 5;
    statics[3].ctx.regen_pending_notes[3] = PROTECTION_FEAT;

    // Cast 1 (no feat probe): unit majority triggers Protection Feat 5+ automatically, names it, and spends on Hero carrier.
    let t1 = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "hero:bh".into() },
        Input::Faces(vec![4]), // cast succeeds
        Input::Faces(vec![1]), // Hero fails Def 3+ save
        Input::Faces(vec![5]), // Protection Feat 5+ ignores the wound
    ];
    let step1 = step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t1, true);
    let ActStep::Done { state: s1, lines: l1, .. } = step1 else { panic!("auto protection feat cast 1: {step1:?}") };
    assert_eq!(s1.wounds[3], vec![3, 3], "auto Protection Feat 5+ ignored the wound");
    assert!(s1.feats_used[2].is_empty(), "plain host has no feat to spend");
    assert_eq!(s1.feats_used[3], [PROTECTION_FEAT], "once-per-game feat must be spent on the Hero carrier");
    assert!(l1.iter().any(|l| l.text.contains("Protection Feat")), "auto Protection Feat must log its name: {l1:?}");

    // Cast 2 (no feat probe): already spent -> no second 5+ roll, Hero takes the wound.
    let t2 = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "hero:bh".into() },
        Input::Faces(vec![4]),
        Input::Faces(vec![1]),
    ];
    let step2 = step_activation(&statics, &s1, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t2, true);
    let ActStep::Done { state: s2, lines: l2, .. } = step2 else { panic!("auto protection feat cast 2: {step2:?}") };
    assert_eq!(s2.wounds[3], vec![2, 3], "already spent: Hero takes 1 wound with no second roll");
    assert!(l2.iter().any(|l| l.text.contains("already used it this game")), "spent line logged: {l2:?}");

    // Also test plain Hero picked when 2 host models carry Protection Feat (no feat probe): Hero's ctx has empty
    // regen_pending_notes[3], yet the log must STILL name Protection Feat and spend on the host carrier!
    let (st_h, mut statics_h) = model_spell_board("aof", 1, &[], &[1, 1], 5, Some((3, 3, 0)));
    statics_h[2].ctx.regen_feat = 5;
    statics_h[2].ctx.regen_pending_notes[3] = PROTECTION_FEAT;
    let step_h = step_activation(&statics_h, &st_h, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &t1, true);
    let ActStep::Done { state: sh, lines: lh, .. } = step_h else { panic!("auto host feat on plain hero: {step_h:?}") };
    assert_eq!(sh.wounds[3], vec![3], "host Protection Feat 5+ ignored the wound on plain Hero");
    assert_eq!(sh.feats_used[2], [PROTECTION_FEAT], "spent on host carrier");
    assert!(lh.iter().any(|l| l.text.contains("Protection Feat")), "must name Protection Feat even when picked Hero lacks it: {lh:?}");
}

#[test]
fn model_spell_picks_joined_hero_three_of_four_carriers_one_question_one_use() {
    // 3 of 4 carriers across host + joined Heroes: host b (2 models, Protection Feat) + Hero bh (1 model, Protection Feat)
    // + plain Hero ah/unit 1 (1 model, no feat, joined to b) = 3/4 carriers. Spell picks bh -> asks host once, spends once on carriers.
    let (mut st, mut statics) = model_spell_board("aof", 1, &[], &[1, 1], 5, Some((3, 3, 0)));
    statics[2].ctx.regen_feat = 5;
    statics[2].ctx.regen_pending_notes[3] = PROTECTION_FEAT;
    statics[3].ctx.regen_feat = 5;
    statics[3].ctx.regen_pending_notes[3] = PROTECTION_FEAT;
    // Repurpose unused unit 1 as a second joined Hero (plain, no Protection Feat) on b's chain -> 3 of 4 models carry it.
    st.player[1] = 2;
    st.alive[1] = 1;
    st.wounds[1] = vec![3];
    st.positions[1] = vec![[8.0 * IN2M, 0.0, 2.4 * IN2M]];
    Rc::make_mut(&mut st.radii)[1] = vec![0.5 * IN2M];
    st.kits[1] = Rc::new(vec![Kit { weapons: vec![], equipment: 0, wounds_max: 3 }]);
    Rc::make_mut(&mut st.attached)[0].clear();
    Rc::make_mut(&mut st.attached)[2].push(1);
    Rc::make_mut(&mut st.attached_to)[1] = Some(2);

    let base_t = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "hero:bh".into() },
        Input::Choice { id: "feat:protection:cast0:b".into(), option: String::new() },
        Input::Faces(vec![4]), // cast succeeds
        Input::Faces(vec![1]), // picked Hero bh fails Def 3+ save
    ];
    // 1. Unanswered probe -> asks the whole unit once via host key "b".
    let ask = step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &base_t, true);
    let ActStep::NeedChoice { id, owner, options, .. } = ask else { panic!("expected one Protection Feat question: {ask:?}") };
    assert_eq!((id.as_str(), owner.as_str()), ("feat:protection:cast0:b", "b"));
    assert_eq!(options, ["use", "keep"]);

    // 2. Answering "keep" spends nothing.
    let mut keep_t = base_t.clone();
    keep_t[4] = Input::Choice { id: "feat:protection:cast0:b".into(), option: "keep".into() };
    let ActStep::Done { state: s_keep, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &keep_t, true)
    else { panic!("keep should finish") };
    assert_eq!(s_keep.wounds[3], vec![2], "keep takes the wound on picked Hero bh");
    assert!(s_keep.feats_used[2].is_empty() && s_keep.feats_used[3].is_empty(), "keep spends nothing");

    // 3. Answering "use" rolls 5+ once, ignores the wound, and spends once across both carriers (host b and Hero bh).
    let mut use_t = base_t.clone();
    use_t[4] = Input::Choice { id: "feat:protection:cast0:b".into(), option: "use".into() };
    use_t.push(Input::Faces(vec![5]));
    let ActStep::Done { state: s_use, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &use_t, true)
    else { panic!("use should finish") };
    assert_eq!(s_use.wounds[3], vec![3], "use ignores the wound on picked Hero bh");
    assert_eq!(s_use.feats_used[2], [PROTECTION_FEAT], "spent on host carrier");
    assert_eq!(s_use.feats_used[3], [PROTECTION_FEAT], "spent on joined Hero carrier");
    assert!(s_use.feats_used[1].is_empty(), "plain Hero has no feat to spend");

    // 4. Second cast after spend: neither asks nor rolls.
    let ActStep::Done { state: s_again, .. } =
        step_activation(&statics, &s_use, "a", &Terrain::default(), step_seams(EPOCH_199_MARK_GRANTS), &base_t, true)
    else { panic!("spent feat must not ask again") };
    assert_eq!(s_again.wounds[3], vec![2], "second cast deals the wound with no second question");
}

#[test]
fn auto_protection_feat_keeps_second_ignore_group_on_picked_hero_and_plain_host() {
    let seams = step_seams(EPOCH_199_MARK_GRANTS);
    // (a) Picked joined Hero (automatic, no feat probe) with Protection Feat (5+) AND Self-Repair (6+):
    // must roll BOTH groups (5+ fails on 1, then 6+ succeeds on 6 -> 0 wounds landed) and spend Protection Feat once.
    let (st, mut statics) = model_spell_board("gf", 1, &[], &[1, 1], 5, Some((3, 3, 0)));
    statics[2].ctx.regen_feat = 5;
    statics[2].ctx.regen_pending_notes[3] = PROTECTION_FEAT;
    statics[3].ctx.regen_feat = 5;
    statics[3].ctx.regen_pending_notes[3] = PROTECTION_FEAT;
    statics[3].ctx.regeneration = true;
    statics[3].ctx.regen_target = 6;
    statics[3].ctx.regen_target_spell = 6;
    statics[3].ctx.regen_groups = [0, 6, 0, 0];
    statics[3].ctx.regen_names = ["", "self-repair", "", ""];
    let t_hero = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "hero:bh".into() },
        Input::Faces(vec![4]), // cast succeeds
        Input::Faces(vec![1]), // picked Hero fails Def 3+ save
        Input::Faces(vec![1]), // Protection Feat 5+ fails
        Input::Faces(vec![6]), // Self-Repair 6+ ignores the wound!
    ];
    let ActStep::Done { state: s_sr, lines: l_sr, .. } =
        step_activation(&statics, &st, "a", &Terrain::default(), seams, &t_hero, true)
    else { panic!("auto Hero Protection Feat + Self-Repair should roll both groups") };
    assert_eq!(s_sr.wounds[3], vec![3], "Hero Self-Repair 6+ must still roll after Protection Feat 5+ fails");
    assert_eq!(s_sr.feats_used[2], [PROTECTION_FEAT], "host carrier spent");
    assert_eq!(s_sr.feats_used[3], [PROTECTION_FEAT], "Hero carrier spent");
    assert!(l_sr.iter().any(|l| l.text.contains("Protection Feat")), "logs Protection Feat: {l_sr:?}");
    assert!(l_sr.iter().any(|l| l.text.contains("Self-Repair") || l.text.contains("self-repair")), "logs Self-Repair: {l_sr:?}");

    // (b) Picked joined Hero (automatic) with Regeneration (5+) AND Protection Feat (5+):
    // must roll BOTH 5+ groups (Regeneration 5+ fails on 1, Protection Feat 5+ succeeds on 5 -> 0 wounds landed).
    let (st_r, mut statics_r) = model_spell_board("gf", 1, &[], &[1, 1], 5, Some((3, 3, 0)));
    statics_r[2].ctx.regen_feat = 5;
    statics_r[2].ctx.regen_pending_notes[3] = PROTECTION_FEAT;
    statics_r[3].ctx.regen_feat = 5;
    statics_r[3].ctx.regen_pending_notes[3] = PROTECTION_FEAT;
    statics_r[3].ctx.regeneration = true;
    statics_r[3].ctx.regen_named = true;
    statics_r[3].ctx.regen_target = 5;
    statics_r[3].ctx.regen_target_spell = 5;
    statics_r[3].ctx.regen_groups = [5, 0, 0, 0];
    statics_r[3].ctx.regen_names = ["regeneration", "", "", ""];
    let t_regen = vec![
        Input::Begin,
        hold_intent(),
        cast_input(),
        Input::Choice { id: "takedown_model:a:b:cast:0".into(), option: "hero:bh".into() },
        Input::Faces(vec![4]), // cast succeeds
        Input::Faces(vec![1]), // Hero fails Def 3+ save
        Input::Faces(vec![1]), // Regeneration 5+ fails
        Input::Faces(vec![5]), // Protection Feat 5+ ignores the wound!
    ];
    let ActStep::Done { state: s_rg, lines: l_rg, .. } =
        step_activation(&statics_r, &st_r, "a", &Terrain::default(), seams, &t_regen, true)
    else { panic!("auto Hero Regeneration + Protection Feat should roll both groups") };
    assert_eq!(s_rg.wounds[3], vec![3], "Hero Protection Feat 5+ must still roll after Regeneration 5+ fails");
    assert_eq!(s_rg.feats_used[3], [PROTECTION_FEAT], "Hero carrier spent");
    assert!(l_rg.iter().any(|l| l.text.contains("Protection Feat")), "logs Protection Feat: {l_rg:?}");

    // (c) Guard: host WITHOUT a Hero (automatic) with Protection Feat + Self-Repair, AND with Regeneration + Protection Feat.
    for (regen_named, groups, names, second_face) in [
        (false, [0, 6, 0, 0], ["", "self-repair", "", ""], 6u8),
        (true, [5, 0, 0, 0], ["regeneration", "", "", ""], 5u8),
    ] {
        let (st_h, mut statics_h) = model_spell_board("gf", 1, &[], &[3], 4, None);
        statics_h[2].ctx.regen_feat = 5;
        statics_h[2].ctx.regen_pending_notes[3] = PROTECTION_FEAT;
        statics_h[2].ctx.regeneration = true;
        statics_h[2].ctx.regen_named = regen_named;
        statics_h[2].ctx.regen_target = if regen_named { 5 } else { 6 };
        statics_h[2].ctx.regen_target_spell = statics_h[2].ctx.regen_target;
        statics_h[2].ctx.regen_groups = groups;
        statics_h[2].ctx.regen_names = names;
        let t_host = vec![
            Input::Begin,
            hold_intent(),
            cast_input(),
            Input::Faces(vec![4]),          // cast succeeds
            Input::Faces(vec![1]),          // host fails save
            Input::Faces(vec![1]),          // first ignore group fails
            Input::Faces(vec![second_face]), // second ignore group ignores the wound!
        ];
        let ActStep::Done { state: sh, .. } =
            step_activation(&statics_h, &st_h, "a", &Terrain::default(), seams, &t_host, true)
        else { panic!("auto host without Hero (regen_named={regen_named}) should roll both groups") };
        assert_eq!(sh.wounds[2], vec![3], "host without Hero (regen_named={regen_named}) must roll both ignore groups");
        assert_eq!(sh.feats_used[2], [PROTECTION_FEAT], "host without Hero (regen_named={regen_named}) spends Protection Feat");
    }
}
