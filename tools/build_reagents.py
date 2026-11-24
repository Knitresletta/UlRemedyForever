#!/usr/bin/env python3
"""Build ReagentData.lua: which professions use an item as a reagent.

The game client cannot be asked which recipes use an item, so the addon
ships a static table generated from the Forever client's own data:

  --wago DIR     CSV exports from wago.tools for the Forever build
                 (SkillLine.csv, SkillLineAbility.csv, SpellReagents.csv,
                 SpellEffect.csv, ItemEffect.csv, ItemXItemEffect.csv),
                 see https://wago.tools/db2/<Table>/csv?build=<build>.

Forever sources only (Jonatan, 06.11.2026); the vanilla database path was
removed, its recipes are not Forever's.

Usage:
    python3 tools/build_reagents.py --wago /path/csvdir --build 1.60.1.70790 -o ReagentData.lua

Only the professions in PROFESSIONS are included. Smelting spells belong to
Mining, so ore shows "Mining" next to the crafting professions that use the
bars. Reagent counts are not kept: the tooltip only says who uses the item.

Cooking reagents also get the stats their food buffs, as short labels
("Agi", "Sta, Spi"). The chain is: cooking spell -> the item it creates ->
the item's use spell -> every spell that one triggers -> the stat auras on
those. A reagent gets the union over all its recipes. Reagents whose food
buffs more than MAX_STATS different stats (spices, water) get no label,
and neither do reagents whose food gives no stat buff. Only which stat is
kept, not how much.
"""

import argparse
import datetime
import csv
import sys
from collections import defaultdict
from pathlib import Path

# skill line ID -> display name, in the order they are listed in the tooltip.
PROFESSIONS = [
    (171, "Alchemy"),
    (164, "Blacksmithing"),
    (333, "Enchanting"),
    (202, "Engineering"),
    (165, "Leatherworking"),
    (197, "Tailoring"),
    (185, "Cooking"),
    (129, "First Aid"),
    (186, "Mining"),
    (40, "Poisons"),
]
ORDER = {skill: i for i, (skill, _) in enumerate(PROFESSIONS)}
NAME = dict(PROFESSIONS)

COOKING = 185
MAX_STATS = 3
EFFECT_CREATE_ITEM = 24

# SpellEffect.EffectAura values that are a stat buff, and their label.
AURA_MOD_STAT = 29      # EffectMiscValue_0 picks the stat, see STAT_LABELS
AURA_MOD_SKILL = 30     # EffectMiscValue_0 is a skill line, named from SkillLine.csv
STAT_LABELS = {0: "Str", 1: "Agi", 2: "Sta", 3: "Int", 4: "Spi"}
AURA_LABELS = {
    13: "SP",       # spell damage done
    135: "Heal",    # healing done
    99: "AP",       # attack power
    124: "AP",      # ranged attack power
    290: "Crit",    # critical strike chance
    465: "Armor",   # bonus armor
    129: "Speed",   # movement speed (zone-bound on Forever's two speed foods)
}
# The order labels are listed in; skill names (Fishing, Herbalism) go last.
LABEL_ORDER = ["Str", "Agi", "Sta", "Int", "Spi", "AP", "Crit", "SP", "Heal", "Armor", "Speed"]


def find_column(fieldnames, *candidates):
    lowered = {f.lower(): f for f in fieldnames}
    for cand in candidates:
        if cand.lower() in lowered:
            return lowered[cand.lower()]
    raise SystemExit(f"none of {candidates} found in columns {fieldnames}")


def read_wago(directory):
    """Return (item -> set of skill IDs, {}) from wago.tools CSV exports."""
    directory = Path(directory)
    with open(directory / "SkillLineAbility.csv", newline="", encoding="utf-8") as fh:
        reader = csv.DictReader(fh)
        skill_col = find_column(reader.fieldnames, "SkillLine")
        spell_col = find_column(reader.fieldnames, "Spell")
        skill_spells = defaultdict(set)
        for row in reader:
            skill_spells[int(row[skill_col])].add(int(row[spell_col]))

    with open(directory / "SpellReagents.csv", newline="", encoding="utf-8") as fh:
        reader = csv.DictReader(fh)
        spell_col = find_column(reader.fieldnames, "SpellID")
        reagent_cols = [f for f in reader.fieldnames if f.lower().startswith("reagent")
                        and "count" not in f.lower()]
        spells = defaultdict(list)
        for row in reader:
            for col in reagent_cols:
                value = int(row[col] or 0)
                if value > 0:
                    spells[int(row[spell_col])].append(value)

    items = defaultdict(set)
    for skill_id, _ in PROFESSIONS:
        for spell_id in skill_spells.get(skill_id, ()):
            for item in spells.get(spell_id, ()):
                items[item].add(skill_id)
    return items, {}


def read_csv(directory, table):
    with open(Path(directory) / f"{table}.csv", newline="", encoding="utf-8") as fh:
        yield from csv.DictReader(fh)


