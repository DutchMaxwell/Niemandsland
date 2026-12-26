//! The core writes the cards of the owner's picks and names the ids an activation may ask.
use super::*;
use crate::acts::{CURRENT_RULES_EPOCH, EPOCH_199_MARK_GRANTS};
use crate::sim::{open_pick_ids, pick_card, pick_card_at};

#[test]
fn the_core_writes_the_card_and_names_the_open_ids() {
    let (mut st, mut statics) = buff_line();
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, ..Seams::default() };
    let card = |statics: &[UnitStatic], st: &State, id: &str, max| {
        let c = pick_card(statics, st, id, max).expect("a card");
        (c.title, c.text, c.ok, c.cancel, c.keep, c.name)
    };
    // Tag/Target cards from 199 offer Keep for later (cancel) alongside Automatic and Tag; 198 keeps Automatic.
    statics[0].utility_buffs = vec![UtilityBuff { markers: 2, uses_per_game: 1, ..ub("Precision Tag") }];
    assert_eq!(open_pick_ids(&statics, &st, 0, seams), vec!["tag_target:a".to_string()]);
    let (title, text, ok, cancel, keep, name) = card(&statics, &st, "tag_target:a", 1);
    assert_eq!((title.as_str(), ok, cancel, keep, name.as_str()), ("Precision Tag", "Tag", "Keep for later", true, "Precision Tag target"));
    assert_eq!(text, "{unit}'s Precision Tag: check 1 enemy:");
    assert_eq!(card(&statics, &st, "tag_target:a", 2).1, "{unit}'s Precision Tag: check 1 enemy to stack 2, or up to 2 for 1 each:");
    let one = pick_card_at(&statics, &st, "tag_target:a", 2, 1, EPOCH_199_MARK_GRANTS).expect("one target card");
    assert_eq!((one.text.as_str(), one.cancel, one.keep), ("{unit}'s Precision Tag: check the enemy to stack 2:", "Keep for later", true));
    let old = pick_card_at(&statics, &st, "tag_target:a", 2, 1, EPOCH_199_MARK_GRANTS - 1).expect("198 card");
    assert_eq!((old.title.as_str(), old.text.as_str(), old.cancel, old.keep),
        ("Precision Tag", "{unit}'s Precision Tag: check 1 enemy to stack 2, or up to 2 for 1 each:", "Automatic", false));
    statics[0].utility_buffs = vec![UtilityBuff { markers: 2, uses_per_game: 1, ..ub("Precision Target") }];
    let old_pt = pick_card_at(&statics, &st, "tag_target:a", 2, 1, EPOCH_199_MARK_GRANTS - 1).expect("198 precision target");
    assert_eq!((old_pt.title.as_str(), old_pt.text.as_str(), old_pt.cancel, old_pt.keep),
        ("Precision Target", "{unit}'s Precision Target: check up to 2 enemies (1 token each):", "Automatic", false));
    let (pt_st, pt_statics) = super::tag_line("Piercing Target", 2, 18.0);
    let old_pierc = pick_card_at(&pt_statics, &pt_st, "tag_target:a", 2, 2, EPOCH_199_MARK_GRANTS - 1).expect("198 piercing target");
    assert_eq!((old_pierc.title.as_str(), old_pierc.cancel, old_pierc.keep), ("Piercing Target", "Automatic", false));
    assert_eq!(card(&statics, &st, "tag_target:a", 2).1, "{unit}'s Precision Target: check up to 2 enemies (1 token each):");
    assert_eq!(card(&statics, &st, "tag_target:a", 1).1, "{unit}'s Precision Target: check 1 enemy (1 token):");
    let one_t = pick_card_at(&statics, &st, "tag_target:a", 2, 1, EPOCH_199_MARK_GRANTS).expect("one target");
    assert_eq!(one_t.text, "{unit}'s Precision Target: check 1 enemy (1 token):");
    // Recurring rules (Spotters, Marks, Debuffs) keep Automatic without Keep for later.
    statics[0].utility_buffs = vec![UtilityBuff { range_in: 30.0, place_roll: 4, ..ub("Precision Spotter") }];
    let spot = pick_card_at(&statics, &st, "tag_target:a:Precision Spotter", 1, 2, EPOCH_199_MARK_GRANTS).expect("spotter");
    assert_eq!((spot.ok, spot.cancel, spot.keep), ("Pick", "Automatic", false));
    let (title, text, ok, cancel, keep, _) = card(&statics, &st, "post_melee:a:target", 1);
    assert_eq!((title.as_str(), text.as_str(), ok, cancel, keep),
        ("Retreating Strike", "{unit}'s Retreating Strike: check 1 enemy:", "Strike", "Nearest", false));
    // A spent tag is no open id; a choice without a core card gives none.
    statics[0].utility_buffs = vec![UtilityBuff { markers: 2, uses_per_game: 1, ..ub("Precision Target") }];
    Rc::make_mut(&mut st.precision_used)[0].push("Precision Target".into());
    assert!(open_pick_ids(&statics, &st, 0, seams).is_empty());
    assert!(pick_card(&statics, &st, "post_melee:a:step", 1).is_none());
}
