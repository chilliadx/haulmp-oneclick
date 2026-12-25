#!/usr/bin/env bash
# haulmp-oneclick - one-click HaulMP (ETS2) setup and launcher for Linux.
# Unofficial; not affiliated with HaulMP or SCS Software. MIT, see LICENSE.
# Launch logic derived from haulmp-linux (MIT, haulmp-linux contributors).
set -uo pipefail

VERSION=0.1.4
ETS2=227300
PROTON=1493710                      # Proton Experimental
SETUP_URL=https://accounts.haulmp.com/download
WEBVIEW_URL='https://go.microsoft.com/fwlink/p/?LinkId=2124701'   # full x64 runtime
REPO=chilliadx/haulmp-oneclick
: "${HOME:?HOME is not set}"
DATA=${XDG_DATA_HOME:-$HOME/.local/share}/haulmp-oneclick
CACHE=${XDG_CACHE_HOME:-$HOME/.cache}/haulmp-oneclick
MENU=${XDG_DATA_HOME:-$HOME/.local/share}/applications/haulmp-oneclick.desktop
LOG=$DATA/haulmp.log
POLL=${HAULMP_POLL:-3}
SELF=$(realpath "${BASH_SOURCE[0]}")
STEAM='' GAME='' COMPAT='' PROTON_DIR='' RUNTIME='' RUNTIME_ID='' UI=term ZPID=''
YES=0
RELAY=''
UPDATE_DIR=''
STARTED=0                           # HaulMP's installer opened HaulMP itself
LIBS=()

usage() {
  cat <<U
haulmp-oneclick $VERSION
  (no option)   install what is missing, then start HaulMP
  --install     install or repair, without starting HaulMP afterwards
  --check       show what is ready; changes nothing
  --fix         find what is missing or broken and repair it
  --report      copy a problem report to paste on GitHub or the forum
  --update      get the newest version of this tool
  --discord-on  show your HaulMP status in Discord (off by default)
  --discord-off stop showing it
  --uninstall   remove this tool and its menu entry (keeps HaulMP and ETS2)
  --yes         do not ask questions
Environment: STEAM_ROOT_OVERRIDE, HAULMP_BROWSER_FLAGS, HAULMP_NO_UPDATE_CHECK=1, PROTON_LOG=1
U
}

# ---------- messages ----------
log() { printf '[%(%H:%M:%S)T] %s\n' -1 "$*"; }

pick_ui() {
  [[ -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]] || return 0
  if command -v zenity >/dev/null; then UI=zenity
  elif command -v kdialog >/dev/null; then UI=kdialog; fi
}

progress_open() {
  [[ $UI == zenity ]] || return 0
  local dir; dir=$(mktemp -d "$DATA/ui.XXXXXX"); mkfifo -m 600 "$dir/pipe"
  zenity --progress --pulsate --no-markup --width=460 --title="HaulMP setup" \
    --text="Starting..." <"$dir/pipe" >/dev/null 2>&1 9>&- &
  ZPID=$!
  exec 8>"$dir/pipe"; rm -f "${dir:?}/pipe"; rmdir "$dir"
}
progress_close() {
  [[ -n $ZPID ]] || return 0
  local z=$ZPID; ZPID=''
  exec 8>&-; kill "$z" 2>/dev/null; wait "$z" 2>/dev/null; return 0
}
alive() {   # stop when the person pressed Cancel
  [[ -z $ZPID ]] || kill -0 "$ZPID" 2>/dev/null || { ZPID=''; log "cancelled"; exit 130; }
}
step() {
  log "$*"; alive
  [[ -z $ZPID ]] || printf '# %s\n' "$*" >&8 2>/dev/null
  [[ $UI != kdialog ]] || kdialog --title "HaulMP setup" --passivepopup "$*" 5 >/dev/null 2>&1 9>&- &
}
die() {
  log "ERROR $*"; progress_close
  case $UI in
    zenity) zenity --error --no-markup --width=460 --title=HaulMP --text="$*"$'\n\n'"Log: $LOG" 2>/dev/null ;;
    kdialog) kdialog --title HaulMP --error "$*"$'\n\n'"Log: $LOG" 2>/dev/null ;;
  esac
  exit 1
}
ask() {
  (( YES )) && return 0
  case $UI in
    zenity) zenity --question --no-markup --width=460 --title="HaulMP setup" --text="$*" 2>/dev/null ;;
    kdialog) kdialog --title "HaulMP setup" --yesno "$*" 2>/dev/null ;;
    *) [[ -t 0 ]] || return 1
       local a; read -rp "$* [y/N] " a; [[ $a == [yY]* ]] ;;
  esac
}

tell() {   # a message that waits for OK
  log "$*"
  (( YES )) && return 0
  case $UI in
    zenity) zenity --info --no-markup --width=460 --title=HaulMP --text="$*" >/dev/null 2>&1 ;;
    kdialog) kdialog --title HaulMP --msgbox "$*" >/dev/null 2>&1 ;;
  esac
  return 0
}

