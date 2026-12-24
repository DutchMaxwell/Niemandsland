use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS;
use crate::dice::{ShootResult, Tray};
use crate::rules::Spell;
use crate::state::Kit;

fn spell_board(
    system: &str,
    hits: i64,
    rules: &[&str],
    host_toughs: &[i64],
    host_def: i64,
    hero: Option<(i64, i64)>,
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
    if let Some((ht, hd)) = hero {
        profiles[3].name = "Hero".into();
        profiles[3].defense = hd;
        profiles[3].tough = ht;
        profiles[3].model_count = 1;
        profiles[3].wounds_max = vec![ht];
    }
    st.profiles = Rc::new(Profiles { list: profiles, index: HashMap::new() });
    let mut keys_idx = HashMap::new();
    for (i, k) in st.roster.keys.iter().enumerate() {
        keys_idx.insert(k.clone(), i);
    }
    st.roster = Rc::new(Roster { keys: st.roster.keys.clone(), index: keys_idx, profile: vec![0, 1, 2, 3] });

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
        hero.map_or_else(Vec::new, |(ht, _)| vec![ht]),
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
        Rc::new(hero.map_or_else(Vec::new, |(ht, _)| vec![Kit { weapons: vec![], equipment: 0, wounds_max: ht }])),
    ];
    st.attached = Rc::new(vec![vec![], vec![], if hero.is_some() { vec![3] } else { vec![] }, vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, if hero.is_some() { Some(2) } else { None }]);

    let mut statics: Vec<UnitStatic> = (0..4).map(|_| UnitStatic::default()).collect();
    statics[0].name = "Caster".into();
    statics[0].model_count = 1;
    statics[0].wounds_max = vec![6];
    statics[0].ctx = Ctx { defense: 4, quality: 4, tough: 6, ..Default::default() };
    statics[0].spells = vec![Spell {
        name: "Test Spell".into(),
        status: "modeled".into(),
        threshold: 1,
        range_in: 18.0,
        target_count: 1,
        effect_kind: "damage".into(),
        effect_hits: hits,
        weapon_rules: rules.iter().map(|r| r.to_string()).collect(),
        ..Default::default()
    }];
    statics[2].name = "Target".into();
    statics[2].model_count = n_host as i64;
    statics[2].wounds_max = host_toughs.to_vec();
    statics[2].ctx = Ctx { defense: host_def, quality: 4, tough: host_toughs[0], ..Default::default() };
    if let Some((ht, hd)) = hero {
        statics[3].name = "Hero".into();
        statics[3].model_count = 1;
        statics[3].wounds_max = vec![ht];
        statics[3].ctx = Ctx { defense: hd, quality: 4, tough: ht, ..Default::default() };
    }
    (st, statics)
}

fn cast_at_target(
    statics: &[UnitStatic],
    st: &mut State,
    target_idx: usize,
    epoch: u32,
    faces: Vec<Vec<u8>>,
) -> (ShootResult, Vec<String>) {
    let c = CastInput {
        caster: "a".into(),
        spell: "Test Spell".into(),
        targets: vec![st.roster.keys[target_idx].clone()],
        base: 4,
        threshold: 1,
        ..CastInput::default()
    };
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
    let mut tray = Tray::supplied(faces);
    let mut shot = ShootResult::default();
    tray_cast(statics, st, 0, &c, &[("a".into(), 1)], Cover::Recorded(None), seams, &mut tray, &mut shot);
    let lines = tray.all_lines().iter().map(|l| l.text.clone()).collect();
    (shot, lines)
}

fn cast_at(
    statics: &[UnitStatic],
    st: &mut State,
    epoch: u32,
    faces: Vec<Vec<u8>>,
) -> (ShootResult, Vec<String>) {
    cast_at_target(statics, st, 2, epoch, faces)
}

