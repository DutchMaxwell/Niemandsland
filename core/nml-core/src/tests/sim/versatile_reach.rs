use super::*;

    // ------------------------------------------- BLOCK C: Versatile Reach ---

    /// GF v3.5.1 p.9 "Consolidation Moves": a melee that wipes the enemy
    /// (`vr_charge_line`'s "a" vs the melee-less "b", already in contact) lets
    /// the survivor move up to 3" toward the nearest objective, stamped 10"
    /// due z of "a" so the whole band is spent and the delta is exact. RED
    /// without the seam: `consolidate="off"` (the default) never moves it.
    #[test]
    fn consolidate_table_moves_the_winner_three_inches_toward_the_nearest_marker() {
        let (mut st, statics) = vr_charge_line(0.0);
        st.objectives = vec![crate::state::Objective { pos: [0.0, 0.0, 10.0 * IN2M], owner: 1 }];
        let terrain = small_board();
        let action = vr_charge();

        let off = resolve_on_board(&statics, &st, &action, &terrain, Seams::default()).unwrap();
        assert_eq!(off.alive[1], 0, "the melee must wipe the target for this test to prove anything");
        assert_eq!(
            off.positions[0][0], [0.0, 0.0, 0.0],
            "consolidate=\"off\" (default): the winner never moves"
        );

        let on = resolve_on_board(
            &statics, &st, &action, &terrain, Seams { consolidate: true, ..Seams::default() },
        )
        .unwrap();
        assert_eq!(on.alive[1], 0);
        let moved_in = on.positions[0][0][2] / IN2M;
        assert!(
            (moved_in - 3.0).abs() < 1e-6,
            "consolidate=\"table\": the winner spends the whole 3\" band toward the marker, got {:.4}\"",
            moved_in
        );
    }

    /// (a) THE WITNESS POLICY — a CHARGE whose base-edge gap sits in the
    /// unlock ring `(band, band + 2"]` lands in contact: the action itself is
    /// the evidence the table's own judge took the charge half. RED without
    /// the port (the plain 12" band falls 1.5" short of the boundary).
    #[test]
    fn a_vr_charge_in_the_unlock_ring_lands_in_contact() {
        let (st, mut statics) = vr_charge_line(13.5);
        statics[0].versatile_reach_charge_in = Some(2.0);
        let next = vr_resolve(&st, &statics, &vr_charge());
        assert!(
            vr_gap(&next) < 0.3,
            "in the ring, the +2\" must land contact: gap {:.3}\"",
            vr_gap(&next)
        );
    }

    /// (b) THE UPPER BOUND — a gap of `band + 2.5"` is outside the closed
    /// ring: the band stays byte-identical to a non-carrier's and the charge
    /// falls 2.5" short. RED the moment the upper bound is loosened or lost.
    #[test]
    fn a_vr_charge_outside_the_ring_gets_no_bonus() {
        let (st, mut statics) = vr_charge_line(14.5);
        statics[0].versatile_reach_charge_in = Some(2.0);
        let next = vr_resolve(&st, &statics, &vr_charge());
        assert!(
            vr_gap(&next) > 2.0,
            "outside the ring the plain band stands: gap {:.3}\"",
            vr_gap(&next)
        );
    }

    /// (c) THE LOWER BOUND — a charge that is already legal (`gap <= band`)
    /// gets NOTHING: on the rigid arm the carrier's translation is
    /// byte-identical to a non-carrier's, which is what keeps the port from
    /// over-granting on ordinary charges. RED the moment the `gap > band`
    /// guard is dropped — the band then reaches the target CENTRE one inch
    /// further on.
    #[test]
    fn an_ordinary_vr_charge_lands_exactly_like_a_non_carriers() {
        let (st, statics) = vr_charge_line(11.0);
        let action = Action { dest: Some(st.positions[1][0]), ..vr_charge() };
        let mut tray = Tray::seeded(11);
        let mut rng = crate::rng::GodotRng::new(0);
        let (plain, _) = resolve_stochastic_tray_on_board(
            &statics, &st, &action, &small_board(), Seams::default(), &mut rng, &mut tray,
        )
        .unwrap();
        let (st2, mut statics2) = vr_charge_line(11.0);
        statics2[0].versatile_reach_charge_in = Some(2.0);
        let mut tray2 = Tray::seeded(11);
        let mut rng2 = crate::rng::GodotRng::new(0);
        let (carrier, _) = resolve_stochastic_tray_on_board(
            &statics2, &st2, &action, &small_board(), Seams::default(), &mut rng2, &mut tray2,
        )
        .unwrap();
        assert_eq!(
            carrier.positions[0], plain.positions[0],
            "inside the plain band the landing is byte-identical"
        );
    }

    /// (d) THE KIND GATE — the same carrier RUSHing at the same point draws no
    /// band. The act mirrors battle_sim.gd:649-650, which reads the charge key
    /// for EVERY move kind, so a recorded RUSH can carry one: without the
    /// `kind != CHARGE` gate the helper would grant the +2" here too and the
    /// rigid arm would spend 14". RED the moment the gate falls.
    #[test]
    fn a_vr_rush_draws_no_band_bonus() {
        let (st, mut statics) = vr_charge_line(13.5);
        statics[0].versatile_reach_charge_in = Some(2.0);
        let rush = Action {
            kind: RUSH, unit: "a".into(), dest: Some(st.positions[1][0]), shoot: None,
            charge: Some("b".into()), patient: false, split: None, traced: None, teleport: None, };
        let next = vr_resolve(&st, &statics, &rush);
        let moved = (next.positions[0][0][0] - st.positions[0][0][0]).abs() / IN2M;
        assert!(
            (moved - 12.0).abs() < 1e-6,
            "the plain rush band, nothing more: moved {:.3}\"",
            moved
        );
    }

    /// The `versatile_reach` knob itself (`Knobs`/`Seams::versatile_reach`,
    /// INVESTIGATION_gen0_replay_drift_2026-09-03.md): PR #582 shipped this
    /// bonus with no legacy gate at all, so 45/2000 sampled Gen-0 games
    /// (recorded before #582) no longer replay byte-identical. OFF (the
    /// `Default`, every corpus recorded before #582) must replay the same gap
    /// a non-carrier gets — no bonus, band unchanged; ON (the shipped current
    /// engine) applies the same +2" ring bonus test (a) above proves. RED if
    /// the `!versatile_reach` guard in `versatile_reach_charge_in` is
    /// dropped: the "off" row would land in contact like the "on" row.
    #[test]
    fn the_versatile_reach_knob_off_replays_legacy_and_on_applies_the_bonus() {
        let (st, mut statics) = vr_charge_line(13.5);
        statics[0].versatile_reach_charge_in = Some(2.0);
        let mut tray = Tray::seeded(11);
        let mut rng = crate::rng::GodotRng::new(0);
        let (legacy, _) = resolve_stochastic_tray_on_board(
            &statics, &st, &vr_charge(), &small_board(),
            Seams { movement: true, versatile_reach: false, ..Seams::default() },
            &mut rng, &mut tray,
        )
        .unwrap();
        assert!(
            (vr_gap(&legacy) - 1.5).abs() < 1e-6,
            "knob OFF: the plain 12\" rush band alone, 1.5\" short of the 13.5\" gap, got {:.3}\"",
            vr_gap(&legacy)
        );

        let on = vr_resolve(&st, &statics, &vr_charge());
        assert!(
            vr_gap(&on) < 0.3,
            "knob ON: the +2\" ring bonus lands in contact, gap {:.3}\"",
            vr_gap(&on)
        );
    }

    /// The CLASS FIX (external review 03.09. item 3 / F9, `acts::rule_on`):
    /// the boolean's own OFF row above is `rules_epoch: 0`, the reading every
    /// pre-epoch corpus (including this test's own default) carries and must
    /// keep replaying unaffected. `rules_epoch: CURRENT_RULES_EPOCH` — what a
    /// fresh `play_game()` stamps — turns the SAME rule on even with the
    /// boolean left at its legacy `false`, exactly like a fresh recording
    /// that never sets `versatile_reach` itself. RED if `rule_on` is dropped
    /// from the `versatile_reach_charge_in` call site in `resolve_with`: the
    /// epoch row would land short like the legacy row.
    #[test]
    fn the_versatile_reach_epoch_gate_turns_the_bonus_on_without_the_knob() {
        let (st, mut statics) = vr_charge_line(13.5);
        statics[0].versatile_reach_charge_in = Some(2.0);

        let mut off_tray = Tray::seeded(11);
        let mut off_rng = crate::rng::GodotRng::new(0);
        let (epoch_0, _) = resolve_stochastic_tray_on_board(
            &statics, &st, &vr_charge(), &small_board(),
            Seams { movement: true, versatile_reach: false, rules_epoch: 0, ..Seams::default() },
            &mut off_rng, &mut off_tray,
        )
        .unwrap();
        assert!(
            (vr_gap(&epoch_0) - 1.5).abs() < 1e-6,
            "epoch 0, knob false: still the plain 12\" rush band, got {:.3}\"",
            vr_gap(&epoch_0)
        );

        let mut on_tray = Tray::seeded(11);
        let mut on_rng = crate::rng::GodotRng::new(0);
        let (epoch_current, _) = resolve_stochastic_tray_on_board(
            &statics, &st, &vr_charge(), &small_board(),
            Seams {
                // The last epoch BELOW 73: from 73 the charger backs off 1" after the fight (G4R4-CONS), which
                // would hide the contact this assertion reads. The gate itself is `rule_on(epoch, 1)`.
                movement: true, versatile_reach: false,
                rules_epoch: crate::acts::EPOCH_72_PLAYTEST_RULES, ..Seams::default()
            },
            &mut on_rng, &mut on_tray,
        )
        .unwrap();
        assert!(
            vr_gap(&epoch_current) < 0.3,
            "rules_epoch: 72, knob false: the +2\" bonus still lands in contact, gap {:.3}\"",
            vr_gap(&epoch_current)
        );
    }

    /// The 73 twin of the epoch-gate test above (the 72 one cannot read it: from 73 the charger backs off 1" after
    /// the fight, G4R4-CONS, so the final gap is no longer the landing). The landing is read from what the activation
    /// did: a charge that stops 1.5" short never fights and never backs off, so the back-step line proves the +2" ring
    /// bonus reached contact, and the charger's final gap is that contact plus exactly the 1" step. RED if the
    /// `rule_on(.., 1)` gate at the `versatile_reach_charge_in` call site is dropped: the charge lands 1.5" short.
    #[test]
    fn the_versatile_reach_epoch_gate_lands_in_contact_at_73_before_the_charger_backs_off() {
        let (st, mut statics) = vr_charge_line(13.5);
        statics[0].versatile_reach_charge_in = Some(2.0);
        let (at73, shot) = resolve_stochastic_tray_on_board(
            &statics, &st, &vr_charge(), &small_board(),
            Seams { movement: true, versatile_reach: false, rules_epoch: crate::acts::EPOCH_73_V36, ..Seams::default() },
            &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(11),
        )
        .unwrap();
        assert!(
            shot.log.iter().any(|l| l.starts_with("Consolidation: ") && l.contains("moves back 1\"")),
            "knob false, epoch 73: the charge must reach the fight and back off, {:?}",
            shot.log
        );
        assert!(
            vr_gap(&at73) - 1.0 < 0.3,
            "the +2\" bonus lands in contact before the 1\" back-step, final gap {:.3}\"",
            vr_gap(&at73)
        );
    }

    /// The RANGE half (army books 3.6.1: when the unit activates, choose one effect for the rest of the activation — every
    /// model in it that has the rule either gains +4" shooting range or moves +2" when charging). A unit never shoots and
    /// charges in one activation, so every shot has it. A 24" rifle `gap_in` away: (did it fire, the log).
    fn vr_shot(system: &str, faction: &str, rule: &str, gap_in: f64, spell_in: i64, epoch: u32) -> (bool, Vec<String>) {
        let (mut st, statics) = super::mark_grants_199::range_buff_fixture(system, faction, rule, epoch);
        st.positions[1] = vec![[0.0, 0.0, -20.0 * IN2M]; 3];
        st.positions[2] = vec![[(gap_in + 2.0) * IN2M, 0.0, 0.0]]; // two bases of 1" radius
        if spell_in > 0 {
            st.buffs[0].push(crate::mods::LiveMod { hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0,
                range_in: spell_in, grants_rule: Rc::from(""), scope: Rc::from(""), model: false, attackers: false, once: false, game: false, name: Rc::from("Battle Rune") });
        }
        let fire = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
        let seams = Seams { rules_epoch: epoch, moved_shoot: true, sighting: true, range_by_base_edge: true, ..Seams::default() }; // base to base, as the table
        let mut tray = Tray::supplied((0..32).map(|_| vec![6u8; 16]).collect());
        let (_, shot) = resolve_stochastic_tray_on_board(&statics, &st, &fire, &crate::terrain::Terrain::default(), seams,
            &mut crate::rng::GodotRng::new(7), &mut tray).unwrap();
        (!shot.rolls.is_empty(), shot.log)
    }

    /// RED before: 24\" stayed 24\" for both sides, although the computer planned its moves with 28\".
    #[test]
    fn versatile_reach_shoots_four_inches_farther_from_199() {
        let line = "Versatile Reach: a gains +4\" reach on b";
        for (system, faction, rule) in [("gff", "battle_brothers", "Versatile Reach"), ("gff", "battle_brothers", "Versatile Reach Aura"),
            ("gf", "battle_brothers", "Versatile Reach"), ("aofs", "sky_city_dwarves", "Versatile Reach"),
            ("aof", "sky_city_dwarves", "Versatile Reach"), ("aofr", "sky_city_dwarves", "Versatile Reach")] {
            let shot = |gap_in, spell_in, epoch| vr_shot(system, faction, rule, gap_in, spell_in, epoch);
            let (fired, log) = shot(26.0, 0, 199);
            assert!(fired && log.iter().filter(|l| *l == line).count() == 1, "{system}/{faction} {rule} at 26\": {fired} {log:?}");
            let (fired, log) = shot(23.0, 0, 199);
            assert!(fired && !log.iter().any(|l| l.contains("Versatile Reach")), "within the printed range nothing is said: {log:?}");
            assert!(!shot(28.5, 0, 199).0, "{system}/{faction} {rule}: 28\" is the end");
            assert!(shot(33.0, 6, 199).0, "{system}/{faction} {rule}: a range spell of another name adds to it, 24 + 4 + 6");
            assert!(!shot(26.0, 0, 198).0, "{system}/{faction} {rule}: a game recorded at 198 replays unchanged");
        }
        assert!(!vr_shot("gff", "battle_brothers", "Fearless", 26.0, 0, 199).0, "a unit without the rule");
    }

    #[test]
    fn versatile_reach_measures_the_turned_rim_for_the_planner_and_drag() {
        use crate::acts::PENDING_EPOCH_TURNED_OVAL_BASE as TURN;
        use std::f64::consts::FRAC_PI_2;
        let (mut st, mut statics) = vr_charge_line(12.6);
        statics[0].versatile_reach_charge_in = Some(2.0);
        let mut profiles = st.profiles.list.clone();
        profiles[1].base_shape = "oval".into();
        profiles[1].base_w_mm = 70.0;
        profiles[1].base_d_mm = 105.0;
        st.profiles = Rc::new(Profiles { list: profiles, index: HashMap::new() });
        st.positions[1][0] = [0.0, 0.0, 12.6 * IN2M + 0.016 + 0.035];
        st.radii = Rc::new(vec![vec![0.016], vec![0.035_f64.hypot(0.0525)]]);
        for (epoch, angle, cap) in [(TURN - 1, FRAC_PI_2, 12.0), (TURN, 0.0, 12.0), (TURN, FRAC_PI_2, 14.0)] {
            st.command_epoch = epoch;
            statics[0].rules_epoch = epoch;
            st.base_turns = Rc::new(vec![vec![], vec![angle]]);
            let seams = Seams { rules_epoch: epoch, ..Default::default() };
            let band = band_parts(&statics, &st, &st, 0, CHARGE, Some(1), 0.0, Cover::Recorded(None), seams, false);
            assert_eq!(band.total(), cap);
            assert_eq!(crate::activation::charge_most(&statics, &st, 0, 0.0, seams, &small_board()), cap);
            assert_eq!(valid_charge_target(&st, &statics, None, 0, 1), cap == 12.0);
            assert_eq!(12.0 + crate::activation::charge_vs(&statics, &st, 0, 1, 12.0, epoch).versatile, cap);
            assert_eq!(valid_shot_target(&st, 0, 1, 12.0, epoch), cap == 12.0);
        }
    }
