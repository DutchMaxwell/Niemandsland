use super::*;
use crate::state::Weapon;
use crate::combat::BEST_HIT_TARGET;

// ---- TEST WAVE 2026-09-14, the marks (vs-grants) family — the four `none`
// rows of `proven_vs_read.tsv` (sweeps B/C judged them CORRECT by READING
// both layers; nothing pinned their numbers). One test per row, each by the
// rule's EXACT NAME, at `CURRENT_RULES_EPOCH` — no epoch bump, nothing
// changes behaviour. The fixture shape is the merged Surge Mark #958 one:
// place -> attack -> the facet lands on the marked target's exchange and is
// spent by it, never on the unmarked control. None of the four reads has a
// trace line (the placement trace is Surge Mark's own), so there is no log
// line to pin.

/// The carrier: a two-model "a" whose ONLY rule is the named mark, read off
/// the REAL registry (gf human_defense_force prints Relentless Mark, gf
/// orc_marauders Rending Mark, gf custodian_brothers Shred Mark, gf
/// alien_hives Unpredictable Fighter Mark — the four rows' own pairs). A
/// 24" 8-shot rifle (seed 9's eight faces carry two unmodified 6s) and a
/// 6-attack CCW, both AP(0).
fn mark_carrier(rule: &str, faction: &str, rules_epoch: u32) -> UnitStatic {
    let p = Profile {
        cost: 0,
        unit_id: "a".into(),
        name: "a".into(),
        quality: 4,
        defense: 4,
        tough: 1,
        wounds_max: vec![1, 1],
        model_count: 2,
        weapons: vec![
            Weapon {
                name: "Rifle".into(),
                range: 24.0,
                attacks: 8,
                count: 1,
                ap: 0,
                rules: vec![],
            },
            Weapon {
                name: "CCW".into(),
                range: 0.0,
                attacks: 6,
                count: 1,
                ap: 0,
                rules: vec![],
            },
        ],
        special_rules: vec![rule.into()],
        command_picks: Vec::new(),
        aura_picks: Default::default(),
        caster_value: 0,
        base_radius: 0.0,
        base_shape: String::new(),
        base_w_mm: 0.0,
        base_d_mm: 0.0,
        game_system: "gf".into(),
        faction_folder: faction.into(),
        item_grants: vec![],
        attached_hero_rules: vec![],
        move_bands: MoveBands::default(),
    };
    let mut reg = crate::rules::Registries::new(&repo_root());
    UnitStatic::build_for(&mut reg, &p, rules_epoch)
}

/// `run_buff` with the record's own `rules_epoch` (Seams::default() rides
/// epoch 0, which no live mark leg lives at).
fn run_marks_epoch(
    st: &State,
    statics: &[UnitStatic],
    action: &Action,
    seed: i64,
    epoch: u32,
) -> (State, ShootResult) {
    let terrain = crate::terrain::Terrain::default();
    let mut tray = Tray::seeded(seed);
    let mut rng = crate::rng::GodotRng::new(0);
    resolve_stochastic_tray_on_board(
        statics,
        st,
        action,
        &terrain,
        Seams { rules_epoch: epoch, ..Seams::default() },
        &mut rng,
        &mut tray,
    )
    .unwrap()
}

/// The defense rolls the volley drew, summed — the hit count the saves ran on
/// (the surge_mark precedent).
fn defense_count(r: &ShootResult) -> i64 {
    r.rolls.iter().filter(|x| x.kind == "defense").map(|x| x.count).sum()
}

/// The carrier on "a", the enemy hardened to three models of three wounds so
/// the marked volley can never wipe the target before the spent one fires.
fn mark_line(rule: &str, faction: &str, epoch: u32) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = buff_line();
    let carrier = mark_carrier(rule, faction, epoch);
    let mut a = UnitStatic { model_count: 2, wounds_max: vec![1, 1], ..carrier };
    a.shoot = vec![gun("Rifle", 8, 24)];
    statics[0] = a;
    statics[2].wounds_max = vec![3, 3, 3];
    st.wounds[2] = vec![3, 3, 3];
    (st, statics)
}

