#!/usr/bin/env bash
# Shared helpers for the tests/*.sh one-click prefill tests.
# Sourced by each test script; not run directly.

# render_progress LOGFILE TOTAL -> prints one updating line: bar, tokens, rate, ETA.
# Reads the last "reading the prompt: N of TOTAL tokens, S s so far" line.
render_progress() {
  local log="$1" total="$2"
  local line n s
  line="$(grep 'reading the prompt' "$log" 2>/dev/null | tail -1)"
  [[ -n "$line" ]] || { printf '\r  starting...'; return; }
  n="$(sed -E 's/.*: ([0-9,]+) of.*/\1/' <<<"$line" | tr -d ',')"
  s="$(sed -E 's/.*tokens, ([0-9]+) s so far.*/\1/' <<<"$line")"
  [[ "$n" =~ ^[0-9]+$ && "$s" =~ ^[0-9]+$ ]] || return
  local pct=$(( total > 0 ? n * 100 / total : 0 ))
  local eta="--:--"
  if (( s > 5 && n > 0 )); then
    local rate=$(( n / s )) rem=$(( total - n ))
    if (( rate > 0 )); then
      local es=$(( rem / rate ))
      eta=$(printf '%d:%02d' $((es / 60)) $((es % 60)))
    fi
  fi
  local width=30 filled=$(( pct * width / 100 )) bar=""
  local i
  for ((i = 0; i < width; i++)); do
    if (( i < filled )); then bar+='#'; else bar+='-'; fi
  done
  printf '\r  [%s] %s/%s (%d%%)  ETA %s   ' "$bar" "$n" "$total" "$pct" "$eta"
}

# start_forwarder NEEDLE_PID SERVER_PIDFILE -- background subshell that, on
# INT/TERM to this script's group, INTs the needle then escalates TERM/KILL on
# needle+server pidfile. Bash defers traps around `wait`, so the script's own
# trap alone is unreliable; this forwarder (parked in `wait`) is not.
start_forwarder() {
  local needle_pid="$1" pidfile="$2"
  (
    trap '
      [[ -n "'"$needle_pid"'" ]] && kill -INT "'"$needle_pid"'" 2>/dev/null
      sleep 3
      [[ -n "'"$needle_pid"'" ]] && kill -TERM "'"$needle_pid"'" 2>/dev/null
      sp=""; [[ -f "'"$pidfile"'" ]] && sp=$(cat "'"$pidfile"'" 2>/dev/null)
      [[ -n "$sp" ]] && kill -TERM "$sp" 2>/dev/null
      sleep 3
      [[ -n "'"$needle_pid"'" ]] && kill -KILL "'"$needle_pid"'" 2>/dev/null
      [[ -n "$sp" ]] && kill -KILL "$sp" 2>/dev/null
      exit 130' INT TERM
    while :; do sleep 30 & wait -n $! 2>/dev/null || true; done
  ) &
  FWD_PID=$!
}

# kill_group PID -- TERM the process group, KILL after 3s if still alive.
kill_group() {
  local pid="$1"
  [[ -n "$pid" ]] || return 0
  kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
  local i
  for i in 1 2 3 4 5 6; do kill -0 "$pid" 2>/dev/null || return 0; sleep 0.5; done
  kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
}

# cleanup_server [pidfile...] -- TERM then KILL survivors, free the port.
cleanup_server() {
  local f pid
  for f in "$@"; do
    [[ -f "$f" ]] || continue
    pid="$(cat "$f" 2>/dev/null || true)"
    [[ -n "$pid" ]] && kill -TERM "$pid" 2>/dev/null || true
  done
  sleep 1
  for f in "$@"; do
    [[ -f "$f" ]] || continue
    pid="$(cat "$f" 2>/dev/null || true)"
    [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null || true
    rm -f "$f"
  done
  local ep
  ep="$(pgrep -x strata-poly | head -1)"
  [[ -n "$ep" ]] && kill -9 "$ep" 2>/dev/null || true
  ep="$(pgrep -x llama-server | head -1)"
  [[ -n "$ep" ]] && kill -9 "$ep" 2>/dev/null || true
  ep="$(pgrep -x strata-vision | head -1)"
  [[ -n "$ep" ]] && kill -9 "$ep" 2>/dev/null || true
}

# wait_health URL TIMEOUT_SECS -- returns 0 when HTTP 200.
wait_health() {
  local url="$1" timeout="${2:-180}" t=0 code=""
  while (( t < timeout )); do
    code="$(curl -s -m 2 -o /dev/null -w '%{http_code}' "$url/health" 2>/dev/null || true)"
    [[ "$code" == "200" ]] && return 0
    sleep 2; t=$((t + 2))
  done
  return 1
}
