use super::*;

    // ------------------- wave 4 follow-up: Extended Buff Range (the relay waiver) ---

    /// The registry-built carrier: a gf/human_defense_force profile whose ONLY
    /// rule is the REAL registry entry (`assets/solo/rules_mechanics_gf.json`,
    /// primitive "Extended Buff Range", params relay 24 / pick 12 /
    /// hero_link 0). The REAL `build_for` product, read at `epoch`.
    fn ebr_bearer(rules_epoch: u32, faction: (&str, &str), rules: &[&str]) -> UnitStatic {
        let p = Profile {
            cost: 0,
            unit_id: "a".into(),
            name: "a".into(),
            quality: 4,
            defense: 4,
            tough: 1,
            wounds_max: vec![1],
            model_count: 1,
            weapons: vec![],
            special_rules: rules.iter().map(|r| r.to_string()).collect(),
            command_picks: Vec::new(),
            aura_picks: Default::default(),
            caster_value: 0,
            base_radius: 0.0,
            base_shape: String::new(),
            base_w_mm: 0.0,
            base_d_mm: 0.0,
            game_system: faction.0.into(),
            faction_folder: faction.1.into(),
            item_grants: vec![],
            attached_hero_rules: vec![],
            move_bands: MoveBands::default(),
        };
        let mut reg = crate::rules::Registries::new(&repo_root());
        UnitStatic::build_for(&mut reg, &p, rules_epoch)
    }

    /// The stamp: the carrier's own params off the registry entry, behind the
    /// FROZEN `EPOCH_7_TABLE_RULES` — present at 7, absent at 6.
    #[test]
    fn the_real_registry_stamps_extended_buff_range_at_epoch_seven_not_six() {
        for (system, faction) in [("gf", "human_defense_force"), ("aof", "human_empire")] {
            let on = ebr_bearer(7, (system, faction), &["Extended Buff Range"]);
            let s = on.ebr.as_ref().expect("epoch 7: the entry is stamped");
            assert_eq!(s.relay_range_in, 24.0, "the relay link, {system}");
            assert_eq!(s.hero_link_in, 0.0, "the Hero must be IN the unit, {system}");
            let off = ebr_bearer(6, (system, faction), &["Extended Buff Range"]);
            assert!(off.ebr.is_none(), "epoch 6: the record predates the wave ({system})");
        }
    }

    /// One friendly 12"-pick buff carrier ("a", itself the relay: it carries
    /// the rule and the Hero clause is its own is_hero) and a friendly target
    /// "b" 16" away -- beyond the printed 12", inside the 24" relay link, and
    /// itself a carrier. The relayed pick must land the buff record on "b".
    fn ebr_line(rules_epoch: u32, a_ebr: bool, b_ebr: bool) -> (State, Vec<UnitStatic>) {
        let (mut st, _) = storm_line("Storm of Change", "wormhole_daemons_of_change", rules_epoch);
        st.roster = Rc::new(crate::state::Roster {
            keys: st.roster.keys.clone(),
            index: st.roster.keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect(),
            profile: vec![0, 1, 2, 3],
        });
        st.profiles = Rc::new(Profiles {
            list: vec![st.profiles.list[0].clone(); 4],
            index: HashMap::new(),
        });
        // All friendly: the pick's candidates are "ah" (2", in range) and "b"
        // (16", relayed only).
        st.player = vec![0, 0, 0, 0];
        st.alive = vec![1, 0, 1, 0];
        st.wounds = vec![vec![1], vec![], vec![1], vec![]];
        st.positions[2] = vec![[16.0 * IN2M, 0.0, 0.0]];
        Rc::make_mut(&mut st.radii)[2] = vec![IN2M];
        st.positions[3] = vec![];
        let ebr = if rules_epoch >= 7 { Some(crate::unit::EbrStamp { relay_range_in: 24.0, hero_link_in: 0.0 }) } else { None };
        let ebr_a = if a_ebr { ebr.clone() } else { None };
        let ebr_b = if b_ebr { ebr.clone() } else { None };
        let mut a = UnitStatic {
            name: "a".into(),
            model_count: 1,
            is_hero: true,
            utility_buffs: vec![ub("Enhanced Hold the Line Buff")],
            ebr: ebr_a,
            ..Default::default()
        };
        a.utility_buffs[0].morale_mod = 1;
        a.wounds_max = vec![1];
        a.ctx.quality = 4;
        let mut b = UnitStatic { name: "b".into(), ebr: ebr_b, ..Default::default() };
        b.ctx.defense = 4;
        b.ctx.tough = 1;
        (st, vec![a, UnitStatic { name: "ah".into(), ..Default::default() }, b, UnitStatic { name: "bh".into(), ..Default::default() }])
    }

    fn run_ebr(st: &State, statics: &[UnitStatic], rules_epoch: u32) -> State {
        let action = Action {
            kind: HOLD, unit: "a".into(), dest: None, shoot: None,
            charge: None, patient: false, split: None, traced: None, teleport: None, };
        let terrain = crate::terrain::Terrain::default();
        let mut tray = Tray::seeded(11);
        let mut rng = crate::rng::GodotRng::new(0);
        let seams = Seams { rules_epoch, ..Seams::default() };
        resolve_stochastic_tray_on_board(statics, st, &action, &terrain, seams, &mut rng, &mut tray)
            .unwrap()
            .0
    }

    /// The port: a friendly candidate beyond the printed 12" is a legal pick
    /// when the relay clause holds -- both ends carry the rule, the relay has
    /// its Hero, the link is within the relay range (main.gd:16473-16520,
    /// `SoloController.ebr_relay_ok` :892-895). Epoch-6 control: the record
    /// predates the wave, the relay stays shut.
    #[test]
    fn the_relay_waiver_reaches_a_carrier_beyond_the_printed_pick_range() {
        let (st, statics) = ebr_line(7, true, true);
        let next = run_ebr(&st, &statics, 7);
        assert!(
            !next.buffs[2].is_empty(),
            "relayed: the buff lands on the 16\" carrier -- got {:#?}",
            (next.buffs[0].len(), next.buffs[2].len())
        );

        let (st6, statics6) = ebr_line(6, true, true);
        let next6 = run_ebr(&st6, &statics6, 6);
        assert!(
            next6.buffs[2].is_empty(),
            "epoch 6: no relay waiver -- got {:#?}",
            next6.buffs.iter().map(|b| b.len()).collect::<Vec<_>>()
        );
    }

    /// From 199 the relay link reaches any living model of the receiving unit: its host 24.25" from the relay, its joined
    /// Hero 23.75". Below 199, and with the Hero dead, the host alone is measured.
    #[test]
    fn the_relay_link_reaches_a_joined_hero() {
        let buffed = |rules_epoch: u32, hero_alive: i64| {
            let (mut st, statics) = ebr_line(rules_epoch, true, true);
            st.positions[2] = vec![[26.25 * IN2M, 0.0, 0.0]];
            st.positions[3] = vec![[25.75 * IN2M, 0.0, 0.0]];
            st.radii = Rc::new(vec![vec![IN2M], vec![], vec![IN2M], vec![IN2M]]);
            st.wounds[3] = vec![1];
            st.alive[3] = hero_alive;
            st.attached = Rc::new(vec![vec![], vec![], vec![3], vec![]]);
            st.attached_to = Rc::new(vec![None, None, None, Some(2)]);
            let action = Action {
                kind: HOLD, unit: "a".into(), dest: None, shoot: None,
                charge: None, patient: false, split: None, traced: None, teleport: None, };
            let seams = Seams { rules_epoch, hero_attach: true, ..Seams::default() };
            let next = resolve_stochastic_tray_on_board(&statics, &st, &action, &crate::terrain::Terrain::default(), seams,
                &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(11)).unwrap().0;
            next.buffs[2].len()
        };
        let now = crate::acts::CURRENT_RULES_EPOCH;
        assert_eq!((buffed(now, 1), buffed(now - 1, 1), buffed(now, 0)), (1, 0, 0));
    }

    /// From 199 the rule goes with its bearers: a Hero whose unit is dead reaches the carrier 16" away only if it has the
    /// rule itself. In an older record a Hero alone picked nobody.
    #[test]
    fn a_dead_unit_relays_no_more_for_its_hero() {
        let now = crate::acts::CURRENT_RULES_EPOCH;
        let buffed = |rules_epoch: u32, unit_alive: i64, own_rule: bool| {
            let (mut st, mut statics) = ebr_line(rules_epoch, true, true);
            (statics[1].is_hero, statics[1].wounds_max) = (true, vec![1]);
            statics[1].utility_buffs = std::mem::take(&mut statics[0].utility_buffs);
            statics[1].ebr = if own_rule { statics[2].ebr.clone() } else { None };
            statics[0].is_hero = false;
            st.alive = vec![unit_alive, 1, 1, 0];
            if unit_alive == 0 {
                (st.wounds[0], st.positions[0]) = (vec![], vec![]);
            }
            (st.wounds[1], st.positions[1]) = (vec![1], vec![[0.0; 3]]);
            st.radii = Rc::new(vec![vec![IN2M; unit_alive as usize], vec![IN2M], vec![IN2M], vec![]]);
            st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
            st.attached_to = Rc::new(vec![None, Some(0), None, None]);
            let action = Action {
                kind: HOLD, unit: "a".into(), dest: None, shoot: None,
                charge: None, patient: false, split: None, traced: None, teleport: None, };
            let seams = Seams { rules_epoch, hero_attach: true, ..Seams::default() };
            let next = resolve_stochastic_tray_on_board(&statics, &st, &action, &crate::terrain::Terrain::default(), seams,
                &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(11)).unwrap().0;
            assert_eq!(ebr_relayed(&statics, &st, 1, seams).contains(&2), unit_alive > 0 || own_rule);
            next.buffs[2].len()
        };
        assert_eq!((buffed(now, 1, false), buffed(now, 0, false), buffed(now, 0, true)), (1, 0, 1));
        assert_eq!(buffed(now - 1, 0, false), 0, "an older record");
    }

    /// The control from the other end: only the RELAY's joined Hero is within the 24" link (23.75"; the relay's host
    /// 24.25"). Without that Hero, and below 199, the link does not reach.
    #[test]
    fn the_relay_link_is_measured_from_the_relays_hero_too() {
        let buffed = |rules_epoch: u32, hero_alive: i64| {
            let (mut st, statics) = ebr_line(rules_epoch, true, true);
            st.positions[2] = vec![[26.25 * IN2M, 0.0, 0.0]];
            st.positions[1] = vec![[0.5 * IN2M, 0.0, 0.0]];
            st.radii = Rc::new(vec![vec![IN2M], vec![IN2M], vec![IN2M], vec![]]);
            st.wounds[1] = vec![1];
            st.alive[1] = hero_alive;
            st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
            st.attached_to = Rc::new(vec![None, Some(0), None, None]);
            let action = Action {
                kind: HOLD, unit: "a".into(), dest: None, shoot: None,
                charge: None, patient: false, split: None, traced: None, teleport: None, };
            let seams = Seams { rules_epoch, hero_attach: true, ..Seams::default() };
            let next = resolve_stochastic_tray_on_board(&statics, &st, &action, &crate::terrain::Terrain::default(), seams,
                &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(11)).unwrap().0;
            next.buffs[2].len()
        };
        let now = crate::acts::CURRENT_RULES_EPOCH;
        assert_eq!((buffed(now, 1), buffed(now - 1, 1), buffed(now, 0)), (1, 0, 0));
    }

    /// From 199 the log names the rule when a pick only works through it: the carrier at 16" gets its line, one within
    /// the printed 12" gets none, and neither does the game recorded one epoch below.
    #[test]
    fn a_relayed_pick_names_extended_buff_range() {
        let said = |rules_epoch: u32, at_in: f64| {
            let (mut st, statics) = ebr_line(rules_epoch, true, true);
            st.positions[2] = vec![[at_in * IN2M, 0.0, 0.0]];
            let action = Action {
                kind: HOLD, unit: "a".into(), dest: None, shoot: None,
                charge: None, patient: false, split: None, traced: None, teleport: None, };
            let (seams, mut tray) = (Seams { rules_epoch, ..Seams::default() }, Tray::supplied(Vec::new()));
            let next = resolve_stochastic_tray_on_board(&statics, &st, &action, &crate::terrain::Terrain::default(), seams,
                &mut crate::rng::GodotRng::new(0), &mut tray).unwrap().0;
            assert_eq!(next.buffs[2].len(), 1, "the buff lands either way, at {at_in}\"");
            tray.all_lines().into_iter().map(|l| l.text).filter(|t| t.starts_with("Extended Buff Range:")).collect::<Vec<_>>()
        };
        let now = crate::acts::CURRENT_RULES_EPOCH;
        assert_eq!(said(now, 16.0), ["Extended Buff Range: a picks b beyond 12\" with Enhanced Hold the Line Buff"]);
        assert_eq!(said(now, 8.0), Vec::<String>::new());
        assert_eq!(said(now - 1, 16.0), Vec::<String>::new());
    }

    /// The both-ends gate: the TARGET must carry the rule itself ("another
    /// friendly unit WITH THIS RULE") -- without the target's own entry the
    /// relayed pick is refused (main.gd:16531-16532).
    #[test]
    fn the_target_must_carry_the_rule_itself() {
        // Positive control first: with BOTH ends carrying, the relayed pick
        // lands, so the guard below falls under any impl that never relays.
        let (st, statics) = ebr_line(7, true, true);
        let control = run_ebr(&st, &statics, 7);
        assert!(
            !control.buffs[2].is_empty(),
            "control: both ends carry, the buff lands -- got {:#?}",
            control.buffs.iter().map(|b| b.len()).collect::<Vec<_>>()
        );
        let (st, statics) = ebr_line(7, true, false);
        let next = run_ebr(&st, &statics, 7);
        assert!(next.buffs[2].is_empty(), "no rule on the target: no relayed pick");
    }

    /// The relay link is bounded: a candidate beyond the relay range (24") is
    /// refused even with both ends carrying (ebr_relay_ok's gap clause).
    #[test]
    fn the_relay_link_is_bounded_at_the_relay_range() {
        // Positive control first: the same line INSIDE the 24" relay range
        // relays, so the bounded-refusal below falls under a never-relay impl.
        let (st, statics) = ebr_line(7, true, true);
        let control = run_ebr(&st, &statics, 7);
        assert!(
            !control.buffs[2].is_empty(),
            "control: inside the relay range the buff lands -- got {:#?}",
            control.buffs.iter().map(|b| b.len()).collect::<Vec<_>>()
        );
        let (mut st, statics) = ebr_line(7, true, true);
        st.positions[2] = vec![[30.0 * IN2M, 0.0, 0.0]];
        let next = run_ebr(&st, &statics, 7);
        assert!(next.buffs[2].is_empty(), "beyond 24\": the link is dead");
    }

    /// The bearer's own unit must carry the rule (the relay IS the buffing
    /// hero's unit) -- a bare Hero without the radio reaches nobody.
    #[test]
    fn the_relay_itself_must_carry_the_rule() {
        // Positive control first: with the radio on the relay the buff lands,
        // so the guard below falls under any impl that never relays.
        let (st, statics) = ebr_line(7, true, true);
        let control = run_ebr(&st, &statics, 7);
        assert!(
            !control.buffs[2].is_empty(),
            "control: the radio on the relay lands the buff -- got {:#?}",
            control.buffs.iter().map(|b| b.len()).collect::<Vec<_>>()
        );
        let (st, statics) = ebr_line(7, false, true);
        let next = run_ebr(&st, &statics, 7);
        assert!(next.buffs[2].is_empty(), "no radio on the relay: no relayed pick");
    }

    /// The table's door (`NmlCore.ebr_relayed`): the friendly units the
    /// caster's unit relays the rule to. "b" stands 16" away -- relayed; a
    /// 5" height difference changes nothing (GF Advanced Rulebook v3.6.0 p.5
    /// Measuring Distances: closest base to closest base, no height clause;
    /// the melee strike reach of p.9 is not part of this 24" link). Each
    /// refusal below is the one clause that changes from the green line.
    #[test]
    fn the_door_lists_the_relayed_units_and_ignores_height() {
        let seams = Seams { rules_epoch: 7, ..Seams::default() };
        let (st, statics) = ebr_line(7, true, true);
        assert_eq!(ebr_relayed(&statics, &st, 0, seams), vec![2], "16\" flat: relayed");
        let (mut st, statics) = ebr_line(7, true, true);
        st.positions[2] = vec![[16.0 * IN2M, 5.0 * IN2M, 0.0]];
        assert_eq!(ebr_relayed(&statics, &st, 0, seams), vec![2], "16\" away and 5\" higher: still relayed");
        st.positions[2] = vec![[30.0 * IN2M, 5.0 * IN2M, 0.0]];
        assert!(ebr_relayed(&statics, &st, 0, seams).is_empty(), "beyond 24\": no relay");
        let (st, statics) = ebr_line(7, true, false);
        assert!(ebr_relayed(&statics, &st, 0, seams).is_empty(), "the target lacks the rule");
        let (st, statics) = ebr_line(7, false, true);
        assert!(ebr_relayed(&statics, &st, 0, seams).is_empty(), "the relay lacks the rule");
        let (st, mut statics) = ebr_line(7, true, true);
        statics[0].is_hero = false;
        assert!(ebr_relayed(&statics, &st, 0, seams).is_empty(), "no Hero in the relay unit");
    }

    // ------------------- the Firefight / Skirmish wording: the relay is its own unit --

    /// Four friendly single models on 1" bases: the picking Hero (0, no carrier), a relay (1), a target (2) and a second
    /// Hero (3, no carrier). `relay_gap` / `target_gap` are the base-to-base inches Hero→relay and relay→target.
    fn small_line(relay_gap: f64, target_gap: f64, epoch: u32) -> (State, Vec<UnitStatic>) {
        let (mut st, mut statics) = ebr_line(epoch, true, true);
        let link = Some(crate::unit::EbrStamp { relay_range_in: 24.0, hero_link_in: 6.0 });
        statics[0].ebr = None;
        statics[1] = UnitStatic { name: "relay".into(), ebr: link.clone(), ..statics[2].clone() };
        statics[2].ebr = link;
        statics[3] = UnitStatic { name: "other".into(), is_hero: true, ..statics[1].clone() };
        statics[3].ebr = None;
        st.alive = vec![1; 4];
        st.wounds = vec![vec![1]; 4];
        let relay_x = (relay_gap + 1.0) * IN2M;
        st.positions[0] = vec![[0.0, 0.0, 0.0]];
        st.positions[1] = vec![[relay_x, 0.0, 0.0]];
        st.positions[2] = vec![[relay_x + (target_gap + 1.0) * IN2M, 0.0, 0.0]];
        st.positions[3] = vec![[0.0, 0.0, 40.0 * IN2M]];
        st.radii = Rc::new(vec![vec![0.5 * IN2M]; 4]);
        (st, statics)
    }

    fn reaches(st: &State, statics: &[UnitStatic], epoch: u32) -> bool {
        let all = UtilityBuff { max_targets: 4, ..statics[0].utility_buffs[0].clone() };
        utility_targets(statics, st, 0, &all, Seams { rules_epoch: epoch, ..Seams::default() }, None).contains(&2)
    }

    /// Firefight / Skirmish army books 3.6.1: any friendly carrier within 6" of the picking Hero relays to a carrier
    /// within 24" of it. The Hero needs not carry the rule.
    #[test]
    fn a_skirmish_relay_is_any_carrier_near_the_picking_hero() {
        let now = crate::acts::CURRENT_RULES_EPOCH;
        let (st, statics) = small_line(5.0, 23.0, now);
        assert!(reaches(&st, &statics, now), "relay 5\" from the Hero, target 23\" from the relay");
        assert_eq!(ebr_relayed(&statics, &st, 0, Seams { rules_epoch: now, ..Seams::default() }), vec![2], "the cast note");
        assert!(!reaches(&st, &statics, now - 1), "a game recorded below keeps its pick");
        for (relay_gap, target_gap, why) in [(6.1, 23.0, "relay 6.1\" from the Hero"), (5.0, 24.1, "target 24.1\" from the relay")] {
            let (st, statics) = small_line(relay_gap, target_gap, now);
            assert!(!reaches(&st, &statics, now), "{why}");
        }
    }

    /// Only the PICKING Hero's distance counts, only a Hero picks, and only a unit on the table relays.
    #[test]
    fn a_skirmish_relay_needs_the_picker_and_a_unit_on_the_table() {
        let now = crate::acts::CURRENT_RULES_EPOCH;
        let (mut st, statics) = small_line(6.1, 23.0, now);
        st.positions[3] = vec![[st.positions[1][0][0], 0.0, 2.0 * IN2M]];
        assert!(!reaches(&st, &statics, now), "another Hero beside the relay does not help the picking one");
        let (st, mut statics) = small_line(5.0, 23.0, now);
        statics[0].is_hero = false;
        assert!(!reaches(&st, &statics, now), "the rule lets a Hero pick, not another unit");
        for case in ["fallen", "dormant", "embarked", "no rule"] {
            let (mut st, mut statics) = small_line(5.0, 23.0, now);
            st.command_epoch = now;
            match case {
                "fallen" => st.alive[1] = 0,
                "dormant" => st.dormant[1] = true,
                "embarked" => st.positions[1] = vec![],
                _ => statics[1].ebr = None,
            }
            assert!(!reaches(&st, &statics, now), "{case}: no relay");
        }
    }

    /// GF and AoF are unchanged: the carrier near the Hero is no relay, only the unit the Hero is in.
    #[test]
    fn a_gf_relay_is_still_the_heros_own_unit() {
        let now = crate::acts::CURRENT_RULES_EPOCH;
        let (st, mut statics) = small_line(5.0, 23.0, now);
        for u in [1, 2] {
            statics[u].ebr = Some(crate::unit::EbrStamp { relay_range_in: 24.0, hero_link_in: 0.0 });
        }
        assert!(!reaches(&st, &statics, now));
        let (st, mut statics) = small_line(5.0, 13.0, now);
        for u in [0, 2] {
            statics[u].ebr = Some(crate::unit::EbrStamp { relay_range_in: 24.0, hero_link_in: 0.0 });
        }
        assert!(reaches(&st, &statics, now), "the Hero's own carrying unit relays");
    }

    /// The log names the unit that relayed; below the gate the game keeps its lines.
    #[test]
    fn a_skirmish_relayed_pick_names_the_relay_unit() {
        let said = |epoch: u32| {
            let (st, mut statics) = small_line(5.0, 13.0, epoch);
            statics[0].utility_buffs[0].max_targets = 4;
            let action = Action {
                kind: HOLD, unit: "a".into(), dest: None, shoot: None,
                charge: None, patient: false, split: None, traced: None, teleport: None, };
            let (seams, mut tray) = (Seams { rules_epoch: epoch, ..Seams::default() }, Tray::supplied(Vec::new()));
            resolve_stochastic_tray_on_board(&statics, &st, &action, &crate::terrain::Terrain::default(), seams,
                &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
            tray.all_lines().into_iter().map(|l| l.text).filter(|t| t.starts_with("Extended Buff Range:")).collect::<Vec<_>>()
        };
        let now = crate::acts::CURRENT_RULES_EPOCH;
        assert_eq!(said(now), ["Extended Buff Range: a picks b beyond 12\" with Enhanced Hold the Line Buff, relayed by relay"]);
        assert_eq!(said(now - 1), Vec::<String>::new());
    }
