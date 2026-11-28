# tools/

This is the offline pipeline. It does not ship with the mod. It needs Python
3.11 or later and uses only the standard library.

```bash
python3 -m tools.emit_lua      # regenerate data/*.lua
python3 -m tools.export_golden # regenerate spec fixtures
python3 -m pytest tools/tests  # pipeline tests
```

## Previewing the tiling

```bash
lua5.2 tools/render.lua [depth] [unit] [extent] [out.svg]
lua5.2 tools/render_bands.lua [hat-size] [band] [tiles] [out.svg]
```

`render.lua` draws the tiling itself, with reflected hats in dark blue.
`render_bands.lua` shows how the mod will look in the game: it rasterises the
hat cells onto Factorio's tile grid and puts unbuildable bands between them.

Both scripts use the Lua descent, so they run the same code that ships.
To make a PNG, run `rsvg-convert -w 900 x.svg -o x.png`.

## Showcase screenshots

```bash
tools/showcase.sh                 # all five planets
tools/showcase.sh nauvis gleba    # some of them
```

`showcase.sh` builds a base in five stages on each planet, with the mod in
`tools/showcase/`. It takes a screenshot of each stage and a wide shot of the
last one, and records a silent clip of each stage. Stage 5 and the wide
shot go to `docs/preview/showcase/`, the other screenshots to
`~/Videos/hattorio-showcase/stills/`, and the clips to
`~/Videos/hattorio-showcase/`.

Each clip has its own camera move. Stage 1 pushes in on the first block.
Stages 2 to 4 cross the base from left to right and close in a little.
Stage 5 starts on its block and pulls out until the whole base shows.

The script runs the Steam copy of Factorio with graphics, because a
screenshot needs a renderer. The game gets its own config, mods and save
folders in `~/.cache/hattorio/showcase/`, so your own game stays as it is. A
game window opens while the script runs.

The builder places a building only where the game allows it, so no building
stands on a band. A stage fails if fewer than 60% of its miners, furnaces and
assemblers work. A machine counts as working if it works at any of 30
checks, one each second, at the end of 5 minutes of game time. The script
also stops after 5 minutes without progress, and after an hour in all.

```bash
FACTORIO_API_KEY=... python3 -m tools.portal_images FIRST.jpg [MORE.jpg ...]
```

`portal_images.py` sets the gallery of the mod page to the files given, in
that order. The first file leads the gallery. The portal deletes each image
that is not in the list. So give all the files that the gallery must show,
the old ones too. The script lists the files and waits for `yes` before
it uploads anything. A second run with the same files gives the same
gallery, because the portal makes the id of an image from its SHA1.

The key needs the *ModPortal: Edit Mods* permission.

The script does not read the current gallery, because the public mod API
caches its answer. In the first real upload on 2026-11-27, a stale empty
list made the portal delete an image.

## Trailer

```bash
python3 -m tools.trailer tools/trailer/hattorio.toml          # render
python3 -m tools.trailer tools/trailer/hattorio.toml --print  # command only
```

`trailer.py` cuts a trailer from the showcase clips with `ffmpeg`. The edit
list names the shots, the captions, the title card and the music. The
header of `tools/trailer/hattorio.toml` lists its keys. The trailer is 1920
by 1080 at 60 frames per second. The music fades in over 1 s and out over
4 s, at -14 LUFS, the level that YouTube plays at. Without music the
trailer is silent.

The font is Titillium Web SemiBold, the font of the game's interface, under
the SIL Open Font License. Put the TTF file at the path in `[video] font`.