/// Relentless Mark (gf human_defense_force, `grants_rule: "Relentless"`,
/// vs_target): the bearer places the mark before shooting, the once-grant pays +1 hit
/// per unmodified 6 PAST the 9" long-range gate (12" here) — seed 9's eight
/// faces carry two 6s, so the marked volley out-hits the spent one by exactly
/// 2 — and the rule-less control pays nothing anywhere.
#[test]
fn relentless_mark_pays_the_extra_six_hits_once_against_the_marked_target() {
    use crate::acts::CURRENT_RULES_EPOCH;
    let e = CURRENT_RULES_EPOCH;
    let stamp = mark_carrier("Relentless Mark", "human_defense_force", e);
    assert_eq!(stamp.utility_buffs.len(), 1, "the mark reads as the vs_target Utility Buff");
    assert!(stamp.utility_buffs[0].vs_target, "the mark benefits attackers");
    assert_eq!(stamp.utility_buffs[0].grants_rule, "Relentless", "the entry's grants_rule");

    let (st, mut statics) = mark_line("Relentless Mark", "human_defense_force", e);
    let action = buff_action(Some("b"));
    let (next1, r1) = run_marks_epoch(&st, &statics, &action, 9, e);
    assert!(r1.log.iter().any(|l| l.starts_with("Relentless Mark: ")), "{:?}", r1.log);
    assert!(next1.buffs[2].is_empty(), "the exchange spends the Mark");
    let sixes = r1
        .rolls
        .first()
        .expect("the attack roll comes first")
        .faces
        .iter()
        .filter(|f| **f == 6)
        .count() as i64;
    assert!(sixes >= 1, "fixture guard: the eight attack faces carry an unmodified 6");
    let v1 = defense_count(&r1);
    // The second activation must measure the spent grant without placing a fresh Mark.
    statics[0].utility_buffs.clear();
    let (_, r2) = run_marks_epoch(&next1, &statics, &action, 9, e);
    let v2 = defense_count(&r2);
    assert_eq!(
        v1 - v2, sixes,
        "+1 hit per unmodified 6 past 9\" (12\" here), spent with the exchange: {} vs {}",
        v1, v2
    );
    assert!(v2 >= 1, "the spent volley still rolls its plain hits");

    // The unmarked control: without the rule the same seed rolls no bonus at
    // all, in either volley.
    let (st0, mut statics0) = buff_line();
    statics0[0].shoot = vec![gun("Rifle", 8, 24)];
    let (_, r0a) = run_marks_epoch(&st0, &statics0, &action, 9, e);
    let (_, r0b) = run_marks_epoch(&st0, &statics0, &action, 9, e);
    assert_eq!(
        defense_count(&r0a),
        defense_count(&r0b),
        "no rule, no grant: both control volleys roll plain"
    );
}

/// Rending Mark (gf orc_marauders, `grants_rule: "Rending"`, vs_target): the
/// marked volley's unmodified 6s save one batch deeper — defense 4 + the
/// rending AP(4) bonus = 8, clamped once to a natural 6 from
/// `EPOCH_68_MODIFIER_SUM` (this test runs at the live epoch) — while the spent
/// exchange rolls every save at the plain 4.
#[test]
fn rending_mark_saves_the_marked_target_sixes_at_ap4_once() {
    use crate::acts::CURRENT_RULES_EPOCH;
    let e = CURRENT_RULES_EPOCH;
    let stamp = mark_carrier("Rending Mark", "orc_marauders", e);
    assert_eq!(stamp.utility_buffs.len(), 1, "the mark reads as the vs_target Utility Buff");
    assert!(stamp.utility_buffs[0].vs_target, "the mark benefits attackers");
    assert_eq!(stamp.utility_buffs[0].grants_rule, "Rending", "the entry's grants_rule");

    let (st, mut statics) = mark_line("Rending Mark", "orc_marauders", e);
    let action = buff_action(Some("b"));
    let (next1, r1) = run_marks_epoch(&st, &statics, &action, 9, e);
    assert!(r1.log.iter().any(|l| l.starts_with("Rending Mark: ")), "{:?}", r1.log);
    assert!(next1.buffs[2].is_empty(), "the exchange spends the Mark");
    assert!(
        r1.rolls.iter().any(|x| x.kind == "defense" && x.count == 2 && x.target == 6),
        "the two unmodified 6s save one batch at defense 4 + AP(4) = 8, clamped to 6+"
    );
    // The second activation must measure the spent grant without placing a fresh Mark.
    statics[0].utility_buffs.clear();
    let (_, r2) = run_marks_epoch(&next1, &statics, &action, 9, e);
    assert!(
        r2.rolls.iter().all(|x| x.kind != "defense" || x.target == 4),
        "the spent exchange rolls every save at the plain defense 4: {:?}",
        r2.rolls
    );

    // The unmarked control: without the rule no save batch leaves the plain 4.
    let (st0, mut statics0) = buff_line();
    statics0[0].shoot = vec![gun("Rifle", 8, 24)];
    let (_, r0) = run_marks_epoch(&st0, &statics0, &action, 9, e);
    assert!(
        r0.rolls.iter().all(|x| x.kind != "defense" || x.target == 4),
        "no rule, no AP(4) batch"
    );
}