#[test]
fn obliterate_rerolls_4_to_6_and_uses_tough9_in_skirmish_at_199() {
    for sys in ["gf", "aof"] {
        // 199: Tough(3) triggers Obliterate and re-rolls 4, 5, 6 (3 dice).
        let (mut st, statics) = spell_board(sys, 3, &["Obliterate"], &[3, 3, 3], 4, None);
        let (shot, lines) = cast_at(&statics, &mut st, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 5, 6], vec![1, 1, 1]]);
        let def_rolls: Vec<(i64, i64)> = shot.rolls.iter().filter(|r| r.kind == "spell_defense").map(|r| (r.count, r.target)).collect();
        assert_eq!(def_rolls, [(3, 4), (3, 4)], "{sys} 199 must re-roll 4, 5 and 6: {lines:?}");
        assert!(lines.iter().any(|l| l.contains("save window 4+ vs Tough(3)+")), "{sys} 199 line: {lines:?}");

        // 198: legacy 5-6 window re-rolls only 5 and 6 (2 dice).
        let (mut st_old, statics_old) = spell_board(sys, 3, &["Obliterate"], &[3, 3, 3], 4, None);
        let (shot_old, _) = cast_at(&statics_old, &mut st_old, EPOCH_199_MARK_GRANTS - 1, vec![vec![4], vec![4, 5, 6], vec![1, 1]]);
        let def_old: Vec<(i64, i64)> = shot_old.rolls.iter().filter(|r| r.kind == "spell_defense").map(|r| (r.count, r.target)).collect();
        assert_eq!(def_old, [(3, 4), (2, 4)], "{sys} 198 stays 5-6");
    }

    for sys in ["gff", "aofs"] {
        // 199: Tough(3) does NOT trigger Obliterate in skirmish.
        let (mut st3, statics3) = spell_board(sys, 3, &["Obliterate"], &[3, 3, 3], 4, None);
        let (shot3, lines3) = cast_at(&statics3, &mut st3, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 5, 6]]);
        let def3: Vec<(i64, i64)> = shot3.rolls.iter().filter(|r| r.kind == "spell_defense").map(|r| (r.count, r.target)).collect();
        assert_eq!(def3, [(3, 4)], "{sys} 199 Obliterate must not fire vs Tough(3): {lines3:?}");
        assert!(!lines3.iter().any(|l| l.contains("Obliterate")), "{sys} 199 Tough(3) silent: {lines3:?}");

        // 199: Tough(9) triggers Obliterate with 4-6 window (3 re-rolls).
        let (mut st9, statics9) = spell_board(sys, 3, &["Obliterate"], &[9], 4, None);
        let (shot9, lines9) = cast_at(&statics9, &mut st9, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 5, 6], vec![1, 1, 1]]);
        let def9: Vec<(i64, i64)> = shot9.rolls.iter().filter(|r| r.kind == "spell_defense").map(|r| (r.count, r.target)).collect();
        assert_eq!(def9, [(3, 4), (3, 4)], "{sys} 199 Obliterate vs Tough(9) re-rolls 4-6: {lines9:?}");
        assert!(lines9.iter().any(|l| l.contains("save window 4+ vs Tough(9)+")), "{sys} 199 Tough(9) line: {lines9:?}");

        // 198: Tough(3) still triggers legacy 5-6 window.
        let (mut st_old, statics_old) = spell_board(sys, 3, &["Obliterate"], &[3, 3, 3], 4, None);
        let (shot_old, _) = cast_at(&statics_old, &mut st_old, EPOCH_199_MARK_GRANTS - 1, vec![vec![4], vec![4, 5, 6], vec![1, 1]]);
        let def_old: Vec<(i64, i64)> = shot_old.rolls.iter().filter(|r| r.kind == "spell_defense").map(|r| (r.count, r.target)).collect();
        assert_eq!(def_old, [(3, 4), (2, 4)], "{sys} 198 stays Tough(3)+ and 5-6");
    }
}

