# Design

After the flight, SoloController._act_aircraft supplies the unit-centre
distance (d2) to sim::post_move_fire. Keep that value for reporting.
Under ADR 0002, use rule_on with PENDING_EPOCH_AIRCRAFT_VOLLEY_EDGE_GAP
(158) to select the gap for this permission alone. Below 158 keep d2.
Reuse the nearest living base pair calculation behind shoot_reach_gap_in
on the table and range_gap_in in simulation. Keep the inclusive comparison
against adjusted reach, sight, Indirect and per-weapon checks unchanged.
Test direct permission before best_shoot_target_now can mask a refusal.
That fallback and ordinary post-move fire already use shoot_reach_gap_in.

## Known siblings outside this change

- SoloController._act and _commander_ranged_hold test shooting options
  using unit centres. _ai_pick_flank, _ai_kite_guard and
  _ai_demote_capped_rush use the same distance for movement choices.
- _aircraft_heading and sim::aircraft_delta score possible shots from
  endpoint to enemy centre. These estimates precede the actual flight.
- In sim.rs, utility_targets, precision_candidates and reposition_artillery_for
  compare unit centres for buffs, Spotter and artillery selection.
- has_shoot_target (artillery), reach_rescale (model counts), tray_mend,
  battery_pool, caster_boost_pool, interference_pool, best_spell_target
  and cast_origins use geom::dist_in, which measures model centres.

The pending change is a two-way door with a small blast radius. Release
is a one-way door with a medium blast radius because an extra volley
can change all later rolls and new recordings must remain replayable.
