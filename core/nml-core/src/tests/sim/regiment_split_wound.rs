use super::*;

#[test]
fn regiment_split_wound_counts_each_slot_once_and_keeps_the_anchor() {
    let m = |slot, dead, wounds_left| PooledModel { slot, dead, wounds_left };
    let run = |core_w: &[i64], models: &[PooledModel], taken, pool_left, alive, joined, rule| {
        regiment_split_wound(core_w, models, taken, pool_left, alive, joined, rule)
    };
    let short = run(&[1, 1, 1], &[m(2, true, 0), m(1, true, 0)], 0, 3, 3, 3, true);
    assert_eq!((short.landed, short.lethal, short.check_split, short.keep_wounds, short.final_taken),
        (2, false, false, -1, 2));
    let wipe = run(&[1, 1, 1], &[m(0, true, 0), m(1, true, 0), m(2, true, 0)], 0, 3, 3, 3, true);
    assert_eq!((wipe.landed, wipe.lethal, wipe.check_split, wipe.keep_wounds, wipe.final_taken),
        (3, true, true, 2, 3));
    let over = run(&[1, 1, 1], &[m(0, true, 0), m(1, true, 0), m(2, true, 0)], 0, 2, 2, 2, true);
    assert_eq!((over.landed, over.lethal, over.check_split, over.keep_wounds, over.final_taken),
        (3, true, true, 1, 3));
    let dup = run(&[1, 1], &[m(0, true, 0), m(0, true, 0), m(9, true, 0), m(-1, true, 0)], 0, 2, 2, 2, true);
    assert_eq!((dup.landed, dup.lethal, dup.check_split, dup.final_taken), (1, false, false, 1));
    assert_eq!(dup.core_w, vec![0, 1]);
    let none = run(&[1, 1], &[m(0, false, 1)], 0, 2, 2, 2, true);
    assert_eq!((none.landed, none.lethal, none.check_split, none.keep_wounds, none.final_taken),
        (0, false, false, -1, 0));
    assert_eq!(none.core_w, vec![1, 1]);
    let net = run(&[2, 2], &[m(0, false, 3), m(1, false, 1)], 0, 3, 2, 2, true);
    assert_eq!((net.landed, net.final_taken, net.core_w), (0, 0, vec![3, 1]));
    let one = run(&[2], &[m(0, true, 0)], 0, 2, 1, 1, true);
    assert_eq!((one.lethal, one.check_split, one.keep_wounds, one.final_taken), (true, true, -1, 2));
    let hero = run(&[1, 1], &[m(0, true, 0), m(1, true, 0)], 0, 2, 2, 3, true);
    assert_eq!((hero.lethal, hero.check_split), (true, false));
    let absent = run(&[1, 1], &[m(0, true, 0), m(1, true, 0)], 0, 2, 2, 2, false);
    assert_eq!((absent.lethal, absent.check_split), (true, false));
}