# ---------- tips ----------
first_start_tip() {   # until HaulMP has fetched its skins once
  [[ ! -s $COMPAT/pfx/drive_c/users/steamuser/AppData/Local/HaulMP/Skins/verified-packages.txt ]] || return 0
  local t="First start: HaulMP may download for several minutes before ETS2 opens. This is normal."$'\n\n'"If your mouse disappears in the game, press Alt+Tab, finish signing in in the HaulMP window, then go back to ETS2."
  log "first start: showing tips"
  case $UI in
    zenity) zenity --info --no-markup --width=460 --title="HaulMP: first start" --text="$t" >/dev/null 2>&1 8>&- 9>&- & ;;
    kdialog) kdialog --title "HaulMP: first start" --msgbox "$t" >/dev/null 2>&1 9>&- & ;;
    *) printf '%s\n' "$t" ;;
  esac
}
memory_tip() {
  local mb; mb=$(awk '/^MemAvailable:/{print int($2/1024)}' "${HAULMP_MEMINFO:-/proc/meminfo}" 2>/dev/null)
  [[ -n $mb ]] && (( mb < 8000 )) || return 0
  log "low memory: $mb MB free"
  [[ $UI == term ]] || ! command -v notify-send >/dev/null ||
    notify-send -a HaulMP -i dialog-warning "Low memory for busy servers" \
      "About $((mb / 1024)) GB is free. Closing your browser and other big apps can reduce stutter." 2>/dev/null
  return 0
}

