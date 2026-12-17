use super::*;
// The interference port (epoch 51) split the chance fold into
// cast_success_chance_vs and left this family's call sites on the 2-arg
// delegate — resolve it HERE instead of through the glob chain, whose sim.rs
// import this port dropped.
use crate::spell::cast_success_chance;

    // --- Spell Conduit PR 2 (design #824 §4, core: candidate + replay) ---
    //
    // "Spell Conduit": "Friendly casters within X" may cast as if standing at
    // this unit's position (the spell's range and line of sight are measured
    // THERE, with the rule's casting bonus), as long as this unit isn't
    // Shaken." Table: the engine's spell_candidates origin walk
    // and PR 1's mirror-SIM twin + record
    // (now `sim::cast_origins`, the cast act's `origin` key, #826).
    // Core seam: the cast candidate's origin (sim.rs pick_cast/
    // best_spell_target) and the +1 that rides it, behind the frozen
    // EPOCH_8_PLANNER_MENU. The epoch literals here are 8/7, never
    // CURRENT_RULES_EPOCH.

    use crate::acts::{EPOCH_7_TABLE_RULES, EPOCH_8_PLANNER_MENU};
    use crate::rules::{Spell, SpellModifier};

    #[test]
    fn table_spell_targets_follow_roster_order_and_sample_only_required_sight() {
        use crate::combat::ContactBase;
        use crate::sim::{TableCast, SpellUnit, table_spell_targets};
        let radius = (0.375 - 12.0 * crate::IN2M) / 2.0;
        let unit = |side, x| SpellUnit { side, alive: true,
            bases: vec![ContactBase { at: [x, 0.0, 0.0], foot: crate::geom::Footprint::Round(radius) }],
            ..Default::default() };
        let mut rows = vec![unit(2, 0.75), unit(1, 0.0), unit(1, 0.375), unit(2, -0.375),
            unit(2, 0.751), unit(1, -0.375), unit(2, 0.2), unit(2, 0.1), unit(2, 0.0)];
        let edge = crate::combat::contact_gap_in(&rows[1].bases, &rows[2].bases, Some(3.0)).0;
        rows[2].conduit_in = Some(edge);
        rows[5].conduit_in = Some(12.0);
        rows[5].reserve = true;
        rows[6].attached = true;
        rows[7].reserve = true;
        rows[8].alive = false;
        let mut cast = TableCast { caster: 1, own: 1, other: 2, friendly: false, range_in: edge, needs_los: false, epoch: 72 };
        let mut seen = Vec::new();
        assert_eq!(table_spell_targets(&rows, &cast, |o, t| { seen.push((o, t)); o == 2 }), [0]);
        assert_eq!(seen, [(2, 0), (1, 3)]);
        cast.epoch = 73;
        assert_eq!(table_spell_targets(&rows, &cast, |_, _| panic!("sight waived")), [0, 3]);
        cast.needs_los = true;
        assert!(table_spell_targets(&rows, &cast, |_, _| false).is_empty());
        rows[2].conduit_in = Some(11.999);
        assert_eq!(table_spell_targets(&rows, &cast, |_, _| true), [3]);
        rows[2].conduit_in = Some(edge);
        cast.friendly = true;
        cast.range_in = 0.0;
        assert_eq!(table_spell_targets(&rows, &cast, |_, _| panic!("self")), [1, 2]);
    }

    /// One 12" damage bolt, threshold 2 — the PR 1 fixture's damage spell.
    fn bolt() -> Spell {
        Spell {
            needs_los: false,
            name: "bolt".into(),
            status: "modeled".into(),
            threshold: 2,
            range_in: 12.0,
            target_count: 1,
            effect_kind: "damage".into(),
            effect_hits: 3,
            weapon_rules: vec![],
            beneficiary: String::new(),
            modifier: SpellModifier::default(),
            grants_rule: String::new(),
            ..Default::default()
        }
    }

    /// The REAL registry product (`build_for`): a single-model gf
    /// "alien_hives" unit whose only rule is "Spell Conduit" (the committed
    /// gf map fields it with range_in 12, casting_mod 1, requires_not_shaken
    /// true — the same entry PR 1's fixture resolves). Built through the
    /// registry so the RED run (no stamp yet) answers a PLAIN unit and every
    /// conduit test fails for the right reason.
    fn conduit_bearer(name: &str, epoch: u32) -> UnitStatic {
        let p = Profile {
            cost: 0,
            unit_id: "c".into(),
            name: name.into(),
            quality: 4,
            defense: 4,
            tough: 1,
            wounds_max: vec![1],
            model_count: 1,
            weapons: vec![],
            special_rules: vec!["Spell Conduit".into()],
            command_picks: Vec::new(),
            aura_picks: Default::default(),
            caster_value: 0,
            base_radius: 0.0,
            base_shape: String::new(),
            base_w_mm: 0.0,
            base_d_mm: 0.0,
            game_system: "gf".into(),
            faction_folder: "alien_hives".into(),
            item_grants: vec![],
            attached_hero_rules: vec![],
            move_bands: MoveBands::default(),
        };
        let mut reg = crate::rules::Registries::new(&repo_root());
        UnitStatic::build_for(&mut reg, &p, epoch)
    }

    /// Caster `a` (2 tokens, the bolt) at 0", the ONLY enemy at `enemy_x`
    /// (a deep 1000-wound pool so the walk never kills it mid-flight), and
    /// two friendly slots: c1 at `c1.0"`, c2 at `c2.0"` — `(x, true)` a
    /// conduit bearer, `(x, false)` a plain unit, `None` dead. With the bolt
    /// at 12", a 20" enemy is reachable ONLY through a conduit at 12" or
    /// nearer to it; a 10" enemy is reachable from the caster itself.
    fn conduit_line(
        enemy_x: f64,
        c1: Option<(f64, bool)>,
        c2: Option<(f64, bool)>,
        epoch: u32,
    ) -> (State, Vec<UnitStatic>) {
        let mut st = four_unit_line();
        st.player = vec![0, 0, 1, 0];
        // `statics` is indexed by PROFILE slot (the caster's own fixture
        // precedent, `caster_and_battery`): four slots, one per unit.
        st.profiles = Rc::new(Profiles {
            list: (0..4).map(|_| st.profiles.list[0].clone()).collect(),
            index: Default::default(),
        });
        let r = &*st.roster;
        st.roster = Rc::new(Roster {
            keys: r.keys.clone(),
            index: r.keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect(),
            profile: vec![0, 1, 2, 3],
        });
        st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
        st.attached_to = Rc::new(vec![None, None, None, None]);
        st.positions[0] = vec![[0.0, 0.0, 0.0]];
        st.positions[1] = vec![[c1.map_or(40.0, |(x, _)| x) * IN2M, 0.0, 0.0]];
        st.positions[2] = vec![[enemy_x * IN2M, 0.0, 0.0]];
        st.positions[3] = vec![[c2.map_or(42.0, |(x, _)| x) * IN2M, 0.0, 0.0]];
        st.alive[1] = c1.is_some() as i64;
        st.alive[3] = c2.is_some() as i64;
        st.casts = vec![2, 0, 0, 0];
        st.wounds[2] = vec![1000];
        st.wound_frac[2] = 0.0;
        let mut caster = UnitStatic { name: "a".into(), ..Default::default() };
        caster.is_caster = true;
        caster.spells = vec![bolt()];
        caster.casts_per_round = 2;
        let stat = |o: Option<(f64, bool)>, name: &str| match o {
            Some((_, true)) => conduit_bearer(name, epoch),
            _ => UnitStatic { name: name.into(), ..Default::default() },
        };
        (st, vec![caster, stat(c1, "c1"), UnitStatic { name: "b".into(), ..Default::default() }, stat(c2, "c2")])
    }

    /// One cast sub-phase on a clone, at the given record epoch.
    fn run(st: &State, statics: &[UnitStatic], epoch: u32) -> State {
        let mut next = st.clone();
        let los = vec![true; st.units()];
        cast_phase(statics, &mut next, 0, &los, Seams { rules_epoch: epoch, ..Seams::default() }, None);
        next
    }

    /// Wounds landed on the deep-pool enemy (the cast EV, unscaled by the pool).
    fn damage(s: &State) -> f64 {
        (1000.0 - s.wounds[2][0] as f64) + s.wound_frac[2]
    }

    /// Rules-must-log: some cast_events line names `needle`.
    fn logged(s: &State, needle: &str) -> bool {
        s.cast_events.iter().any(|e| e["log"].as_str().is_some_and(|l| l.contains(needle)))
    }

    /// (a) A target reachable ONLY from the conduit is legal WITH a conduit
    /// (the cast pays, lands and names the conduit) and illegal WITHOUT one
    /// (today's reading: the caster's own 20" gap is twice the bolt's reach).
    #[test]
    fn a_target_only_the_conduit_reaches_is_legal_at_epoch_8_not_without() {
        let (st, statics) = conduit_line(20.0, Some((12.0, true)), None, 8);
        let next = run(&st, &statics, 8);
        assert_eq!(next.casts[0], 0, "RED: the only target is 20\" out — unreachable from the caster");
        assert!(damage(&next) > 0.0, "the cast lands through the conduit");
        assert!(logged(&next, "Spell Conduit") && logged(&next, "c1"),
            "rules-must-log: the line names the rule and the conduit origin: {:?}",
            next.cast_events);

        let (st, statics) = conduit_line(20.0, Some((12.0, false)), None, 8);
        let next = run(&st, &statics, 8);
        assert_eq!(next.casts[0], 2, "no conduit, no cast: the target stays illegal");
        assert_eq!(damage(&next), 0.0);
    }

    /// The cast-attempt event names the conduit origin the way the table does
    /// (`sim::cast_phase`): `origin.unit` = the roster key, `position`
    /// = the unit centre as [x,y,z] (castparity step 4, decision D2).
    #[test]
    fn the_attempt_event_records_the_conduit_origin() {
        let (st, statics) = conduit_line(20.0, Some((12.0, true)), None, 8);
        let next = run(&st, &statics, 8);
        let ev = next.cast_events.iter().find(|e| e.get("spell").is_some()).expect("one attempt event");
        assert_eq!(ev["origin"]["unit"], st.roster.keys[1].as_str());
        assert!((ev["origin"]["position"][0].as_f64().unwrap() - 12.0 * IN2M).abs() < 1e-6);
        assert_eq!(ev["target"], st.roster.keys[2].as_str());
    }

    /// (b) Two conduits: the FIRST REACHABLE origin in walk order is the
    /// cast's origin — never EV-shopping over origins (the official walk).
    #[test]
    fn two_conduits_pick_the_first_reachable_origin() {
        // c1 (12") reaches the 20" enemy, c2 (4") does not (16" out): the
        // walk's first REACHABLE entry is c1, though c2 sits nearer the caster.
        let (st, statics) = conduit_line(20.0, Some((12.0, true)), Some((4.0, true)), 8);
        let next = run(&st, &statics, 8);
        assert_eq!(next.casts[0], 0);
        assert!(logged(&next, "c1") && !logged(&next, "c2"),
            "the first reachable origin is the cast's origin: {:?}", next.cast_events);

        // Both reach (enemy at 14"): still c1 — the walk order, not the EV.
        let (st, statics) = conduit_line(14.0, Some((12.0, true)), Some((4.0, true)), 8);
        let next = run(&st, &statics, 8);
        assert_eq!(next.casts[0], 0);
        assert!(logged(&next, "c1") && !logged(&next, "c2"),
            "both reach — the walk's first entry wins: {:?}", next.cast_events);
    }

    /// (c) The PR 1 record's replay: a cast whose origin is the conduit's
    /// position lands on the recorded target at the recorded chance — the
    /// rule's +1 RIDES the origin (success_chance(3), not the flat 4+).
    #[test]
    fn the_recorded_origin_cast_replays_on_the_recorded_target_and_chance() {
        let (st, statics) = conduit_line(20.0, Some((12.0, true)), None, 8);
        let next = run(&st, &statics, 8);
        let ctx = ctx_of(&statics[2], &st, 2);
        let ev = spell_damage_ev_of(&bolt(), &ctx, crate::acts::CURRENT_RULES_EPOCH);
        // The expectation path walks all THREE D3 faces at weight 1/3 each,
        // so the landed EV is the chance times the spell's EV (the original
        // cast phase's own note, see `sim::cast_phase`) — with the rule's +1 riding the origin.
        let riden = cast_success_chance(1, 0) * ev;
        let flat = cast_success_chance(0, 0) * ev;
        assert!((damage(&next) - riden).abs() < 1e-9,
            "the landed EV is the +1-riden chance (the record's p_success): got {} want {}",
            damage(&next), riden);
        assert!((riden - flat).abs() > 1e-6, "the discriminator is live: riden {riden} vs flat {flat}");
        assert_eq!(next.wounds[0], st.wounds[0], "the caster itself takes nothing");
    }

    /// (d) An epoch-7 record replays byte-identical with a conduit present:
    /// the seam is gated on the RECORD's epoch and the stamp on its own —
    /// either below 8 and the walk never runs.
    #[test]
    fn an_epoch_7_record_replays_byte_identical_with_a_conduit_present() {
        let (st, statics) = conduit_line(20.0, Some((12.0, true)), None, 8);
        let next = run(&st, &statics, 7);
        assert_eq!(next.casts, st.casts, "below the gate the origin walk never runs");
        assert_eq!(damage(&next), 0.0);
        assert!(next.cast_events.is_empty());

        // The other half: statics stamped at 7 (no flag) replaying at 8.
        let (st, statics) = conduit_line(20.0, Some((12.0, true)), None, 7);
        let next = run(&st, &statics, 8);
        assert_eq!(next.casts, st.casts, "a record stamped below 8 keeps the flag inert");
        assert_eq!(damage(&next), 0.0);
    }

    /// (e) No conduit (a plain friendly at the same spot, or the bearer
    /// simply out of the caster's reach): the caster's own origin is
    /// unchanged — the flat chance, zero new bytes.
    #[test]
    fn no_conduit_leaves_the_caster_origin_bytes_unchanged() {
        // The caster reaches the 10" enemy itself: its own origin is first in
        // the walk, with or without an eligible conduit standing nearby.
        let (st_plain, s_plain) = conduit_line(10.0, Some((4.0, false)), None, 8);
        let (st_cond, s_cond) = conduit_line(10.0, Some((4.0, true)), None, 8);
        let next_plain = run(&st_plain, &s_plain, 8);
        let next_cond = run(&st_cond, &s_cond, 8);
        assert_eq!(next_plain.casts, next_cond.casts, "the caster's own origin wins the walk");
        assert_eq!(damage(&next_plain), damage(&next_cond), "byte-identical landed EV");
        assert!(!logged(&next_cond, "Spell Conduit"), "no conduit rode the cast, nothing logs");
        assert!(next_cond.cast_events[0].get("origin").is_none(), "the caster's own origin writes no origin key");

        let ctx = ctx_of(&s_cond[2], &st_cond, 2);
        let flat = cast_success_chance(0, 0) * spell_damage_ev_of(&bolt(), &ctx, crate::acts::CURRENT_RULES_EPOCH);
        assert!((damage(&next_cond) - flat).abs() < 1e-9, "the flat chance, not the +1");

        // And a bearer PAST the rule's own 12" reach is no origin at all.
        let (st_far, s_far) = conduit_line(20.0, Some((13.0, true)), None, 8);
        let next_far = run(&st_far, &s_far, 8);
        assert_eq!(next_far.casts[0], 2, "past the rule's own reach_in: no origin");
        assert_eq!(damage(&next_far), 0.0);
    }

    /// The Shaken gate binds the CONDUIT (the rule's own "isn't Shaken"
    /// line, PR 1's read in `sim::cast_origins`).
    #[test]
    fn a_shaken_conduit_is_never_an_origin() {
        let (mut st, statics) = conduit_line(20.0, Some((12.0, true)), None, 8);
        st.shaken[1] = true;
        let next = run(&st, &statics, 8);
        assert_eq!(next.casts[0], 2, "a Shaken bearer is no origin");
        assert_eq!(damage(&next), 0.0);
    }

    /// The #838 epoch-8 ruling (the #831 call: a MENU change is a NEW frozen
    /// gate): the whole Spell Conduit core read lives behind
    /// `EPOCH_8_PLANNER_MENU`, so every epoch-7 record replays with the menu
    /// it was recorded with. The menu builder yields NO cast-origin candidate
    /// at `rules_epoch: 7`; at 8 exactly the eligible conduits.
    #[test]
    fn cast_origin_candidates_live_behind_the_epoch_8_planner_menu() {
        // Flag stamped ON at 7, record at 7: the builder stays empty —
        // nothing of #838 is live at epoch 7.
        let (st7, statics7) = conduit_line(20.0, Some((12.0, true)), None, EPOCH_7_TABLE_RULES);
        let seams7 = Seams { rules_epoch: EPOCH_7_TABLE_RULES, ..Seams::default() };
        assert!(
            cast_origins(&statics7, &st7, 0, seams7).is_empty(),
            "RED: at rules_epoch 7 the menu builder must yield NO cast-origin candidate"
        );

        // Stamp and record at 8: exactly the eligible conduit, walk order.
        let (st8, statics8) = conduit_line(20.0, Some((12.0, true)), None, EPOCH_8_PLANNER_MENU);
        let seams8 = Seams { rules_epoch: EPOCH_8_PLANNER_MENU, ..Seams::default() };
        assert_eq!(
            cast_origins(&statics8, &st8, 0, seams8),
            vec![(1, 1)],
            "at rules_epoch 8 the eligible conduit is the only cast origin"
        );
    }

