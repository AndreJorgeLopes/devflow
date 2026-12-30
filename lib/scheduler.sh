#!/usr/bin/env bash
# lib/scheduler.sh — cross-platform recurring-job scheduler ("create a cron on any OS").
#
# Installs a NATIVE, reboot-persistent scheduled job using whatever the host provides:
#   - launchd LaunchAgent            (macOS)
#   - systemd user timer             (Linux, when `systemctl --user` works)
#   - crontab                        (Linux / POSIX fallback)
#   - Task Scheduler via schtasks    (Windows)
# Unlike a resident cron daemon, the OS scheduler owns the trigger, so nothing has to stay
# running. This is the gap the research found unfilled by existing OSS.
#
# DESIGN: zero dependencies on the rest of devflow (own logging, own helpers) so it can be
# lifted into a standalone tool. Public API:
#
#   scheduler_backend                        -> launchd|systemd|cron|schtasks|none
#   scheduler_install <name> <cron> <cmd...>    install/replace job <name>
#   scheduler_remove  <name>
#   scheduler_status  <name>                 -> prints "<backend>: active|absent"
#
# FAITHFULNESS OVER APPROXIMATION: only cron patterns EVERY backend can represent exactly
# are accepted — "*/N * * * *" (N must divide 60) and "M H * * *" (daily at H:M). Anything
# else is rejected loudly, not silently degraded (silent sub-daily->daily degradation is
# exactly what sinks most cross-platform cron tools). <cmd...> must start with an ABSOLUTE
# path to the program; the module injects a PATH (program dir + standard dirs) into every
# backend's job environment so a minimal-PATH trigger can still resolve the program + tools.

# ── self-contained logging (no devflow symbols) ──
_sched_say()  { printf '  %s\n' "$*"; }
_sched_warn() { printf '  ! %s\n' "$*" >&2; }
_sched_err()  { printf '  x %s\n' "$*" >&2; }

# ── cron parsing: the faithful subset ──
# On success sets: _SCHED_KIND=interval|daily, _SCHED_N (interval mins), _SCHED_MIN,_SCHED_HR (daily).
_sched_parse_cron() {
  local expr="$1" mi hr dom mon dow
  # shellcheck disable=SC2086
  set -- $expr
  if [[ $# -ne 5 ]]; then _sched_err "cron must have 5 fields: '$expr'"; return 1; fi
  mi="$1"; hr="$2"; dom="$3"; mon="$4"; dow="$5"
  _SCHED_KIND=""; _SCHED_N=""; _SCHED_MIN=""; _SCHED_HR=""
  if [[ "$mi" =~ ^\*/([0-9]+)$ && "$hr" == "*" && "$dom" == "*" && "$mon" == "*" && "$dow" == "*" ]]; then
    local n="${BASH_REMATCH[1]}"
    if (( n < 1 || n > 59 )); then _sched_err "interval N out of range 1-59: $n"; return 1; fi
    if (( 60 % n != 0 )); then
      _sched_err "*/$n does not divide 60 evenly; not faithfully representable on launchd. Use N in {1,2,3,4,5,6,10,12,15,20,30}."
      return 1
    fi
    _SCHED_KIND="interval"; _SCHED_N="$n"; return 0
  fi
  if [[ "$mi" =~ ^[0-9]+$ && "$hr" =~ ^[0-9]+$ && "$dom" == "*" && "$mon" == "*" && "$dow" == "*" ]]; then
    if (( mi > 59 || hr > 23 )); then _sched_err "daily 'M H' out of range: $mi $hr"; return 1; fi
    _SCHED_KIND="daily"; _SCHED_MIN="$mi"; _SCHED_HR="$hr"; return 0
  fi
  _sched_err "unsupported cron pattern for cross-platform install: '$expr'. Supported: '*/N * * * *' (N divides 60) and 'M H * * *'."
  return 1
}

# ── backend detection ──
scheduler_backend() {
  case "$(uname -s 2>/dev/null)" in
    Darwin)
      command -v launchctl >/dev/null 2>&1 && { echo launchd; return; } ;;
    Linux)
      if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
        echo systemd; return
      fi
      command -v crontab >/dev/null 2>&1 && { echo cron; return; } ;;
    MINGW*|MSYS*|CYGWIN*|Windows_NT)
      command -v schtasks >/dev/null 2>&1 && { echo schtasks; return; } ;;
  esac
  command -v crontab  >/dev/null 2>&1 && { echo cron; return; }
  command -v schtasks >/dev/null 2>&1 && { echo schtasks; return; }
  echo none
}

