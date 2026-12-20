# HD sprites (dev tool, prototype)

Upscales every 32x32 sprite of `data/things/1098/Tibia.spr` to 64x64 with a pixel-art scaler and
writes an OTCv8 HD sprite pack (`.cwm`, one PNG per sprite id). No redrawing, no dependencies.

    node tools/hd-sprites/build.mjs --algo xbr --out Tibia_hd.cwm          # full pack (~3 min, ~240 MB)
    node tools/hd-sprites/build.mjs --sheet cmp.png --sample 15            # nearest | scale2x | xbr
    node tools/hd-sprites/build.mjs --sheet cmp.png --ids 31677,110867 --zoom 5 --per-row 1

- `xbr` (2xBR level 1) gives smooth outlines; `scale2x` keeps the blocky look and only rounds stair steps.
- The client loads a `.cwm` instead of the `.spr` when `g_sprites.loadSpr` finds one under the given
  name. Sprites must be loaded before the first thing is drawn (at login): swapping them while items
  are already cached draws them at half size.
