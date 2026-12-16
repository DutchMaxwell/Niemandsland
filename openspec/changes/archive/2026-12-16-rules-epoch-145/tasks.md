# Tasks

- [x] 1.1 After this proposal and the comparison fixture in #4617 merge, add the internal balances
  and their input mapping in one pull request. Serial with the following tasks. First reproduce
  the second kill returning two on main. Test the split input and unchanged earlier replay bytes.
  Leave the current rules epoch unchanged. Landed in #4625.
- [x] 1.2 After 1.1, in a separate serial pull request, implement the separate awards and effects
  behind the future epoch. Start with failing core tests for a second kill, a third kill, a fifth
  ignored wound and independent bearers. Check the award logs and the combat effects at both epochs. Landed in #4644.
- [x] 1.3 After 1.2, in a separate serial pull request, carry the named balances through the
  activation result and apply them at the table. Start with a failing round trip for an item grant.
  Check repeated application and the legacy result shape. Keep the new path inactive by default. Landed in #4661.
- [x] 1.4 After 1.3 and rules epochs 143 and 144 merge, ship epoch 145 in one serial pull request.
  First show the mixed comparison fails on main when it expects two kills and one ignored wound.
  Advance the core and recorder together, check the old fixture under the previous epoch and the
  new counts at the table, run replay and epoch checks, tick the tasks and archive this change.