# PATH to inject into the job environment (program dir first, then standard dirs).
_sched_path_for() {
  local d; d="$(cd "$(dirname "$1")" 2>/dev/null && pwd)" || d="$(dirname "$1")"
  echo "${d}:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
}

# ── launchd backend (macOS) ──
_sched_launchd_plist() { echo "${HOME}/Library/LaunchAgents/$1.plist"; }

_sched_launchd_install() {
  local name="$1" cron="$2"; shift 2   # remaining args = command
  _sched_parse_cron "$cron" || return 1
  local plist path_env cal m
  plist="$(_sched_launchd_plist "$name")"
  path_env="$(_sched_path_for "$1")"
  mkdir -p "${HOME}/Library/LaunchAgents"

  if [[ "$_SCHED_KIND" == "interval" ]]; then
    cal=""
    for (( m=0; m<60; m+=_SCHED_N )); do
      cal="${cal}    <dict><key>Minute</key><integer>${m}</integer></dict>"$'\n'
    done
  else
    cal="    <dict><key>Hour</key><integer>${_SCHED_HR}</integer><key>Minute</key><integer>${_SCHED_MIN}</integer></dict>"$'\n'
  fi

  local args="" a
  for a in "$@"; do args="${args}    <string>${a}</string>"$'\n'; done

  local runatload="false"; [[ "$_SCHED_KIND" == "interval" ]] && runatload="true"

  cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>${name}</string>
  <key>ProgramArguments</key>
  <array>
${args}  </array>
  <key>StartCalendarInterval</key>
  <array>
${cal}  </array>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>${path_env}</string></dict>
  <key>RunAtLoad</key><${runatload}/>
  <key>StandardOutPath</key><string>${HOME}/.local/state/scheduler-${name}.log</string>
  <key>StandardErrorPath</key><string>${HOME}/.local/state/scheduler-${name}.log</string>
</dict>
</plist>
PLIST
  mkdir -p "${HOME}/.local/state"

  if command -v launchctl >/dev/null 2>&1; then
    local uid; uid="$(id -u)"
    launchctl bootout "gui/${uid}/${name}" 2>/dev/null || true
    if launchctl bootstrap "gui/${uid}" "$plist" 2>/dev/null; then
      _sched_say "launchd: installed ${name}"
    elif { launchctl unload "$plist" 2>/dev/null; launchctl load -w "$plist" 2>/dev/null; }; then
      _sched_say "launchd: installed ${name} (legacy load)"
    else
      _sched_warn "wrote ${plist} but launchctl load failed; load manually: launchctl load -w ${plist}"
    fi
  else
    _sched_warn "launchctl not found; wrote ${plist} (loads at next login)"
  fi
}

_sched_launchd_remove() {
  local name="$1" plist; plist="$(_sched_launchd_plist "$name")"
  if command -v launchctl >/dev/null 2>&1; then
    launchctl bootout "gui/$(id -u)/${name}" 2>/dev/null || launchctl unload "$plist" 2>/dev/null || true
  fi
  if [[ -f "$plist" ]]; then rm -f "$plist"; _sched_say "launchd: removed ${name}"; else _sched_say "launchd: ${name} absent"; fi
}

_sched_launchd_status() {
  if command -v launchctl >/dev/null 2>&1 && launchctl list 2>/dev/null | grep -qF "$1"; then
    echo "launchd: active"
  else
    echo "launchd: absent"
  fi
}