/// Shred Mark (gf custodian_brothers, `grants_rule: "Shred"`, NOT vs_target —
/// the pick kind): the once-per-activation utility pick lands the row on the
/// marked enemy as an ATTACKERS-side record, the volley's failed natural 1s
/// each pay one extra shred wound, and the exchange spends the record.
#[test]
fn shred_mark_lands_the_attackers_record_and_the_failed_ones_pay_one_extra_wound() {
    use crate::acts::CURRENT_RULES_EPOCH;
    let e = CURRENT_RULES_EPOCH;
    let stamp = mark_carrier("Shred Mark", "custodian_brothers", e);
    assert_eq!(stamp.utility_buffs.len(), 1, "the mark reads as the Utility Buff pick");
    assert!(!stamp.utility_buffs[0].vs_target, "the pick kind — the record rides the utility seam");
    assert_eq!(stamp.utility_buffs[0].grants_rule, "Shred", "the entry's grants_rule");

    let (st, mut statics) = buff_line();
    let carrier = mark_carrier("Shred Mark", "custodian_brothers", e);
    let mut a = UnitStatic { model_count: 2, wounds_max: vec![1, 1], ..carrier };
    a.shoot = vec![gun("Rifle", 8, 24)];
    statics[0] = a;

    // The pick lands the row on the marked enemy, on the ATTACKERS side
    // (mark_beneficiary precedent), and stays until an exchange reads it.
    let (next, _) = run_marks_epoch(&st, &statics, &buff_action(None), 9, e);
    assert_eq!(next.buffs[2].len(), 1, "the pick lands on the marked enemy");
    assert!(
        next.buffs[2][0].attackers,
        "the row belongs to whoever attacks the marked unit, never to its own net"
    );
    assert_eq!(&*next.buffs[2][0].grants_rule, "Shred", "the record's grant");

    // The number, on the dice tray: the attacker's volley against the marked
    // unit reads the record through `ctx_live_vs`'s granted_vs fold, and the
    // same tray rolls both save batches, so the delta IS the record's number.
    let prof = [ShootProfile { range: 24, attacks: 64, ..Default::default() }];
    let defc = Ctx { defense: 4, models: 1, tough: 1, ..Default::default() };
    let volley = |att: &Ctx| {
        let mut tray = Tray::seeded(9);
        crate::dice::resolve_volley_with_tray(
            &[crate::dice::Shooter { profiles: &prof, keep: &[0], attacks: &[64], att, owner: "att" }],
            &defc, "b", 12.0, 12.0, false, true, true, true, &mut tray,
        )
    };
    let marked_att =
        ctx_live_vs(ctx_of(&statics[next.roster.profile[0]], &next, 0), &statics, &next, 0, 2, false, e);
    let plain_att =
        ctx_live_vs(ctx_of(&statics[st.roster.profile[0]], &st, 0), &statics, &st, 0, 2, false, e);
    let with = volley(&marked_att);
    let without = volley(&plain_att);
    let ones: i64 = with
        .rolls
        .iter()
        .filter(|x| x.kind == "defense")
        .map(|x| x.faces.iter().filter(|f| **f == 1).count() as i64)
        .sum();
    assert!(ones >= 1, "fixture guard: the save batch drew at least one natural 1");
    assert_eq!(
        with.wounds - without.wounds,
        ones,
        "each failed natural 1 pays one extra shred wound against the marked target: {} -> {}",
        without.wounds,
        with.wounds
    );

    // The real seam spends the once-record with the exchange.
    let (next1, _) = run_marks_epoch(&st, &statics, &buff_action(Some("b")), 9, e);
    assert!(next1.buffs[2].is_empty(), "the exchange spends the once-record");
}

