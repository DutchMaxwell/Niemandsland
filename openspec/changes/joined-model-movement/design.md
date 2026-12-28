# One activation, individual routes

## Decision and terms

For 0.3.18 in Grimdark Future and Age of Fantasy, the decision of 26 December 2026 is that each model in a
joined unit moves by its own rules. Difficult Terrain can limit the entire unit to 6 inches in total. Coherency
does not change. This covers either player and the computer. Firefight and Skirmish have no such join and
Regiments moves the whole block together.

A **unit** here includes the squad and its joined Hero. A **bearer** is a living model that actually has the rule
at the time it matters, including equipment and current grants. An aura can give several models the rule.
Joining by itself grants nothing. Key a base by member and stable model identity, even after removals. Count a
joined model once, keep dead or absent models out, and use the surviving Hero's own rules after the squad dies.
A **leg** runs between successive points on one model's trail. A **snap** closes a small remaining gap to contact.

The examples use the 3.6.1 movement, terrain, melee and special rules of both games and the corresponding army
book abilities. Distances are in inches. H is the Hero and S is each relevant squad model. Pairs always give
**H then S**. Swap the rule while keeping the geometry legal, except where a refusal is the point. Each row below groups
names by effect. Keep distinct names for grants and rolls. Enhancements replace the matching effect.

| Printed names | Effect in inches |
| --- | --- |
| Fast, Slow | Add or subtract 2 on Advance and 4 on Rush or Charge for the bearer. |
| Swift | Ignore Slow on that model. |
| Grounded Speed | Add 2 and 4 for bearers when the unit meets the terrain majority at activation. |
| Agile, Scurry, Lustbound | Add 1 on Advance and 2 on Rush or Charge. |
| Enhanced Agile, Enhanced Scurry, Enhanced Lustbound | Raise those bonuses to 2 and 4. |
| Musician (Age of Fantasy) | Add 1 on move actions for the entire unit, including its Hero. |
| Flying | Pass through terrain and units. Ignore personal terrain exposure. |
| Traversal | Pass through friendly and enemy units. |
| Strider | Ignore personal Difficult Terrain exposure. |
| Versatile Reach | Pick one benefit at activation for all bearers, 4 more shooting range or 2 more charge distance. |
| Highborn, Royal Legion | Add 4 when shooting and 2 when charging. |
| Enhanced Highborn, Enhanced Royal Legion | Raise those bonuses to 8 and 4. |
| Bounding | At activation move up to D3 + 1. |
| Nimble, Rapid Blink, Wave-Step, Wolfborn | At activation move up to D3. |
| Enhanced Nimble, Enhanced Rapid Blink, Enhanced Wave-Step, Enhanced Wolfborn | Use 2D3 for the corresponding move. |
| Vanguard, Drakesworn, Fanatic | After deployment place within 9, more than 9 from non-Vanguard enemies. |
| Teleport | Place within 3 on Advance or Charge, 6 on Rush. |
| Ethereal | Place within 6 and reduce personal Advance, Rush and Charge by 6 for this activation. |
| Hit & Run, Guerrilla, Harassing | Move up to 3 after shooting or being in melee. |
| Hit & Run Shooter | Move up to 3 after shooting only. |
| Hit & Run Fighter | Move up to 3 after being in melee only. |
| Enhanced Hit & Run, Enhanced Guerrilla, Enhanced Harassing | Raise the step to 6 if most models in the unit have the matching base rule. |

## Ordinary movement

Start with the declared action. Hold grants no walk. Advance starts at 6, Rush and Charge at 12. Resolve grants,
replacements and distinct modifiers on each model once, floor at zero, then impose applicable ceilings. Deduct
that base's entire paid trail, including earlier pickups. Each entry below gives Advance followed by Rush for H,
then the same pair for S. Charge uses the Rush figure before charge-only changes.

