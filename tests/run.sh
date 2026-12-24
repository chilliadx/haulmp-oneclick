#!/usr/bin/env bash
# Runs the installer against a fake Steam, Proton and network. Touches nothing real.
set -u
S=$(realpath "$(dirname "$0")/../haulmp-oneclick.sh")
W=$(mktemp -d "${TMPDIR:-/tmp}/haulmp-test.XXXXXX")
mk() {  # name, library dir -> fake home
  local h=$W/$1; mkdir -p "$h/bin" "$h/.local/share/Steam/"{steamapps/common,config}
  local st=$h/.local/share/Steam lib=${2:-$h/.local/share/Steam}; mkdir -p "$lib/steamapps/common"
  printf '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"%s"\n\t}\n\t"1"\n\t{\n\t\t"path"\t\t"%s"\n\t}\n}\n' "$st" "$lib" >"$st/steamapps/libraryfolders.vdf"
  printf '"InstallConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n\t\t\t\t"Note"\t\t"a { b"\n\t\t\t}\n\t\t}\n\t}\n}\n' >"$st/config/config.vdf"
  printf '%s\n' "$lib" >"$h/lib"; echo 'MemAvailable: 16000000 kB' >"$h/meminfo"
  cat >"$h/bin/pgrep" <<'X'
#!/bin/bash
case "$*" in
  *"-x steam"*|*teamwebhelper*) [ -e "$HOME/steam_up" ];;
  *teamLaunch*|*eurotrucks2*) [ -e "$HOME/game_up" ];;
  *Launcher*) [ -e "$HOME/launcher_up" ];;
  *) exit 1;; esac
X
  cat >"$h/bin/steam" <<'X'
#!/bin/bash
echo "steam $*" >>"$HOME/calls"; L=$(cat "$HOME/lib")
app() { mkdir -p "$L/steamapps/common/$2"; printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"installdir"\t\t"%s"\n\t"StateFlags"\t\t"4"\n}\n' "$1" "$2" >"$L/steamapps/appmanifest_$1.acf"; }
case "$1" in
  -shutdown) rm -f "$HOME/steam_up";;
  -silent) touch "$HOME/steam_up"; exec sleep 8;;
  steam://install/227300) app 227300 "Euro Truck Simulator 2";;
  steam://install/1493710) app 1493710 "Proton - Experimental"; d="$L/steamapps/common/Proton - Experimental"
    cp "$HOME/bin/fakeproton" "$d/proton"; printf '"manifest"\n{\n  "require_tool_appid" "4183110"\n}\n' >"$d/toolmanifest.vdf";;
  steam://install/4183110) app 4183110 SteamLinuxRuntime_4; e="$L/steamapps/common/SteamLinuxRuntime_4/_v2-entry-point"
    printf '#!/bin/bash\nshift 2\nexec "$@"\n' >"$e"; chmod +x "$e";;
  steam://validate/227300) mkdir -p "$L/steamapps/common/Euro Truck Simulator 2/bin/win_x64"; touch "$L/steamapps/common/Euro Truck Simulator 2/bin/win_x64/eurotrucks2.exe";;
esac
X
  cat >"$h/bin/fakeproton" <<'X'
