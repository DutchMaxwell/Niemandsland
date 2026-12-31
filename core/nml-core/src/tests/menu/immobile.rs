use super::*;
    use crate::state::{Bands, Mods, MoveBands, Profile, Profiles, Roster};
    use std::collections::HashMap;
    use std::rc::Rc;

    // ---- STANDALONE_SWEEP_A_2026-09-14, row `Immobile` (ledger
    //      proven_vs_read.tsv line 25, proof_kind "none"): the hold-only
    //      ACTION MENU — `forces_hold` keys the exact name (menu.rs:158) and
    //      the menu for a carrier ends after its two holds (menu.rs:739), so
    //      no RUSH/CHARGE/ADVANCE is ever offered. -------

    /// A two-unit state: unit 0 the carrier (the caller's rules), unit 1 an
    /// enemy 8" down the line. The `units_state` shape of the mv tests,
    /// trimmed to what the menu reads.
    fn hold_line(carrier_rules: &[&str]) -> State {
        let n = 2;
        let carrier = Profile {
            cost: 0,
            unit_id: "u".into(),
            name: "Holder".into(),
            quality: 4,
            defense: 4,
            tough: 1,
            wounds_max: vec![],
            model_count: 1,
            weapons: vec![],
            special_rules: carrier_rules.iter().map(|s| s.to_string()).collect(),
            command_picks: Vec::new(),
            aura_picks: Default::default(),
            caster_value: 0,
            base_radius: 0.0,
            base_shape: String::new(),
            base_w_mm: 0.0,
            base_d_mm: 0.0,
            game_system: String::new(),
            faction_folder: String::new(),
            item_grants: vec![],
            attached_hero_rules: vec![],
            move_bands: MoveBands::default(),
        };
        let mut foe = carrier.clone();
        foe.unit_id = "f".into();
        foe.name = "Foe".into();
        foe.special_rules = vec![];
        let profiles = Rc::new(Profiles { list: vec![carrier, foe], index: HashMap::new() });
        let roster = Rc::new(Roster {
            keys: vec!["u0".into(), "u1".into()],
            index: HashMap::new(),
            profile: vec![0, 1],
        });
        let attached: Vec<Vec<usize>> = vec![vec![], vec![]];
        let mut attached_to = vec![None; n];
        for (host, hs) in attached.iter().enumerate() {
            for &h in hs {
                attached_to[h] = Some(host);
            }
        }
        State {
            roster,
            profiles,
            round: 0,
            rounds_total: 1,
            scoring: Rc::from(""),
            objectives: vec![],
            markers_meta: vec![],
            destroy_seq: vec![],
            attacker: 0,
            vp: None,
            vp_flavour: None,
            vp_memo: None,
            cast_events: vec![],
            player: vec![0, 1],
            owner: Vec::new(),
            alive: vec![1; n],
            activated: vec![false; n],
            shaken: vec![false; n],
            fatigued: vec![false; n],
            in_cover: vec![false; n],
            near_terrain: Vec::new(),
            aircraft: vec![false; n],
            dormant: vec![false; n],
            dormant_models: vec![0; n],
            dormant_wounds: vec![Vec::new(); n],
            casts: vec![0; n],
            lends: vec![0; n],
            morale_bonus: vec![0; n],
            ambush_arrived_round: vec![-1; n],
            earliest_arrival_round: vec![-1; n],
            wound_frac: vec![1.0; n],
            wounds: vec![vec![1], vec![1]],
            positions: vec![vec![[0.0, 0.0, 0.0]], vec![[8.0 * IN2M, 0.0, 0.0]]],
            radii: Rc::new(vec![vec![IN2M], vec![IN2M]]),
            base_turns: Rc::new(vec![Vec::new(); n]),
            kits: Vec::new(),
            kit_names: Vec::new(),
            command_epoch: crate::acts::CURRENT_RULES_EPOCH,
            cmd_bearer: Vec::new(),
            cmd_musician: Vec::new(),
            caster_bearer: Vec::new(),
            caster_committed: Vec::new(),
            model_numbers: Vec::new(),
            speed_debuff: Vec::new(),
            bearers: Vec::new(),
            carried_rules: Vec::new(),
            outfits: Rc::default(),
            regiment: Vec::new(),
            mods: vec![Mods::default(); n],
            mods_base: (0..n).map(|_| Rc::new(Mods::default())).collect(),
            attached: Rc::new(attached),
            attached_to: Rc::new(attached_to),
            los: vec![None; n],
            sees_tab: None,
            los_pairs: None,
            bands: vec![Bands::default(); n],
            shroud: vec![None; n],
            charge_no_difficult: vec![false; n],
            charge_probe_r: vec![0.0; n],
            buffs: (0..n).map(|_| Vec::new()).collect(),
            cast_buffs: Vec::new(), beat_buffs: Vec::new(), beat_teleported: Vec::new(), step_offered: Vec::new(), lent_late: Vec::new(), casualty_f32: false,
            vs_mark_round: vec![-1; n],
            hit_and_run_round: vec![-1; n],
            fired_round: vec![-1; n],
            dash_round: vec![-1; n],
            moved_round: vec![-1; n],
            act_moved_round: vec![-1; n],
            delayed_action_round: vec![-1; n],
            coordinate_via_round: vec![-1; n],
            reckless_rolled_round: vec![-1; n],
            reckless_ap_round: vec![-1; n],
            reckless_backfire_round: vec![-1; n],
            versatile_pick_round: vec![-1; n],
            versatile_pick_mode: vec![0; n],
            retreating_strike_round: vec![-1; n],
            mind_control_moved_round: vec![-1; n],
            growth_markers: vec![0; n],
            growth_regenerative_strength: vec![0; n],
            vengeance_markers: vec![0; n],
            growth_round: vec![-1; n],
            growth_strike_round: vec![-1; n],
            second_wind_used: vec![false; n], surprise_attack_used: vec![false; n], teleport_used: vec![false; n],
            reinforcement_used: vec![false; n],
            second_wind_start: Default::default(),
            second_wind_round: -1,
            second_wind_uses: Default::default(),
            walk_ranks: None,
            walk_start: Default::default(),
            sidestep_budget: Default::default(),
            limited_used: Rc::new(vec![Vec::new(); n]),
            piercing_tag_used: vec![false; n],
            piercing_tag_markers: vec![0; n],
            piercing_tag_persistent: vec![false; n],
            piercing_spot_markers: vec![0; n],
            piercing_spot_round: vec![-1; n],
            spot_markers: vec![0; n],
            tag_markers: vec![0; n],
            spot_round: vec![-1; n],
            precision_used: Rc::new(vec![Vec::new(); n]),
            spells_tried: Rc::new(vec![Vec::new(); n]),
            storm_used: Rc::new(vec![Vec::new(); n]),
            feats_used: Rc::new(vec![Vec::new(); n]),
        }
    }

    /// One static per state unit, named like the fixture's own two slots.
    fn menu_statics() -> Vec<UnitStatic> {
        vec![
            UnitStatic {
                ctx: crate::unit::Ctx {
                    quality: 4, defense: 4, tough: 1, models: 1, ..Default::default()
                },
                name: "Holder".into(),
                model_count: 1,
                ..Default::default()
            },
            UnitStatic {
                ctx: crate::unit::Ctx {
                    quality: 4, defense: 4, tough: 1, models: 1, ..Default::default()
                },
                name: "Foe".into(),
                model_count: 1,
                ..Default::default()
            },
        ]
    }

    /// THE NAME READ: `forces_hold` keys "Immobile" (and "Artillery") after a
    /// trim — and nothing else.
    #[test]
    fn forces_hold_keys_the_exact_names() {
        assert!(forces_hold(&["Immobile".to_string()]));
        assert!(forces_hold(&[" Artillery".to_string()]), "the read trims before it matches");
        assert!(!forces_hold(&["Ethereal".to_string()]), "a near-neighbour name must not match");
        assert!(forces_hold(&["Immobile (spell)".to_string()]), "the qualifier form is the rule");
        // NML-1112: a label that merely STARTS with the name is another rule (no such rule exists today; the prefix read would have taken it).
        assert!(!forces_hold(&["Immobile Mark".to_string(), "Artillery Aura".to_string()]), "a bare prefix is not the rule");
        assert!(!forces_hold_at(&["Immobile Mark".to_string()], crate::acts::EPOCH_73_V36), "nor at 3.6");
    }

    /// THE MENU: an Immobile carrier's candidates end after the holds — no
    /// RUSH, no CHARGE, no ADVANCE is ever offered (p.13: Hold actions only).
    #[test]
    fn an_immobile_carriers_menu_ends_after_the_holds() {
        let st = hold_line(&["Immobile"]);
        let statics = menu_statics();
        let mut sc = Scratch::default();
        let menu = candidates_tuned(
            &st, &Terrain::default(), &statics, 0, &mut sc, Tuning::default(),
        );
        assert!(
            menu.iter().all(|c| c.kind == HOLD),
            "Immobile may only Hold — the menu must end after its holds: {:?}",
            menu
        );
    }

    /// The control: the same line WITHOUT the rule offers a move, so the
    /// hold-only leg above is not vacuous.
    #[test]
    fn the_same_line_without_the_rule_offers_a_move() {
        let st = hold_line(&[]);
        let statics = menu_statics();
        let mut sc = Scratch::default();
        let menu = candidates_tuned(
            &st, &Terrain::default(), &statics, 0, &mut sc, Tuning::default(),
        );
        assert!(
            menu.iter().any(|c| c.kind != HOLD),
            "the control must offer a move: {:?}",
            menu
        );
    }
