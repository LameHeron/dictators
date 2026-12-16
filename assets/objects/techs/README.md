# techs

One folder per object; the folder name is the object id.

Fields of `info.yaml`:

    Technology tree. cost: science points (scaled by rules.science.cost_multiplier_pct).
    requires: prerequisite techs. What a tech unlocks is declared on the unlocked
    item (units, buildings, districts, governments... via requires_tech).
    effects: optional modifiers granted to the owner (see effects in README).

Schema: `assets/schemas/techs.schema.json`.