#[test]
fn reap_rerolls_4_to_6_at_199_and_5_to_6_below() {
    for sys in ["gf", "aof", "gff", "aofs"] {
        let (mut st, statics) = spell_board(sys, 3, &["Reap"], &[1, 1, 1], 4, None);
        st.shaken[2] = true;
        let (shot, lines) = cast_at(&statics, &mut st, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 5, 6], vec![1, 1, 1]]);
        let def_rolls: Vec<(i64, i64)> = shot.rolls.iter().filter(|r| r.kind == "spell_defense").map(|r| (r.count, r.target)).collect();
        assert_eq!(def_rolls, [(3, 4), (3, 4)], "{sys} 199 Reap must re-roll 4-6: {lines:?}");
        assert!(lines.iter().any(|l| l.contains("Reap \u{2014} save window 4+")), "{sys} 199 Reap line: {lines:?}");

        let (mut st_old, statics_old) = spell_board(sys, 3, &["Reap"], &[1, 1, 1], 4, None);
        st_old.shaken[2] = true;
        let (shot_old, _) = cast_at(&statics_old, &mut st_old, EPOCH_199_MARK_GRANTS - 1, vec![vec![4], vec![4, 5, 6], vec![1, 1]]);
        let def_old: Vec<(i64, i64)> = shot_old.rolls.iter().filter(|r| r.kind == "spell_defense").map(|r| (r.count, r.target)).collect();
        assert_eq!(def_old, [(3, 4), (2, 4)], "{sys} 198 Reap stays 5-6");
    }
}

#[test]
fn fragment_triggers_at_defense_4_plus_and_rerolls_4_to_6_at_199() {
    for sys in ["gf", "aof", "gff", "aofs"] {
        // 199: Defense 4+ triggers Fragment and re-rolls 4, 5, 6.
        let (mut st4, statics4) = spell_board(sys, 3, &["Fragment"], &[1, 1, 1], 4, None);
        let (shot4, lines4) = cast_at(&statics4, &mut st4, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 5, 6], vec![1, 1, 1]]);
        let def4: Vec<(i64, i64)> = shot4.rolls.iter().filter(|r| r.kind == "spell_defense").map(|r| (r.count, r.target)).collect();
        assert_eq!(def4, [(3, 4), (3, 4)], "{sys} 199 Fragment vs Def 4+ re-rolls 4-6: {lines4:?}");
        assert!(lines4.iter().any(|l| l.contains("Fragment \u{2014} save window 4+ vs Defense 4+")), "{sys} 199 Fragment line: {lines4:?}");

        // 199: Defense 3+ does NOT trigger Fragment.
        let (mut st3, statics3) = spell_board(sys, 3, &["Fragment"], &[1, 1, 1], 3, None);
        let (shot3, lines3) = cast_at(&statics3, &mut st3, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 5, 6]]);
        let def3: Vec<(i64, i64)> = shot3.rolls.iter().filter(|r| r.kind == "spell_defense").map(|r| (r.count, r.target)).collect();
        assert_eq!(def3, [(3, 3)], "{sys} 199 Fragment must stay off vs Def 3+: {lines3:?}");

        // 198: Defense 4+ does NOT trigger Fragment (legacy 5+ only).
        let (mut st_old, statics_old) = spell_board(sys, 3, &["Fragment"], &[1, 1, 1], 4, None);
        let (shot_old, _) = cast_at(&statics_old, &mut st_old, EPOCH_199_MARK_GRANTS - 1, vec![vec![4], vec![4, 5, 6]]);
        let def_old: Vec<(i64, i64)> = shot_old.rolls.iter().filter(|r| r.kind == "spell_defense").map(|r| (r.count, r.target)).collect();
        assert_eq!(def_old, [(3, 4)], "{sys} 198 Fragment stays off vs Def 4+");
    }
}

