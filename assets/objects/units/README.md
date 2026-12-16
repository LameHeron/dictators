# units

One folder per object; the folder name is the object id.

Fields of `info.yaml`:

    Units. cost: shields; attack/defense/moves as in Civ 1.
    domain: land | sea. requires_tech: unlocking tech (omit = available at start).
    obsoleted_by: replacement unit (the old one can no longer be built once available).
    abilities: found_city, build_improvements. cargo: land units a ship can carry.
    glyph: 1-2 letters for the placeholder unit icon.

Schema: `assets/schemas/units.schema.json`.
