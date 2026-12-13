# Design

Keep the order in `deployment::arrival_next`. Pass the recording's rules epoch through `_arrival_ask`.
Keep the existing single opportunity for two humans below 143, including callers without an epoch.
From frozen `EPOCH_143_AMBUSH_ALTERNATION`, use the existing alternating choice after a successful Ambush
placement. Keep `solo_epoch` for the solo search's epoch 142 occupancy and distance checks (ADR 0002).

The table passes the last offered slot, current held units and each side's pass for this round. After a
prompt, check that an offered unit of that owner actually left reserve through placement. Online, the
host checks this against its own live units. A completion message alone proves no placement. A pass,
no legal spot, missing peer or timeout ends that side's offers this round. This prevents a repeated
prompt without progress. Keep the existing owner request, timeout log and slot restoration.

Keep the round-zero guard before mission rolls and roll once per due unit outside the loop. Preserve
existing mission and return windows. Do not introduce a new priority between different reserve types.

The proposal is a two-way door with a small blast radius. Shipping a rules epoch is a one-way door
with a medium blast radius for recordings. Retain both paths in the rules core.