#!/bin/bash
echo "proton ${2##*/} ${*:3} | $STEAM_COMPAT_LIBRARY_PATHS | ${WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS:-} | discord=${HAULMP_DISCORD:+on} ${PROTON_REMOTE_DEBUG_CMD:-} | xalia=${PROTON_USE_XALIA:-}" >>"$HOME/calls"
C="$STEAM_COMPAT_DATA_PATH/pfx/drive_c"; H="$C/users/steamuser/AppData/Local/HaulMP/Client"
case "$2" in
  wineboot) mkdir -p "$C/windows"; touch "$C/../system.reg";;
  *WebView2.exe) mkdir -p "$C/Program Files (x86)/W"; touch "$C/Program Files (x86)/W/msedgewebview2.exe";;
  *HaulMP.Launcher.exe) [ -z "${HAULMP_DISCORD:-}" ] || { # behave like the bridge: Proton waits until the relay ends
    touch "$HOME/launcher_up"; (sleep 0.5; rm "$HOME/launcher_up") &
    exec 5<>"/dev/tcp/127.0.0.1/${HAULMP_DISCORD%%:*}"; printf '%sC' "${HAULMP_DISCORD#*:}" >&5; read -r -t 15 -u 5; [ $? = 1 ] && echo "bridge released" >>"$HOME/calls"; };;
  *HaulMP-Setup.exe) [ -e "$HOME/setup_fails" ] && exit 1
    mkdir -p "$H/versions/924/launcher"; echo 924 >"$H/current.txt"; touch "$H/versions/924/launcher/HaulMP.Launcher.exe"
    [ -e "$HOME/setup_opens" ] && { touch "$HOME/launcher_up"; sleep 1; rm "$HOME/launcher_up"; }; true;;
esac
X
  cat >"$h/bin/curl" <<'X'
#!/bin/bash
echo "curl ${!#}" >>"$HOME/calls"; while [ $# -gt 0 ]; do [ "$1" = -o ] && o=$2; shift; done
[ -e "$HOME/net_down" ] && exit 6
if [ -e "$HOME/bad_file" ]; then echo '<html>' >"$o"; else printf MZ >"$o"; truncate -s 60000000 "$o"; fi
X
  chmod +x "$h/bin/"*; printf '%s\n' "$h"
}
go() { local h=$1; shift; env -i HOME="$h" PATH="$h/bin:/usr/bin:/bin" LANG=C HAULMP_POLL=0.1 HAULMP_MEMINFO="$h/meminfo" timeout 40 bash "$S" "$@" </dev/null >"$h/out" 2>&1; echo $? >"$h/rc"; }
t() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2' want '$3'"; fi; }
has() { if grep -qF -- "$3" "$2"; then echo "PASS $1"; else echo "FAIL $1"; tail -5 "$2"; fi; }
no() { if grep -qF -- "$3" "$2" 2>/dev/null; then echo "FAIL $1"; else echo "PASS $1"; fi; }

fresh() {
  local h; h=$(mk fresh "$W/second drive/Steam Lib"); go "$h" --yes
  t "fresh install then start" "$(cat "$h/rc")" 0
  has "starts the launcher" "$h/calls" "proton HaulMP.Launcher.exe"
  has "library with spaces" "$h/calls" "second drive/Steam Lib/steamapps"
  has "Proton set for ETS2" "$h/.local/share/Steam/config/config.vdf" proton_experimental
  has "other settings kept" "$h/.local/share/Steam/config/config.vdf" '"a { b"'
  : >"$h/calls"; go "$h"
  t "second click starts at once" "$(cat "$h/rc")" 0
  no "second click downloads nothing" "$h/calls" curl
  no "second click leaves Steam open" "$h/calls" shutdown
  go "$h" --check; t "check after install" "$(cat "$h/rc")" 0
  go "$h" --uninstall --yes; t "uninstall" "$(cat "$h/rc")" 0
  t "menu entry removed" "$(ls "$h/.local/share/applications")" ""
  t "HaulMP kept" "$(find "$W/second drive" -name HaulMP.Launcher.exe | wc -l)" 1
}
opens() { local h; h=$(mk opens); touch "$h/setup_opens"; go "$h" --yes; t "installer opens HaulMP itself" "$(cat "$h/rc")" 0
  has "notices HaulMP is open" "$h/out" "installed and open"; no "HaulMP not opened twice" "$h/calls" "proton HaulMP.Launcher.exe"
  go "$h"; has "next click opens it" "$h/calls" "proton HaulMP.Launcher.exe"; no "browser sandbox kept" "$h/calls" "no-sandbox"; }
