//! Marshalling for the spell-estimate doors (`NmlCore.spell_facets`, `spell_effective_ap`, `spell_bane_window`): the
//! AI's spell value estimate asks the core what a spell's weapon-rule tokens grant and which AP and Bane they open
//! against one defender. The facet dictionary keeps the key order the GDScript estimate has always built.
use godot::prelude::*;
use nml_core::spell::Facets;
use nml_core::unit::Ctx;

/// `spell::Facets` as the estimate's dictionary, keys in the order the old GDScript built them.
pub fn facets_dict(f: &Facets) -> VarDictionary {
    let mut d = VarDictionary::new();
    d.set("ap", f.ap);
    d.set("blast", f.blast);
    d.set("deadly", f.deadly);
    d.set("bane", f.bane);
    d.set("shred", f.shred);
    d.set("surge", f.surge);
    d.set("on6_ap", f.on6_ap);
    d.set("ignores_regen", f.ignores_regen);
    d.set("ap_vs_tough3", f.ap_vs_tough3);
    d.set("ap_vs_tough9", f.ap_vs_tough9);
    d.set("ap_vs_def3", f.ap_vs_def3);
    d.set("ap_vs_above_half", f.ap_vs_above_half);
    d.set("ap_vs_shaken", f.ap_vs_shaken);
    d.set("bane_above_half", f.bane_above_half);
    d.set("bane_tough3_low", f.bane_tough3_low);
    d.set("bane_shaken_low", f.bane_shaken_low);
    d.set("bane_def56_low", f.bane_def56_low);
    if f.bane_tough9_low > 0 { d.set("bane_tough9_low", f.bane_tough9_low); }
    if f.bane_def46_low > 0 { d.set("bane_def46_low", f.bane_def46_low); }
    d
}

/// The estimate's facet dictionary back as `spell::Facets`; a missing key is the facet's "not granted" (0 / false).
pub fn facets_of(d: &VarDictionary) -> Facets {
    let int = |k: &str| d.get(k).map_or(0, |v| crate::plain::int(&v));
    let flag = |k: &str| d.get(k).is_some_and(|v| crate::plain::flag(&v));
    Facets {
        ap: int("ap"),
        blast: int("blast"),
        deadly: int("deadly"),
        bane: flag("bane"),
        shred: flag("shred"),
        surge: flag("surge"),
        on6_ap: int("on6_ap"),
        ignores_regen: flag("ignores_regen"),
        ignores_regen_rule: "",
        ap_vs_tough3: int("ap_vs_tough3"),
        ap_vs_tough9: int("ap_vs_tough9"),
        ap_vs_def3: int("ap_vs_def3"),
        ap_vs_above_half: int("ap_vs_above_half"),
        ap_vs_shaken: int("ap_vs_shaken"),
        bane_above_half: flag("bane_above_half"),
        bane_tough3_low: int("bane_tough3_low"),
        bane_shaken_low: int("bane_shaken_low"),
        bane_def56_low: int("bane_def56_low"),
        bane_tough9_low: int("bane_tough9_low"),
        bane_def46_low: int("bane_def46_low"),
    }
}

/// The four defender fields the AP and Bane conditions read, from an `AiEv.ctx_for` dictionary. A missing Tough is 1
/// and a missing Defense is 4, the estimate's own defaults; a missing condition flag is false.
pub fn defender_of(d: &VarDictionary) -> Ctx {
    let flag = |k: &str| d.get(k).is_some_and(|v| crate::plain::flag(&v));
    Ctx {
        tough: d.get("tough").map_or(1, |v| crate::plain::int(&v)),
        defense: d.get("defense").map_or(4, |v| crate::plain::int(&v)),
        above_half_strength: flag("above_half_strength"),
        shaken_or_fatigued: flag("shaken_or_fatigued"),
        ..Default::default()
    }
}