#[test]
fn disintegrate_uses_tough9_in_skirmish_and_tough3_in_mass_at_199() {
    for sys in ["gff", "aofs"] {
        // 199: Tough(3) gets +0 AP (save 4+); Tough(9) gets +2 AP (save 6+).
        let (mut st3, statics3) = spell_board(sys, 2, &["Disintegrate"], &[3, 3], 4, None);
        let (shot3, _) = cast_at(&statics3, &mut st3, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 4]]);
        let t3 = shot3.rolls.iter().find(|r| r.kind == "spell_defense").expect("save").target;
        assert_eq!(t3, 4, "{sys} 199 Disintegrate must not add AP vs Tough(3)");

        let (mut st9, statics9) = spell_board(sys, 2, &["Disintegrate"], &[9], 4, None);
        let (shot9, lines9) = cast_at(&statics9, &mut st9, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![6, 6]]);
        let t9 = shot9.rolls.iter().find(|r| r.kind == "spell_defense").expect("save").target;
        assert_eq!(t9, 6, "{sys} 199 Disintegrate adds +2 AP vs Tough(9)");
        assert!(lines9.iter().any(|l| l.contains("AP(+2) vs Tough(9)+")), "{sys} 199 line: {lines9:?}");

        // 198: Tough(3) still gets +2 AP (save 6+).
        let (mut st_old, statics_old) = spell_board(sys, 2, &["Disintegrate"], &[3, 3], 4, None);
        let (shot_old, _) = cast_at(&statics_old, &mut st_old, EPOCH_199_MARK_GRANTS - 1, vec![vec![4], vec![6, 6]]);
        let t_old = shot_old.rolls.iter().find(|r| r.kind == "spell_defense").expect("save").target;
        assert_eq!(t_old, 6, "{sys} 198 Disintegrate stays Tough(3)+");
    }

    for sys in ["gf", "aof"] {
        let (mut st3, statics3) = spell_board(sys, 2, &["Disintegrate"], &[3, 3], 4, None);
        let (shot3, _) = cast_at(&statics3, &mut st3, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![6, 6]]);
        let t3 = shot3.rolls.iter().find(|r| r.kind == "spell_defense").expect("save").target;
        assert_eq!(t3, 6, "{sys} 199 Disintegrate adds +2 AP vs Tough(3)");
    }
}