| Change to the indicated bearer | Hero carries it, H then S | Squad carries it, H then S |
| --- | --- | --- |
| Fast | 8/16 and 6/12 | 6/12 and 8/16 |
| Slow, printed or from an item | 4/8 and 6/12 | 6/12 and 4/8 |
| Agile, Scurry or Lustbound | 7/14 and 6/12 | 6/12 and 7/14 |
| Same with its matching enhancement | 8/16 and 6/12 | 6/12 and 8/16 |
| Musician in Age of Fantasy | 7/13 and 7/13 | 7/13 and 7/13 |
| Swift when both have Slow | 6/12 and 4/8 | 4/8 and 6/12 |
| Grounded Speed with a majority near terrain | 8/16 and 6/12 | 6/12 and 8/16 |

A grant covering the bearer and its unit includes both sides of the join. Count Musician once, including
when the recorded allowances already contain the bonus.

An item that supplies Slow affects its wearer even among identical squad models with different equipment.
Two sources of Slow still mean one Slow. Swift can suppress that name on the same bearer. A separate Speed
Debuff still costs that target 2 on Advance or 4 on Rush and Charge. A Slow model with Swift and that penalty
has 4 and 8. Keep the existing use and expiry of the penalty. A Fast Hero with a Slow squad has 8 and 4 on
Advance, reversed to 4 and 8 when they exchange rules.

For Grounded Speed take one reading at activation, before any optional step. With H and two squad models,
two bases within 1 of terrain qualify the entire unit for the condition. Only the bearers gain inches. Moving
one away does not reopen the count. One out of two is a tie, so both remain at 6 and 12 in either arrangement.

## Paths and terrain

Check the swept base on each actual leg, including a bend, a corrected landing and the last fraction to contact.
A chord between the endpoints, a rejected route and another model's track prove nothing. Always test the final
footprint, table edge, clear ground, other bases and the distance required from other units for this action.

| Route on a Rush | Hero alone has the rule | Squad alone has the rule |
| --- | --- | --- |
| Flying, 4 across a wall and a unit, clear rest | H may cross, S must go round | S may cross, H must go round |
| Traversal, 4 through another unit | H may cross, S must go round | S may cross, H must go round |
| Strider, bearer alone crosses Difficult over 8 inches | H can go 8, S retains 12 | S can go 8, H retains 12 |
| Flying, same Difficult route | H can go 8, S retains 12 | S can go 8, H retains 12 |

The same passage rules apply to a plain unit. Flying already clears walls in close-in. The final
route check still treats intervening units as obstacles even for Flying and Traversal. Task 1.4
corrects this for plain and joined units together. For a joined unit ask each mover separately.

Traversal leaves walls and both terrain effects intact. Strider changes only Difficult Terrain. Flying also
ignores Dangerous Terrain. No passage rule grants a resting place inside a wall or another base.

**Difficult Terrain.** A model without Flying or Strider moving through the patch imposes a 6-inch
ceiling on every member for that move. Count the first step out of a patch. A stationary base inside
triggers nothing. A plain Hero can stay there while a flying or Strider squad travels 8 on a coherent route.
If the Hero walks even 0.5 there, the squad too must stop by 6. Reverse the rules and a stationary plain
squad permits the Hero's 8, but any squad member walking through the patch caps the Hero at 6.
Each separate move checks its own ceiling. A 6-inch Charge through the patch leaves a later Hit & Run
step its own 3. A Nimble step of 2 through it leaves a subsequent Rush through it up to 6. A placement
crosses no terrain. Two models may each go 6. Their inches are never added together. A Slow Advance
still ends by 4. Picking up again or leaving the patch cannot restart the allowance. If someone has gone 7,
refuse a later leg that would introduce the cap unless the earlier path is revised. Apply the same test to a
simultaneous proposal regardless of model order.

**Dangerous Terrain.** Separate the trigger from the size of the test. For each move that calls for a test,
collect exposed bases from their actual paths. Also check those activating in danger, even on a stationary Hold.
Ignore a flyer's exposure. A Strider or Traversal model still counts. If the set is empty, roll nothing.
Otherwise make one unit test for that event, counting remaining wounds across all living members once. Each 1
causes a wound before the existing protection and allocation steps. Keep the existing timing of separate moves
and the unit's Regeneration check.

