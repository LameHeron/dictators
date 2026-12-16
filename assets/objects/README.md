# Game objects

One folder per object: `<type>/<id>/`. The folder name is the object id and must be
lowercase (`a-z`, `0-9`, `_`).

| File | Required | Contents |
|------|----------|----------|
| `info.yaml` | yes | The object's data; schema `assets/schemas/<type>.schema.json`; `order` sorts objects in a type |
| `description.md` | no | Player-facing text in `## en` and `## ru` sections |
| `sprite.png` | no | Main picture; other PNGs in the folder are extra pictures or variants |
| `sprite.yaml` | no | Written by `tools/gen_sprites.py`: the PNGs it generated and may overwrite |
| `sounds/<event>.yaml` | no | Object sounds in the FM format of `assets/sounds/` |

Anything else in an object folder is an error in `tools/build_data`.
Each type folder has a README.md with the meaning of its fields.
