# RC client skin (dev tool)

Draws the Rising Continents look into the `retro` layout images from the design system's colour tokens
(`tokens.json`, copied from the "Rising Continents" design system). No dependencies, Node 18+.

    node tools/rc-skin/build.mjs                  # rewrite layouts/retro/images/{ui,options} + data/images/ui/button_gold.png
    node tools/rc-skin/marks-font.mjs             # the ! and ? above NPCs (data/fonts/rc-marks-18px)
    # data/fonts/terminus-15px-bold (gold amount while hovered) = terminus-14px-bold with column 2 and row 9 of every glyph doubled
    node tools/rc-skin/title-font.mjs             # the title of the banner (data/fonts/rc-title-32px)
    node tools/rc-skin/banner.mjs                 # the band behind it (data/images/ui/banner.png)
    node tools/rc-skin/battle.mjs                 # the "hide summons" filter icon (data/images/game/battle)
    node tools/rc-skin/bosses.mjs                 # the icons of the boss window (modules/z_game_bosses/images)
    node tools/rc-skin/build.mjs --sheet out.png  # also a before/after contact sheet
    node tools/rc-skin/build.mjs --out <dir>      # write to a folder instead (for the design system's asset group)

- Frames (windows, mini-windows, panels, buttons, tabs, fields, slots, bars) are drawn in the web
  components' style; icon sheets (scrollbar, arrows, miniwindow buttons, spinbox...) are recoloured.
- Each image keeps the retro image's name, size, slice borders and state rows, so no `.otui` geometry changes.
- `source/` keeps the original grey images; recolouring always starts from them, so reruns give the same files.
- Images with a 1px slice border (`textedit`, `panel_flat`...) stay flat: an inner bevel would tile across the widget.
