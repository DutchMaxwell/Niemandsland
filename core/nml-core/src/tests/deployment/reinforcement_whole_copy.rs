use super::*;
use crate::acts::{EPOCH_120_REST_BOOK_CHAIN, EPOCH_121_REINFORCEMENT_WHOLE_COPY};

    // ------------------------ Reinforcement: the whole copy at its one moment ---
    //
    // Army books 3.6.1 (gf Ratmen Clans, aof Ratmen): "At the beginning of the next round after a unit where all models
    // have this rule is destroyed, after Ambushers have been deployed, you may place a new copy of it fully within 9" of
    // any table edge, over 9" away from enemy units." RULING 08.12.b: the copy is the WHOLE unit and the moment is fixed,
    // so a copy with no room for the whole unit then is lost - not placed short, not kept for a later round.

    const IN: f64 = crate::IN2M;

    fn profile(uid: &str, n: usize, rules: &[&str]) -> serde_json::Value {
        serde_json::json!({"unit_id": uid, "name": uid, "quality": 4, "defense": 3, "tough": 1,
            "wounds_max": vec![1; n], "model_count": n, "caster_value": 0, "base_radius": 0.0125,
            "game_system": "gf", "faction_folder": "ratmen_clans", "special_rules": rules, "item_grants": [],
            "attached_hero_rules": [], "move_bands": {"advance": 6.0, "rush": 12.0}, "weapons": []})
    }

    fn unit(player: i64, pts: &[(f64, f64)], shaken: bool) -> serde_json::Value {
        serde_json::json!({"player": player, "alive": pts.len(), "wounds": vec![1; pts.len()],
            "radii": vec![0.0125; pts.len()], "positions": pts.iter().map(|p| [p.0, 0.0, p.1]).collect::<Vec<_>>(),
            "in_cover": false, "shaken": shaken, "fatigued": false, "activated": false, "casts": 0, "morale_bonus": 0,
            "aircraft": false, "dormant": false, "ambush_arrived_round": -1, "earliest_arrival_round": -1,
            "wound_frac": 0.0, "mods": {}, "mods_base": {}, "bands": {"advance": 6.0, "rush": 12.0}, "ledger": {}})
    }

    /// Two Shaken 10-model carriers of player 1 in midfield and one enemy unit: `ring` = true stands its models 4.5"
    /// inside every table edge every 10", so no point of the 9" edge band is over 9" from an enemy (the strip is full);
    /// `ring` = false puts one enemy model far off in the corner of player 2's half.
    fn fixture(epoch: u32, ring: bool) -> (State, Vec<UnitStatic>) {
        let (w, d, inset) = (36.0 * IN, 24.0 * IN, 4.5 * IN);
        let mut enemy: Vec<(f64, f64)> = Vec::new();
        if ring {
            let mut x = -w + inset;
            while x <= w - inset + 1e-9 {
                enemy.push((x, -d + inset));
                enemy.push((x, d - inset));
                x += 10.0 * IN;
            }
            let mut z = -d + inset + 10.0 * IN;
            while z < d - inset - 1e-9 {
                enemy.push((-w + inset, z));
                enemy.push((w - inset, z));
                z += 10.0 * IN;
            }
        } else {
            enemy.push((30.0 * IN, 20.0 * IN));
        }
        let block = |x0: f64| -> Vec<(f64, f64)> { (0..10).map(|k| (x0 + 0.03 * f64::from(k % 5), 0.03 * f64::from(k / 5))).collect() };
        let header = serde_json::json!({"kind": "header", "knobs": {}, "profiles": {
            "p1_0_a": profile("p1_0_a", 10, &["Reinforcement"]), "p1_1_b": profile("p1_1_b", 10, &["Reinforcement"]),
            "p2_0_r": profile("p2_0_r", enemy.len(), &[])}});
        let plain = serde_json::json!({"round": 1, "rounds_total": 4, "scoring": "end", "units": {
            "p1_0_a": unit(1, &block(-0.3), true), "p1_1_b": unit(1, &block(0.1), true), "p2_0_r": unit(2, &enemy, false)}});
        let header = read_act_header(&header.to_string()).expect("header");
        let mut cache = ProfileCache::new(header.profiles);
        let mut roster = None;
        let st = io::state_from_json(&plain.to_string(), &mut cache, &mut roster).expect("state");
        let statics = statics_of(&st, epoch);
        (st, statics)
    }

    fn beat_at(epoch: u32, statics: &[UnitStatic], board: &Terrain, st: &mut State, round: i64) {
        st.round = round;
        reinforcement_round_start(statics, board, Seams { rules_epoch: epoch, ..Seams::default() }, st);
    }

    fn centre(st: &State, i: usize) -> (f64, f64) {
        let n = st.positions[i].len() as f64;
        (st.positions[i].iter().map(|p| p[0]).sum::<f64>() / n, st.positions[i].iter().map(|p| p[2]).sum::<f64>() / n)
    }

    /// The rules map gives the band; the copy is due at the start of round 2. A strip with no room for the whole copy
    /// (every band point within 9" of an enemy) LOSES the return: not placed in round 2, never placed later.
    #[test]
    fn a_full_strip_loses_the_return_from_epoch_121() {
        let e = EPOCH_121_REINFORCEMENT_WHOLE_COPY;
        let (mut st, statics) = fixture(e, true);
        let board = empty_board();
        let a = idx(&st, "p1_0_a");
        assert_eq!(statics[st.roster.profile[a]].reinforcement.within_in, 9.0, "the 3.6 band from the rules map");
        beat_at(e, &statics, &board, &mut st, 1);
        assert!(st.dormant[a] && st.reinforcement_used[a], "round 1: the Shaken carrier steps off");
        assert_eq!(st.earliest_arrival_round[a], 2);
        beat_at(e, &statics, &board, &mut st, 2);
        assert!(st.dormant[a], "round 2: no room for the whole copy, nothing lands");
        assert_eq!(st.earliest_arrival_round[a], -1, "the return is lost, not kept for later");
        beat_at(e, &statics, &board, &mut st, 3);
        beat_at(e, &statics, &board, &mut st, 4);
        assert!(st.dormant[a] && st.positions[a].is_empty(), "and it never comes back");
    }

    /// OLD LEG: a record stamped 120 keeps the promise's date when the strip is full (the table's old reading).
    #[test]
    fn a_full_strip_keeps_the_date_at_epoch_120() {
        let e = EPOCH_120_REST_BOOK_CHAIN;
        let (mut st, statics) = fixture(e, true);
        let board = empty_board();
        let a = idx(&st, "p1_0_a");
        beat_at(e, &statics, &board, &mut st, 1);
        beat_at(e, &statics, &board, &mut st, 2);
        assert!(st.dormant[a], "nothing fits");
        assert_eq!(st.earliest_arrival_round[a], 2, "below 121 the promise keeps its date");
    }

    /// Both copies return in the same beat on an open board; the whole unit stands (10 models each). From 121 the
    /// second copy meets the first copy's REAL bases, so the two footprints may come closer than two full discs.
    #[test]
    fn two_copies_in_one_beat_block_each_other_with_real_bases_from_epoch_121() {
        let board = empty_board();
        let mut gap = Vec::new();
        for e in [EPOCH_120_REST_BOOK_CHAIN, EPOCH_121_REINFORCEMENT_WHOLE_COPY] {
            let (mut st, statics) = fixture(e, false);
            let (a, b) = (idx(&st, "p1_0_a"), idx(&st, "p1_1_b"));
            beat_at(e, &statics, &board, &mut st, 1);
            beat_at(e, &statics, &board, &mut st, 2);
            assert!(!st.dormant[a] && !st.dormant[b], "epoch {e}: both copies land");
            assert_eq!((st.alive[a], st.alive[b]), (10, 10), "epoch {e}: whole copies");
            let disc = crate::deployment::deploy_footprint_radius(10, 0.0125);
            let (ca, cb) = (centre(&st, a), centre(&st, b));
            gap.push(((ca.0 - cb.0).hypot(ca.1 - cb.1), 2.0 * disc));
        }
        assert!(gap[0].0 >= gap[0].1 - 1e-6, "120: the copies keep two whole discs apart ({:?})", gap[0]);
        assert!(gap[1].0 < gap[1].1 - 1e-6, "121: the real bases let the second copy closer ({:?})", gap[1]);
    }
