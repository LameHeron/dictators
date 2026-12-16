# eras

One folder per object; the folder name is the object id.

Fields of `info.yaml`:

    Historical eras in order. Every tech and civic names its era. A player enters
    an era when it learns its first tech of that era (never goes back).
    start_year: the usual year the era begins at standard speed (for the era screen).
    color: accent color of the era in trees and the era screen.
    features: highlights of the era ({en, ru} lines), listed on the new era screen.

scene.png (192x96) is the picture of the new era screen and scene_<name>.png its
moving parts, drawn by tools/gen_era_art.py. `scene_anim` in info.yaml animates
them (libs/gdcore/ui/era_scene.gd), in scene pixels, speeds in pixels a second:

    move     sprite at x, y going sideways at speed (negative = left); wraps
             around the picture or the range [x0, x1]; pingpong: back and forth;
             bob: rocking in pixels; trail: contrail color; smoke: [dx, dy]
             chimney on the sprite (smoke_color)
    lift     sprite at x riding between y: [top, bottom] at speed
    smoke    puffs rising from x, y: color, size, rise, drift, puffs, period
    turbine  three blades turning around x, y: length, speed (radians/s), color
    flag     a flag waving on the pole whose top is x, y: color
    twinkle  count stars twinkling in rect [x, y, w, h]: color
    glint    count glints on water in rect: color
    blink    a light at x, y blinking every period seconds: color

Schema: `assets/schemas/eras.schema.json`.
