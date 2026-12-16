# natural_wonders

One folder per object; the folder name is the object id.

Fields of `info.yaml`:

    Unique places the generator puts on fitting terrain (core/natural_wonders.gd).
    size: tiles in a chain; terrain: every tile's terrain; near_terrain: the first
    tile must touch one of these; coastal / river / latitude: more conditions.
    yields replace the tile's own when worked (no improvements); neighbor_yields
    go to the land around; yields_tech adds yields once the owner knows a tech;
    discover: one-off reward for the first civilization to see it.

Schema: `assets/schemas/natural_wonders.schema.json`.
