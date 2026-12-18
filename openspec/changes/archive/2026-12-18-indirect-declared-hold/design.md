# Design

Keep the declared action available alongside the effective action.
In activation.rs, effective_kind treats a stationary Advance or Rush as
Hold. In main.gd, the table infers Hold from the movement report. Leave
the movement calculation intact. Have the rules core decide once from
the declaration whether the weapon meets its Indirect Hold requirement.
Use that answer for target selection, each shot's eligibility, cover and
the battle log on both paths. Preserve independent grants on the shooter
or target and any separate permission to shoot after a Rush.

Refusing a shot can change every later roll. Under ADR 0002, gate the
decision at pending epoch 157 and keep the previous path below it.
The pending change is a two-way door with a small blast radius. Shipping
is a one-way door with a medium blast radius because future releases
must preserve the new recordings.