Take H with 2 wounds left out of 3 and two squad models with 1 each. H flying across two patches alone
causes no roll. A squad model walking across either or both triggers 4 dice. Swap Flying to S and a crossing
by S alone costs zero dice, while H standing in danger at activation triggers 4. With Strider or Traversal
instead, either side crossing triggers 4. Two 1s on those four dice give two wounds before protection.
Allocate normally, Hero last. The plain Hero's walk can therefore kill a flying squad member. With Flying
on H, a plain squad member's walk still puts H's remaining wounds in the count.

## Charge and melee

Use the bases of the declared target. Offer a charge when at least one attacker can make legal contact within
its own allowance and the unit can finish coherently. A short straight gap through a blocked route is insufficient.
Measure from the actual positions after any legal optional step. Recheck on a changed route and at the drop.
Do not mix one attacker's gap with another's reach. For Versatile Reach, make one choice for the activation. The
charge choice adds 2 only to bearers. The shooting choice instead extends their 18-inch shot to 22 while plain
companions keep 18. Swap H and S and the extended shot switches sides.
Highborn and Royal Legion require no choice. With either on H the shooting ranges are (22, 18) and
charge limits (14, 12). On S they become (18, 22) and (12, 14). With the matching enhancement those
pairs become (26, 18) and (16, 12) or (18, 26) and (12, 16). Never rely on a future roll or placement.

- At a clear 13-inch gap, H with Versatile Reach can pay 12.75 and snap 0.25 out of 14. S spends up to 12
  and can finish short. Reverse the rule and S can make that contact while H stops by 12. If the sole open
  lane is the plain model's 13-inch route and all bearers need 15, refuse in either arrangement.
- For every base the snap would shift, charge its own residual against its own trail. A model already at 12
  out of 12 stays. Keep it as an obstacle. A final 0.25 into applicable Difficult after 6 breaks the ceiling,
  even for a bearer with 14. A total of 5.75 plus 0.25 fits. Try another legal contact if available.
- Close each charger into a free touching position if possible, otherwise as close as legally possible.
  Recheck the complete route actually taken if the proposed finish changes. Require at least one touching
  pair without overlap. Check the joined unit before the defenders' existing close-in of up to 3. Retain the
  existing melee reach, strike back and separation rules.
- At every completed move or placement include stationary models. Keep the same connected chain with 1-inch
  links, 3 where standing heights differ by more than 1, and the 9-inch span on the table plane. A lone
  survivor needs no neighbour. A final isolated base 1.25 from its nearest neighbour on level ground fails.
  A provisional pickup need not itself be the final formation.

## Extra moves and placements

Keep non-bearers fixed, including for collisions and coherency. Check the whole proposed result before applying
it. A refused attempt changes no positions, costs or uses. Keep any roll already committed.

**At activation.** For each living bearer select the same name as for a plain unit before rolling.
Bounding wins, otherwise use the longest reach under the existing selection order. A model with Bounding
and enhanced Nimble uses Bounding alone. Offer each selected name separately. Declining a name spends no
dice. Everyone using that name shares its roll. If that name needs two dice, ordinary bearers use the first
and enhanced bearers use both. Each model uses at most one name.

With Bounding rolling 2 and Nimble rolling 1 independently, H with Bounding and S with Nimble get (3, 1).
Exchange the names for (1, 3). Two Nimble squad members both get 1. For each D3 name other than Bounding, a roll of 2
gives (2, 0) or (0, 2). With the matching enhancement and dice 2 and 3 the limits are (5, 0) or (0, 5).
The inches extend that model's own distance for this activation, as they do for a plain unit. H with 6 and (3, 1)
may Advance 9, S 7. Difficult Terrain still holds the whole move to 6. A step of its own before the action, with its
own 6-inch limit, would change every unit and is not part of this change.

Use the separate activation timing change for Hold. At that boundary each roll precedes every action, including
Hold, unless the unit is Shaken. A Shaken unit stays idle. The roll is made once at the start, as for a plain unit, and a player may use none of it.
Reopening a preview or returning to the same committed decision cannot give a second throw for the same name.
A roll the table has made and paid is final: the rules core resolves the activation with it and throws no dice of its
own, also when the player uses none of it. The table hands the inches over for each member under its unit key. One
number is the roll of the squad alone.

