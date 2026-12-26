use super::*;

    // ---- family 6 — the gap math prices the terrain debuffs a unit CARRIES
    // (`mods::granted_terrain_debuff`, EPOCH_27_TERRAIN_DEBUFF): the carried
    // "Difficult Terrain" caps the priced bands exactly where
    // `mv::step::execute` caps the real move (`reach = band_in.min(6")`,
    // mv/step.rs:691), and the carried "Dangerous Terrain" rides the
    // `dangerous_dice` expectation (one max(1, wounds_max) die per alive
    // mover, wound on a 1 → dice/6) into `best_charge`'s EV. ----

    /// One live grant overlay row — the `ev_move_grants.rs` fixture's own
    /// shape; the debuff reads are name-only (`mods::granted`), so the row
    /// needs nothing but the granted rule's name.
    fn grant_row(rule: &str) -> mods::LiveMod {
        mods::LiveMod {
            hit_mod: 0, casting_mod: 0, morale_mod: 0,
            ap_mod: 0, def_mod: 0, defense_mod: 0,
            move_mod: 0, range_in: 0,
            grants_rule: Rc::from(rule),
            scope: Rc::from(""),
            model: false, attackers: false,
            once: false,
            game: false,
            name: Rc::from(""),
        }
    }

    /// The mover's book: an aof profile whose faction entry fields the
    /// printed band params (the `ev_move_grants.rs` fixture's shape), with
    /// the melee attacks a knob so the dangerous twin can park its raw EV
    /// between the futile bar and the bar plus the loss.
    fn bearer_profile(faction: &str, attacks: i64) -> Profile {
        Profile {
            cost: 0,
            unit_id: "a".into(),
            name: "a".into(),
            quality: 4,
            defense: 4,
            tough: 1,
            wounds_max: vec![1],
            model_count: 1,
            weapons: vec![crate::state::Weapon {
                name: "Fist".into(),
                range: 0.0,
                attacks,
                count: 1,
                ap: 0,
                rules: vec![],
            }],
            special_rules: vec![],
            command_picks: Vec::new(),
            aura_picks: Default::default(),
            caster_value: 0,
            base_radius: 0.0,
            base_shape: String::new(),
            base_w_mm: 0.0,
            base_d_mm: 0.0,
            game_system: "aof".into(),
            faction_folder: faction.into(),
            item_grants: vec![],
            attached_hero_rules: vec![],
            move_bands: MoveBands::default(),
        }
    }

    /// A + B: two IDENTICAL single-model units on side 0 — A (unit 0) carries
    /// the terrain debuff records, B (unit 1) does not. E1/E2 are enemies
    /// parked so the base-edge gap to each side's own mover is exactly
    /// `gap_in` while neither enemy is anywhere near the OTHER mover's gate
    /// range — only the DEBUFF may split the verdicts. Fresh-game fixture:
    /// the statics are built at CURRENT_RULES_EPOCH, never a stamped number.
    fn carried_pair(
        faction: &str, rules: &[&str], gap_in: f64, attacks: i64,
    ) -> (State, Vec<UnitStatic>) {
        let p = bearer_profile(faction, attacks);
        let mut reg = crate::rules::Registries::new(&repo_root());
        // Two builds off the SAME profile+registry: identical stamps, and
        // `UnitStatic` carries no Clone for a reason (its fields are stamped).
        let bearer_a = UnitStatic::build_for(&mut reg, &p, crate::acts::CURRENT_RULES_EPOCH);
        let bearer_b = UnitStatic::build_for(&mut reg, &p, crate::acts::CURRENT_RULES_EPOCH);
        let enemy_ctx = Ctx { quality: 4, defense: 4, tough: 1, models: 1, ..Default::default() };
        let mut st = four_unit_line();
        st.roster = Rc::new(Roster {
            keys: vec!["a".into(), "b".into(), "e1".into(), "e2".into()],
            index: ["a", "b", "e1", "e2"]
                .iter()
                .enumerate()
                .map(|(i, k)| (k.to_string(), i))
                .collect(),
            profile: vec![0, 1, 2, 3],
        });
        st.profiles = Rc::new(Profiles {
            list: vec![p.clone(), p.clone(), p.clone(), p],
            index: HashMap::new(),
        });
        // The line fixture joins B into A — the grant chain would hand A's
        // debuff to B. Both movers stand alone, exactly the brief's pair.
        st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
        st.attached_to = Rc::new(vec![None; 4]);
        // A at 0", E1 a `gap_in` edge gap ahead; B at 40", E2 mirrored. B's
        // distance to E1 (and A's to E2) stays far past every band under test.
        st.positions = vec![
            vec![[0.0, 0.0, 0.0]],
            vec![[40.0 * IN2M, 0.0, 0.0]],
            vec![[(gap_in + 2.0) * IN2M, 0.0, 0.0]],
            vec![[(gap_in + 42.0) * IN2M, 0.0, 0.0]],
        ];
        st.buffs[0] = rules.iter().map(|r| grant_row(r)).collect();
        (
            st,
            vec![
                bearer_a,
                bearer_b,
                UnitStatic { name: "e1".into(), ctx: enemy_ctx, model_count: 1, wounds_max: vec![1], ..Default::default() },
                UnitStatic { name: "e2".into(), ctx: enemy_ctx, model_count: 1, wounds_max: vec![1], ..Default::default() },
            ],
        )
    }

    /// The Difficult twin: A carries the debuff, B does not, otherwise
    /// identical. A's band read is capped at the p.11 6"
    /// (`gate::DIFFICULT_MOVE_CAP_IN`) on both axes — the seam the gate's
    /// charge band, the menu's charge leg and the playout's rush demotion all
    /// read — so A refuses a 10" gap and its best-charge leg never enters,
    /// while the bare twin takes both.
    #[test]
    fn a_carried_difficult_debuff_caps_every_band_read() {
        let (st, statics) = carried_pair("ogres", &["Difficult Terrain"], 10.0, 4);
        let t = crate::terrain::Terrain::default();
        assert_eq!(
            crate::sim::live_bands_of(&statics, &st, 0),
            (6.0, 6.0),
            "the debuffed unit's advance and rush both cap at the p.11 6\""
        );
        assert_eq!(
            crate::sim::live_bands_of(&statics, &st, 1),
            (6.0, 12.0),
            "the bare twin keeps its printed bands"
        );
        assert!(
            crate::gate::charge_illegal_tuned(&st, &statics, &t, 0, 2, 10.0, None, None, true),
            "the capped 6\" charge band cannot cover the 10\" gap"
        );
        assert!(
            !crate::gate::charge_illegal_tuned(&st, &statics, &t, 1, 3, 10.0, None, None, true),
            "the bare twin's printed 12\" band covers the same gap"
        );
        assert_eq!(
            crate::menu::best_charge(&st, &t, &statics, 0, &mut Scratch::default(), crate::menu::Tuning::default(), crate::acts::CURRENT_RULES_EPOCH, None),
            None,
            "the debuffed unit's charge on e1 never enters the menu"
        );
        assert_eq!(
            crate::menu::best_charge(&st, &t, &statics, 1, &mut Scratch::default(), crate::menu::Tuning::default(), crate::acts::CURRENT_RULES_EPOCH, None),
            Some(3),
            "the bare twin takes the same 10\" gap"
        );
    }

    /// The Dangerous twin: the dice the charge's own move will roll price
    /// into `best_charge`'s EV. One model, tough 1 → one die, wound on a 1 →
    /// the loss is 1/6. The single-attack Fist's charging EV (hit 4-or-3+,
    /// wound 4+) lands between the 0.2 futile bar and the bar plus that
    /// loss, so the bare twin's charge enters and the debuffed twin's priced
    /// EV drops under the bar: the only decision a per-unit constant can
    /// move. The bands themselves stay untouched — dangerous never caps.
    #[test]
    fn a_carried_dangerous_debuff_lowers_the_priced_charge_ev() {
        let (st, statics) = carried_pair("ogres", &["Dangerous Terrain"], 2.0, 1);
        let t = crate::terrain::Terrain::default();
        assert_eq!(
            crate::sim::live_bands_of(&statics, &st, 0),
            (6.0, 12.0),
            "dangerous never touches the band read — only the charge EV"
        );
        assert_eq!(
            crate::menu::best_charge(&st, &t, &statics, 0, &mut Scratch::default(), crate::menu::Tuning::default(), crate::acts::CURRENT_RULES_EPOCH, None),
            None,
            "the raw EV minus the dice/6 loss drops under the futile bar"
        );
        assert_eq!(
            crate::menu::best_charge(&st, &t, &statics, 1, &mut Scratch::default(), crate::menu::Tuning::default(), crate::acts::CURRENT_RULES_EPOCH, None),
            Some(3),
            "the bare twin's raw EV clears the bar unchanged"
        );
    }

    /// G4-T10, the table's `_solo_grant_waits_to_be_attacked` twin: a "once" Evasive grant works when its
    /// bearer is ATTACKED, so the bearer's own strike exchange keeps it and the exchange that attacks the
    /// bearer spends it. Below `EPOCH_73_V36` the old spend (the bearer's own strike spends it) stands.
    #[test]
    fn an_attacked_only_once_grant_survives_its_bearers_own_strike_from_epoch_73() {
        let epoch73 = crate::acts::EPOCH_73_V36;
        for (epoch, kept_by_own_strike) in [(epoch73, true), (epoch73 - 1, false)] {
            let (mut st, _statics) = carried_pair("ogres", &[], 8.0, 4);
            let mut row = grant_row("Evasive");
            row.once = true;
            st.buffs[0] = vec![row];
            super::spend_exchange_wounded(&mut st, 0, 2, true, false, false, epoch);
            assert_eq!(
                crate::mods::granted(&st, 0, "Evasive"), kept_by_own_strike,
                "epoch {epoch}: the bearer's own strike keeps an attacked-only grant only from 73"
            );
            if kept_by_own_strike {
                super::spend_exchange_wounded(&mut st, 2, 0, true, false, false, epoch);
                assert!(!crate::mods::granted(&st, 0, "Evasive"), "the exchange that attacks the bearer spends it");
            }
        }
    }

    /// G4-T8, `gate::difficult_capped`: forest under the TARGET's base only (grid
    /// cell x 9..12"), the charger's own 8" leg open. From `EPOCH_73_V36` the cap gate probes to the
    /// contact point and lets the charge through; below 73 it still probes to the target's centre (in
    /// the forest) and caps it. The unit's static epoch is what the gate reads.
    #[test]
    fn the_cap_gate_probes_to_the_contact_point_from_epoch_73() {
        let (st, mut statics) = carried_pair("ogres", &[], 8.0, 4);
        let t = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
            cells: vec![[18.0, 15.0, crate::terrain::FOREST as f64]],
            sandbox: vec![],
            pieces: vec![],
            containers: Vec::new(),
            walls: vec![],
            cell_params: crate::terrain::CellParams {
                table_size_feet: [6.0, 4.0],
                grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0,
                inches_to_meters: IN2M,
            },
            ..Default::default()
        });
        assert_eq!(t.type_at([(10.0 * IN2M) as f32, 0.0, 0.0]), crate::terrain::FOREST, "the target's centre stands in forest");
        assert_eq!(t.type_at([(8.0 * IN2M) as f32, 0.0, 0.0]), crate::terrain::NONE, "the charger's contact point does not");
        assert!(
            !crate::gate::charge_illegal_tuned(&st, &statics, &t, 0, 2, 8.0, None, None, true),
            "from epoch 73 the open leg to the contact point is no capped charge"
        );
        for s in statics.iter_mut() {
            s.rules_epoch = crate::acts::EPOCH_73_V36 - 1;
        }
        assert!(
            crate::gate::charge_illegal_tuned(&st, &statics, &t, 0, 2, 8.0, None, None, true),
            "below 73 the probe still runs to the target's centre"
        );
    }

    /// The charge gate door's clauses (`gate::charge_clauses`, `NmlCore.charge_gate`), each judged on its own: Aircraft,
    /// the caller's band, and the p.11 difficult cap the search gate runs (`charge_illegal_tuned` is the same judge: its
    /// verdict is the OR of the three at the live band). Forest over the whole 8" leg and both 4" doglegs.
    #[test]
    fn the_charge_clauses_judge_aircraft_band_and_the_difficult_cap_on_their_own() {
        use crate::gate::{charge_clauses, ChargeClauses};
        let (mut st, statics) = carried_pair("ogres", &[], 8.0, 4);
        let mut cells = vec![];
        for cx in 15..=18 {
            for cz in 12..=18 {
                cells.push([cx as f64, cz as f64, crate::terrain::FOREST as f64]);
            }
        }
        let t = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
            cells,
            cell_params: crate::terrain::CellParams {
                table_size_feet: [6.0, 4.0],
                grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0,
                inches_to_meters: IN2M,
            },
            ..Default::default()
        });
        let (a, b) = (crate::geom::centre(&st.positions[0]), crate::geom::centre(&st.positions[2]));
        let epoch = crate::acts::CURRENT_RULES_EPOCH;
        let clauses = |st: &State, band: f64, gap: f64| charge_clauses(st, &t, 0, 2, band, gap, a, b, epoch);
        let none = ChargeClauses { aircraft: false, out_of_band: false, difficult: false };
        assert_eq!(clauses(&st, 12.0, 8.0), ChargeClauses { difficult: true, ..none }, "every corridor crosses forest, 8\" > 6\"");
        assert_eq!(clauses(&st, 12.0, 5.0), none, "a gap inside the 6\" cap is never capped");
        assert_eq!(clauses(&st, 7.0, 8.0), ChargeClauses { out_of_band: true, difficult: true, ..none }, "each clause on its own");
        let band = crate::gate::charge_band_in(&st, &statics, 0, 2);
        let c = clauses(&st, band, 8.0);
        assert_eq!(crate::gate::charge_illegal_tuned(&st, &statics, &t, 0, 2, 8.0, None, None, true),
            c.aircraft || c.out_of_band || c.difficult, "one judge with the search gate");
        st.charge_no_difficult[0] = true;
        assert_eq!(clauses(&st, 12.0, 8.0), none, "Strider / Flying ignore difficult terrain");
        st.aircraft[2] = true;
        assert_eq!(clauses(&st, 12.0, 8.0), ChargeClauses { aircraft: true, ..none }, "an Aircraft cannot be charged");
    }

    /// NML-1038, the move-to-point cap (`gate::reach_capped`, `NmlCore.reach_capped`): the corridor runs to the point
    /// itself, not to a contact point - forest only under the far end (x 9..12") caps a 10" move to that spot, while the
    /// charge cap on the same pair (gap 8", contact point at 8") lets the charge through. Within 6" and for Strider / Flying
    /// it never caps.
    #[test]
    fn the_reach_cap_probes_to_the_point_itself() {
        let (mut st, _) = carried_pair("ogres", &[], 8.0, 4);
        let t = crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
            cells: (12..=18).map(|cz| [18.0, cz as f64, crate::terrain::FOREST as f64]).collect(),
            cell_params: crate::terrain::CellParams {
                table_size_feet: [6.0, 4.0],
                grid_rotation_degrees: 0.0,
                grid_size_inches: 3.0,
                inches_to_meters: IN2M,
            },
            ..Default::default()
        });
        let (a, b) = (crate::geom::centre(&st.positions[0]), crate::geom::centre(&st.positions[2]));
        assert!(crate::gate::reach_capped(&st, &t, 0, 10.0, a, b, crate::acts::CURRENT_RULES_EPOCH), "every corridor ends in the forest");
        assert!(!crate::gate::difficult_capped(&st, &t, 0, 8.0, a, b, crate::acts::CURRENT_RULES_EPOCH, true),
            "the charge cap probes to the contact point");
        assert!(!crate::gate::reach_capped(&st, &t, 0, 5.0, a, b, crate::acts::CURRENT_RULES_EPOCH), "within 6\"");
        st.charge_no_difficult[0] = true;
        assert!(!crate::gate::reach_capped(&st, &t, 0, 10.0, a, b, crate::acts::CURRENT_RULES_EPOCH), "Strider / Flying");
    }