# ── systemd user-timer backend (Linux) ──  [runtime-unverified on this machine]
_sched_systemd_dir() { echo "${HOME}/.config/systemd/user"; }

_sched_systemd_install() {
  local name="$1" cron="$2"; shift 2
  _sched_parse_cron "$cron" || return 1
  local dir path_env oncal exec
  dir="$(_sched_systemd_dir)"; mkdir -p "$dir"
  path_env="$(_sched_path_for "$1")"
  # ExecStart wants a single command line; args are already absolute/simple for our use.
  exec="$*"

  cat > "${dir}/${name}.service" <<UNIT
[Unit]
Description=${name} (installed by scheduler.sh)

[Service]
Type=oneshot
Environment=PATH=${path_env}
ExecStart=${exec}
UNIT

  if [[ "$_SCHED_KIND" == "interval" ]]; then
    oncal="OnBootSec=${_SCHED_N}min
OnUnitActiveSec=${_SCHED_N}min"
  else
    oncal="OnCalendar=*-*-* $(printf '%02d:%02d:00' "$_SCHED_HR" "$_SCHED_MIN")"
  fi

  cat > "${dir}/${name}.timer" <<UNIT
[Unit]
Description=${name} timer (installed by scheduler.sh)

[Timer]
${oncal}
Persistent=true

[Install]
WantedBy=timers.target
UNIT

  if command -v systemctl >/dev/null 2>&1; then
    command -v loginctl >/dev/null 2>&1 && loginctl enable-linger "$(id -un)" 2>/dev/null || true
    systemctl --user daemon-reload 2>/dev/null || true
    if systemctl --user enable --now "${name}.timer" 2>/dev/null; then
      _sched_say "systemd: installed ${name}.timer"
    else
      _sched_warn "wrote ${name}.{service,timer} but 'systemctl --user enable --now' failed"
    fi
  else
    _sched_warn "systemctl not found; wrote unit files to ${dir}"
  fi
}

_sched_systemd_remove() {
  local name="$1" dir; dir="$(_sched_systemd_dir)"
  if command -v systemctl >/dev/null 2>&1; then
    systemctl --user disable --now "${name}.timer" 2>/dev/null || true
  fi
  rm -f "${dir}/${name}.service" "${dir}/${name}.timer"
  command -v systemctl >/dev/null 2>&1 && systemctl --user daemon-reload 2>/dev/null || true
  _sched_say "systemd: removed ${name}"
}

_sched_systemd_status() {
  if command -v systemctl >/dev/null 2>&1 && systemctl --user is-active "$1.timer" >/dev/null 2>&1; then
    echo "systemd: active"
  else
    echo "systemd: absent"
  fi
}

# ── cron backend (Linux / POSIX fallback) ──
_sched_cron_line() {   # <name> <cron> <cmd...> -> the crontab command line
  local name="$1" cron="$2"; shift 2
  local path_env; path_env="$(_sched_path_for "$1")"
  printf '%s PATH="%s" %s # scheduler:%s' "$cron" "$path_env" "$*" "$name"
}

_sched_cron_install() {
  local name="$1" cron="$2"; shift 2
  _sched_parse_cron "$cron" || return 1
  local line; line="$(_sched_cron_line "$name" "$cron" "$@")"
  local current; current="$(crontab -l 2>/dev/null | grep -vF "# scheduler:${name}" || true)"
  printf '%s\n%s\n' "$current" "$line" | grep -v '^$' | crontab - 2>/dev/null \
    && _sched_say "cron: installed ${name}" \
    || _sched_warn "crontab update failed for ${name}"
}

_sched_cron_remove() {
  local name="$1"
  if crontab -l 2>/dev/null | grep -qF "# scheduler:${name}"; then
    crontab -l 2>/dev/null | grep -vF "# scheduler:${name}" | crontab - 2>/dev/null \
      && _sched_say "cron: removed ${name}" || _sched_warn "crontab update failed"
  else
    _sched_say "cron: ${name} absent"
  fi
}