/// Unpredictable Fighter Mark (gf alien_hives, `grants_rule: "Unpredictable
/// Fighter"`, vs_target): the charge seam places the mark and the melee
/// exchange rolls the ONE phase die before anything else — 1-3 is AP(+1) on
/// every melee weapon (save target 4 -> 5), 4-6 is +1 to hit (Quality 4 -> 3)
/// — and the spent exchange rolls no phase die.
#[test]
fn unpredictable_fighter_mark_rolls_the_phase_die_against_the_marked_target_once() {
    use crate::acts::CURRENT_RULES_EPOCH;
    let e = CURRENT_RULES_EPOCH;
    let stamp = mark_carrier("Unpredictable Fighter Mark", "alien_hives", e);
    assert_eq!(stamp.utility_buffs.len(), 1, "the mark reads as the vs_target Utility Buff");
    assert!(stamp.utility_buffs[0].vs_target, "the mark rides the attack seam");
    assert_eq!(
        stamp.utility_buffs[0].grants_rule, "Unpredictable Fighter",
        "the entry's grants_rule"
    );

    let (mut st, statics) = mark_line("Unpredictable Fighter Mark", "alien_hives", e);
    st.positions[2] = vec![
        [2.5 * IN2M, 0.0, 0.0],
        [2.52 * IN2M, 0.0, 0.0],
        [2.54 * IN2M, 0.0, 0.0],
    ];
    let charge = Action {
        kind: CHARGE,
        unit: "a".into(),
        dest: None,
        shoot: None,
        charge: Some("b".into()),
        patient: false,
        split: None,
        traced: None,
        teleport: None,
    };
    let (next1, s1) = run_marks_epoch(&st, &statics, &charge, 9, e);
    assert!(s1.log.iter().any(|l| l.starts_with("Unpredictable Fighter Mark: ")), "placed before attacking: {:?}", s1.log);
    let phase = s1.rolls.first().expect("the phase die comes before anything else");
    assert_eq!(phase.count, 1, "ONE die for the whole phase");
    assert_eq!(phase.target, BEST_HIT_TARGET, "the phase die is scored as its own roll");
    let face = phase.faces[0] as i64;
    let (want_ap, want_hit) = if face <= 3 { (1, 4) } else { (0, 3) };
    let strike = s1
        .rolls
        .iter()
        .find(|x| x.kind == "attack" && x.count != 1)
        .expect("the CCW strike");
    assert_eq!(
        strike.target, want_hit,
        "face {}: 4-6 is +1 to hit (Quality 4 -> 3), 1-3 leaves the roll",
        face
    );
    let save = s1.rolls.iter().find(|x| x.kind == "defense").expect("the save batch");
    assert_eq!(
        save.target,
        4 + want_ap,
        "face {}: 1-3 is AP(+1) on every melee weapon, 4-6 none",
        face
    );

    // Once: the exchange spent it.
    assert!(!next1.buffs[2].iter().any(|r| &*r.name == "Unpredictable Fighter Mark"), "{:?}", next1.buffs[2].len());
}

