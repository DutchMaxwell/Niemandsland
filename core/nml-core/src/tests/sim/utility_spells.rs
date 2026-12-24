use super::*;

    // --- Wave 6 (port-caster-utility, analysis/CASTER_SEAM_2026-09-14.md row 5 + port 3) ---
    //
    // The cast sub-phase refused every "utility"-kind spell ("an effect kind
    // the sim has no arithmetic for", sim::pick_cast): all 56 castable
    // instances across the five spells_mechanics maps burned their pick and
    // their tokens for nothing, so the net learned those spells as wasted
    // casts. From EPOCH_52_UTILITY_SPELLS the MAPPED archetypes
    // (`spell.rs::utility_archetype_of` — the terrain-hazard grants, the
    // fatigue-on-failed-morale flag and the attacker-side AP records, 47 of
    // the 56 instances) land; the 9 unmapped ones (charging-scoped AP,
    // forced displacement) still skip. The epoch literals here are 51/50/48,
    // never `CURRENT_RULES_EPOCH`.

    use crate::rules::Spell;

    fn utility_spell(name: &str) -> Spell {
        Spell {
            name: name.into(),
            status: "castable".into(),
            threshold: 1,
            range_in: 18.0,
            target_count: 1,
            effect_kind: "utility".into(),
            ..Default::default()
        }
    }

    /// The caster_boost harness shape: unit 0 = a lone Caster holding 2
    /// tokens with ONE utility spell; the enemies sit at 12" (unit 2) and
    /// 9" (unit 3, the nearest — a utility EV prices at 0, so the pick takes
    /// the nearest exactly like a debuff's).
    fn utility_line(name: &str) -> (State, Vec<UnitStatic>) {
        let mut st = four_unit_line();
        st.casts = vec![2, 0, 0, 0];
        st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
        st.attached_to = Rc::new(vec![None, None, None, None]);
        st.wounds = vec![vec![1], vec![1], vec![9], vec![9]];
        let mut list = st.profiles.list.clone();
        list.extend_from_slice(&[list[0].clone(), list[0].clone(), list[0].clone()]);
        st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
        st.roster = Rc::new(crate::state::Roster {
            keys: st.roster.keys.clone(),
            index: st.roster.index.clone(),
            profile: vec![0, 1, 2, 3],
        });
        let caster = UnitStatic {
            is_caster: true,
            spells: vec![utility_spell(name)],
            casts_per_round: 2,
            ..UnitStatic::default()
        };
        (st, vec![caster, UnitStatic::default(), UnitStatic::default(), UnitStatic::default()])
    }

    fn epoch(e: u32) -> Seams {
        Seams { rules_epoch: e, cast_fold: true, hero_attach: true, ..Seams::default() }
    }

    /// THE BOTH-LEGS TEST. NEW leg — epoch 51: the mapped utility spell is
    /// picked and the terrain-hazard grant lands on the nearest enemy (the
    /// move path's own `mods::granted_terrain_debuff` read consumes it).
    /// OLD legs — epoch 50 (the epoch immediately below this bump at rebase
    /// time, the greatsergeant leg in flight) and epoch 48 (this branch's
    /// base): the kind filter still refuses every utility spell, nothing
    /// lands and the purse is untouched. RED before the port: the 51 leg
    /// still skipped the kind.
    #[test]
    fn cursed_stride_marks_the_target_at_52_and_nothing_at_51_50_or_48() {
        // epoch 52.
        let (mut st, statics) = utility_line("Cursed Stride");
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(52), None);
        assert!(
            st.buffs[3].iter().any(|r| &*r.grants_rule == "Dangerous Terrain"),
            "epoch 52: the Dangerous Terrain grant lands on the nearest enemy: {:?}",
            st.buffs[3]
        );

        // epoch 51 — the old leg at rebase time (EPOCH_51_CASTER_INTERFERENCE;
        // no opposing casters here, so the interference pool is empty).
        let (mut st, statics) = utility_line("Cursed Stride");
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(51), None);
        assert!(
            st.buffs[3].is_empty(),
            "epoch 51: the kind filter refuses the utility spell"
        );
        assert_eq!(st.casts[0], 2, "epoch 51: the purse is untouched");

        // epoch 50 — the leg before the interference bump.
        let (mut st, statics) = utility_line("Cursed Stride");
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(50), None);
        assert!(
            st.buffs[3].is_empty(),
            "epoch 50: the kind filter refuses the utility spell"
        );
        assert_eq!(st.casts[0], 2, "epoch 50: the purse is untouched");

        // epoch 48 — the epoch immediately below this branch's base.
        let (mut st, statics) = utility_line("Cursed Stride");
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(48), None);
        assert!(
            st.buffs[3].is_empty(),
            "epoch 48: the kind filter refuses the utility spell"
        );
    }

    /// The fatigue archetype — "must take a morale test. If failed, it
    /// becomes fatigued" — stamps the same flag `tray_fatigue_debuff` writes,
    /// at cast success (the Quality die is not re-rolled in the expectation
    /// path, the same land-whole shape every spell grant rides). The 48 twin
    /// pins the kind filter.
    #[test]
    fn searing_heat_fatigues_the_target_at_52_and_nothing_at_48() {
        let (mut st, statics) = utility_line("Searing Heat");
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(52), None);
        assert!(
            st.fatigued[3],
            "epoch 52: the forced-morale spell fatigues the nearest enemy"
        );

        let (mut st, statics) = utility_line("Searing Heat");
        let los = vec![true; st.units()];
        cast_phase(
            &statics,
            &mut st,
            0,
            &los,
            Seams { rules_epoch: 48, cast_fold: true, hero_attach: true, ..Seams::default() },
            None,
        );
        assert!(!st.fatigued[3], "epoch 48: the kind filter refuses the utility spell");
    }

    /// The attacker-side AP archetype — "which loses AP(1) when shooting
    /// once" — the exact shape the Piercing Debuff row already rides
    /// (`ctx_live`'s Role::Ap net, dice's `att.ap_mod` fold). The 48 twin.
    #[test]
    fn corrode_weapons_stamps_the_enemy_shooting_ap_row_at_52_and_nothing_at_48() {
        let (mut st, statics) = utility_line("Corrode Weapons");
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(52), None);
        assert!(
            st.buffs[3].iter().any(|r| r.ap_mod == -1 && &*r.scope == "shooting"),
            "epoch 52: the enemy's own shooting attacks lose AP(+1) (the Role::Ap row): {:?}",
            st.buffs[3]
        );

        let (mut st, statics) = utility_line("Corrode Weapons");
        let los = vec![true; st.units()];
        cast_phase(
            &statics,
            &mut st,
            0,
            &los,
            Seams { rules_epoch: 48, cast_fold: true, hero_attach: true, ..Seams::default() },
            None,
        );
        assert!(st.buffs[3].is_empty(), "epoch 48: the kind filter refuses the utility spell");
    }

    /// A FRIENDLY utility takes the caster's unit (the buff convention): the
    /// Elemental Form record lands on unit 0, nowhere else.
    #[test]
    fn elemental_form_arms_the_casters_own_melee_ap_at_52() {
        let (mut st, statics) = utility_line("Elemental Form");
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(52), None);
        assert!(
            st.buffs[0].iter().any(|r| r.ap_mod == 1 && &*r.scope == "melee"),
            "epoch 52: the caster's own unit carries the melee AP(+1) record: {:?}",
            st.buffs[0]
        );
        assert!(st.buffs[3].is_empty(), "no enemy record — the spell targets the friendly side");
    }

    /// Corrode Weapons, Elemental Form and Psy-Emowerment at the table (`EPOCH_186_TRAY_AP_ONCE`): the tray cast leaves on
    /// each picked unit the own-weapon AP once-record `spell::utility_ap_once` names; the table's record (`mods::spell_record`
    /// over a `TableMod` carrying `ap_mod`) exists and captures back to the same `LiveMod`. Corrode's record is read and spent by
    /// the unit's next shooting only (named), never by its melee; one below the gate nothing lands.
    #[test]
    fn the_ap_once_spells_land_their_record_at_the_table_from_their_pending_epoch() {
        let e = crate::acts::EPOCH_186_TRAY_AP_ONCE;
        let cast = crate::activation::CastInput::default();
        for (name, ap, scope) in [("Corrode Weapons", -1, "shooting"), ("Elemental Form", 1, "melee"), ("Psy-Emowerment", 1, "")] {
            let spell = utility_spell(name);
            let (mut st, _) = utility_line(name);
            tray_spell_effect(&mut st, &[2, 3], &cast, &spell, e);
            let want = mods::LiveMod {
                hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: ap, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: 0,
                grants_rule: Rc::from(""), scope: Rc::from(scope), model: false, attackers: false, once: true, game: false, name: Rc::from(name),
            };
            assert_eq!((st.buffs[2].clone(), st.buffs[3].clone()), (vec![want.clone()], vec![want.clone()]), "{name}: one record each");
            let table = mods::TableMod { spell: name.into(), ap_mod: ap, scope: scope.into(), duration: "once".into(), ..Default::default() };
            let rec = mods::spell_record(table, String::new(), "once".into(), false, false, e).expect("the table keeps an AP-only record");
            assert_eq!(rec.fields.ap_mod, ap, "{name}");
            let json = format!(r#"{{"spell":"{name}","ap_mod":{ap},"scope":"{scope}","duration":"once"}}"#);
            let captured: crate::io::PlainBuff = serde_json::from_str(&json).unwrap();
            assert_eq!(captured.to_live_mod(e), want, "{name}: the table's record captures to the core's");
            let (mut below, _) = utility_line(name);
            tray_spell_effect(&mut below, &[2, 3], &cast, &spell, e - 1);
            assert!(below.buffs[2].is_empty() && below.buffs[3].is_empty(), "{name}: below {e} nothing lands");
        }
        let (mut st, statics) = utility_line("Corrode Weapons");
        tray_spell_effect(&mut st, &[2], &cast, &utility_spell("Corrode Weapons"), e);
        let melee = ctx_live(Ctx::default(), &statics, &st, 2, true, e);
        assert_eq!((melee.ap_mod, melee.spell_ap_name), (0, ""), "melee neither reads it");
        mods::spend_once(&mut st, 2, &[mods::Role::Ap], true);
        assert_eq!(st.buffs[2].len(), 1, "nor spends it");
        let volley = ctx_live(Ctx::default(), &statics, &st, 2, false, e);
        assert_eq!((volley.ap_mod, volley.spell_ap_name), (-1, "Corrode Weapons"), "the next volley reads it, named");
        mods::spend_once(&mut st, 2, &[mods::Role::Ap], false);
        assert!(st.buffs[2].is_empty(), "and the volley spends it");
    }

    /// The 9 unmapped instances stay skipped: charging-scoped AP (the
    /// ledger's scope reader refuses "charging" records — the GDScript's own
    /// v1 limitation); the forced 6" displacements (Deep Hypnosis,
    /// Seductive Invocation) map from `EPOCH_169_MORALE_TEST_SPELLS` only
    /// and stay off below it (`UtilityArchetype::on_at`). Both
    /// spellings of the shadow_leagues entry map (the committed map carries
    /// the book's own "Psy-Emowerment").
    #[test]
    fn the_unmapped_names_stay_unmapped() {
        // Berserker Frenzy maps from `EPOCH_182_GFF_MELEE_MARK`: one below, a landed cast leaves nothing on the board.
        let (mut st, statics) = utility_line("Berserker Frenzy");
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(crate::acts::EPOCH_182_GFF_MELEE_MARK - 1), None);
        assert!(st.buffs.iter().all(|b| b.is_empty()), "Berserker Frenzy below its gate: {:?}", st.buffs);
        assert!(crate::spell::utility_archetype_of("Furious Frenzy").is_none());
        for name in ["Deep Hypnosis", "Seductive Invocation"] {
            let a = crate::spell::utility_archetype_of(name).expect("mapped from the morale-test spells epoch");
            assert!(!a.on_at(crate::acts::EPOCH_169_MORALE_TEST_SPELLS - 1), "{name} stays off below epoch 169");
            assert!(a.on_at(crate::acts::CURRENT_RULES_EPOCH), "{name} lands at the live epoch");
        }
        assert!(crate::spell::utility_archetype_of("Psy-Emowerment").is_some());
        assert!(crate::spell::utility_archetype_of("Psy-Empowerment").is_some());
    }

    /// The release of the rules epochs 182-199: a game recorded at 181 replays Berserker Frenzy without an effect, a new
    /// game at 199 marks an enemy unit with it.
    #[test]
    fn a_recorded_berserker_frenzy_keeps_no_mark_and_a_new_game_marks_an_enemy() {
        let marks = |e: u32| {
            let (mut st, statics) = utility_line("Berserker Frenzy");
            let los = vec![true; st.units()];
            cast_phase(&statics, &mut st, 0, &los, epoch(e), None);
            st.buffs.iter().map(Vec::len).sum::<usize>()
        };
        assert_eq!(marks(crate::acts::EPOCH_182_GFF_MELEE_MARK - 1), 0, "a recording at 181");
        assert!(marks(crate::acts::EPOCH_199_MARK_GRANTS) > 0, "a new game at 199");
    }

    /// GF v3.6.1 DAO Union / AoF v3.6.1 Dragon Empire: from `EPOCH_170_MARKED_TARGET_SPELLS`, Coordinated Aggression and
    /// Ancestral Guidance leave an attackers-side once-record ("AP(+1) when shooting" / "Indirect weapons") on the picked
    /// enemy unit; one below they are cast without an effect and the target keeps nothing.
    #[test]
    fn the_marked_target_spells_mark_the_enemy_from_the_pending_epoch_only() {
        let e = crate::acts::EPOCH_170_MARKED_TARGET_SPELLS;
        let live = crate::acts::CURRENT_RULES_EPOCH;
        for (name, grant) in [("Coordinated Aggression", crate::spell::MARK_AP_SHOOTING),
                ("Ancestral Guidance", crate::spell::MARK_INDIRECT_WEAPONS)] {
            let (mut st, statics) = utility_line(name);
            let los = vec![true; st.units()];
            cast_phase(&statics, &mut st, 0, &los, epoch(live), None);
            assert!(st.buffs[3].iter().any(|r| r.attackers && r.once && &*r.grants_rule == grant && &*r.scope == "shooting"
                && &*r.name == name), "{name} at {live}: {:?}", st.buffs[3]);
            let (mut st, statics) = utility_line(name);
            cast_phase(&statics, &mut st, 0, &los, epoch(e - 1), None);
            assert!(st.buffs.iter().all(|b| b.is_empty()), "{name} below {e}: no record: {:?}", st.buffs);
        }
    }

    // --- 3.6.1 utility token-drain spells (EPOCH_168_SPELL_TOKEN_DRAIN) ---
    //
    // Shifting Form (Change Disciples / Daemons of Change / Giant Tribes & Titan Lords Change Disciples),
    // Aether-Cloud Rune (Sky-City Dwarves), Burn the Heretic (Blessed Sisters): enemy unit within 18" and
    // LoS loses 2 spell tokens in total (host first, then living joined heroes in join order, floor 0), and
    // the target cannot spend those 2 tokens at risk to interfere (excess tokens beyond those 2 remain
    // spendable; other enemy casters interfere normally).

    fn drain_line(spell_name: &str) -> (State, Vec<UnitStatic>) {
        let (mut st, mut statics) = utility_line(spell_name);
        statics[0].name = "Change Sorcerer".into();
        statics[2].name = "Far Enemy Caster".into();
        statics[2].is_caster = true;
        statics[2].casts_per_round = 3;
        statics[3].name = "Near Enemy Caster".into();
        statics[3].is_caster = true;
        statics[3].casts_per_round = 3;
        st.casts = vec![2, 0, 0, 3];
        (st, statics)
    }

    /// Per-spell RED-first test 1: Shifting Form drains 2 tokens once (never 3x across D3 faces) at
    /// EPOCH_168_SPELL_TOKEN_DRAIN, logs who lost how many, stays skipped below epoch 168,
    /// and never hijacks the aofr 3.5 debuff version of the same name.
    #[test]
    fn shifting_form_drains_two_tokens_at_pending_epoch_and_none_below() {
        use crate::acts::EPOCH_168_SPELL_TOKEN_DRAIN as DRAIN;
        let live = crate::acts::CURRENT_RULES_EPOCH;
        let (mut st, statics) = drain_line("Shifting Form");
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(live), None);
        // Near enemy caster (unit 3) held 3 tokens: 1 excess token spent on interference, 2 drained -> 0.
        // Without excess interference (target holding 2): 0 interference, 2 drained -> 0.
        assert_eq!(st.casts[3], 0, "Shifting Form drains the 2 reserved tokens after the 1 excess counter");
        let logs: Vec<&str> = st.cast_events.iter().filter_map(|e| e.get("log").and_then(|v| v.as_str())).collect();
        assert!(
            logs.iter().any(|l| l.contains("Shifting Form") && l.contains("Near Enemy Caster") && l.contains("2 spell tokens")),
            "battle log must name spell, victim, and count: {logs:?}"
        );

        // Single target holding 5 tokens (no interference seam — epoch below 51 doesn't apply, so check
        // exact single drain by setting target to 5 and measuring interference + drain <= 5, specifically
        // at most 2 drained, not 6 across 3 D3 faces):
        let (mut st5, statics5) = drain_line("Shifting Form");
        st5.casts = vec![2, 0, 0, 5];
        cast_phase(&statics5, &mut st5, 0, &los, epoch(live), None);
        let inter_spent: i64 = st5.cast_events.iter()
            .find_map(|e| e.get("interference").and_then(|v| v.as_i64()))
            .unwrap_or(0);
        assert_eq!(
            5 - inter_spent - st5.casts[3], 2,
            "Shifting Form must drain exactly 2 tokens once per cast_phase, never 6 across D3 faces (inter={inter_spent}, left={})",
            st5.casts[3]
        );

        // Old legs: DRAIN - 1 and epoch 166 stay byte-exact (skipped, purse untouched).
        for old_ep in [DRAIN - 1, crate::acts::EPOCH_166_BRACE_STACKS] {
            let (mut st_old, statics_old) = drain_line("Shifting Form");
            cast_phase(&statics_old, &mut st_old, 0, &los, epoch(old_ep), None);
            assert_eq!(st_old.casts[3], 3, "epoch {old_ep}: Shifting Form must not drain below epoch 168");
            assert_eq!(st_old.casts[0], 2, "epoch {old_ep}: caster purse untouched below epoch 168");
            assert!(st_old.cast_events.is_empty(), "epoch {old_ep}: no cast event below epoch 168");
        }
    }

    /// Per-spell RED-first test 2: Aether-Cloud Rune drains and floors at 0 (1 -> 0 and 0 -> 0) and logs both.
    #[test]
    fn aether_cloud_rune_drains_with_zero_floor_and_logs() {
        use crate::acts::EPOCH_168_SPELL_TOKEN_DRAIN as DRAIN;
        let live = crate::acts::CURRENT_RULES_EPOCH;
        let los = vec![true; 4];

        // Target holding 1 token -> loses 1, floors at 0.
        let (mut st, statics) = drain_line("Aether-Cloud Rune");
        st.casts = vec![2, 0, 0, 1];
        cast_phase(&statics, &mut st, 0, &los, epoch(live), None);
        assert_eq!(st.casts[3], 0, "Aether-Cloud Rune floors at 0 from 1 token");
        let logs: Vec<&str> = st.cast_events.iter().filter_map(|e| e.get("log").and_then(|v| v.as_str())).collect();
        assert!(
            logs.iter().any(|l| l.contains("Aether-Cloud Rune") && l.contains("Near Enemy Caster") && l.contains("1 spell token")),
            "battle log names 1 lost token: {logs:?}"
        );

        // Target holding 0 tokens -> stays 0, logs no spell tokens to lose.
        let (mut st0, statics0) = drain_line("Aether-Cloud Rune");
        st0.casts = vec![2, 0, 0, 0];
        cast_phase(&statics0, &mut st0, 0, &los, epoch(live), None);
        assert_eq!(st0.casts[3], 0, "Aether-Cloud Rune stays at 0");
        let logs0: Vec<&str> = st0.cast_events.iter().filter_map(|e| e.get("log").and_then(|v| v.as_str())).collect();
        assert!(
            logs0.iter().any(|l| l.contains("Aether-Cloud Rune") && l.contains("no spell tokens")),
            "battle log names zero-token outcome: {logs0:?}"
        );

        // Below epoch 168: untouched.
        let (mut st_old, statics_old) = drain_line("Aether-Cloud Rune");
        st_old.casts = vec![2, 0, 0, 2];
        cast_phase(&statics_old, &mut st_old, 0, &los, epoch(DRAIN - 1), None);
        assert_eq!(st_old.casts[3], 2, "below epoch 168: target untouched");
        assert_eq!(st_old.casts[0], 2, "below epoch 168: caster untouched");
    }

    /// Per-spell RED-first test 3: Burn the Heretic splits 2 total across a joined unit (host first, then
    /// living joined heroes in join order, skipping dead heroes, floor 0) and names each drained member.
    #[test]
    fn burn_the_heretic_drains_host_first_then_living_joined_heroes() {
        let live = crate::acts::CURRENT_RULES_EPOCH;
        // Part A: host caster (unit 2, 1 token) + dead joined hero (unit 1, stale 2 tokens, skipped)
        // + living joined hero A (unit 3, 1 token) -> total living = 2 (no excess interference).
        let (mut st, mut statics) = drain_line("Burn the Heretic");
        st.player[1] = 1;
        st.alive[1] = 0;
        st.wounds[1] = vec![0];
        st.positions[1] = st.positions[2].clone();
        st.positions[3] = st.positions[2].clone();
        statics[1].name = "Fallen Hero".into();
        statics[1].is_caster = true;
        statics[2].name = "Host Psyker".into();
        statics[2].is_caster = true;
        statics[3].name = "Joined Hero A".into();
        statics[3].is_caster = true;
        st.casts = vec![2, 2, 1, 1];
        st.attached = Rc::new(vec![vec![], vec![], vec![1, 3], vec![]]);
        st.attached_to = Rc::new(vec![None, Some(2), None, Some(2)]);

        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(live), None);
        assert_eq!(st.casts[2], 0, "Host Psyker loses its 1 token first");
        assert_eq!(st.casts[1], 2, "dead joined hero is skipped");
        assert_eq!(st.casts[3], 0, "first living joined hero loses the remaining 1 token");
        let logs: Vec<&str> = st.cast_events.iter().filter_map(|e| e.get("log").and_then(|v| v.as_str())).collect();
        assert!(
            logs.iter().any(|l| l.contains("Burn the Heretic")
                && l.contains("Host Psyker loses 1 spell token")
                && l.contains("Joined Hero A loses 1 spell token")),
            "battle log names each drained member and amount: {logs:?}"
        );

        // Part B: non-caster host (unit 2, 0 tokens) + two living joined caster heroes in join order
        // (unit 1 = Hero A holding 1, unit 3 = Hero B holding 2 -> 1 excess spent by Hero B on interference,
        // then Hero A loses 1 and Hero B loses 1 in join order).
        let (mut st2, mut statics2) = drain_line("Burn the Heretic");
        st2.player[1] = 1;
        st2.alive[1] = 1;
        st2.wounds[1] = vec![1];
        st2.positions[1] = st2.positions[2].clone();
        st2.positions[3] = st2.positions[2].clone();
        statics2[2].name = "Non-Caster Host".into();
        statics2[2].is_caster = false;
        statics2[1].name = "Joined Hero A".into();
        statics2[1].is_caster = true;
        statics2[3].name = "Joined Hero B".into();
        statics2[3].is_caster = true;
        st2.casts = vec![2, 1, 0, 2];
        st2.attached = Rc::new(vec![vec![], vec![], vec![1, 3], vec![]]);
        st2.attached_to = Rc::new(vec![None, Some(2), None, Some(2)]);
        cast_phase(&statics2, &mut st2, 0, &los, epoch(live), None);
        assert_eq!(st2.casts[1], 0, "Joined Hero A loses 1 in join order");
        assert_eq!(st2.casts[3], 0, "Joined Hero B spends 1 excess + loses 1");
        let logs2: Vec<&str> = st2.cast_events.iter().filter_map(|e| e.get("log").and_then(|v| v.as_str())).collect();
        assert!(
            logs2.iter().any(|l| l.contains("Burn the Heretic")
                && l.contains("Joined Hero A loses 1 spell token")
                && l.contains("Joined Hero B loses 1 spell token")),
            "join-order split across non-caster host's living heroes logs both: {logs2:?}"
        );
    }

    /// Target selection & interference reservation:
    /// - prefers an enemy caster holding tokens over a closer 0-token unit;
    /// - target holding 2 cannot spend those 2 to interfere;
    /// - target holding 3 spends ONLY 1 excess token to interfere, then loses the remaining 2;
    /// - another enemy caster within 18" interferes normally while the target's 2 tokens stay reserved.
    #[test]
    fn token_drain_picks_caster_target_and_enforces_q2_interference_reservation() {
        use crate::acts::CURRENT_RULES_EPOCH as DRAIN;
        let los = vec![true; 4];

        // 1) Target selection: unit 3 at 9" has 0 tokens (non-caster), unit 2 at 12" is a caster holding 2.
        let (mut st, mut statics) = drain_line("Shifting Form");
        statics[3].is_caster = false;
        st.casts = vec![2, 0, 2, 0];
        cast_phase(&statics, &mut st, 0, &los, epoch(DRAIN), None);
        assert_eq!(st.casts[2], 0, "picks enemy caster at 12\" over 0-token unit at 9\" and drains its 2 tokens");
        let inter_0 = st.cast_events.iter()
            .find_map(|e| e.get("interference").and_then(|v| v.as_i64()))
            .unwrap_or(-1);
        assert_eq!(inter_0, 0, "target holding 2 tokens may not spend them to interfere");

        // 2) Target holding 3 tokens (unit 3 at 9"): reserves 2, interferes with 1 excess token, then loses 2 -> 0.
        let (mut st3, statics3) = drain_line("Shifting Form");
        st3.casts = vec![2, 0, 0, 3];
        cast_phase(&statics3, &mut st3, 0, &los, epoch(DRAIN), None);
        let inter_1 = st3.cast_events.iter()
            .find_map(|e| e.get("interference").and_then(|v| v.as_i64()))
            .unwrap_or(-1);
        assert_eq!(inter_1, 1, "target holding 3 tokens may interfere with its 1 excess token beyond the 2 at risk");
        assert_eq!(st3.casts[3], 0, "target loses 1 to interference + 2 to drain = 0 left");

        // 3) Target (unit 3 at 9") holds 2 tokens + second enemy caster (unit 2 at 12") holds 2 tokens:
        //    target spends 0, second enemy caster interferes normally (spends 2), target loses its 2 tokens.
        let (mut st_other, statics_other) = drain_line("Shifting Form");
        st_other.casts = vec![2, 0, 2, 2];
        cast_phase(&statics_other, &mut st_other, 0, &los, epoch(DRAIN), None);
        let inter_other = st_other.cast_events.iter()
            .find_map(|e| e.get("interference").and_then(|v| v.as_i64()))
            .unwrap_or(-1);
        assert!(inter_other > 0, "other enemy caster within 18\" interferes normally (inter={inter_other})");
        assert_eq!(st_other.casts[2], 2 - inter_other, "interference comes from the other enemy caster");
        assert_eq!(st_other.casts[3], 0, "target loses its 2 reserved tokens to the drain");
    }

    /// GF: Firefight v3.6.1 Berserker Clans, Berserker Frenzy (`EPOCH_182_GFF_MELEE_MARK`): a constructed melee mark
    /// carries its own gate and a melee scope, while the two epoch-170 marks keep their gate and their shooting scope.
    #[test]
    fn a_constructed_melee_mark_is_scoped_to_melee_from_its_own_epoch() {
        let melee = crate::spell::MARK_AP_MELEE;
        let e = crate::acts::EPOCH_182_GFF_MELEE_MARK;
        let rec = mark_vs_record("Berserker Frenzy", melee);
        assert!(rec.attackers && rec.once && &*rec.grants_rule == melee, "{rec:?}");
        assert_eq!(&*rec.scope, "melee", "the melee mark must not take the shooting default");
        let a = crate::spell::UtilityArchetype::MarkVs { grant: melee };
        assert_eq!(a.since_epoch(), e);
        assert!(!a.on_at(e - 1) && a.on_at(e), "the melee mark lands from {e} only");
        assert_ne!(melee, "AP(+1) in melee", "the epoch-94 Piercing Fighting Mark key stays its own");
        let old = crate::acts::EPOCH_170_MARKED_TARGET_SPELLS;
        for grant in [crate::spell::MARK_AP_SHOOTING, crate::spell::MARK_INDIRECT_WEAPONS] {
            assert_eq!(&*mark_vs_record("x", grant).scope, "shooting", "{grant}");
            let a = crate::spell::UtilityArchetype::MarkVs { grant };
            assert_eq!(a.since_epoch(), old, "{grant}");
            assert!(a.on_at(crate::acts::EPOCH_52_UTILITY_SPELLS), "{grant}: the activation keeps the callers' gate");
        }
        assert_eq!(crate::spell::marked_target_grant("Coordinated Aggression", old), crate::spell::MARK_AP_SHOOTING);
        assert_eq!(crate::spell::marked_target_grant("Ancestral Guidance", old - 1), "");
    }

    /// `EPOCH_182_GFF_MELEE_MARK`: a Berserker Frenzy mark planted on the enemy is read by the next friendly melee
    /// against it (`ctx_live_vs`, named by its spell), never by a volley and never below the gate; a volley's exchange
    /// leaves it waiting, the first melee exchange spends it, and nothing reads it after.
    #[test]
    fn a_planted_melee_mark_serves_the_next_friendly_melee_once() {
        let e = crate::acts::EPOCH_182_GFF_MELEE_MARK;
        let melee_key = crate::spell::MARK_AP_MELEE;
        let (mut st, statics) = utility_line("Berserker Frenzy");
        st.buffs[3].push(mark_vs_record("Berserker Frenzy", melee_key));
        let read = |st: &State, melee: bool, epoch: u32| {
            crate::sim::ctx_live_vs(ctx_of(&statics[0], st, 0), &statics, st, 0, 3, melee, epoch)
        };
        let m = read(&st, true, e);
        assert!(m.pierce_melee_grant && m.pierce_melee_from == "Berserker Frenzy", "the melee reads and names the mark");
        let v = read(&st, false, e);
        assert!(!v.pierce_melee_grant && !v.pierce_shooting_grant && v.pierce_shooting_from.is_empty(), "a volley reads nothing");
        assert!(!read(&st, true, e - 1).pierce_melee_grant, "below the gate nothing reads it");
        let waiting = |st: &State| st.buffs[3].iter().filter(|r| &*r.grants_rule == melee_key).count();
        spend_exchange(&mut st, 0, 3, false);
        assert_eq!(waiting(&st), 1, "a volley at the marked unit does not spend the melee mark");
        spend_exchange(&mut st, 0, 3, true);
        assert_eq!(waiting(&st), 0, "the first melee exchange spends it");
        assert!(!read(&st, true, e).pierce_melee_grant, "once: the next melee reads nothing");
    }

    /// Berserker Frenzy (GF: Firefight v3.6.1, Berserker Clans: up to two enemy units in sight within 18"; the next friendly
    /// melee against each gets AP+1, once), from `EPOCH_182_GFF_MELEE_MARK`: the sim's cast and the table's cast both leave
    /// one melee-scoped once-record on each picked unit (two separate enemy units here); a recast refreshes instead of stacking;
    /// the table's record is the core's. A volley at a marked unit neither reads nor spends it; the first melee against each
    /// unit reads it (named), spends only that unit's mark, and the next melee reads nothing. One below the gate nothing lands.
    #[test]
    fn berserker_frenzy_marks_only_the_next_melee() {
        let e = crate::acts::EPOCH_182_GFF_MELEE_MARK;
        let key = crate::spell::MARK_AP_MELEE;
        let spell = crate::rules::Spell { name: "Berserker Frenzy".into(), effect_kind: "utility".into(), threshold: 2, target_count: 2, range_in: 18.0,
            ..Default::default() };
        let cast = crate::activation::CastInput { spell: spell.name.clone(), once: true, base: 2, threshold: 2, ..Default::default() };
        let (mut st, statics) = utility_line("Berserker Frenzy");
        tray_spell_effect(&mut st, &[2, 3], &cast, &spell, e);
        tray_spell_effect(&mut st, &[2, 3], &cast, &spell, e);
        let marks = |st: &State, t: usize| st.buffs[t].iter().filter(|r| &*r.grants_rule == key).count();
        for t in [2, 3] {
            assert_eq!(marks(&st, t), 1, "one mark per picked unit, a recast refreshes it: {:?}", st.buffs[t]);
            let r = st.buffs[t].iter().find(|r| &*r.grants_rule == key).expect("the mark");
            assert!(r.attackers && r.once && &*r.scope == "melee" && &*r.name == "Berserker Frenzy", "{r:?}");
        }
        assert_eq!(st.cast_buffs.len(), 2, "the delta names both marks once");
        let table = crate::io::PlainBuff { offered: false, model: false, spell: "Berserker Frenzy".into(), hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0,
            def_mod: 0, defense_mod: 0, range_in: 0, grants_rule: crate::spell::marked_target_grant("Berserker Frenzy", e).into(),
            scope: crate::spell::mark_scope(key).into(), beneficiary: "attackers".into(), duration: "once".into() }.to_live_mod(e);
        assert_eq!(st.buffs[2], vec![table], "the table's record is the core's record");
        let read = |st: &State, t: usize, melee: bool| {
            crate::sim::ctx_live_vs(ctx_of(&statics[0], st, 0), &statics, st, 0, t, melee, e)
        };
        for t in [2, 3] {
            assert!(!read(&st, t, false).pierce_melee_grant, "a volley at {t} reads nothing");
            spend_exchange(&mut st, 0, t, false);
            assert_eq!(marks(&st, t), 1, "a volley at {t} spends nothing");
        }
        let first = read(&st, 2, true);
        assert!(first.pierce_melee_grant && first.pierce_melee_from == "Berserker Frenzy", "the first melee at 2 reads the mark");
        spend_exchange(&mut st, 0, 2, true);
        assert_eq!((marks(&st, 2), marks(&st, 3)), (0, 1), "the melee at 2 spends only 2's mark");
        assert!(!read(&st, 2, true).pierce_melee_grant, "a second melee at 2 reads nothing");
        assert_eq!(read(&st, 3, true).pierce_melee_from, "Berserker Frenzy", "3's mark still waits for its own melee");
        spend_exchange(&mut st, 0, 3, true);
        assert_eq!(marks(&st, 3), 0);
        let (mut below, _) = utility_line("Berserker Frenzy");
        tray_spell_effect(&mut below, &[2, 3], &cast, &spell, e - 1);
        assert!(below.buffs[2].is_empty() && below.buffs[3].is_empty(), "below {e}: nothing on the board");
        let (mut st, statics) = utility_line("Berserker Frenzy");
        let los = vec![true; st.units()];
        cast_phase(&statics, &mut st, 0, &los, epoch(e), None);
        assert_eq!(st.buffs.iter().flatten().filter(|r| &*r.grants_rule == key && &*r.scope == "melee").count(), 1, "the sim's cast: {:?}", st.buffs);
    }