_sched_cron_status() {
  if crontab -l 2>/dev/null | grep -qF "# scheduler:$1"; then echo "cron: active"; else echo "cron: absent"; fi
}

# ── schtasks backend (Windows) ──  [runtime-unverified on this machine]
_sched_schtasks_install() {
  local name="$1" cron="$2"; shift 2
  _sched_parse_cron "$cron" || return 1
  local path_env sc tr
  path_env="$(_sched_path_for "$1")"
  if [[ "$_SCHED_KIND" == "interval" ]]; then
    sc="/sc minute /mo ${_SCHED_N}"
  else
    sc="/sc daily /st $(printf '%02d:%02d' "$_SCHED_HR" "$_SCHED_MIN")"
  fi
  # Wrap so PATH is set for the job. cmd /c allows setting env then invoking.
  tr="cmd /c set PATH=${path_env};%PATH%&& $*"
  if command -v schtasks >/dev/null 2>&1; then
    # shellcheck disable=SC2086
    schtasks /create /tn "$name" ${sc} /tr "$tr" /f >/dev/null 2>&1 \
      && _sched_say "schtasks: installed ${name}" \
      || _sched_warn "schtasks /create failed for ${name}"
  else
    _sched_warn "schtasks not found (not on Windows?)"
  fi
}

_sched_schtasks_remove() {
  local name="$1"
  if command -v schtasks >/dev/null 2>&1; then
    schtasks /delete /tn "$name" /f >/dev/null 2>&1 && _sched_say "schtasks: removed ${name}" || _sched_say "schtasks: ${name} absent"
  else
    _sched_warn "schtasks not found"
  fi
}

_sched_schtasks_status() {
  if command -v schtasks >/dev/null 2>&1 && schtasks /query /tn "$1" >/dev/null 2>&1; then
    echo "schtasks: active"
  else
    echo "schtasks: absent"
  fi
}

# ── public dispatch ──
scheduler_install() {   # <name> <cron> <cmd...>
  local name="$1" cron="$2"; shift 2
  if [[ -z "$name" || -z "$cron" || $# -eq 0 ]]; then
    _sched_err "usage: scheduler_install <name> <cron-expr> <command...>"; return 2
  fi
  if [[ "$1" != /* ]]; then
    _sched_err "command must be an absolute path (got '$1')"; return 2
  fi
  case "$(scheduler_backend)" in
    launchd)  _sched_launchd_install  "$name" "$cron" "$@" ;;
    systemd)  _sched_systemd_install  "$name" "$cron" "$@" ;;
    cron)     _sched_cron_install     "$name" "$cron" "$@" ;;
    schtasks) _sched_schtasks_install "$name" "$cron" "$@" ;;
    *) _sched_err "no supported scheduler backend on this host"; return 1 ;;
  esac
}

scheduler_remove() {
  local name="$1"
  [[ -z "$name" ]] && { _sched_err "usage: scheduler_remove <name>"; return 2; }
  case "$(scheduler_backend)" in
    launchd)  _sched_launchd_remove  "$name" ;;
    systemd)  _sched_systemd_remove  "$name" ;;
    cron)     _sched_cron_remove     "$name" ;;
    schtasks) _sched_schtasks_remove "$name" ;;
    *) _sched_err "no supported scheduler backend on this host"; return 1 ;;
  esac
}

scheduler_status() {
  local name="$1"
  [[ -z "$name" ]] && { _sched_err "usage: scheduler_status <name>"; return 2; }
  case "$(scheduler_backend)" in
    launchd)  _sched_launchd_status  "$name" ;;
    systemd)  _sched_systemd_status  "$name" ;;
    cron)     _sched_cron_status     "$name" ;;
    schtasks) _sched_schtasks_status "$name" ;;
    *) echo "none: absent" ;;
  esac
}
