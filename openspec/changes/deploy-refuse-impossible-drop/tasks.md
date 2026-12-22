# Tasks

Each task is one pull request to main, at most about 120 production lines.

## 1. Refuse a physically impossible drop

- [ ] 1.1 The core's `impossible` reason list and the human drop and Start gate reading it. Depends on this change
  folder being merged. Proof: a core test that a verdict with every reason set returns exactly the four impossible
  texts, red with "out of zone" planted into the subset (the zone-break guard turns red); a new end-to-end suite
  red on main for the overlap, off-table and hot-seat drops, green for the guards (touching bases, a zone or
  coherency break, a unit carried back to the tray); a still of a drop going back with its line.

## 2. The opponent's deployment turn

- [x] 2.1 Name every opponent unit set up by the no-free-spot rung. (done: #5340)