# ---------- finding things ----------
find_steam() {
  local c
  for c in "${STEAM_ROOT_OVERRIDE:-}" "$HOME/.local/share/Steam" "$HOME/.steam/root" "$HOME/.steam/steam"; do
    [[ -n $c && -d $c/steamapps ]] && { STEAM=$(realpath "$c"); return 0; }
  done
  return 1
}
find_libs() {
  local p; local -A seen=(); LIBS=()
  while IFS= read -r p; do
    [[ -d $p/steamapps ]] || continue
    p=$(realpath "$p"); [[ -z ${seen[$p]:-} ]] || continue
    seen[$p]=1; LIBS+=("$p")
  done < <(printf '%s\n' "$STEAM"
    sed -nE 's/^[[:space:]]*"path"[[:space:]]+"(\/.*)"[[:space:]]*$/\1/p' \
      "$STEAM/steamapps/libraryfolders.vdf" 2>/dev/null)
}
manifest() {
  local l
  for l in "${LIBS[@]}"; do
    [[ -r $l/steamapps/appmanifest_$1.acf ]] && { printf '%s\n' "$l/steamapps/appmanifest_$1.acf"; return 0; }
  done
  return 1
}
acf() { sed -nE "s/^[[:space:]]*\"$2\"[[:space:]]+\"(.*)\"[[:space:]]*\$/\\1/p" "$1" | head -n1; }
app_dir() {
  local m n; m=$(manifest "$1") || return 1
  n=$(acf "$m" installdir)
  [[ -n $n && -d ${m%/*}/common/$n ]] && printf '%s\n' "${m%/*}/common/$n"
}
app_ready() {   # fully installed, nothing pending
  local m; m=$(manifest "$1") || return 1
  [[ $(acf "$m" StateFlags) == 4 ]] && app_dir "$1" >/dev/null
}
discover() {
  find_steam || return 1
  find_libs
  GAME=$(app_dir $ETS2) || GAME=''
  COMPAT=''; [[ -z $GAME ]] || COMPAT=${GAME%/common/*}/compatdata/$ETS2
  PROTON_DIR=$(app_dir $PROTON) || PROTON_DIR=''
  RUNTIME='' RUNTIME_ID=''
  if [[ -r $PROTON_DIR/toolmanifest.vdf ]]; then
    RUNTIME_ID=$(sed -nE 's/.*"require_tool_appid"[[:space:]]+"([0-9]+)".*/\1/p' "$PROTON_DIR/toolmanifest.vdf")
    local d; [[ -n $RUNTIME_ID ]] && d=$(app_dir "$RUNTIME_ID") && [[ -x $d/_v2-entry-point ]] && RUNTIME=$d/_v2-entry-point
  fi
  return 0
}
has_windows_game() { [[ -n $GAME && -f $GAME/bin/win_x64/eurotrucks2.exe ]]; }
has_prefix() { [[ -n $COMPAT && -f $COMPAT/pfx/system.reg && -d $COMPAT/pfx/drive_c/windows ]]; }
has_webview() {
  has_prefix && [[ -n $(find "$COMPAT/pfx/drive_c" -type f -iname msedgewebview2.exe -print -quit 2>/dev/null) ]]
}
launcher() {   # HaulMP updates itself; current.txt names the live version
  local c="$COMPAT/pfx/drive_c/users/steamuser/AppData/Local/HaulMP/Client" v e
  [[ -r $c/current.txt ]] || return 1
  v=$(tr -cd '0-9' <"$c/current.txt")
  e="$c/versions/$v/launcher/HaulMP.Launcher.exe"
  [[ -n $v && -f $e ]] && printf '%s\n' "$e"
}

steam_up()  { pgrep -u "$UID" -x steam >/dev/null; }
helper_up() { pgrep -u "$UID" -f '[s]teamwebhelper' >/dev/null; }
game_up()   { pgrep -u "$UID" -f '[S]teamLaunch AppId=' >/dev/null || pgrep -u "$UID" -f '^[A-Z]:.*eurotrucks2\.exe' >/dev/null; }
haulmp_up() { pgrep -u "$UID" -f '^[A-Z]:.*HaulMP(\.Launcher|-Setup)?\.exe' >/dev/null; }

launcher_up() { pgrep -u "$UID" -f '^[A-Z]:.*HaulMP\.Launcher\.exe' >/dev/null; }

ets2_up() { pgrep -u "$UID" -f '^[A-Z]:.*eurotrucks2\.exe' >/dev/null; }

# ---------- Steam ----------
wait_until() {  # seconds, command...
  local end=$((SECONDS + $1)); shift
  until "$@"; do (( SECONDS < end )) || return 1; alive; sleep "$POLL"; done
}
steam_down() { ! steam_up; }
steam_bg() { setsid steam "$@" >/dev/null 2>&1 8>&- 9>&- & }
start_steam() {
  steam_up && return 0
  step "Starting Steam. Sign in if it asks you to."
  steam_bg -silent
  wait_until 180 steam_up || die "Steam did not start. Open it yourself, then try again."
  wait_until 180 helper_up || die "Steam did not finish starting."
  sleep "$POLL"
}
wait_app() {  # appid, name
  local m got total
  discover; app_ready "$1" && return 0
  start_steam
  step "Asking Steam to install $2. Confirm it in Steam."
  steam_bg "steam://install/$1"
  local end=$((SECONDS + 21600))
  until discover; app_ready "$1"; do
    (( SECONDS < end )) || die "$2 did not finish installing in Steam."
    if m=$(manifest "$1"); then
      got=$(acf "$m" BytesDownloaded) total=$(acf "$m" BytesToDownload)
      if [[ ${total:-0} -gt 0 ]]; then step "Steam is downloading $2: $((${got:-0} * 100 / total))%"; fi
    fi
    alive; sleep "$POLL"
  done
}

# Read or set the Proton choice for ETS2 in Steam's config.vdf.
compat_tool() {  # get|set FILE [tool]
  python3 -I - "$1" "$2" "$ETS2" "${3:-}" <<'PY'
import os, re, sys, tempfile
mode, path, app, tool = sys.argv[1:]
raw = open(path, encoding="utf-8", errors="surrogateescape", newline="").read()
tok = [(m.group(), m.start(), m.end()) for m in re.finditer(r'"(?:\\.|[^"\\])*"|[{}]', raw)]
def block(i):                     # tok[i] is "{": returns {key: value index}, close index
    kids, i = {}, i + 1
    while tok[i][0] != "}":
        key, val = tok[i][0].strip('"').lower(), i + 1
        kids[key] = val
        i = block(val)[1] + 1 if tok[val][0] == "{" else val + 1
    return kids, i
try:
    if tok[0][0].lower() != '"installconfigstore"' or tok[1][0] != "{":
        raise KeyError
    cur, end = block(1)
    if end != len(tok) - 1:
        raise KeyError
    for k in ("software", "valve", "steam"):
        cur, end = block(cur[k])
    cm, name, apps = cur.get("compattoolmapping"), None, {}
    if cm is not None:
        apps, cend = block(cm)
        if app in apps:
            name = block(apps[app])[0].get("name")
except (KeyError, IndexError):
    sys.exit("unexpected config.vdf layout")
if mode == "get":
    print(tok[name][0].strip('"') if name is not None else ""); sys.exit()
nl = "\r\n" if "\r\n" in raw else "\n"
entry = nl.join(['\t\t\t\t\t"%s"' % app, "\t\t\t\t\t{", '\t\t\t\t\t\t"name"\t\t"%s"' % tool,
                 '\t\t\t\t\t\t"config"\t\t""', '\t\t\t\t\t\t"priority"\t\t"250"', "\t\t\t\t\t}"]) + nl
def before(i):                    # start of the line holding closing brace i
    return raw.rfind("\n", 0, tok[i][1]) + 1
if name is not None:
    new = raw[:tok[name][1]] + '"%s"' % tool + raw[tok[name][2]:]
elif app in apps:
    sys.exit("unexpected ETS2 entry in config.vdf")
elif cm is not None:
    p = before(cend); new = raw[:p] + entry + raw[p:]
else:
    p = before(end)
    new = raw[:p] + '\t\t\t\t"CompatToolMapping"' + nl + "\t\t\t\t{" + nl + entry + "\t\t\t\t}" + nl + raw[p:]
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path))
with os.fdopen(fd, "w", encoding="utf-8", errors="surrogateescape", newline="") as f:
    f.write(new)
os.chmod(tmp, os.stat(path).st_mode & 0o777)
os.replace(tmp, path)
PY
}
force_proton() {
  local cfg=$STEAM/config/config.vdf now
  now=$(compat_tool get "$cfg") || die "Could not read Steam's settings."
  [[ $now != proton_experimental ]] || return 0
  ask "ETS2 must use Proton Experimental${now:+ (it now uses $now)}. Steam will close and reopen, and may download the Windows version of the game. Continue?" ||
    die "Stopped. Nothing was changed in Steam."
  ! game_up || die "Close your running game first, then try again."
  if steam_up; then
    step "Closing Steam"
    steam -shutdown >/dev/null 2>&1 8>&- 9>&-
    wait_until 90 steam_down || die "Steam did not close. Close it yourself, then try again."
  fi
  cp -p "$cfg" "$cfg.haulmp-backup" || die "Could not back up Steam's settings."
  compat_tool set "$cfg" proton_experimental || die "Could not change Steam's settings. They were left as they were."
  start_steam
}

# ---------- Proton ----------
in_prefix() {
  (
    export STEAM_COMPAT_DATA_PATH=$COMPAT STEAM_COMPAT_CLIENT_INSTALL_PATH=$STEAM
    export STEAM_COMPAT_INSTALL_PATH=$GAME STEAM_COMPAT_APP_ID=$ETS2 SteamAppId=$ETS2 SteamGameId=$ETS2
    STEAM_COMPAT_LIBRARY_PATHS=$(IFS=:; printf '%s' "${LIBS[*]/%//steamapps}"); export STEAM_COMPAT_LIBRARY_PATHS
    if [[ $1 == /* ]]; then export STEAM_COMPAT_MOUNTS=${1%/*}; cd "${1%/*}" || exit 1; else cd "$GAME" || exit 1; fi
    # Proton's controller helper gets in front of HaulMP's sign-in window and hides the mouse.
    export PROTON_USE_XALIA=${PROTON_USE_XALIA:-0}
    [[ ${PROTON_LOG:-0} != 1 ]] || export PROTON_LOG_DIR=$DATA
    cmd=("$PROTON_DIR/proton" waitforexitandrun "$@")
    [[ -z $RUNTIME ]] || cmd=("$RUNTIME" --verb=waitforexitandrun -- "${cmd[@]}")
    exec 8>&- 9>&-
    exec "${cmd[@]}"
  )
}
fetch() {  # url, file, minimum size, description
  step "Downloading $4"
  mkdir -p "$CACHE"
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 20 -o "$2.part" "$1" ||
    die "Could not download $4. Check your connection and try again."
  [[ $(head -c2 "$2.part" | tr -d '\0') == MZ && $(stat -c %s "$2.part") -ge $3 ]] ||
    die "The download of $4 was not a valid Windows program."
  mv -f "$2.part" "$2"
}

# ---------- Discord status ----------
# HaulMP -> haulmp-discord.exe (beside HaulMP) -> relay.py -> Discord on Linux.
discord_start() {
  local dir=$DATA/discord cfg=''
  [[ -e $DATA/discord-on && -f $dir/haulmp-discord.exe && -f $dir/relay.py && -z ${PROTON_REMOTE_DEBUG_CMD:-} ]] || return 0
  exec 7< <(exec 8>&- 9>&-; exec python3 -I "$dir/relay.py")
  RELAY=$!
  read -r -t 5 -u 7 cfg; exec 7<&-
  if [[ ! $cfg =~ ^[0-9]+:[0-9a-f]{32}$ ]]; then log "Discord status could not start"; discord_stop; return 0; fi
  export HAULMP_DISCORD=$cfg PROTON_REMOTE_DEBUG_CMD="\"$dir/haulmp-discord.exe\""
  log "Discord status is on"
  discord_watch 8>&- 9>&- &
}
discord_stop() { [[ -z $RELAY ]] || kill "$RELAY" 2>/dev/null; RELAY=''; return 0; }
# Proton waits for the bridge too, so end it once HaulMP and ETS2 are closed.
discord_watch() {
  local seen=0 missed=0 end=$((SECONDS + 120))
  while kill -0 "$RELAY" 2>/dev/null; do
    if launcher_up || ets2_up; then seen=1 missed=0
    elif (( seen )); then missed=$((missed + 1)); (( missed < 3 )) || break
    elif (( SECONDS >= end )); then break; fi
    sleep "$POLL"
  done
  discord_stop
}
do_discord() {  # on|off
  mkdir -p "$DATA"
  if [[ $1 == on ]]; then
    [[ -f $DATA/discord/haulmp-discord.exe || -f ${SELF%/*}/discord/haulmp-discord.exe ]] || die "The Discord files are missing. Download the full package again."
    : >"$DATA/discord-on"
  else rm -f "${DATA:?}/discord-on"; fi
  echo "Discord status is $1. It applies the next time you start HaulMP."
  [[ $UI == term ]] || ! command -v notify-send >/dev/null ||
    notify-send -a HaulMP -i steam_icon_$ETS2 "Discord status is $1" "It applies the next time you start HaulMP." 2>/dev/null
  return 0
}

# HaulMP's installer opens HaulMP when it is done and keeps running with it.
run_setup() {
  local pid
  in_prefix "$1" & pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if (( ! STARTED )) && launcher >/dev/null && launcher_up; then
      STARTED=1; log "HaulMP is installed and open"; progress_close; first_start_tip; memory_tip
    fi
    alive; sleep "$POLL"
  done
  wait "$pid"
}

# ---------- main jobs ----------
add_menu() {
  mkdir -p "$DATA" "${MENU%/*}"
  local have; have=$(tool_version "$DATA/haulmp-oneclick.sh")
  if [[ $SELF != "$DATA/haulmp-oneclick.sh" && -n $have ]] && newer "$have" "$VERSION"; then
    log "keeping the newer installed version $have"; return 0
  fi
  [[ $SELF == "$DATA/haulmp-oneclick.sh" ]] || install -m 755 "$SELF" "$DATA/haulmp-oneclick.sh" || die "Could not install into $DATA"
  if [[ -d ${SELF%/*}/discord && ${SELF%/*} != "$DATA" ]]; then
    mkdir -p "$DATA/discord"
    install -m 644 "${SELF%/*}/discord/"{haulmp-discord.exe,relay.py} "$DATA/discord/" || log "Discord files were not installed"
  fi
  cat >"$MENU" <<D
[Desktop Entry]
Type=Application
Name=HaulMP
Comment=Euro Truck Simulator 2 multiplayer
Exec="$DATA/haulmp-oneclick.sh"
Icon=steam_icon_$ETS2
Terminal=false
Categories=Game;
Actions=fix;report;update;discord-on;discord-off;

[Desktop Action fix]
Name=Fix HaulMP
Exec="$DATA/haulmp-oneclick.sh" --fix

[Desktop Action report]
Name=Copy problem report
Exec="$DATA/haulmp-oneclick.sh" --report

[Desktop Action update]
Name=Check for updates
Exec="$DATA/haulmp-oneclick.sh" --update

[Desktop Action discord-on]
Name=Turn on Discord status
Exec="$DATA/haulmp-oneclick.sh" --discord-on

[Desktop Action discord-off]
Name=Turn off Discord status
Exec="$DATA/haulmp-oneclick.sh" --discord-off
D
}
installed() {
  discover && has_windows_game && [[ -n $PROTON_DIR && ( -z $RUNTIME_ID || -n $RUNTIME ) ]] &&
    has_webview && launcher >/dev/null
}
windows_ready() { discover; has_windows_game && app_ready $ETS2; }
do_install() {
  local c free
  for c in python3 curl pgrep setsid; do command -v $c >/dev/null || die "$c is missing. Install it with your package manager."; done
  command -v steam >/dev/null || die "Steam (the normal package, not Flatpak) is not installed."
  find_steam || die "Open Steam and sign in once, then try again."
  ! haulmp_up || die "HaulMP is already open. Close it first."
  ask "This sets up HaulMP for Euro Truck Simulator 2. It may download Proton from Steam, WebView2 from Microsoft and HaulMP from haulmp.com. This is unofficial: HaulMP only supports Windows. Continue?" || { log "not started"; exit 130; }
  free=$(df -Pk "$STEAM" | awk 'NR==2{print int($4/1048576)}')
  (( free >= 5 )) || die "Only $free GB free. At least 5 GB is needed."
  progress_open
  wait_app $ETS2 "Euro Truck Simulator 2"
  wait_app $PROTON "Proton Experimental"
  [[ -z $RUNTIME_ID ]] || wait_app "$RUNTIME_ID" "the Steam runtime"
  discover
  [[ -z $RUNTIME_ID || -n $RUNTIME ]] || die "The Steam runtime is incomplete. Verify it in Steam."
  force_proton
  if ! has_windows_game; then
    step "Waiting for Steam to download the Windows version of ETS2"
    start_steam; steam_bg "steam://validate/$ETS2"
    wait_until 21600 windows_ready || die "Steam did not download the Windows version of ETS2."
  fi
  start_steam
  ! game_up || die "Close your running game first, then try again."
  if ! has_prefix; then
    step "Preparing Windows files for ETS2 (about a minute)"
    mkdir -p "$COMPAT"; in_prefix wineboot -u
    has_prefix || die "Proton could not prepare ETS2."
  fi
  if ! has_webview; then
    fetch "$WEBVIEW_URL" "$CACHE/WebView2.exe" 50000000 "Microsoft WebView2 (large file)"
    step "Installing Microsoft WebView2 (a few minutes)"
    in_prefix "$CACHE/WebView2.exe" /silent /install
    has_webview || die "WebView2 did not install."
    rm -f "${CACHE:?}/WebView2.exe"
  fi
  add_menu
  if ! launcher >/dev/null; then
    fetch "$SETUP_URL" "$CACHE/HaulMP-Setup.exe" 1000000 "HaulMP"
    step "HaulMP's own installer is open. Follow its window."
    run_setup "$CACHE/HaulMP-Setup.exe"
    launcher >/dev/null || die "HaulMP's installer did not finish. Run this again to retry."
    rm -f "${CACHE:?}/HaulMP-Setup.exe"
  fi
  step "HaulMP is ready"
  progress_close
}
do_launch() {
  local exe rc flags=${HAULMP_BROWSER_FLAGS:-}
  ! game_up || die "A Steam game is already running. Close it first."
  ! haulmp_up || die "HaulMP is already open."
  start_steam
  exe=$(launcher) || die "HaulMP is not installed. Run this again with --install."
  [[ -z $flags ]] || export WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS=$flags
  first_start_tip; memory_tip
  update_notice 8>&- 9>&- &
  log "starting HaulMP version $(basename "$(dirname "${exe%/*}")")"
  discord_start
  in_prefix "$exe"; rc=$?
  discord_stop
  log "HaulMP closed with status $rc"
  return $rc
}
row() { if "${@:2}" >/dev/null 2>&1; then echo "ready    $1"; else echo "MISSING  $1"; return 1; fi; }
tool_set() { [[ $(compat_tool get "$STEAM/config/config.vdf") == proton_experimental ]]; }
runtime_ok() { [[ -n $PROTON_DIR && ( -z $RUNTIME_ID || -n $RUNTIME ) ]]; }
do_check() {
  local bad=0
  discover || { echo "MISSING  Steam"; return 1; }
  echo "ready    Steam"
  row "Euro Truck Simulator 2 (Windows version)" has_windows_game || bad=1
  row "Proton Experimental" app_ready $PROTON || bad=1
  row "Steam runtime" runtime_ok || bad=1
  row "ETS2 set to Proton Experimental" tool_set || bad=1
  row "Windows files for ETS2" has_prefix || bad=1
  row "Microsoft WebView2" has_webview || bad=1
  row "HaulMP" launcher || bad=1
  row "App menu entry" test -f "$MENU" || bad=1
  return $bad
}
# ---------- fix ----------
do_fix() {
  local missing
  ! haulmp_up || die "HaulMP is open. Close it first, then try again."
  ! game_up || die "Close your running game first, then try again."
  missing=$(do_check | sed -n 's/^MISSING  /- /p')
  if [[ -n $missing ]]; then
    log "missing: ${missing//$'\n'/ }"
    ask "These parts are missing or not set up:"$'\n\n'"$missing"$'\n\n'"Repair them now? It may download files from Steam, Microsoft and haulmp.com." || { log "not repaired"; return 130; }
    YES=1 do_install
    missing=$(do_check | sed -n 's/^MISSING  /- /p')
    [[ -z $missing ]] || die "These parts still need fixing:"$'\n\n'"$missing"$'\n\n'"Use \"Copy problem report\" to ask for help."
    tell "Everything is repaired. You can start HaulMP now."
    return 0
  fi
  log "nothing is missing"
  if (( YES )); then return 0; fi
  ask "Nothing is missing."$'\n\n'"If HaulMP still does not work, its official installer can install it again. Download and open it now?" || return 0
  progress_open
  start_steam
  fetch "$SETUP_URL" "$CACHE/HaulMP-Setup.exe" 1000000 "HaulMP"
  step "HaulMP's own installer is open. Follow its window."
  run_setup "$CACHE/HaulMP-Setup.exe" && launcher >/dev/null || die "HaulMP's installer did not finish. Try again."
  rm -f "${CACHE:?}/HaulMP-Setup.exe"
  progress_close
  (( STARTED )) || tell "HaulMP was installed again. You can start it now."
}

# ---------- problem report ----------
# Removes names, addresses, IDs and anything that looks like a key. Reads stdin.
clean_report() {
  python3 -I -c '
import os, pwd, re, socket, sys
text = sys.stdin.buffer.read().decode("utf-8", "replace")
home, steam = sys.argv[1:3]
me = pwd.getpwuid(os.getuid())
names = [(me.pw_name, "USER"), (os.path.basename(home), "USER"), (socket.gethostname(), "PC")]
names += [(n.strip(), "USER") for n in me.pw_gecos.split(",")]
try:
    vdf = open(os.path.join(steam, "config/loginusers.vdf"), encoding="utf-8", errors="replace").read()
    names += [(n, "STEAMUSER") for n in re.findall(r"\"(?:AccountName|PersonaName)\"\s+\"(.*?)\"", vdf)]
except OSError:
    pass
text = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", text)
text = text.replace(os.path.realpath(home), "~").replace(home, "~")
rules = [
    (r"(https?://[^\s?#\"]+)[?#][^\s\"]*", r"\1?REMOVED"),
    (r"(?i)\b(bearer|basic)\s+[\w.+/=~-]{6,}", r"\1 REMOVED"),
    (r"(?i)\b([\w-]*(?:token|secret|password|passwd|session|cookie|auth|ticket|api[_-]?key)[\w-]*[\"\x27]?\s*[=:]\s*[\"\x27]?)[^\s\"\x27,;&]{4,}", r"\1REMOVED"),
    (r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+", "EMAIL"),
    (r"\b7656119\d{10}\b", "STEAMID"),
    (r"\[?U:1:\d+\]?", "STEAMID"),
    (r"(?<![\d.])(?<!oneclick )(?<!ersion )(?!127\.0\.0\.1\b)(?:\d{1,3}\.){3}\d{1,3}(?![\d.]*\d)", "IP"),
    (r"(?i)(?<![\w:])(?:[0-9a-f]{1,4}:){7}[0-9a-f]{1,4}(?![\w:])", "IP"),
    (r"(?i)(?<![\w:])(?:[0-9a-f]{1,4}:){1,6}(?::[0-9a-f]{1,4}){1,6}(?![\w:])", "IP"),
    (r"\beyJ[\w-]+\.[\w-]+\.?[\w-]*", "REMOVED"),
    (r"(?i)\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b", "ID"),
    (r"(?<![\w/+-])(?=[\w+=-]*\d)(?=[\w+=-]*[A-Za-z])[\w+=-]{24,}", "REMOVED"),
]
for a, b in rules:
    text = re.sub(a, b, text)
for name, label in sorted(set(names), key=lambda n: -len(n[0])):
    if len(name) >= 3 and name.lower() not in ("steam", "haulmp", "root", "localhost"):
        text = re.sub(r"(?i)(?<![^\W_])" + re.escape(name) + r"(?![^\W_])", label, text)
sys.stdout.buffer.write(text.encode())
' "$HOME" "$STEAM"
}
to_clipboard() {  # file
  if [[ -n ${WAYLAND_DISPLAY:-} ]] && command -v wl-copy >/dev/null && wl-copy --type text/plain <"$1" >/dev/null 2>&1; then return 0; fi
  if [[ -n ${DISPLAY:-} ]] && command -v xclip >/dev/null && xclip -selection clipboard <"$1" >/dev/null 2>&1; then return 0; fi
  if [[ -n ${DISPLAY:-} ]] && command -v xsel >/dev/null && xsel --clipboard --input <"$1" >/dev/null 2>&1; then return 0; fi
  # KDE's own clipboard, when none of those are installed
  command -v busctl >/dev/null && busctl --user --timeout=5 call org.kde.klipper /klipper org.kde.klipper.klipper \
    setClipboardContents s "$(<"$1")" >/dev/null 2>&1
}
os_name() { ( . /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-unknown}" ); }
make_report() {
  local gpu f exe
  gpu=$(lspci 2>/dev/null | sed -nE 's/^[^ ]+ (VGA|3D|Display)[^:]*: //p')
  echo "haulmp-oneclick $VERSION"
  echo "Distro:   $(os_name)"
  echo "Kernel:   $(uname -r)"
  echo "Desktop:  ${XDG_CURRENT_DESKTOP:-unknown} (${XDG_SESSION_TYPE:-unknown})"
  echo "Graphics: ${gpu:-unknown}" | sed '2,$s/^/          /'
  [[ ! -r /sys/module/nvidia/version ]] || echo "NVIDIA:   $(</sys/module/nvidia/version)"
  echo "Memory:   $(awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{printf "%.0f GB, %.0f GB free", t/1048576, a/1048576}' "${HAULMP_MEMINFO:-/proc/meminfo}")"
  discover
  [[ ! -r $PROTON_DIR/version ]] || echo "Proton:   $(<"$PROTON_DIR/version")"
  if exe=$(launcher); then echo "HaulMP:   $(basename "$(dirname "${exe%/*}")")"; fi
  if [[ -e $DATA/discord-on ]]; then echo "Discord:  on"; else echo "Discord:  off"; fi
  echo; do_check
  for f in "$LOG.old" "$LOG"; do
    [[ -s $f ]] || continue
    echo; echo "--- ${f##*/} (last 60 lines) ---"; tail -n 60 "$f"
  done
  return 0
}
do_report() {
  local out=$DATA/report.txt body note old
  command -v python3 >/dev/null || die "python3 is missing. Install it with your package manager."
  mkdir -p "$DATA"; find_steam
  body=$(make_report | clean_report) && [[ -n $body ]] || die "Could not make the report, so nothing was copied."
  old=$(umask); umask 077; printf '```\n%s\n```\n' "${body//\`\`\`/}" | cut -c1-400 >"$out"; umask "$old"
  if to_clipboard "$out"; then note="Copied. Read it, then paste it"; else note="Copy this text and paste it"; fi
  note+=" on GitHub or the forum"
  if (( YES )) || [[ $UI == term ]]; then cat "$out"; echo "$note. Saved as $out"; return 0; fi
  case $UI in
    zenity) zenity --text-info --width=760 --height=560 --title="$note" --filename="$out" >/dev/null 2>&1 ;;
    kdialog) kdialog --title "$note" --textbox "$out" 760 560 >/dev/null 2>&1 ;;
  esac
  return 0
}

# ---------- updates ----------
tool_version() { sed -nE 's/^VERSION=([0-9]+(\.[0-9]+)*)$/\1/p' "$1" 2>/dev/null | head -n1; }
newer() { [[ $1 != "$2" && $(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1) == "$1" ]]; }
get() {  # url, file
  curl -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 10 --max-time 60 --max-filesize 10000000 -o "$2" "$1" 2>/dev/null
}
newest() {  # prints the newest published version that has both files
  local f rc; f=$(mktemp) || return 1
  get "https://api.github.com/repos/$REPO/releases?per_page=30" "$f" && python3 -I - "$f" <<'PY'
import json, re, sys
found = []
for r in json.load(open(sys.argv[1], encoding="utf-8")):
    m = re.fullmatch(r"v(\d+(?:\.\d+){1,3})", r.get("tag_name", ""))
    files = {a.get("name") for a in r.get("assets", [])}
    if m and not r.get("draft") and {"haulmp-oneclick.tar.gz", "SHA256SUMS"} <= files:
        found.append((tuple(map(int, m[1].split("."))), m[1]))
if not found:
    sys.exit(1)
print(max(found)[1])
PY
  rc=$?; rm -f "$f"; return $rc
}
update_notice() {  # at most once a day, never holds up the game
  local v stamp=$DATA/update-check
  [[ -z ${HAULMP_NO_UPDATE_CHECK:-} ]] || return 0
  [[ -z $(find "$stamp" -mmin -1440 2>/dev/null) ]] || return 0
  : >"$stamp"
  v=$(newest 2>/dev/null) && newer "$v" "$VERSION" || return 0
  log "version $v is available"
  [[ $UI == term ]] || ! command -v notify-send >/dev/null ||
    notify-send -a HaulMP -i steam_icon_$ETS2 "HaulMP One-Click $v is available" \
      "After playing, right-click HaulMP in your app menu and choose Check for updates." 2>/dev/null
  return 0
}
unpack_update() {  # archive, folder: takes only the files we install
  python3 -I - "$1" "$2" <<'PY'
import os, sys, tarfile
src, out = sys.argv[1:]
with tarfile.open(src, "r:gz") as t:
    for w in ("haulmp-oneclick.sh", "discord/haulmp-discord.exe", "discord/relay.py"):
        m = t.getmember("haulmp-oneclick/" + w)
        if not m.isfile() or m.size > 5000000:
            sys.exit("unexpected file")
        p = os.path.join(out, w)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "wb") as f:
            f.write(t.extractfile(m).read())
PY
}
do_update() {
  local have v d url sum f mode
  have=$(tool_version "$DATA/haulmp-oneclick.sh")
  [[ -n $have ]] || die "This tool is not installed yet. Start it once without options first."
  exec 9>"$DATA/.lock"; flock -n 9 || die "HaulMP is open or being set up. Close it first, then try again."
  v=$(newest 2>/dev/null) || die "Could not check for updates. Check your connection and try again."
  if ! newer "$v" "$have"; then tell "You have the newest version ($have)."; return 0; fi
  ask "Version $v is available. You have $have."$'\n\n'"Download it from GitHub and install it? HaulMP and ETS2 are not changed." || { log "not updated"; return 130; }
  mkdir -p "$CACHE"; d=$(mktemp -d "$CACHE/update.XXXXXX") || die "Could not make a temporary folder."
  UPDATE_DIR=$d; trap 'rm -rf "${UPDATE_DIR:?}"' EXIT
  url=https://github.com/$REPO/releases/download/v$v
  get "$url/haulmp-oneclick.tar.gz" "$d/haulmp-oneclick.tar.gz" && get "$url/SHA256SUMS" "$d/SHA256SUMS" ||
    die "Could not download the update. Nothing was changed."
  sum=$(sed -nE 's/^([0-9a-f]{64}) [ *]haulmp-oneclick\.tar\.gz$/\1/p' "$d/SHA256SUMS" | head -n1)
  [[ -n $sum && $(sha256sum "$d/haulmp-oneclick.tar.gz" | cut -d' ' -f1) == "$sum" ]] ||
    die "The update did not match its checksum. Nothing was changed."
  unpack_update "$d/haulmp-oneclick.tar.gz" "$d/new" 2>/dev/null &&
    [[ $(tool_version "$d/new/haulmp-oneclick.sh") == "$v" ]] && bash -n "$d/new/haulmp-oneclick.sh" 2>/dev/null ||
    die "The update is not complete. Nothing was changed."
  # Copy beside the old files first, then swap; the main script goes last.
  mkdir -p "$DATA/discord"
  local files=(discord/haulmp-discord.exe discord/relay.py haulmp-oneclick.sh)
  for f in "${files[@]}"; do
    mode=644; [[ $f != *.sh ]] || mode=755
    install -m $mode "$d/new/$f" "$DATA/$f.new" || die "Could not write the update. The old version is still in place."
  done
  for f in "${files[@]}"; do
    mv -f "$DATA/$f.new" "$DATA/$f" || die "The update did not finish. Download the package from GitHub again."
  done
  bash "$DATA/haulmp-oneclick.sh" --menu 9>&- >/dev/null || log "the app menu entry will refresh the next time HaulMP starts"
  tell "Updated to $v."
}