**Vanguard, Drakesworn and Fanatic.** After deployment, offer the second placement to eligible bases once.
Measure each from its own
deployed footprint. H can take an 8-inch placement with S fixed. Swap the rule and S can take 8 with H fixed.
For example, line up nine touching 1-inch bases. Start H just alongside the first and finish alongside the
last, 1 inch from the row measured centre to centre. In reverse translate the row 8 along its length so that
the opposite end now stands beside H. The whole base must fit within 9 of its old position.
A final gap of exactly 9 to a non-Vanguard enemy fails. A gap of 9.1 passes that check.
Keep the existing classification of a mixed enemy, the enemy filter, Scout restrictions and mission gates. No ordinary move or round
use is spent at setup.

**Teleport and Ethereal.** Use a placement before attacking, at most once per activation for each eligible
bearer. Measure the whole base from its own current footprint, never the unit centre. Test the landing and
fixed neighbours. There is no walked leg across the intervening space. Keep the normal action and enemy
clearance checks. Examples assume a clear, coherent finish.

- Teleport on Advance or Charge allows a placement of 3, on Rush 6. With the Hero alone the placement limits
  are (3, 0) or (6, 0). With the squad alone they are (0, 3) or (0, 6). No walk is debited. A 3.1 placement
  on Advance fails. Hold supplies no Teleport.
- Ethereal allows a placement wholly within 6, even on Hold. If a bearer also has Teleport, choose
  one placement for that activation. On Hold a 5-inch placement by H alone or S alone preserves Hold
  and stationary benefits for both. After a successful placement of 2, ordinary Advance limits become
  (0, 6) or (6, 0), and Rush or Charge limits (6, 12) or (12, 6). Deduct 6 from the mover's ordinary
  allowance only once. Choosing Later preserves the earlier trail. A bearer already 7 into a plain Rush
  cannot now pay, while one 5 into it can land and has at most 1 left. Apply the cost before any terrain ceiling.
  A blocked landing costs nothing.
  Neither ability grants a free charge snap.

**Hit & Run and related steps.** A surviving bearer must itself have shot, even if it missed, or have
been in melee, even as a defender declining to strike back. Apply the trigger printed for that name.
When only H fired and has Hit & Run Shooter, limits are (3, 0). Exchange roles for (0, 3). If only
a neighbour fired, both are zero. Hit & Run Fighter gives (0, 0) after shooting and (3, 0) or (0, 3)
after melee. Hit & Run, Guerrilla and Harassing permit either trigger. One positive step spends all
these permissions on that bearer for this round. If one squad model takes 2 and a second declines, the first has spent
its use for the round and the second retains its own. A later melee cannot reopen a spent Hit & Run.
Hit & Run Shooter alone gives (0, 0) after melee in either arrangement. A dead bearer's use cannot pass to a survivor.
Preserve the majority condition for each matching enhancement. When both squad members qualify out of
three and the enhancement applies, each may go 6 while the Hero stays put. If H and one squad model
qualify instead, both get 6 while the other squad model stays put. One out of three with Hit & Run still gets the ordinary 3.

## Action, movement and charge

Remember the declared action, each actual journey and the unit's completed charge separately.

- On Hold, a 2-inch Nimble step by H and zero by S, or zero by H and 2 by S, leaves Hold in effect at the
  Hold timing boundary. The unit has moved this round. Only the stepping base has travelled. A return to
  the starting point still costs the trail. A preview, refused move or zero travel sets no movement flag.
- At 13 inches an Artillery bearer on that Hold still gets its shooting bonus of +1 and Indirect still
  allows a shot past a sight blocker, ignoring the cover it gives. An Artillery majority loses its defensive
  benefit once any member moves. Advance by zero remains Advance and gives neither Hold benefit. Test the actual condition of
  each rule. Under 3.6.1 Relentless checks the firing model's range, not stillness. An original 6 at 10 inches
  gives one extra hit, at 9 none, whichever member moved.
