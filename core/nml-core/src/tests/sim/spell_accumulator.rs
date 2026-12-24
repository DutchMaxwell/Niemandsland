use super::*;

    // --- Wave 4 follow-up (port-spell-accumulator, epoch 7) ---
    //
    // "Spell Accumulator": "Gets X accumulator tokens at the start of each
    // round, but can't hold more than 6 tokens at once. Casters from other
    // friendly units within 12" may spend this model's accumulator tokens as
    // if they were their own spell tokens. Friendly casters may only use
    // this rule if this unit isn't Shaken." Table: the battery pool
    // (solo_controller.gd:4520-4548, nearest-first), the Shaken gate
    // (:4556-4565, NML-936), the banking half already ported
    // (`round_start_refresh`'s accumulate branch over the loader's
    // `caster_value` fallback). Core seam: the cast sub-phase's token pool
    // (sim.rs `battery_pool` + the empty-pool fallback). The epoch literals
    // here are 7/6, never `CURRENT_RULES_EPOCH`.

    use crate::rules::{Spell, SpellModifier};

    fn spell() -> Spell {
        Spell {
            needs_los: false,
            name: "bolt".into(),
            status: "modeled".into(),
            threshold: 2,
            range_in: 18.0,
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

    /// Unit 0 = a Caster host with an EMPTY token pool, unit 1 = the battery
    /// 2" away holding 3 tokens (a unit of its OWN — the joined-hero chain is
    /// `caster_of`'s business, never a battery), units 2/3 = enemies at
    /// 12"/9". The spell's threshold (2) is affordable ONLY through the
    /// battery when the caster holds fewer than 2 of its own.
    fn caster_and_battery() -> (State, Vec<UnitStatic>) {
        let mut st = four_unit_line();
        st.casts = vec![0, 3, 0, 0];
        st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
        st.attached_to = Rc::new(vec![None, None, None, None]);
        // Two profile slots — the caster host (0) and the battery (1): the
        // statics vec is indexed BY PROFILE, so unit 1 must map to slot 1.
        let mut list = st.profiles.list.clone();
        let mut bat = list[0].clone();
        bat.caster_value = 2;
        list.push(bat);
        st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
        st.roster = Rc::new(crate::state::Roster {
            keys: st.roster.keys.clone(),
            index: st.roster.index.clone(),
            profile: vec![0, 1, 0, 0],
        });
        let caster = UnitStatic {
            is_caster: true,
            spells: vec![spell()],
            casts_per_round: 2,
            ..Default::default()
        };
        let battery = UnitStatic {
            spell_accumulator: true,
            casts_per_round: 2,
            ..Default::default()
        };
        (st, vec![caster, battery, UnitStatic::default(), UnitStatic::default()])
    }

    fn epoch(e: u32) -> Seams {
        // The fold gate is `caster_of`'s own — the battery leg rides it, so
        // the tests turn the same two seams the cast fold needs on.
        Seams { rules_epoch: e, cast_fold: true, hero_attach: true, ..Seams::default() }
    }

    fn logged_events(st: &State, needle: &str) -> bool {
        st.cast_events.iter().any(|e| e["log"].as_str().map(|l| l.contains(needle)).unwrap_or(false))
    }

    /// The caster's own pool is empty, so ONLY the battery can pay: at epoch
    /// 7 the cast fires, the battery pays, and the draw names itself
    /// (rules-must-log). RED before the port: the empty pool ends the
    /// sub-phase before any battery is read.
    #[test]
    fn an_empty_caster_pool_spends_a_nearby_battery_at_epoch_7() {
        let (mut st, statics) = caster_and_battery();
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(7), None);
        assert!(
            st.casts[1] < 3,
            "epoch 7: the battery pays for the cast (RED before the port): {:?}",
            st.casts
        );
        assert!(
            logged_events(&st, "Spell Accumulator"),
            "rules-must-log: the battery's draw names itself (RED before the port): {:?}",
            st.cast_events
        );
    }

    /// A caster with its OWN tokens still spends those first — the battery
    /// is only drawn on for the remainder.
    #[test]
    fn the_caster_spends_its_own_tokens_before_the_battery() {
        let (mut st, statics) = caster_and_battery();
        st.casts[0] = 1;
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(7), None);
        assert_eq!(st.casts[0], 0, "the caster's own token goes first");
        assert!(logged_events(&st, "Spell Accumulator"), "the remainder rides the battery");
    }

    /// NML-936 door — `shaken_spell_lenders` answers exactly the units the Shaken-battery
    /// predicate takes out of the pool: the fixture's battery while it is Shaken, nobody
    /// while it is steady.
    #[test]
    fn the_shaken_lender_door_matches_the_battery_gate() {
        let (mut st, statics) = caster_and_battery();
        assert!(
            crate::sim::shaken_spell_lenders(&statics, &st, 0).is_empty(),
            "a steady battery still lends: {:?}",
            st.casts
        );
        st.shaken[1] = true;
        let door = crate::sim::shaken_spell_lenders(&statics, &st, 0);
        let internal: Vec<usize> = (0..st.units())
            .filter(|&m| {
                st.player[m] == 0
                    && st.alive[m] > 0
                    && !st.dormant[m]
                    && st.casts[m] > 0
                    && crate::sim::shaken_battery_blocked(&statics[st.roster.profile[m]], st.shaken[m])
            })
            .collect();
        assert_eq!(door, internal, "the door names exactly the battery the pool refuses");
        assert_eq!(door, vec![1], "the fixture's battery is unit 1");
    }

    /// corpus replays byte-exact); a Shaken battery never lends (NML-936);
    /// a battery past 12" is out of the pool.
    #[test]
    fn the_battery_leg_is_inert_below_epoch_7_shaken_or_out_of_reach() {
        let (mut st, statics) = caster_and_battery();
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(6), None);
        assert_eq!(st.casts[1], 3, "epoch 6: the pool is never read");
        assert!(!logged_events(&st, "Spell Accumulator"), "epoch 6: nothing fires, nothing logs");

        let (mut st, statics) = caster_and_battery();
        st.shaken[1] = true;
        cast_phase(&statics, &mut st, 0, &los, epoch(7), None);
        assert_eq!(st.casts[1], 3, "NML-936: a Shaken battery never lends");

        let (mut st, statics) = caster_and_battery();
        st.positions[1] = vec![[13.0 * IN2M, 0.0, 0.0]];
        cast_phase(&statics, &mut st, 0, &los, epoch(7), None);
        assert_eq!(st.casts[1], 3, "past the rule's own 12\": no lend");
    }

    /// Spec "Battery funds a cast": the caster lacks one token and a steady battery holding one token is 12.5"
    /// away by centre and 11.5" by base (GF/AoF Advanced Rulebook v3.6.0 p.5, 0.5" radius bases), so it pays
    /// from `EPOCH_159_CLOSEST_BASE_MEASURING`; the epoch below keeps the centre and nothing is cast.
    #[test]
    fn a_battery_within_twelve_by_base_funds_the_cast_from_epoch_159() {
        use crate::acts::EPOCH_159_CLOSEST_BASE_MEASURING as CLOSEST;
        let board = || {
            let (mut st, statics) = caster_and_battery();
            st.radii = Rc::new(vec![vec![0.5 * IN2M]; st.units()]);
            st.casts[0] = 1;
            st.casts[1] = 1;
            st.positions[1] = vec![[-12.5 * IN2M, 0.0, 0.0]];
            (st, statics)
        };
        let (mut st, statics) = board();
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(CLOSEST), None);
        assert_eq!((st.casts[0], st.casts[1]), (0, 0), "the battery 11.5\" away by base pays the missing token");
        assert!(logged_events(&st, "Spell Accumulator"), "rules-must-log: {:?}", st.cast_events);
        let (mut st, statics) = board();
        cast_phase(&statics, &mut st, 0, &los, epoch(CLOSEST - 1), None);
        assert_eq!((st.casts[0], st.casts[1]), (1, 1), "older records keep the 12.5\" centre: no cast");
    }

    // --- nml_core::sim::cast_payers: who pays a cast's price on the table (a player's or the computer's) ---

    /// Unit 0 casts at a price of 3, unit 1 is the accumulator with 3 tokens, 2" away; `EPOCH_199_MARK_GRANTS` on.
    fn payers(st: &State, statics: &[UnitStatic], ci: usize, epoch_no: u32) -> Option<Vec<(usize, i64)>> {
        crate::sim::cast_payers(statics, st, ci, 3, epoch(epoch_no))
    }

    /// GF / AoF / GFF / AoFS v3.6.1 Spell Accumulator: "Casters from other friendly units within 12\" may spend this model's
    /// accumulator tokens as if they were their own spell tokens." Own tokens first; below 199 the caster pays alone.
    #[test]
    fn the_price_takes_the_own_tokens_first_then_the_accumulator_from_199() {
        let (mut st, statics) = caster_and_battery();
        for (own, on, off) in [
            (0, Some(vec![(0, 0), (1, 3)]), None),
            (1, Some(vec![(0, 1), (1, 2)]), None),
            (3, Some(vec![(0, 3)]), Some(vec![(0, 3)])),
            (5, Some(vec![(0, 3)]), Some(vec![(0, 3)])),
        ] {
            st.casts[0] = own;
            assert_eq!(payers(&st, &statics, 0, 199), on, "own {own} at 199");
            assert_eq!(payers(&st, &statics, 0, 198), off, "own {own} at 198");
        }
        (st.casts[0], st.casts[1]) = (1, 1);
        assert_eq!(payers(&st, &statics, 0, 199), None, "1 + 1 tokens do not pay 3");
    }

    /// Two accumulators: the nearer one lends first, whatever the roster order. RED: the pool in roster order.
    #[test]
    fn the_nearest_accumulator_lends_first() {
        let (mut st, mut statics) = caster_and_battery();
        statics[1].name = "Far".into();
        (st.player[2], st.casts[2]) = (0, 2);
        st.roster = Rc::new(crate::state::Roster { keys: st.roster.keys.clone(), index: st.roster.index.clone(), profile: vec![0, 1, 1, 0] });
        st.positions[0] = vec![[0.0, 0.0, 0.0]];
        st.positions[1] = vec![[8.0 * IN2M, 0.0, 0.0]];
        st.positions[2] = vec![[-4.0 * IN2M, 0.0, 0.0]];
        assert_eq!(payers(&st, &statics, 0, 199), Some(vec![(0, 0), (2, 2), (1, 1)]));
    }

    /// Who does not lend: a Shaken one ("Friendly casters may only use this rule if this unit isn't Shaken"), a dead one, one
    /// in reserve, one of the other side, one past 12", one joined to the caster's own unit ("other friendly units").
    #[test]
    fn who_does_not_lend_for_the_price() {
        type Break = fn(&mut State);
        let cases: [(&str, Break); 6] = [
            ("Shaken", |st| st.shaken[1] = true),
            ("dead", |st| st.alive[1] = 0),
            ("in reserve", |st| st.dormant[1] = true),
            ("of the other side", |st| st.player[1] = 1),
            ("12.5 inches away by base", |st| st.positions[1] = vec![[-13.5 * IN2M, 0.0, 0.0]]),
            ("of the caster's unit", |st| {
                st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
                st.attached_to = Rc::new(vec![None, Some(0), None, None]);
            }),
        ];
        for (what, spoil) in cases {
            let (mut st, statics) = caster_and_battery();
            st.radii = Rc::new(vec![vec![0.5 * IN2M]; st.units()]);
            st.positions[0] = vec![[0.0, 0.0, 0.0]];
            st.positions[1] = vec![[-12.5 * IN2M, 0.0, 0.0]];
            assert!(payers(&st, &statics, 0, 199).is_some(), "11.5 inches away by base: it lends");
            spoil(&mut st);
            assert_eq!(payers(&st, &statics, 0, 199), None, "{what}");
        }
    }

    /// A caster that is a joined Hero: the accumulator is its host's own unit, so it does not lend; another unit's does.
    #[test]
    fn a_joined_caster_takes_no_token_of_its_own_unit() {
        let (mut st, statics) = caster_and_battery();
        st.attached = Rc::new(vec![vec![], vec![0], vec![], vec![]]);
        st.attached_to = Rc::new(vec![Some(1), None, None, None]);
        assert_eq!(payers(&st, &statics, 0, 199), None, "its own unit");
        st.attached = Rc::new(vec![vec![], vec![], vec![0], vec![]]);
        st.attached_to = Rc::new(vec![Some(2), None, None, None]);
        st.player[2] = 0;
        assert_eq!(payers(&st, &statics, 0, 199), Some(vec![(0, 0), (1, 3)]), "another friendly unit");
    }

    // --- A model that is Caster(X) and Spell Accumulator(X) at once: two pools ---

    /// Unit 1 is the accumulator AND a caster: 3 tokens of its own, 1 accumulator token.
    fn caster_and_both() -> (State, Vec<UnitStatic>) {
        let (mut st, mut statics) = caster_and_battery();
        (statics[1].is_caster, statics[1].casts_per_round, statics[1].lends_per_round) = (true, 3, 1);
        (st.casts, st.lends) = (vec![2, 3, 0, 0], vec![0, 1, 0, 0]);
        (st, statics)
    }

    /// Another unit's caster takes the accumulator token and never the model's own spell tokens. RED: a caster never lends.
    #[test]
    fn a_caster_lends_only_its_accumulator_tokens() {
        let (mut st, statics) = caster_and_both();
        assert_eq!(payers(&st, &statics, 0, 199), Some(vec![(0, 2), (1, 1)]));
        assert_eq!(crate::sim::lender_key(&statics, &st, 1), format!("{}+", st.key(1)));
        assert_eq!(payers(&st, &statics, 0, 198), None, "older records: a caster lends nothing");
        st.casts[0] = 1;
        assert_eq!(payers(&st, &statics, 0, 199), None, "1 + 1: its three own tokens stay its own");
        (st.casts[0], st.shaken[1]) = (2, true);
        assert_eq!(payers(&st, &statics, 0, 199), None, "Shaken");
    }

    /// The same two pools, each from the item of another model, `fallen` of them has fallen: the statics are those of the rules left.
    fn two_items(fallen: &str) -> (State, Vec<UnitStatic>) {
        let (mut st, mut statics) = caster_and_both();
        st.command_epoch = 199;
        st.carried_rules = vec![Rc::default(); st.units()];
        st.carried_rules[1] = Rc::new([("Caster".to_string(), 1), ("Spell Accumulator".to_string(), 1)].into());
        let u = &mut statics[1];
        match fallen {
            "Caster" => (u.is_caster, u.casts_per_round, u.lends_per_round) = (false, 1, 0),
            "Spell Accumulator" => (u.spell_accumulator, u.lends_per_round) = (false, 0),
            _ => (),
        }
        (st, statics)
    }

    /// GF / AoF army books 3.6.1, Caster(X) and Spell Accumulator(X) of two models of one unit: each pool ends with its own model.
    /// The caster model fell: what is lent are the accumulator tokens, the spell tokens it left pay nothing, and the round start adds
    /// to the accumulator pool only. The other fell: nothing is lent and its pool gets nothing.
    #[test]
    fn each_of_two_pools_ends_with_its_own_model() {
        let payers = |st: &State, statics: &[UnitStatic], own: i64| {
            let mut st = st.clone();
            st.casts[0] = own;
            payers(&st, statics, 0, 199)
        };
        for (fallen, two, one, round) in [
            ("", Some(vec![(0, 2), (1, 1)]), None, (6, 2)),
            ("Caster", Some(vec![(0, 2), (1, 1)]), None, (3, 2)),
            ("Spell Accumulator", None, None, (6, 1)),
        ] {
            let (mut st, statics) = two_items(fallen);
            assert_eq!((payers(&st, &statics, 2), payers(&st, &statics, 1)), (two.clone(), one), "without the {fallen}");
            if two.is_some() {
                assert_eq!(crate::sim::lender_key(&statics, &st, 1), format!("{}+", st.key(1)), "without the {fallen}");
            }
            st.shaken[1] = true;
            assert_eq!(payers(&st, &statics, 2), None, "Shaken, without the {fallen}");
            crate::rollout::round_start_refresh(&statics, &mut st, 1);
            assert_eq!((st.casts[1], st.lends[1]), round, "without the {fallen}");
            st.command_epoch = 198;
            assert_eq!(crate::sim::own_tokens(&statics, &st, 1), fallen != "Caster", "below 199 only a living caster counts");
        }
    }

    /// The search's cast at a price of 2 with one own token: the accumulator token fills it, and no boost comes from the spell tokens
    /// of the fallen caster.
    #[test]
    fn the_searchs_cast_leaves_the_tokens_of_a_fallen_caster() {
        let (mut st, statics) = two_items("Caster");
        st.casts[0] = 1;
        cast_phase(&statics, &mut st, 0, &[true; 4], epoch(199), None);
        assert_eq!((st.casts[1], st.lends[1]), (3, 0), "{:?}", st.cast_events);
        assert!(logged_events(&st, "Spell Accumulator"), "rules-must-log: {:?}", st.cast_events);
    }

    /// Its own cast spends its spell tokens alone: "Casters from OTHER friendly units".
    #[test]
    fn its_own_cast_takes_no_accumulator_token() {
        let (mut st, statics) = caster_and_both();
        st.casts[0] = 0;
        assert_eq!(payers(&st, &statics, 1, 199), Some(vec![(1, 3)]));
        st.casts[1] = 2;
        assert_eq!(payers(&st, &statics, 1, 199), None);
    }

    /// The round start fills both pools, each up to 6. RED: one pool, the accumulator's X is lost.
    #[test]
    fn the_round_start_fills_both_pools() {
        let (mut st, statics) = caster_and_both();
        for want in [(6, 2), (6, 3), (6, 4), (6, 5), (6, 6), (6, 6)] {
            crate::rollout::round_start_refresh(&statics, &mut st, 1);
            assert_eq!((st.casts[1], st.lends[1]), want);
        }
    }

    /// The door that names the Shaken accumulators names a caster's second pool too, while it holds a token.
    #[test]
    fn a_shaken_second_pool_is_named() {
        let (mut st, statics) = caster_and_both();
        for (shaken, lends, want) in [(true, 1, vec![1]), (false, 1, vec![]), (true, 0, vec![])] {
            (st.shaken[1], st.lends[1]) = (shaken, lends);
            assert_eq!(shaken_spell_lenders(&statics, &st, 0), want, "Shaken {shaken}, {lends} token(s) to lend");
        }
    }

    /// The search's cast at a price of 2: one own token, then the accumulator token; the lender's own tokens only boost.
    #[test]
    fn the_searchs_cast_pays_from_the_accumulator_pool() {
        let (mut st, statics) = caster_and_both();
        st.casts[0] = 1;
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(199), None);
        let boost: i64 = st.cast_events.iter().filter_map(|e| e["boost"].as_i64()).sum();
        assert_eq!((st.casts[0], st.casts[1], st.lends[1]), (0, 3 - boost, 0), "its own tokens boost, they do not pay the price");
        assert!(logged_events(&st, "Spell Accumulator"), "rules-must-log: {:?}", st.cast_events);
    }