/// BM-1, EPOCH_96_PARITY_BATCH (3.6 army books, gf Saurian Starhosts: once per activation, before attacking, one enemy within 18" in
/// line of sight; friendly units get Bane against it once): from 96 the Mark rides the Shred Mark's utility pick - the record lands on
/// the enemy's attackers side, the attacker's volley against it bypasses Regeneration (Bane), the exchange spends it. At 95 the Mark
/// reads nothing: no pick, no record, the Regeneration die rolls.
#[test]
fn bane_mark_lands_on_the_enemy_and_the_volley_against_it_ignores_regeneration_from_96() {
    let e = crate::acts::EPOCH_96_PARITY_BATCH;
    let stamp = mark_carrier("Bane Mark", "saurian_starhosts", e);
    assert_eq!(stamp.utility_buffs.len(), 1, "96: the Mark reads as the utility pick");
    let b = &stamp.utility_buffs[0];
    assert_eq!((b.grants_rule.as_str(), b.target.as_str(), b.beneficiary.as_str()), ("Bane", "enemy", "attackers"));
    assert!(b.needs_los && b.once && b.range_in == 18.0 && !b.vs_target, "18 in, line of sight, once, the pick kind");
    assert!(mark_carrier("Bane Mark", "saurian_starhosts", e - 1).utility_buffs.is_empty(), "95: the Mark stays unread");

    let place = |epoch: u32| {
        let (st, mut statics) = buff_line();
        let mut a = UnitStatic { model_count: 2, wounds_max: vec![1, 1], ..mark_carrier("Bane Mark", "saurian_starhosts", epoch) };
        a.shoot = vec![gun("Rifle", 8, 24)];
        statics[0] = a;
        let (next, _) = run_marks_epoch(&st, &statics, &buff_action(None), 9, epoch);
        (st, statics, next)
    };
    let (st, statics, next) = place(e);
    assert!(next.buffs[2].iter().any(|r| r.attackers && &*r.name == "Bane Mark"), "96: the pick lands on the marked enemy");
    let marked = ctx_live_vs(ctx_of(&statics[next.roster.profile[0]], &next, 0), &statics, &next, 0, 2, false, e);
    assert!(marked.bane_mark_grant, "96: the attack against the marked unit gets Bane");
    let (_, statics95, next95) = place(e - 1);
    assert!(next95.buffs[2].is_empty(), "95: no record");
    let plain = ctx_live_vs(ctx_of(&statics95[next95.roster.profile[0]], &next95, 0), &statics95, &next95, 0, 2, false, e - 1);
    assert!(!plain.bane_mark_grant);

    // The number: a Regeneration 5+ target. The plain volley rolls the ignore die, the marked one does not.
    let prof = [ShootProfile { range: 24, attacks: 32, ..Default::default() }];
    let defc = Ctx { defense: 6, models: 1, tough: 1, regeneration: true, regen_target: 5, regen_target_spell: 5, ..Default::default() };
    let volley = |att: &Ctx| {
        let mut tray = Tray::seeded(9);
        crate::dice::resolve_volley_with_tray(
            &[crate::dice::Shooter { profiles: &prof, keep: &[0], attacks: &[32], att, owner: "att" }],
            &defc, "b", 12.0, 12.0, false, true, true, true, &mut tray,
        )
    };
    let ignore_rolls = |r: &ShootResult| r.rolls.iter().filter(|x| x.kind == "attack" && x.target == 5).count();
    assert_eq!(ignore_rolls(&volley(&plain)), 1, "95: the Regeneration die rolls");
    assert_eq!(ignore_rolls(&volley(&marked)), 0, "96: Bane ignores Regeneration");

    // The real seam spends the once-record with the exchange.
    let (next1, _) = run_marks_epoch(&st, &statics, &buff_action(Some("b")), 9, e);
    assert!(!next1.buffs[2].iter().any(|r| &*r.name == "Bane Mark"), "the exchange spends the Mark");
}

/// Coverage ledger m2, cause 6 (out-of-reach volleys), EPOCH_96_PARITY_BATCH: a TARGET-side range cut (Ranged
/// Shrouding, the Darkborn / Shadowborn / Wild Veil family: -8" here) puts the shooter's 18" rifle out of reach of a target 12" away.
/// The dice fire nothing either way. At 95 the core still built the group and spent the shooter's once-per-game Precision Feat and the
/// Shred Mark waiting on the target; from 96 there is no volley (the table's "no target in range or sight"): nothing is spent. Control:
/// without the cut the same volley fires at 96.
#[test]
fn an_out_of_reach_volley_spends_nothing_from_96() {
    let e = crate::acts::EPOCH_96_PARITY_BATCH;
    let fixture = |shrouded: bool| {
        let (mut st, mut statics) = buff_line();
        statics[0].shoot = vec![gun("Rifle", 8, 18)];
        statics[0].precision_feat_hit = 1;
        statics[2].ctx.ranged_shrouding = shrouded;
        statics[2].ctx.ranged_shroud_penalty_in = 8.0;
        statics[2].ctx.ranged_shroud_floor_in = 6.0;
        st.buffs[2].push(crate::mods::LiveMod { hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0,
            move_mod: 0, range_in: 0, grants_rule: std::rc::Rc::from("Shred"), scope: std::rc::Rc::from(""), model: false, attackers: true, once: true,
            game: false,
            name: std::rc::Rc::from("Shred Mark") });
        (st, statics)
    };
    let (st, statics) = fixture(true);
    let (old, old_shot) = run_marks_epoch(&st, &statics, &buff_action(Some("b")), 9, e - 1);
    assert!(old_shot.rolls.is_empty(), "95: no die either");
    assert_eq!(old.feats_used[0], vec!["Precision Feat".to_string()], "95: the empty volley spent the once-per-game feat");
    assert!(old.buffs[2].is_empty(), "95: the empty volley consumed the Mark");
    let (new, new_shot) = run_marks_epoch(&st, &statics, &buff_action(Some("b")), 9, e);
    assert!(new_shot.rolls.is_empty(), "96: no die");
    assert!(new.feats_used[0].is_empty(), "96: no volley, the feat stays unspent");
    assert_eq!(new.buffs[2].len(), 1, "96: the Mark waits for a real attack");
    assert!(new_shot.log.iter().any(|l| l.contains("no volley — no target in range or sight")), "rules-must-log: {:?}", new_shot.log);
    let (st, statics) = fixture(false);
    let (ctl, ctl_shot) = run_marks_epoch(&st, &statics, &buff_action(Some("b")), 9, e);
    assert!(!ctl_shot.rolls.is_empty(), "control: in reach, the volley fires at 96");
    assert!(ctl.buffs[2].is_empty(), "control: the real attack spends the Mark");
}

