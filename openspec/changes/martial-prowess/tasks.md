# Tasks

Serial pull requests. Start after this change and the shared Martial Prowess eligibility check merge.

- [ ] 1.1 Add the starting army count behind the epoch 147 gate. First fail the four-unit loss
  and reserve cases on main. Check the second and third uses across reload, the epoch 146 replay
  and the epoch 147 result. Compare seeded games with and without a qualifying army.
- [ ] 1.2 After 1.1, check every model behind the epoch 150 gate. First fail the joined hero
  without the rule on main. Check both hero cases at setup, after reload and at activation.
  Pin the old result at 149 and the new one at 150. Compare the same games and explain every change.
- [ ] 1.3 After 1.2 and epoch 146 ship, release 147 in the core and recorder together. Run the
  epoch gate, both replay witnesses and the starting-count reload case.
- [ ] 1.4 After 1.3 and epoch 149 ship, release 150 in the core and recorder together. Run the epoch gate, both
  joined replay witnesses and reload cases. Tick the tasks and archive this change.