do_uninstall() {
  ask "Remove the HaulMP one-click tool? HaulMP itself and ETS2 stay installed." || return 130
  local f
  for f in WebView2.exe WebView2.exe.part HaulMP-Setup.exe HaulMP-Setup.exe.part; do rm -f "${CACHE:?}/$f"; done
  for f in haulmp-oneclick.sh haulmp.log haulmp.log.old .lock report.txt update-check discord-on discord/haulmp-discord.exe discord/relay.py; do rm -f "${DATA:?}/$f"; done
  rm -f "${MENU:?}"
  rmdir "$DATA/discord" "$DATA" "$CACHE" 2>/dev/null
  echo "Removed."
}

main() {
  local mode=auto a old
  for a in "$@"; do
    case $a in
      --install) mode=install ;; --check) mode=check ;; --uninstall) mode=uninstall ;;
      --fix) mode=fix ;; --report) mode=report ;; --update) mode=update ;; --menu) mode=menu ;;
      --discord-on) mode=on ;; --discord-off) mode=off ;;
      --yes) YES=1 ;; -h|--help) usage; return 0 ;; *) usage >&2; return 2 ;;
    esac
  done
  (( EUID != 0 )) || { echo "Do not run this as root." >&2; return 1; }
  if [[ $mode == check ]]; then do_check; return; fi
  pick_ui
  if [[ $mode == uninstall ]]; then do_uninstall; return; fi
  if [[ $mode == on || $mode == off ]]; then do_discord "$mode"; return; fi
  if [[ $mode == report ]]; then do_report; return; fi
  if [[ $mode == update ]]; then do_update; return; fi
  if [[ $mode == menu ]]; then add_menu; return; fi
  mkdir -p "$DATA"
  exec 9>"$DATA/.lock"; flock -n 9 || die "HaulMP setup is already running."
  [[ ! -f $LOG ]] || mv -f "$LOG" "$LOG.old"
  old=$(umask); umask 077; : >"$LOG"; umask "$old"
  exec > >(exec 9>&-; exec tee -a "$LOG") 2>&1
  trap 'progress_close; discord_stop' EXIT; trap '' PIPE
  log "haulmp-oneclick $VERSION: $mode"
  if [[ $mode == fix ]]; then do_fix; return; fi
  if [[ $mode == install ]] || ! installed; then do_install; else add_menu; fi
  [[ $mode == install ]] || (( STARTED )) || do_launch
}
main "$@"
