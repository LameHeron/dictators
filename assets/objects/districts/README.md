# districts

One folder per object; the folder name is the object id.

Fields of `info.yaml`:

    Districts occupy their own tile next to the city (within rules.city.work_radius).
    The tile's own yields are replaced by the district's yields + adjacency.
    terrain: where it can be placed. water: true = placed on water tiles.
    adjacency: bonus per neighbor; per: neighbors needed for one bonus (default 1).
    match: terrain | resource | district | river | city_center | any_district
    specialists: slots for specialists of this kind.
    effects: modifiers applied to the owning city (see README, "Effects").

Schema: `assets/schemas/districts.schema.json`.
