# resources

One folder per object; the folder name is the object id.

Fields of `info.yaml`:

    Special resources. bonus is added to the terrain yield.
    terrain lists where the resource may appear (map validation and generator).
    frequency: relative weight for the generator.
    kind: bonus | strategic | luxury | manufactured. A manufactured resource
    (silicon_wafers, microchips) is never on the map: it has no terrain, bonus or
    deposit and is made by buildings with produces_resource (libs/gdcore/core/industry.gd).

Schema: `assets/schemas/resources.schema.json`.