def read_cooking_stats(directory):
    """Return item -> ordered list of stat labels for cooking reagents."""
    cooking_spells = {int(r["Spell"]) for r in read_csv(directory, "SkillLineAbility")
                      if int(r["SkillLine"]) == COOKING}
    skill_names = {int(r["ID"]): r["DisplayName_lang"] for r in read_csv(directory, "SkillLine")}

    reagents = {}
    for row in read_csv(directory, "SpellReagents"):
        spell = int(row["SpellID"])
        if spell in cooking_spells:
            reagents[spell] = [int(row[f"Reagent_{i}"]) for i in range(8)
                               if int(row[f"Reagent_{i}"] or 0) > 0]

    effects = defaultdict(list)
    for row in read_csv(directory, "SpellEffect"):
        effects[int(row["SpellID"])].append((
            int(row["Effect"] or 0), int(row["EffectAura"] or 0),
            int(row["EffectMiscValue_0"] or 0), int(row["EffectItemType"] or 0),
            int(row["EffectTriggerSpell"] or 0)))

    effect_spell = {int(r["ID"]): int(r["SpellID"]) for r in read_csv(directory, "ItemEffect")}
    item_spells = defaultdict(list)
    for row in read_csv(directory, "ItemXItemEffect"):
        spell = effect_spell.get(int(row["ItemEffectID"]))
        if spell:
            item_spells[int(row["ItemID"])].append(spell)

    def label(aura, misc):
        if aura == AURA_MOD_STAT:
            return STAT_LABELS.get(misc)
        if aura == AURA_MOD_SKILL:
            return skill_names.get(misc)
        return AURA_LABELS.get(aura)

    def spell_stats(spell, seen):
        """Stat labels on this spell and on everything it triggers."""
        if spell in seen:
            return set()
        seen.add(spell)
        found = set()
        for _, aura, misc, _, trigger in effects.get(spell, ()):
            name = label(aura, misc)
            if name:
                found.add(name)
            if trigger:
                found |= spell_stats(trigger, seen)
        return found

    per_item = defaultdict(set)
    for spell, items in reagents.items():
        found = set()
        for effect, _, _, created, _ in effects.get(spell, ()):
            if effect == EFFECT_CREATE_ITEM and created:
                for use_spell in item_spells.get(created, ()):
                    found |= spell_stats(use_spell, set())
        for item in items:
            per_item[item] |= found

    def order(name):
        if name in LABEL_ORDER:
            return (LABEL_ORDER.index(name), "")
        return (len(LABEL_ORDER), name)

    return {item: sorted(found, key=order) for item, found in per_item.items()
            if 0 < len(found) <= MAX_STATS}


def write_lua(items, names, out, source, cooking_stats):
    lines = []
    lines.append("-- Generated by tools/build_reagents.py, do not edit by hand.")
    lines.append(f"-- Source: {source}")
    lines.append("-- itemID -> list of indices into UlRemedy.ReagentProfessionList.")
    lines.append("")
    lines.append("UlRemedy.ReagentProfessionList = {")
    for skill, name in PROFESSIONS:
        lines.append(f'    {{ id = {skill}, name = "{name}" }},')
    lines.append("}")
    lines.append("")
    lines.append("UlRemedy.ReagentProfessions = {")
    for item in sorted(items):
        skills = sorted(items[item], key=lambda s: ORDER[s])
        idx = ", ".join(str(ORDER[s] + 1) for s in skills)
        comment = names.get(item)
        comment = f"  -- {comment}" if comment else ""
        lines.append(f"    [{item}] = {{ {idx} }},{comment}")
    lines.append("}")
    lines.append("")
    lines.append("-- itemID -> the stats buffed by the food this cooking reagent goes into.")
    lines.append(f"-- Only reagents whose food buffs 1 to {MAX_STATS} different stats are listed.")
    lines.append("UlRemedy.ReagentCookingStats = {")
    for item in sorted(cooking_stats):
        lines.append(f'    [{item}] = "{", ".join(cooking_stats[item])}",')
    lines.append("}")
    lines.append("")
    Path(out).write_text("\n".join(lines), encoding="utf-8")
    return len(items)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--wago", help="directory with wago.tools CSV exports")
    parser.add_argument("--build", help="client build the wago exports were taken from, e.g. 1.60.1.70790")
    parser.add_argument("-o", "--out", default="ReagentData.lua")
    args = parser.parse_args()
    if args.wago:
        items, names = read_wago(args.wago)
        cooking_stats = read_cooking_stats(args.wago)
        build = args.build or "unknown build"
        source = f"wago.tools DB2 exports, Forever client build {build}, fetched {datetime.date.today().isoformat()}"
    else:
        parser.error("give --wago DIR")
    count = write_lua(items, names, args.out, source, cooking_stats)
    print(f"wrote {args.out}: {count} reagent items, {len(cooking_stats)} with cooking stats")
    return 0


if __name__ == "__main__":
    sys.exit(main())
