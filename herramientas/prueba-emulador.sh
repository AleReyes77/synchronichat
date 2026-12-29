#!/usr/bin/env bash
# Corre la prueba completa en un emulador: enciende un nodo en la computadora, instala la app y toma capturas.
# La prueba escribe "CAPTURA:nombre" en el registro cada vez que una pantalla está lista.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p capturas
app=io.github.alereyes77.synchronichat

dart run herramientas/nodo_pc.dart --eco --puerto=47474 > capturas/nodo.txt 2>&1 < <(sleep infinity) &
nodo=$!
trap 'kill $nodo 2>/dev/null || true; adb logcat -d > capturas/registro.txt 2>/dev/null || true' EXIT

# El emulador va lento y a veces Android avisa que su pantalla de inicio no responde. Ese aviso taparía las capturas.
adb shell settings put global hide_error_dialogs 1
adb shell am force-stop com.android.launcher3

# -g concede los permisos al instalar, porque nadie puede tocar los avisos de Android durante la prueba.
adb install -g build/app/outputs/flutter-apk/app-debug.apk
adb logcat -c
adb emu geo fix -86.2504 12.1328
adb shell settings put secure location_mode 3
adb shell am start -n "$app/.MainActivity"

limite=$((SECONDS + 420))
vistas=0
while ((SECONDS < limite)); do
  adb logcat -d -s flutter:I > capturas/flutter.txt || true
  while read -r nombre; do
    adb exec-out screencap -p > "capturas/$nombre.png"
    echo "Captura: $nombre"
    vistas=$((vistas + 1))
  done < <(grep -o 'CAPTURA:[a-z0-9-]*' capturas/flutter.txt | tail -n +$((vistas + 1)) | cut -d: -f2)
  if grep -q 'All tests passed' capturas/flutter.txt; then echo "Prueba superada"; exit 0; fi
  if grep -qE 'Some tests failed|EXCEPTION CAUGHT|\[E\]' capturas/flutter.txt; then break; fi
  sleep 0.4
done
cat capturas/flutter.txt capturas/nodo.txt
echo "La prueba en el emulador no terminó bien"
exit 1