#[test]
fn table_conduit_takes_the_first_ready_source_at_the_exact_base_gap() {
    let edge = TableConduit {
        caster: false, alive: 1, reserve: false, gap_in: 12.0, range_in: 12.0,
        shaken: true, needs_steady: true, casting_mod: 1, same: false,
    };
    let ready = TableConduit { shaken: false, casting_mod: 2, ..edge };
    let rows = [
        TableConduit { caster: true, ..edge }, TableConduit { alive: 0, ..edge },
        TableConduit { reserve: true, ..edge }, TableConduit { gap_in: 12.000001, ..edge },
        edge, edge, ready, edge, ready,
    ];
    assert_eq!(table_conduit(&rows, 0), (Some((6, 2)), vec![4, 5]));
    assert_eq!(table_conduit(&rows[..6], 0), (None, vec![4, 5]));
    let optional = TableConduit { needs_steady: false, ..edge };
    assert_eq!(table_conduit(&[optional, ready], 0), (Some((0, 1)), vec![]));
}

/// Spec "Cast origin through a conduit": only a steady conduit reaches the enemy, and the conduit is R + 0.5 from the
/// caster by centre and R - 0.5 by base (GF/AoF Advanced Rulebook v3.6.0 p.5, 0.5" radius bases). From
/// `PENDING_EPOCH_CLOSEST_BASE_MEASURING` the caster casts through it; the epoch below keeps the centre and casts
/// nothing.
#[test]
fn a_conduit_within_its_reach_by_base_is_a_cast_origin_from_epoch_159() {
    use crate::acts::PENDING_EPOCH_CLOSEST_BASE_MEASURING as CLOSEST;
    let reach = conduit_bearer("c1", CLOSEST).spell_conduit_reach_in;
    assert!(reach > 0.0, "the registry gives Spell Conduit a reach");
    let board = |epoch: u32| {
        let at = reach + 0.5;
        let (mut st, statics) = conduit_line(at + 12.0, Some((at, true)), None, epoch);
        st.radii = Rc::new(vec![vec![0.5 * IN2M]; st.units()]);
        (st, statics)
    };
    let (st, statics) = board(CLOSEST);
    let next = run(&st, &statics, CLOSEST);
    assert!(damage(&next) > 0.0 && logged(&next, "c1"), "the conduit is the origin: {:?}", next.cast_events);
    let (st, statics) = board(CLOSEST - 1);
    let next = run(&st, &statics, CLOSEST - 1);
    assert_eq!((next.casts[0], damage(&next)), (2, 0.0), "older records keep the centre: no origin, no cast");
}

