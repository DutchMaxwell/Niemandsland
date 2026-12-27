use super::*;

    pub(super) fn mixed_growth() -> Vec<GrowthRule> {
        vec![
            GrowthRule { name: "Piercing Frenzy".into(), on_kill: true, max_markers: 2, ap_per_marker: 1, ..Default::default() },
            GrowthRule { name: "Regenerative Strength".into(), on_ignore_wound: true, max_markers: 4, attacks_per_marker: 1, ..Default::default() },
        ]
    }

    #[test]
    fn separate_growth_two_kills_pay_for_ap_and_one_ignored_wound_pays_for_one_die() {
        let (mut st, mut statics) = buff_line();
        statics[0].growth = mixed_growth();
        st.growth_regenerative_strength[0] = 1;
        let seams = hero_seams(crate::acts::EPOCH_145_GROWTH_BALANCES);
        let mut tray = Tray::supplied(Vec::new());
        for kills in [1, 2, 2] {
            growth_credit_kill(&statics, &mut st, 0, seams, &mut tray);
            assert_eq!(st.growth_markers[0], kills);
            assert_eq!(st.growth_regenerative_strength[0], 1);
            assert_eq!(st.growth_markers[1], 0);
        }
        let parts = melee_parts(&statics, &st, 0, 2, seams);
        assert_eq!(parts[0].2.growth_ap_mod, 2);
        assert_eq!(parts[0].2.growth_wound_dice, 1, "an item grant also pays in dice");
        assert_eq!(parts[1].2.growth_wound_dice, 0, "the hero has its own balance");
        assert_eq!(tray.all_lines().iter().filter(|l| l.text.contains("Piercing Frenzy")).count(), 2);

        statics[0].ctx.growth_wounds_not_attacks = true;
        st.growth_markers[0] = 0;
        assert_eq!(melee_parts(&statics, &st, 0, 2, seams)[0].2.growth_wound_dice, 1);
        st.growth_markers[0] = 2;
        assert_eq!(melee_parts(&statics, &st, 0, 2, hero_seams(144))[0].2.growth_wound_dice, 2);
    }

    /// The release of epoch 145: two kills and one ignored wound pay out from their own balances at the live epoch,
    /// while a 144 recording still pays the shared balance as attacks and rolls no item-granted wound dice.
    #[test]
    fn growth_balances_are_live_from_epoch_145_and_shared_at_144() {
        const _: () = assert!(crate::acts::CURRENT_RULES_EPOCH >= crate::acts::EPOCH_145_GROWTH_BALANCES);
        let (mut st, mut statics) = buff_line();
        statics[0].growth = mixed_growth();
        st.growth_markers[0] = 2;
        st.growth_regenerative_strength[0] = 1;
        let live = melee_parts(&statics, &st, 0, 2, hero_seams(crate::acts::EPOCH_145_GROWTH_BALANCES));
        assert_eq!((live[0].2.growth_ap_mod, live[0].2.growth_wound_dice), (2, 1));
        let legacy = melee_parts(&statics, &st, 0, 2, hero_seams(crate::acts::EPOCH_145_GROWTH_BALANCES - 1));
        assert_eq!((legacy[0].2.growth_ap_mod, legacy[0].2.growth_wound_dice), (2, 0));
    }

    #[test]
    fn separate_growth_a_fifth_ignored_wound_keeps_the_kill_cap_intact() {
        let (mut st, mut statics) = buff_line();
        statics[2].growth = mixed_growth();
        statics[2].ctx.regeneration = true;
        statics[2].ctx.regen_target = 2;
        statics[2].ctx.regen_target_spell = 2;
        statics[0].shoot = vec![gun("Rifle", 20, 24)];
        st.growth_markers[2] = 2;
        st.growth_regenerative_strength[2] = 4;
        let seams = hero_seams(crate::acts::EPOCH_145_GROWTH_BALANCES);
        let (next, shot) = resolve_stochastic_tray_on_board(
            &statics, &st, &buff_action(Some("b")), &crate::terrain::Terrain::default(),
            seams, &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(27),
        ).unwrap();
        let gained = next.growth_regenerative_strength[2] - 4;
        assert!(gained > 0, "expected ignored wounds in {:?}", shot.log);
        assert_eq!(next.growth_markers[2], 2);
        assert_eq!(next.growth_regenerative_strength[0], 0);
        assert!(shot.log.iter().any(|l| l.contains(&format!("Regenerative Strength: b banks {gained} "))));

        st.growth_regenerative_strength[2] = 0;
        let legacy = run_growth(&st, &statics, &buff_action(Some("b")), hero_seams(144), 27);
        assert_eq!(legacy.growth_markers[2], 4, "the same volley still uses the shared cap below 145");
        assert_eq!(legacy.growth_regenerative_strength[2], 0);
    }

    // -------------------------------------- block B7: Growth Markers ---

    /// `_solo_growth_round_start` main.gd:16984: +1 marker at this unit's own
    /// next activation, once per ROUND (a second call the same round is a
    /// no-op), blocked while Shaken (main.gd:17005-17009 — the round is still
    /// consumed, only the marker is not), capped at `max_markers`.
    #[test]
    fn growth_round_start_ticks_once_per_round_caps_and_blocks_while_shaken() {
        let mut st = four_unit_line();
        let mut statics = vec![UnitStatic::default()];
        statics[0].growth =
            vec![GrowthRule { per_round: true, max_markers: 2, ap_per_two: 1, ..Default::default() }];
        st.round = 1;
        growth_round_start(&statics, &mut st, 0, false);
        assert_eq!((st.growth_markers[0], st.growth_round[0]), (1, 1));

        growth_round_start(&statics, &mut st, 0, false); // same round: no-op
        assert_eq!(st.growth_markers[0], 1);

        st.round = 2;
        growth_round_start(&statics, &mut st, 0, true); // Shaken: round consumed, no marker
        assert_eq!((st.growth_markers[0], st.growth_round[0]), (1, 2));

        st.round = 3;
        growth_round_start(&statics, &mut st, 0, false);
        assert_eq!(st.growth_markers[0], 2, "cap reached");
        st.round = 4;
        growth_round_start(&statics, &mut st, 0, false);
        assert_eq!(st.growth_markers[0], 2, "capped: a further round earns nothing more");
    }

    /// `_solo_growth_on_kill` main.gd:17021: +1 marker per call, capped; a
    /// unit with no "on_kill" Growth Markers rule at all is untouched — the
    /// no-bearer negative.
    #[test]
    fn growth_on_kill_caps_and_ignores_a_non_carrier() {
        let mut st = four_unit_line();
        let mut statics = vec![UnitStatic::default()];
        statics[0].growth =
            vec![GrowthRule { on_kill: true, max_markers: 2, hit_per_marker: 1, ..Default::default() }];
        growth_on_kill(&statics, &mut st, 0, &mut Tray::seeded(0));
        growth_on_kill(&statics, &mut st, 0, &mut Tray::seeded(0));
        growth_on_kill(&statics, &mut st, 0, &mut Tray::seeded(0));
        assert_eq!(st.growth_markers[0], 2, "capped at max_markers");

        let mut st2 = four_unit_line();
        let bare = vec![UnitStatic::default()];
        growth_on_kill(&bare, &mut st2, 0, &mut Tray::seeded(0));
        assert_eq!(st2.growth_markers[0], 0, "no Growth Markers rule at all: untouched");
    }

    /// Integration, end to end through `resolve_with`/`resolve_stochastic_
    /// tray_on_board`: two HOLD activations bank a marker each (the per-round
    /// tick fires on the bearer's OWN activation, `growth_round` proving each
    /// round only ticked once), and the THIRD round's real shot already
    /// carries the AP those two rounds banked — the round/ledger replay proof.
    #[test]
    fn growth_ticks_through_resolve_with_and_then_shifts_the_next_shots_save() {
        let (mut st, mut statics) = buff_line();
        statics[0].growth =
            vec![GrowthRule { per_round: true, max_markers: 4, ap_per_two: 1, ..Default::default() }];
        let terrain = crate::terrain::Terrain::default();
        let mut rng = crate::rng::GodotRng::new(0);
        st.round = 1;
        let mut tray = Tray::seeded(11);
        let (next1, _) = resolve_stochastic_tray_on_board(
            &statics, &st, &buff_action(None), &terrain, Seams::default(), &mut rng, &mut tray,
        )
        .unwrap();
        assert_eq!((next1.growth_markers[0], next1.growth_round[0]), (1, 1));

        let mut st2 = next1;
        st2.round = 2;
        let mut tray = Tray::seeded(12);
        let (next2, _) = resolve_stochastic_tray_on_board(
            &statics, &st2, &buff_action(None), &terrain, Seams::default(), &mut rng, &mut tray,
        )
        .unwrap();
        assert_eq!(next2.growth_markers[0], 2, "each round ticks once — growth_round gates a repeat");

        let mut st3 = next2;
        st3.round = 3;
        // More attacks than `buff_line`'s plain 1 — guarantees at least one
        // hit lands (matching `a_volley_draws_hit_dice_then_one_save_batch_
        // of_exactly_the_hits`'s own seed-27/6-attack pairing), so the save
        // roll this assertion reads actually gets drawn.
        statics[0].shoot = vec![gun("Rifle", 20, 24)];
        let mut tray = Tray::seeded(27);
        let (_, shot) = resolve_stochastic_tray_on_board(
            &statics, &st3, &buff_action(Some("b")), &terrain, Seams::default(), &mut rng, &mut tray,
        )
        .unwrap();
        assert_eq!(shot.rolls[1].target, 5,
            "2 markers banked over 2 rounds -> AP(+1) on this round's shot (Defense 4+ becomes 5+)");
    }

    // ---- AIG-G2 R2: a JOINED hero's own Growth marker (EPOCH_73_V36) ----
    //
    // The core ticks growth lazily at the ACTIVATING unit only and credits the kill to the wiping side's own
    // index, so a hero joined to the host (his own roster row, `attached[host]`) never ticked or got the kill
    // credit. From epoch 73 the host's activation ticks each living attached hero who carries a per-round rule
    // (same Shaken block as the host), and the wiping side's kill credits each living attached hero who carries
    // an on_kill rule. The table twin is `test/v36/aig2_r2_growth_hero_test.gd`.

    const V36: u32 = crate::acts::EPOCH_73_V36;

    fn hero_seams(epoch: u32) -> Seams {
        Seams { hero_attach: true, rules_epoch: epoch, ..Default::default() }
    }

    /// Row 0 = host `a` (no Growth rule), row 1 = its joined hero `ah` carrying `rule`.
    fn joined_hero_line(rule: GrowthRule) -> (State, Vec<UnitStatic>) {
        let (st, mut statics) = buff_line();
        statics[1].growth = vec![rule];
        (st, statics)
    }

    fn run_growth(st: &State, statics: &[UnitStatic], action: &Action, seams: Seams, seed: i64) -> State {
        let terrain = crate::terrain::Terrain::default();
        let mut tray = Tray::seeded(seed);
        let mut rng = crate::rng::GodotRng::new(0);
        resolve_stochastic_tray_on_board(statics, st, action, &terrain, seams, &mut rng, &mut tray).unwrap().0
    }

    /// Piercing Growth on the hero: the host's activation ticks HIS marker, never the host's.
    #[test]
    fn a_joined_heros_round_marker_ticks_at_the_hosts_activation_from_epoch_73() {
        let rule = GrowthRule { per_round: true, max_markers: 4, ap_per_two: 1, ..Default::default() };
        let (mut st, statics) = joined_hero_line(rule);
        st.round = 1;
        let next = run_growth(&st, &statics, &buff_action(None), hero_seams(V36), 11);
        assert_eq!((next.growth_markers[1], next.growth_round[1]), (1, 1), "the hero's own marker ticked");
        assert_eq!(next.growth_markers[0], 0, "the host never inherits the hero's rule");
    }

    /// Below epoch 73 the lazy host-only tick stands byte for byte: the hero's row is never touched.
    #[test]
    fn below_epoch_73_a_joined_hero_does_not_tick() {
        let rule = GrowthRule { per_round: true, max_markers: 4, ap_per_two: 1, ..Default::default() };
        let (mut st, statics) = joined_hero_line(rule);
        st.round = 1;
        let next = run_growth(&st, &statics, &buff_action(None), hero_seams(V36 - 1), 11);
        assert_eq!((next.growth_markers[1], next.growth_round[1]), (0, -1));
    }

    /// G4R6 R19 (`EPOCH_73_V36`): the table's round start already placed the joined hero's marker (his ledger says 1),
    /// so the host's activation must not place a second one. The row is folded by the live reader (`fold_ledger`, the body
    /// `state_of` and the Godot seam both run) with the unit's own attached fact; below 73 nothing touches the hero.
    #[test]
    fn a_joined_heros_ticked_marker_is_not_ticked_again_at_the_hosts_activation() {
        let rule = GrowthRule { per_round: true, max_markers: 4, ap_per_two: 1, ..Default::default() };
        let (mut st, statics) = joined_hero_line(rule.clone());
        st.round = 2;
        let ledger: crate::io::PlainLedger = serde_json::from_str(r#"{"growth":1}"#).expect("ledger");
        crate::io::fold_ledger(&mut st, 1, &ledger, V36, 1, true, -1);
        let next = run_growth(&st, &statics, &buff_action(None), hero_seams(V36), 11);
        assert_eq!(next.growth_markers[1], 1, "the table's round-start marker is the hero's one for round 2");

        let (mut old, statics) = joined_hero_line(rule);
        old.round = 2;
        crate::io::fold_ledger(&mut old, 1, &ledger, V36 - 1, 1, true, -1);
        let next = run_growth(&old, &statics, &buff_action(None), hero_seams(V36 - 1), 11);
        assert_eq!((next.growth_markers[1], next.growth_round[1]), (1, -1), "below 73 the old reading stands");
    }

    /// A Shaken host blocks the round's marker for the hero too (the round is consumed, only the marker is not).
    #[test]
    fn a_shaken_host_blocks_its_joined_heros_marker() {
        let rule = GrowthRule { per_round: true, max_markers: 4, ap_per_two: 1, ..Default::default() };
        let (mut st, statics) = joined_hero_line(rule);
        st.round = 1;
        st.shaken[0] = true;
        let next = run_growth(&st, &statics, &buff_action(None), hero_seams(V36), 11);
        assert_eq!((next.growth_markers[1], next.growth_round[1]), (0, 1));
    }

    /// Defensive Frenzy on the hero: the host's volley wipes `b` (three one-wound models, a 40-attack rifle) and the
    /// kill credits the hero who carries the rule; the host, carrying none, gets nothing.
    #[test]
    fn a_joined_heros_on_kill_marker_is_credited_by_the_hosts_wipe_from_epoch_73() {
        let rule = GrowthRule { on_kill: true, max_markers: 2, hit_per_marker: 1, ..Default::default() };
        let (mut st, mut statics) = joined_hero_line(rule);
        statics[0].shoot = vec![gun("Rifle", 40, 24)];
        st.round = 1;
        let on = run_growth(&st, &statics, &buff_action(Some("b")), hero_seams(V36), 27);
        assert!(on.alive[2] <= 0, "fixture: the volley wiped the target (alive {:?})", on.alive);
        assert_eq!(on.growth_markers[1], 1, "the kill reached the hero's rule");
        assert_eq!(on.growth_markers[0], 0);
        let off = run_growth(&st, &statics, &buff_action(Some("b")), hero_seams(V36 - 1), 27);
        assert_eq!(off.growth_markers[1], 0, "below 73 the credit stays host-only");
    }

    fn regenerating_bearer(epoch: u32) -> (Vec<UnitStatic>, State) {
        let (mut stats, st) = super::melee_landing_gaps::two_unit_melee(1, 1, 6);
        stats[1].growth = mixed_growth();
        stats[1].ctx = Ctx { rules_epoch: epoch, playtest_rules: true, regeneration: true,
            regen_named: true, regen_target: 5, regen_target_spell: 5, ..stats[1].ctx };
        (stats, st)
    }

    #[test]
    fn ignored_wounds_from_each_source_pay_for_the_next_melee() {
        let mut wrong = vec![];
        for source in ["spell", "Deadly", "effect", "breath", "surprise", "storm", "impact", "self-destruct", "terrain", "hazardous", "backlash"] {
            for epoch in [198, 199] {
                let (mut stats, mut st) = regenerating_bearer(epoch);
                let seams = hero_seams(epoch);
                let mut shot = ShootResult::default();
                let mut dice = match source {
                    "impact" | "surprise" | "storm" | "breath" => vec![vec![6], vec![1]],
                    "hazardous" => vec![],
                    "backlash" => vec![vec![1], vec![6]],
                    _ => vec![vec![1]],
                };
                let n = if source == "Deadly" { 3 } else { 1 };
                if epoch == 198 && matches!(source, "hazardous" | "backlash") { continue; }
                dice.push(vec![5; n]);
                let draws = dice.len();
                let mut tray = Tray::supplied(dice);
                let cover = Cover::Recorded(None);
                match source {
                    "spell" | "Deadly" => {
                        let weapon_rules = if n == 3 { vec!["Deadly(3)".into()] } else { vec![] };
                        let spell = Spell { name: "Bolt".into(), effect_hits: 1, weapon_rules, ..Default::default() };
                        tray_spell_damage(&stats, &mut st, 0, 0, 0, 1, 0, &spell, Some(1), cover, seams, &mut tray, &mut shot);
                    }
                    "effect" => {
                        let args = crate::effect::EffectHitsArgs { name: "Breath".into(), mission_trap: false, hits: 1, ..Default::default() };
                        tray_effect_hits(&stats, &mut st, 1, &args, "effect", seams, &mut tray);
                    }
                    "breath" => {
                        stats[0].breath_attack_active = true;
                        tray_breath_attack(&stats, &mut st, 0, seams, &mut tray, &mut shot, None);
                    }
                    "surprise" => {
                        stats[0].surprise_attack = Some(crate::unit::SurpriseAttackSpec {
                            dice: 1, range_in: 18.0, trigger: 2, ap: 1, needs_los: false,
                        });
                        tray_surprise_attack(&stats, &st.clone(), &mut st, 0, seams, &mut tray, &mut shot, None);
                    }
                    "storm" => {
                        stats[0].storm = vec![crate::unit::StormSpec { name: "Storm of War".into(),
                            dice: 1, trigger: 2, range_in: 12.0, hits: 1, facet: crate::unit::StormFacet::Ap1 }];
                        tray_storm_attack(&stats, &mut st, 0, seams, &mut tray, &mut shot, cover);
                    }
                    "impact" => {
                        stats[0].ctx.impact = 1;
                        impact_phase(&stats, &mut st, 0, 1, &mut tray, &mut shot, 7.0, &ChargeClosest::default(), Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() });
                    }
                    "self-destruct" => {
                        stats[0].ctx.self_destruct_rating = 1;
                        self_destruct_post_melee(&stats, &mut st, 0, 1, seams, &mut tray, &mut shot);
                    }
                    "terrain" => {
                        st.buffs[1].push(super::v361_buff_grants::grant("Regeneration"));
                        late_move::take(&stats, &mut st, 1, 1, cover, seams, &mut tray, &mut shot);
                    }
                    "hazardous" => { hazardous_self_wounds(&stats, &mut st, 1, "Gun", 1, 1, cover, seams, &mut tray, &mut shot, &mut None); }
                    _ => {
                        let spell = Spell { name: "Bolt".into(), effect_hits: 1, weapon_rules: vec!["Hazardous".into()], ..Default::default() };
                        tray_spell_damage(&stats, &mut st, 1, 1, 1, 0, 0, &spell, None, cover, seams, &mut tray, &mut shot);
                    }
                }
                let feed = tray.feed().unwrap();
                assert_eq!((feed.draws(), feed.mismatch.as_ref(), feed.starved_at), (draws, None, None), "{source} {epoch}");
                assert_eq!(st.wounds[1], [6], "{source} {epoch}");
                let expected = if epoch == 199 { n as i64 } else { 0 };
                let dice = melee_parts(&stats, &st, 1, 0, seams)[0].2.growth_wound_dice;
                let lines = tray.all_lines().iter().filter(|l| l.text.contains("Regenerative Strength")).count();
                if (st.growth_regenerative_strength[1], dice, lines) != (expected, expected, usize::from(expected > 0)) {
                    wrong.push((source, epoch, st.growth_regenerative_strength[1], dice, lines));
                }
                assert_eq!((st.growth_regenerative_strength[0], st.growth_markers[1]), (0, 0));
            }
        }
        assert!(wrong.is_empty(), "{wrong:?}");
    }

    #[test]
    fn regenerative_strength_after_a_standalone_terrain_test() {
        use crate::dangerous::{step_dangerous, DangerousArgs, DangerousStep};
        // A normal move counts remaining wounds. The standalone step also takes an explicit dice count.
        let args = DangerousArgs { dice: 2, ..Default::default() };
        let dice = [vec![1, 1], vec![5, 1]];
        for remaining in [1, 2] {
            let (stats, mut st) = regenerating_bearer(199);
            st.wounds[1][0] = remaining;
            match step_dangerous(&stats, &st, "b", &dangerous_bar_board(), &args, hero_seams(199), &dice, "auto") {
                DangerousStep::Done { state, lines, .. } => {
                    let survives = remaining - 1;
                    let count = lines.iter().filter(|l| l.rule == "regenerative_strength").count();
                    assert_eq!(state.alive[1], survives);
                    assert_eq!((state.growth_regenerative_strength[1], count), (survives, survives as usize));
                }
                other => panic!("expected terrain to finish: {other:?}"),
            }
        }
    }

    #[test]
    fn regenerative_strength_only_banks_if_the_bearer_survives_the_effect() {
        for source in ["hazardous", "backlash", "crossing"] {
            for remaining in [1, 2] {
                let (mut stats, mut st) = regenerating_bearer(199);
                st.wounds[1][0] = remaining;
                let seams = hero_seams(199);
                let mut shot = ShootResult::default();
                let dice = match source {
                    "hazardous" => vec![vec![5], vec![1]],
                    "backlash" => vec![vec![1], vec![6], vec![5, 1]],
                    _ => vec![vec![6, 6], vec![5, 1]],
                };
                let draws = dice.len();
                let mut tray = Tray::supplied(dice);
                let cover = Cover::Recorded(None);
                match source {
                    "hazardous" => { hazardous_self_wounds(&stats, &mut st, 1, "Gun", 2, 1, cover, seams, &mut tray, &mut shot, &mut None); }
                    "backlash" => {
                        let spell = Spell { name: "Bolt".into(), effect_hits: 1,
                            weapon_rules: vec!["Hazardous".into(), "Deadly(2)".into()], ..Default::default() };
                        tray_spell_damage(&stats, &mut st, 1, 1, 1, 0, 0, &spell, None, cover, seams, &mut tray, &mut shot);
                    }
                    _ => {
                        stats[0].crossing_attack = Some(crate::unit::CrossingAttackSpec { dice: 2, wound_target: 6 });
                        let before = st.clone();
                        st.positions[0][0][0] = 12.0 * IN2M;
                        tray_crossing_attack(&stats, &before, &mut st, 0, seams, &mut tray, &mut shot);
                    }
                }
                let feed = tray.feed().unwrap();
                assert_eq!((feed.draws(), feed.mismatch.as_ref(), feed.starved_at), (draws, None, None), "{source}");
                let survives = remaining - 1;
                assert_eq!(st.alive[1], survives, "{source}");
                let lines = tray.all_lines().iter().filter(|l| l.text.contains("Regenerative Strength")).count();
                let log = shot.log.iter().filter(|l| l.contains("Regenerative Strength")).count();
                let actual = (st.growth_regenerative_strength[1], lines, log);
                assert_eq!(actual, (survives, survives as usize, survives as usize), "{source} at {remaining}");
            }
        }
    }
