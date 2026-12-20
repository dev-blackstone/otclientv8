#!/bin/bash
# usage: ui.sh 'lua code'   |   ui.sh - < file.lua
# Sends Lua to the running preview client, prints the JSON result and
# crops any screenshot taken with P.shot(name, delay, widgetId).
D="$(cd "$(dirname "$0")" && pwd)"
OUT="$APPDATA/OTClientV8/rc-ui-preview/bridge_out.json"
ID="$(date +%s%N)"
if [ "$1" = "-" ]; then CODE="$(cat)"; else CODE="$1"; fi
mkdir -p "$D/run/bridge"; printf -- '--id:%s\n%s\n' "$ID" "$CODE" > "$D/run/bridge/cmd.lua"
for i in $(seq 1 150); do
  if [ -f "$OUT" ] && grep -q "\"$ID\"" "$OUT"; then
    cat "$OUT"; echo
    grep -o 'crop: [^"]*' "$OUT" | while read -r _ png x y w h; do
      out="${png%.png}_crop.png"
      powershell.exe -NoProfile -Command "Add-Type -AssemblyName System.Drawing; \$s=[System.Drawing.Bitmap]::FromFile('$png'); \$r=New-Object System.Drawing.Rectangle $x,$y,([Math]::Min($w,\$s.Width-$x)),([Math]::Min($h,\$s.Height-$y)); \$d=\$s.Clone(\$r,\$s.PixelFormat); \$s.Dispose(); \$d.Save('$out'); \$d.Dispose()"
      echo "cropped: $out"
    done
    exit 0
  fi
  sleep 0.2
done
echo "timeout waiting for client (is it running? start.sh)"; exit 1