/// GF v3.6.1 High Elf Fleets, Spell Conduit: "Casters within 12\" that are from other friendly units ... Friendly casters
/// may only use this rule if this unit isn't Shaken"; a joined hero is part of its unit (GF Core Rules v3.6.1 p.2 Hero).
/// From `PENDING_EPOCH_SPELL_LENDER_UNITS` a bearer of the caster's own unit is no conduit for the casting bonus, the
/// target walk or the search's origins, and a Shaken steady bearer is no target origin. The epoch below used them.
#[test]
fn a_conduit_of_the_casters_own_unit_or_a_shaken_one_is_no_origin_from_epoch_165() {
    use crate::acts::PENDING_EPOCH_SPELL_LENDER_UNITS as LEND;
    use crate::combat::ContactBase;
    use crate::sim::{SpellUnit, TableCast, table_spell_targets};
    let joined = TableConduit {
        caster: false, alive: 1, reserve: false, gap_in: 0.0, range_in: 12.0,
        shaken: false, needs_steady: true, casting_mod: 1, same: true,
    };
    let other = TableConduit { same: false, casting_mod: 2, ..joined };
    assert_eq!(table_conduit(&[joined, other], LEND), (Some((1, 2)), vec![]));
    assert_eq!(table_conduit(&[joined, other], LEND - 1), (Some((0, 1)), vec![]));

    // caster, its joined conduit 12" away by edge, an enemy 12" past the conduit and 24" from the caster
    let radius = (0.375 - 12.0 * crate::IN2M) / 2.0;
    let unit = |side, x, of| SpellUnit { side, alive: true, unit: of,
        bases: vec![ContactBase { at: [x, 0.0, 0.0], foot: crate::geom::Footprint::Round(radius) }], ..Default::default() };
    let edge = crate::combat::contact_gap_in(&unit(1, 0.0, 1).bases, &unit(1, 0.375, 1).bases, Some(3.0)).0;
    let mut rows = vec![unit(1, 0.0, 1), SpellUnit { conduit_in: Some(edge), attached: true, ..unit(1, 0.375, 1) }, unit(2, 0.75, 3)];
    let mut cast = TableCast { caster: 0, own: 1, other: 2, friendly: false, range_in: edge, needs_los: false, epoch: LEND };
    let none = Vec::<usize>::new();
    assert_eq!(table_spell_targets(&rows, &cast, |_, _| true), none, "a joined conduit is no origin");
    cast.epoch = LEND - 1;
    assert_eq!(table_spell_targets(&rows, &cast, |_, _| true), [2]);
    (rows[1].unit, rows[1].attached, rows[1].shaken, rows[1].conduit_needs_steady) = (2, false, true, true);
    assert_eq!(table_spell_targets(&rows, &cast, |_, _| true), [2], "the epoch below casts through a Shaken conduit");
    cast.epoch = LEND;
    assert_eq!(table_spell_targets(&rows, &cast, |_, _| true), none, "a Shaken conduit is no origin");
    rows[1].shaken = false;
    assert_eq!(table_spell_targets(&rows, &cast, |_, _| true), [2], "a steady conduit of another unit is");

    // the search's origin walk: the conduit joined to the caster's unit
    let (mut st, statics) = conduit_line(20.0, Some((12.0, true)), None, LEND);
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    assert!(cast_origins(&statics, &st, 0, Seams { rules_epoch: LEND, ..Seams::default() }).is_empty());
    assert_eq!(cast_origins(&statics, &st, 0, Seams { rules_epoch: LEND - 1, ..Seams::default() }), [(1, 1)]);
}
