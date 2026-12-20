#!/bin/bash
# Start the offline UI preview client (run it in the background).
# Builds tools/ui-preview/run/ (gitignored): junctions to the repo's modules,
# data, layouts and mods, the harness init.lua and a client exe.
# Exe: $EXE, else the repo root build, else ../client-builds/rc-client-1.1.
set -e
D="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$D/../.." && pwd)"
RUN="$D/run"
mkdir -p "$RUN/bridge"
for d in modules data layouts mods; do
  if [ ! -e "$RUN/$d" ]; then
    powershell.exe -NoProfile -Command "New-Item -ItemType Junction -Path '$(cygpath -w "$RUN/$d")' -Target '$(cygpath -w "$REPO/$d")' | Out-Null"
  fi
done
cp "$D/init.lua" "$RUN/init.lua"
if [ -z "$EXE" ]; then
  for c in "$REPO/otclient_gl_x64.exe" "$REPO/../client-builds/rc-client-1.1/otclient_gl_x64.exe"; do
    [ -f "$c" ] && EXE="$c" && break
  done
fi
[ -f "$EXE" ] || { echo "no otclient_gl_x64.exe found (set EXE=...)"; exit 1; }
cp -u "$EXE" "$RUN/otclient_gl_x64.exe"
rm -f "$RUN/bridge/cmd.lua"
cd "$RUN" && exec ./otclient_gl_x64.exe