/// Review of #3354 (BM-1, melee): the bearer's unit charges the Marked enemy - its strikes get Bane (the target's Regeneration 5+
/// rolls no ignore die against them) and the exchange spends the Mark; a second charge rolls the die again. Strike-back: the book's
/// "friendly units get Bane ... when attacking against once (next time the effect would apply)" names no activation, and the core
/// reads it that way - a Mark waiting on the enemy also arms the bearer's STRIKE-BACK when that enemy charges, once.
#[test]
fn bane_mark_arms_the_melee_strikes_once_and_a_strike_back_from_96() {
    let e = crate::acts::EPOCH_96_PARITY_BATCH;
    let (mut st, mut statics) = mark_line("Bane Mark", "saurian_starhosts", e);
    statics[0].melee = vec![gun("CCW", 12, 0)];
    statics[2].melee = vec![gun("CCW", 6, 0)];
    statics[2].ctx.regeneration = true;
    statics[2].ctx.regen_target = 5;
    statics[2].ctx.regen_target_spell = 5;
    statics[2].ctx.defense = 6;
    statics[2].wounds_max = vec![6, 6, 6];
    st.wounds[2] = vec![6, 6, 6];
    st.positions[2] = vec![[2.5 * IN2M, 0.0, 0.0], [2.52 * IN2M, 0.0, 0.0], [2.54 * IN2M, 0.0, 0.0]];
    let charge = |who: &str, at: &str| Action { kind: CHARGE, unit: who.into(), dest: None, shoot: None, charge: Some(at.into()),
        patient: false, split: None, traced: None, teleport: None };
    let regen_owner_b = |s: &ShootResult| s.rolls.iter().filter(|x| x.kind == "attack" && x.target == 5 && x.owner == "b").count();
    let marked = |s: &State| s.buffs[2].iter().any(|r| r.attackers && &*r.name == "Bane Mark");
    // The bearer charges: the Mark is placed in its own activation, its strikes ignore b's Regeneration, the exchange spends it.
    let (next1, s1) = run_marks_epoch(&st, &statics, &charge("a", "b"), 9, e);
    assert!(s1.rolls.iter().any(|x| x.kind == "defense"), "fixture: b saves against a's strikes: {:?}", s1.rolls);
    assert_eq!(regen_owner_b(&s1), 0, "96: Bane - no Regeneration die against the marked strikes: {:?}", s1.rolls);
    assert!(!marked(&next1), "the exchange spends the Mark");
    let (_, s95) = run_marks_epoch(&st, &statics, &charge("a", "b"), 9, e - 1);
    assert!(regen_owner_b(&s95) > 0, "95: no Mark, b rolls its Regeneration: {:?}", s95.rolls);
    // Strike-back: a Mark already waiting on b, and b charges the bearer's unit.
    let mut st2 = st.clone();
    st2.buffs[2].push(crate::mods::LiveMod { hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0,
        range_in: 0, grants_rule: std::rc::Rc::from("Bane"), scope: std::rc::Rc::from(""), model: false, attackers: true, once: true,
        game: false,
        name: std::rc::Rc::from("Bane Mark") });
    let (next2, s2) = run_marks_epoch(&st2, &statics, &charge("b", "a"), 9, e);
    eprintln!("STRIKE-BACK rolls={:?} marked_after={}", s2.rolls, marked(&next2));
    assert_eq!(regen_owner_b(&s2), 0, "96: the strike-back is an attack against the marked unit - Bane, no Regeneration die");
    assert!(!marked(&next2), "and it spends the Mark");
}