- Once H alone makes contact at 13, or S alone does so, the unit has charged. Apply charge conditions to
  eligible participants with their own rules and melee reach. A model 4 away cannot strike merely because
  its unit charged. A refused charge confers no charge effect. Defender close-in cannot turn the defender
  into the charger. A model 2 away can still fight if its melee reach permits it.
- A manual move or a rule that moves a model counts. Setup and placements do not. Teleport by H for 3
  with S still, or by S for 3 with H still, leaves the unit stationary. A subsequent 1-inch walk by
  the other member marks that model and the unit as moved. The placed model itself still counts as stationary.

## From the first preview to the recorded move

The ring shows the selected base's distance left. Trim the proposed trail at the first limit on that route.
Distinguish a place the model can cross from one where it may stop. Show an invalid finish and its reason if
there is no legal rest. The drop must reproduce the preview at unchanged state, including the final contact
correction. Recheck at commitment if the position has changed.

On Advance with Fast H and Slow S, let H take two legs of 2 and 1 while S waits. The rings now read (5, 4).
Undo the last leg for (6, 4), redo it and rejoin the table for (5, 4). A rigid drag of both for 5 on clear
ground trims to 4, while H alone can still spend 5 if coherency permits. Swap the traits and walk S instead
for (4, 5). Only the models in the hand constrain a rigid translation by their personal remainders. A fixed
model still matters for collision, coherency and any terrain limit already triggered.
If a wall first stops the plain model at 2
on a 4-inch path, moving both stops there, moving only the flyer can reach 4 in either arrangement.

The computer can try fewer routes. It must submit each candidate to the same checks, including the actual
travel of each base on a turn, the corrected finish and any optional step. For either 13-inch charge above
it can choose a different legal action if it finds no route. It cannot let the plain model cover 13. When
only an optional step fails, skip it or try another legal proposal without spending the use twice.

## Boundaries and risks

Keep one source for each answer. The simulation owns the action, living members, grants, shared choices, dice,
paid trails, positions, flags and spent uses. Resolve a request for a particular model and action in the core
allowance calculation, reusing the calculation for Speed Debuff. The activation and action menu ask for that
answer. The movement gate and close-in check the proposed trails together and return legal positions, costs
and reasons. Deployment and optional placements supply destinations for eligible bases, retaining all others.

The range controller, movement ledger, placement preview and computer movement intent consume those answers.
The host validates the complete proposal before applying it once. On cancel restore the prior pose on both
seats. On undo or reconnect restore the corresponding authoritative state, including committed dice. Record
each applied rule, its recipient, choice, distance or roll and consequence in the battle log. A preview must
not consume randomness or emit a second resolution.

The pending constants for 0.3.18 are as follows.

| Rules epoch | Pending constant | Effect in these two games |
| --- | --- | --- |
| 248 | `PENDING_EPOCH_JOINED_MOVEMENT` | Ordinary moves and charges by bearer, plus the plain close-in correction in task 1.4. |
| 249 | `PENDING_EPOCH_JOINED_EXTRA_MOVES` | Extra moves and placements by bearer. |
| 250 | `PENDING_EPOCH_BOUNDING_ON_HOLD` | Separate timing change allowing activation moves on Hold. |

Read the recording's epoch before resolving grants for movement, drawing dice or writing state. Below each
boundary replay the affected behaviour byte for byte, including positions, random sequence and log. Keep
the earlier final-step terrain and corrected-route checks at their own boundaries. Keep other systems unchanged.
For plain units preserve the existing movement apart from the stated
close-in correction and separate Hold timing change.

- **One-way door once recorded.** Tasks 1.1, 1.2 and 1.4 affect legal actions, contact, casualties and all later
  dice in joined games. Tasks 2.1, 2.2, 2.3 and 2.5 affect the setup position, use history and subsequent attacks.
  Preserve each recorded interpretation. A later rule correction needs its own epoch.
- **Two-way door.** Tasks 1.3, 1.5 and 2.4 affect advice, search and placement on either seat. They can be replaced
  independently while the accepted move and recorded answer stay the same. A stale ring or a lost fixed base
  can still mislead a player, so compare both tables and the computer with the committed result.