tips() { local h s; h=$(mk tips); go "$h" --yes; has "first start shows tips" "$h/out" "Alt+Tab"; no "enough memory, no warning" "$h/out" "low memory"
  s="$h/.local/share/Steam/steamapps/compatdata/227300/pfx/drive_c/users/steamuser/AppData/Local/HaulMP/Skins"; mkdir -p "$s"; echo x >"$s/verified-packages.txt"
  echo 'MemAvailable: 4000000 kB' >"$h/meminfo"; go "$h"; t "low memory still starts" "$(cat "$h/rc")" 0
  has "low memory warned" "$h/out" "low memory: 3906 MB"; no "tips only on first start" "$h/out" "Alt+Tab"; }
discord() { local h; h=$(mk discord); go "$h" --yes; has "Discord off by default" "$h/calls" "discord= "
  has "Xalia off for the mouse fix" "$h/calls" "xalia=0"
  t "relay tests" "$(python3 -I "$(dirname "$S")/tests/relay_test.py" 2>&1 | tail -n1)" "relay ok"
  go "$h" --discord-on; t "Discord switched on" "$(cat "$h/rc")" 0; : >"$h/calls"; go "$h"
  has "bridge started beside HaulMP" "$h/calls" "discord=on \"$h/.local/share/haulmp-oneclick/discord/haulmp-discord.exe\""
  has "bridge ends with the game" "$h/calls" "bridge released"; t "closes normally with Discord on" "$(cat "$h/rc")" 0
  t "no relay left behind" "$(pgrep -f "$h/.local/share/haulmp-oneclick/discord/relay.py")" ""
  go "$h" --discord-off; : >"$h/calls"; go "$h"; has "Discord switched off again" "$h/calls" "discord= "
  go "$h" --uninstall --yes; t "Discord files removed" "$(find "$h/.local/share/haulmp-oneclick" 2>/dev/null)" ""; }
declined() { local h; h=$(mk declined); go "$h"; t "no consent stops" "$(cat "$h/rc")" 130; t "no consent changes nothing" "$(cat "$h/calls" 2>/dev/null)" ""; }
nonet() { local h; h=$(mk nonet); touch "$h/net_down"; go "$h" --yes; t "no network fails" "$(cat "$h/rc")" 1; has "no network message" "$h/out" "Could not download"
  rm "$h/net_down"; go "$h" --yes; t "resumes after network returns" "$(cat "$h/rc")" 0; }
badfile() { local h; h=$(mk badfile); touch "$h/bad_file"; go "$h" --yes; t "bad download fails" "$(cat "$h/rc")" 1; no "bad download never runs" "$h/calls" "proton WebView2"; }
badsetup() { local h; h=$(mk badsetup); touch "$h/setup_fails"; go "$h" --yes; t "failed setup reported" "$(cat "$h/rc")" 1
  rm "$h/setup_fails"; go "$h" --yes; t "retry works" "$(cat "$h/rc")" 0; t "WebView2 downloaded once" "$(grep -c 'curl.*2124701' "$h/calls")" 1; }
gaming() { local h; h=$(mk gaming); touch "$h/steam_up" "$h/game_up"; go "$h" --yes; t "running game blocks" "$(cat "$h/rc")" 1; no "Steam not closed mid-game" "$h/calls" shutdown; }
badvdf() { local h; h=$(mk badvdf); echo '"Other" { }' >"$h/.local/share/Steam/config/config.vdf"; go "$h" --yes; t "odd Steam config refused" "$(cat "$h/rc")" 1
  t "odd config untouched" "$(cat "$h/.local/share/Steam/config/config.vdf")" '"Other" { }'; }
for f in fresh opens tips discord declined nonet badfile badsetup gaming badvdf; do $f >"$W/$f.res" 2>&1 & done; wait
cat "$W"/*.res; r=$(grep -c '^FAIL' "$W"/*.res | awk -F: '{s+=$2} END{print s}')
echo "passed $(cat "$W"/*.res | grep -c '^PASS'), failed $r"
if [ "$r" = 0 ]; then rm -rf "${W:?}"; else echo "kept: $W"; fi
[ "$r" = 0 ]