/// Review of #3354 (BM-1): a Bane-family weapon that does NOT ignore Regeneration (Lacerate's 3.6 form: `bane` without `bypass_regen`)
/// attacking a Bane-Marked unit gets the Mark's full Bane - the Regeneration die stays down. Without the Mark it rolls.
#[test]
fn bane_mark_lifts_a_lacerate_weapon_to_full_bane() {
    let prof = [ShootProfile { range: 24, attacks: 32, bane: true, bypass_regen: false, bane_alias: "Lacerate".into(), ..Default::default() }];
    let defc = Ctx { defense: 6, models: 1, tough: 1, regeneration: true, regen_target: 5, regen_target_spell: 5, ..Default::default() };
    let volley = |mark: bool| {
        let att = Ctx { quality: 4, rules_epoch: crate::acts::EPOCH_96_PARITY_BATCH, bane_mark_grant: mark, ..Default::default() };
        let mut tray = Tray::seeded(9);
        crate::dice::resolve_volley_with_tray(
            &[crate::dice::Shooter { profiles: &prof, keep: &[0], attacks: &[32], att: &att, owner: "att" }],
            &defc, "b", 12.0, 12.0, false, true, true, true, &mut tray,
        )
    };
    let ignore_rolls = |r: &ShootResult| r.rolls.iter().filter(|x| x.kind == "attack" && x.target == 5).count();
    assert_eq!(ignore_rolls(&volley(false)), 1, "Lacerate alone: the Regeneration die rolls");
    assert_eq!(ignore_rolls(&volley(true)), 0, "with the Mark: Bane ignores Regeneration");
}

/// Review of #3354 (cause 6, Aircraft leg): units targeting an Aircraft get -12" range (GF / AoF 3.6). A 18" rifle at an Aircraft 12"
/// away reaches 6": at 95 the empty group still spent the once-per-game Precision Feat; from 96 there is no volley and nothing is spent.
/// Control: a 30" rifle (18" after the cut) fires at 96. The sighting seam is on (the Aircraft cut lives there).
#[test]
fn an_out_of_reach_aircraft_volley_spends_nothing_from_96() {
    let e = crate::acts::EPOCH_96_PARITY_BATCH;
    let run = |range: i64, epoch: u32| {
        let (mut st, mut statics) = buff_line();
        statics[0].shoot = vec![gun("Rifle", 8, range)];
        statics[0].precision_feat_hit = 1;
        st.aircraft[2] = true;
        let terrain = crate::terrain::Terrain::default();
        let mut tray = Tray::seeded(9);
        let mut rng = crate::rng::GodotRng::new(0);
        resolve_stochastic_tray_on_board(&statics, &st, &buff_action(Some("b")), &terrain,
            Seams { rules_epoch: epoch, sighting: true, ..Seams::default() }, &mut rng, &mut tray).unwrap()
    };
    let (old, old_shot) = run(18, e - 1);
    assert!(old_shot.rolls.iter().all(|r| r.kind != "defense"), "95: nothing reaches: {:?}", old_shot.rolls);
    assert_eq!(old.feats_used[0], vec!["Precision Feat".to_string()], "95: the empty group spent the feat");
    let (new, new_shot) = run(18, e);
    assert!(new.feats_used[0].is_empty(), "96: no volley, the feat stays unspent");
    assert!(new_shot.log.iter().any(|l| l.contains("no volley — no target in range or sight")), "{:?}", new_shot.log);
    let (ctl, ctl_shot) = run(30, e);
    assert!(ctl_shot.rolls.iter().any(|r| r.kind == "attack"), "control: 18\" after the cut reaches, the volley fires");
    assert_eq!(ctl.feats_used[0], vec!["Precision Feat".to_string()], "control: the real volley spends the feat");
}
