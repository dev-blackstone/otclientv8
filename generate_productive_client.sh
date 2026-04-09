#!/bin/bash
# cd "/c/Users/leona/Desktop/Development/Open-Tibia/Rising Continents/otclientv8"
find . -type f \( -name ".gitignore" -o -name "*.frag" -o -name "*.vert" \) -exec sed -i 's/\r$//' {} +
rm -rf ./productive_client
mkdir -p ./productive_client

cp -r ./modules ./productive_client/
cp -r ./data ./productive_client/
cp -r ./mods ./productive_client/
cp -r ./layouts ./productive_client/
cp "./init - PROD.lua" ./productive_client/init.lua

cp ./otclient_dx_x64.exe ./productive_client/otclient_dx_x64.exe
cp ./otclient_gl_x64.exe ./productive_client/otclient_gl_x64.exe
