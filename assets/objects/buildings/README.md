# buildings

One folder per object; the folder name is the object id.

Fields of `info.yaml`:

    Buildings. district: where it is built (city_center or a district id).
    upkeep: gold per turn. wonder: true = only one in the world.
    project: true = not a building but a one-off project; victory: science ends the game.
    pipeline_terminal: oil | gas: a sea terminal linking the city's pipelines to every other terminal.
    produces_resource: a manufactured resource the owner holds while it holds every
    requires_resource input; a powered city makes rules.industry.powered_output units
    (wafer_plant: quartz -> silicon_wafers, chip_fab: silicon_wafers -> microchips).
    specialists: extra specialist slots. effects: modifiers on the city (or player).
    unique_to: a civilization's own building, only it can build it (shown on the new game screen).

Schema: `assets/schemas/buildings.schema.json`.
