# RC UI preview harness (dev tool)

Runs the real OTClientV8 binary offline against this repo's `modules/`, `data/`,
`layouts/`, `mods/` with its own `init.lua`, and executes Lua sent through
`run/bridge/cmd.lua`. Lets you (or Claude) render, click and screenshot UI
without a server. Settings/output go to `%APPDATA%/OTClientV8/rc-ui-preview`
(separate from the real client's profile). Run from Git Bash.

`start.sh` builds the gitignored `run/` folder: junctions to the repo folders
(edits show up live), a copy of `init.lua` and of the client exe (`$EXE`, else
`otclient_gl_x64.exe` in the repo root, else `../client-builds/rc-client-1.1/`).

    tools/ui-preview/start.sh        # launch (keep in background), ~3 s to boot
    ui.sh 'lua'              # run Lua, print JSON {ok, err, ret, log}
    ui.sh - <<'EOF' ... EOF  # multi-line

Inside the command, `print` goes to `log`, `return x` to `ret`; returning a
function defers it ~150 ms so layout has settled (use it for rects/trees).

| Helper | Does |
|---|---|
| `P.things()` | load 10.98 dat/spr so UIItem/UICreature render |
| `P.game()` | show offline game interface (map panel hidden; it crashes offline) |
| `P.clean()` | hide login window + background art |
| `P.show(path or otui string)` | display a window (replaces the previous preview) |
| `P.focus(id)` | make an existing module window the `P.find` scope |
| `P.find(id)` | widget by id (preview first, then root) |
| `P.click(id)` / `P.text(id, s)` | fire onMousePress+onClick / set text |
| `P.opcode(module, code, tbl)` | feed fake server JSON to `modules[m].onExtendedOpcode` |
| `P.reload(module)` | hot-reload a module's .lua/.otui from disk |
| `P.reloadAll()` | reload all styles, images and modules from disk (the client's Ctrl+Shift+R) |
| `P.tree(id, depth, all)` | id/class/rect/text/visible tree |
| `P.overflow(id)` | children sticking out of their parent |
| `P.shot(name, delay, id, pad)` | screenshot; with `id` ui.sh writes `<name>_crop.png` |
| `P.debug(on)` / `P.size(w,h)` / `P.wait(ms)` | debug boxes / window size / delay result |

Changing `init.lua` needs a restart; module code only needs `P.reload`, styles and skin images `P.reloadAll()`.
Hover/pressed states can't be faked from Lua; use computer-use on the window if needed.