#[test]
fn most_models_have_governs_tough_and_defense_not_first_model() {
    // Mixed Tough in gff: model 0 is Tough(9), models 1..2 are Tough(1) -> 1/3 is NOT most models.
    let (mut st_min, statics_min) = spell_board("gff", 2, &["Disintegrate"], &[9, 1, 1], 4, None);
    let (shot_min, _) = cast_at(&statics_min, &mut st_min, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 4]]);
    assert_eq!(shot_min.rolls.iter().find(|r| r.kind == "spell_defense").unwrap().target, 4,
        "1/3 Tough(9) (first model) must not trigger Disintegrate");

    let (mut st_ob_min, statics_ob_min) = spell_board("gff", 2, &["Obliterate"], &[9, 1, 1], 4, None);
    let (shot_ob_min, _) = cast_at(&statics_ob_min, &mut st_ob_min, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 6]]);
    assert_eq!(shot_ob_min.rolls.iter().filter(|r| r.kind == "spell_defense").count(), 1,
        "1/3 Tough(9) (first model) must not trigger Obliterate");

    // 2/3 Tough(9) -> strict majority triggers both Disintegrate and Obliterate.
    let (mut st_maj, statics_maj) = spell_board("gff", 2, &["Disintegrate"], &[1, 9, 9], 4, None);
    let (shot_maj, _) = cast_at(&statics_maj, &mut st_maj, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![6, 6]]);
    assert_eq!(shot_maj.rolls.iter().find(|r| r.kind == "spell_defense").unwrap().target, 6,
        "2/3 Tough(9) (even when first model is Tough(1)) must trigger Disintegrate");

    let (mut st_ob_maj, statics_ob_maj) = spell_board("gff", 2, &["Obliterate"], &[1, 9, 9], 4, None);
    let (shot_ob_maj, _) = cast_at(&statics_ob_maj, &mut st_ob_maj, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 6], vec![1, 1]]);
    assert_eq!(shot_ob_maj.rolls.iter().filter(|r| r.kind == "spell_defense").count(), 2,
        "2/3 Tough(9) must trigger Obliterate");

    // 1/2 tie ([9, 1]): NOT most models -> off.
    let (mut st_tie, statics_tie) = spell_board("gff", 2, &["Disintegrate"], &[9, 1], 4, None);
    let (shot_tie, _) = cast_at(&statics_tie, &mut st_tie, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 4]]);
    assert_eq!(shot_tie.rolls.iter().find(|r| r.kind == "spell_defense").unwrap().target, 4,
        "1/2 Tough(9) tie is not most models");

    // Joined Hero uses the UNIT's Defense while any host model lives:
    // 1 host (Def 4+) + 1 joined Hero (Def 3+) -> unit Defense is 4+, so Fragment triggers and Puncture does not.
    let (mut st_f_joined, statics_f_joined) = spell_board("aof", 2, &["Fragment"], &[1], 4, Some((3, 3)));
    let (shot_f_joined, _) = cast_at(&statics_f_joined, &mut st_f_joined, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 6], vec![1, 1]]);
    assert_eq!(shot_f_joined.rolls.iter().filter(|r| r.kind == "spell_defense").count(), 2,
        "1 host Def 4+ + joined Hero Def 3+ uses unit Def 4+: Fragment must trigger");

    let (mut st_p_joined, statics_p_joined) = spell_board("aof", 2, &["Puncture"], &[1], 4, Some((3, 3)));
    let (shot_p_joined, _) = cast_at(&statics_p_joined, &mut st_p_joined, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 4]]);
    assert_eq!(shot_p_joined.rolls.iter().find(|r| r.kind == "spell_defense").unwrap().target, 4,
        "1 host Def 4+ + joined Hero Def 3+ uses unit Def 4+: Puncture must not add AP(+2)");

    // Once all host models are killed and only the Hero (Def 3+) remains, Hero uses its own Def 3+:
    // Fragment stops triggering and Puncture triggers (+2 AP -> saves on 5+).
    let (mut st_f_hero, statics_f_hero) = spell_board("aof", 2, &["Fragment"], &[1], 4, Some((3, 3)));
    st_f_hero.alive[2] = 0;
    st_f_hero.positions[2].clear();
    st_f_hero.wounds[2].clear();
    let (shot_f_hero, _) = cast_at_target(&statics_f_hero, &mut st_f_hero, 3, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 6]]);
    assert_eq!(shot_f_hero.rolls.iter().filter(|r| r.kind == "spell_defense").count(), 1,
        "only Hero (Def 3+) left must not trigger Fragment");

    let (mut st_p_hero, statics_p_hero) = spell_board("aof", 2, &["Puncture"], &[1], 4, Some((3, 3)));
    st_p_hero.alive[2] = 0;
    st_p_hero.positions[2].clear();
    st_p_hero.wounds[2].clear();
    let (shot_p_hero, _) = cast_at_target(&statics_p_hero, &mut st_p_hero, 3, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![5, 5]]);
    assert_eq!(shot_p_hero.rolls.iter().find(|r| r.kind == "spell_defense").unwrap().target, 5,
        "only Hero (Def 3+) left triggers Puncture (+2 AP -> save 5+)");

    // Live spell Defense buff (+1 Def taking host 4+ -> 3+) stays visible to Fragment (must NOT be hidden by majority).
    let (mut st_buff, statics_buff) = spell_board("aof", 2, &["Fragment"], &[1, 1], 4, None);
    let b = crate::mods::LiveMod {
        hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 1, defense_mod: 0,
        move_mod: 0, range_in: 0, grants_rule: "".into(), scope: "".into(),
        model: false, attackers: false, once: false, game: false, name: "Iron Skin".into(),
    };
    st_buff.buffs[2].push(b);
    let (shot_buff, _) = cast_at(&statics_buff, &mut st_buff, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![4, 6]]);
    assert_eq!(shot_buff.rolls.iter().filter(|r| r.kind == "spell_defense").count(), 1,
        "live +1 Defense buff (4+ -> 3+) must keep Fragment off");
}

