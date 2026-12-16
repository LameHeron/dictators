# improvements

One folder per object; the folder name is the object id.

Fields of `info.yaml`:

    Tile improvements built by units with the build_improvements ability.
    layer: road improvements coexist with one land improvement (farm or mine).
    bonus: per-terrain yield bonus. requires_water: needs adjacent river, ocean or farm.
    layer pipeline_oil / pipeline_gas: pipelines (pipeline: oil | gas), coexist with every other layer;
    subsea: laid on water by units with the lay_pipelines ability. requires_resource: strategic
    resources the builder must hold. gold_cost: gold paid when the work starts.
    power: energy of a power plant (power_by_terrain overrides it per terrain); layer power: plants
    that share the tile with a farm or mine; layer power_line: the grid (see core/power_grid.gd).
    requires_land_neighbor: only next to land.
    layer watch: signal fires and watchtowers, coexist with every other layer; vision: tiles seen
    around the post, signal_range: alarm range to other posts and cities, defense_pct: defense bonus
    of land units on the tile (see core/watch.gd).

Schema: `assets/schemas/improvements.schema.json`.
