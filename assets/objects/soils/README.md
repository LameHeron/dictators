# soils

One folder per object; the folder name is the object id.

Fields of `info.yaml`:

    Soil types of land tiles (see core/living_map.gd). fertility: the level a
    tile's fertility returns to when left alone (0..100). The generator picks the
    soil from terrain and climate; eruptions turn land volcanic.

Schema: `assets/schemas/soils.schema.json`.
