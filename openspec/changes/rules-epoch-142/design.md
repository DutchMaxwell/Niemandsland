# Design

The table knows where each model stands. The rules core decides which models project enemy distances and which
arrival positions are legal. In `_solo_alternate_ambush_arrivals`, after a successful human placement, refresh
both sides' occupancy with `occupied_from_live_bases` and the human side's enemy rings with `arrival_projection_of`.
Use both together in the next `arrive_one` search. Preserve earlier arrivals. A pass changes neither input.

Occupancy prevents overlap even when Ambush Beacon waives the enemy distance. Occupancy alone cannot enforce
Ambush or Repel Ambushers. Keep those decisions in the rules core. Use the frozen epoch gate in the rules core
to select the handover behaviour and keep the previous centre disc and unchanged rings below 142 (ADR 0002).

The proposal is a two-way door with a small blast radius. The live rules epoch is a one-way door for recordings
with a medium blast radius. Once shipped, keep both replay paths. The implementation follows epoch 141.