#[test]
fn pricing_callers_use_caster_book_for_skirmish_tough9() {
    let (st_t3, statics_t3) = spell_board("gff", 2, &["Disintegrate"], &[3], 4, None);
    let (st_t9, statics_t9) = spell_board("gff", 2, &["Disintegrate"], &[9], 4, None);
    let (st_gf, statics_gf) = spell_board("gf", 2, &["Disintegrate"], &[3], 4, None);
    let sp = &statics_t3[0].spells[0];
    let ev_gff_t3 = cast_ev_of(&statics_t3, &st_t3, 0, sp, 2, EPOCH_199_MARK_GRANTS);
    let ev_gff_t9 = cast_ev_of(&statics_t9, &st_t9, 0, sp, 2, EPOCH_199_MARK_GRANTS);
    let ev_gf_t3 = cast_ev_of(&statics_gf, &st_gf, 0, sp, 2, EPOCH_199_MARK_GRANTS);
    assert!(ev_gff_t9 > ev_gff_t3 + 1e-6, "gff Disintegrate must price Tough(9) higher than Tough(3): {ev_gff_t9} vs {ev_gff_t3}");
    assert!(ev_gf_t3 > ev_gff_t3 + 1e-6, "gf Disintegrate must price Tough(3) higher than gff Tough(3): {ev_gf_t3} vs {ev_gff_t3}");

    let (ev_from_gff_t3, _) = crate::spell::spell_ev_from_for(
        &statics_t3[0].spells, 3, &statics_t3[2].ctx, 8.0, st_t3.book(0), EPOCH_199_MARK_GRANTS,
    );
    let (ev_from_gff_t9, _) = crate::spell::spell_ev_from_for(
        &statics_t9[0].spells, 3, &statics_t9[2].ctx, 8.0, st_t9.book(0), EPOCH_199_MARK_GRANTS,
    );
    assert!(ev_from_gff_t9 > ev_from_gff_t3 + 1e-6, "spell_ev_from_for must use gff Tough(9) threshold");
}

#[test]
fn hazardous_with_deadly_or_blast_deals_x_self_wounds_at_199() {
    // Deadly(3) + Hazardous (Biting Bat shape): 1 roll of 1 deals 3 wounds at 199, 1 wound at 198.
    let (mut st, statics) = spell_board("aofs", 1, &["Deadly(3)", "Hazardous"], &[3], 4, None);
    let (_, lines) = cast_at(&statics, &mut st, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![1], vec![6]]);
    assert_eq!(st.wounds[0], vec![3], "199: 6 - 3 = 3 wounds left on caster after Deadly(3) + Hazardous 1: {lines:?}");
    assert!(lines.iter().any(|l| l.contains("takes 3 wounds")), "log names 3 wounds: {lines:?}");

    let (mut st_old, statics_old) = spell_board("aofs", 1, &["Deadly(3)", "Hazardous"], &[3], 4, None);
    cast_at(&statics_old, &mut st_old, EPOCH_199_MARK_GRANTS - 1, vec![vec![4], vec![1], vec![6]]);
    assert_eq!(st_old.wounds[0], vec![5], "198: legacy 1 wound left 5/6");

    // Blast(3) + Hazardous: 1 roll of 1 deals 3 wounds at 199, 1 wound at 198.
    let (mut st_b, statics_b) = spell_board("gf", 1, &["Blast(3)", "Hazardous"], &[1, 1, 1], 4, None);
    cast_at(&statics_b, &mut st_b, EPOCH_199_MARK_GRANTS, vec![vec![4], vec![1], vec![6, 6, 6]]);
    assert_eq!(st_b.wounds[0], vec![3], "199: Blast(3) + Hazardous deals 3 self-wounds");

    let (mut st_b_old, statics_b_old) = spell_board("gf", 1, &["Blast(3)", "Hazardous"], &[1, 1, 1], 4, None);
    cast_at(&statics_b_old, &mut st_b_old, EPOCH_199_MARK_GRANTS - 1, vec![vec![4], vec![1], vec![6, 6, 6]]);
    assert_eq!(st_b_old.wounds[0], vec![5], "198: Blast(3) + Hazardous stays 1 self-wound");
}
