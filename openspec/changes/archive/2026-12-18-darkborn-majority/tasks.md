# Tasks

- [x] 1.1 (done: #4945) After this specification merges, correct Darkborn at pending epoch 153. First
  reproduce the joined majority failure on main. Check shooting and charging, casualties,
  a tie, movement and the floor. Pin both sides of the gate and compare shipped-epoch
  games byte for byte. Keep the recorder and current epoch unchanged.
- [x] 1.2 (done: #5209) After 1.1 and the release of epoch 152, release 153 in the core and recorder
  together. Run the epoch gate, replay both sides and archive this change. The two
  tasks must run in order.
