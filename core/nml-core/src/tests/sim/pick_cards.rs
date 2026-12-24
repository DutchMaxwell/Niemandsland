//! The core writes the cards of the owner's picks and names the ids an activation may ask.
use super::*;
use crate::acts::CURRENT_RULES_EPOCH;
use crate::sim::{open_pick_ids, pick_card};

#[test]
fn the_core_writes_the_card_and_names_the_open_ids() {
    let (mut st, mut statics) = buff_line();
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, ..Seams::default() };
    let card = |statics: &[UnitStatic], st: &State, id: &str, max| {
        let c = pick_card(statics, st, id, max).expect("a card");
        (c.title, c.text, c.ok, c.cancel, c.name)
    };
    // The five sentences of the table stay word for word.
    statics[0].utility_buffs = vec![UtilityBuff { markers: 2, uses_per_game: 1, ..ub("Precision Tag") }];
    assert_eq!(open_pick_ids(&statics, &st, 0, seams), vec!["tag_target:a".to_string()]);
    let (title, text, ok, cancel, name) = card(&statics, &st, "tag_target:a", 1);
    assert_eq!((title.as_str(), ok, cancel, name.as_str()), ("Precision Tag", "Tag", "Automatic", "Precision Tag target"));
    assert_eq!(text, "{unit}'s Precision Tag: check 1 enemy:");
    assert_eq!(card(&statics, &st, "tag_target:a", 2).1, "{unit}'s Precision Tag: check 1 enemy to stack 2, or up to 2 for 1 each:");
    statics[0].utility_buffs = vec![UtilityBuff { markers: 2, uses_per_game: 1, ..ub("Precision Target") }];
    assert_eq!(card(&statics, &st, "tag_target:a", 2).1, "{unit}'s Precision Target: check up to 2 enemies (1 token each):");
    assert_eq!(card(&statics, &st, "tag_target:a", 1).1, "{unit}'s Precision Target: check 1 enemy (1 token):");
    let (title, text, ok, cancel, _) = card(&statics, &st, "post_melee:a:target", 1);
    assert_eq!((title.as_str(), text.as_str(), ok, cancel),
        ("Retreating Strike", "{unit}'s Retreating Strike: check 1 enemy:", "Strike", "Nearest"));
    // A spent tag is no open id; a choice without a core card gives none.
    Rc::make_mut(&mut st.precision_used)[0].push("Precision Target".into());
    assert!(open_pick_ids(&statics, &st, 0, seams).is_empty());
    assert!(pick_card(&statics, &st, "post_melee:a:step", 1).is_none());
}
