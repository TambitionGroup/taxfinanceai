# shellcheck shell=bash
# C-05 (QA-S01-008): start and stop the development server so that cleanup can
# only ever terminate the process this shell started. The PID is validated
# against what was recorded at start (parent is this shell, same kernel start
# time, command line is manage.py runserver); anything else is left alone.
# Never calls kill with an empty or zero PID (kill 0 signals the whole group).
# Source this file. Needs TFAI_PYTHON and the runtime environment (no operator variables).
TFAI_SERVER_PID=""
TFAI_SERVER_START=""
TFAI_SERVER_PORT=""

_tfai_proc_start() {  # kernel start time (field 22 of /proc/PID/stat; comm may contain spaces)
  local stat
  stat="$(cat "/proc/$1/stat" 2>/dev/null)" || return 1
  stat="${stat##*) }"
  set -- $stat
  echo "${20}"
}

_tfai_proc_ppid() {
  local stat
  stat="$(cat "/proc/$1/stat" 2>/dev/null)" || return 1
  stat="${stat##*) }"
  set -- $stat
  echo "$2"
}

tfai_server_start() {  # HOST PORT LOGFILE
  local host="$1" port="$2" log="$3" i
  ( unset TFAI_OPERATOR_DB_USER TFAI_OPERATOR_DB_PASSWORD; exec "${TFAI_PYTHON:?}" manage.py runserver "$host:$port" --noreload ) >"$log" 2>&1 &
  TFAI_SERVER_PID=$!
  TFAI_SERVER_PORT="$port"
  TFAI_SERVER_START="$(_tfai_proc_start "$TFAI_SERVER_PID")" || TFAI_SERVER_START=""
  for i in $(seq 1 50); do  # wait for the exec so the command line can be validated
    tr '\0' ' ' <"/proc/$TFAI_SERVER_PID/cmdline" 2>/dev/null | grep -q "manage.py runserver" && return 0
    kill -0 "$TFAI_SERVER_PID" 2>/dev/null || return 1
    sleep 0.1
  done
  return 1
}

tfai_server_wait_healthy() {
  local i
  for i in $(seq 1 50); do
    curl -s -o /dev/null "http://127.0.0.1:$TFAI_SERVER_PORT/healthz" && return 0
    kill -0 "$TFAI_SERVER_PID" 2>/dev/null || return 1
    sleep 0.2
  done
  return 1
}

_tfai_is_our_server() {  # PID: same kernel start time, child of this shell, command line manage.py runserver
  local pid="$1"
  [ -n "$TFAI_SERVER_START" ] && [ "$(_tfai_proc_start "$pid")" = "$TFAI_SERVER_START" ] \
    && [ "$(_tfai_proc_ppid "$pid")" = "$$" ] \
    && tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null | grep -q "manage.py runserver"
}

tfai_server_cleanup() {
  local pid="$TFAI_SERVER_PID" i
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 0
  if ! _tfai_is_our_server "$pid"; then
    kill -0 "$pid" 2>/dev/null && echo "cleanup: PID $pid not validated as the server this shell started; not killed" >&2
    TFAI_SERVER_PID=""
    return 0
  fi
  kill "$pid" 2>/dev/null || true
  for i in $(seq 1 50); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
  if kill -0 "$pid" 2>/dev/null; then
    # S01R-08: re-validate before escalating; the PID may have exited and been reused or exec'd.
    if _tfai_is_our_server "$pid"; then
      kill -9 "$pid" 2>/dev/null || true
    else
      echo "cleanup: PID $pid identity changed after SIGTERM; not escalated to SIGKILL" >&2
      TFAI_SERVER_PID=""
      return 0
    fi
  fi
  wait "$pid" 2>/dev/null || true
  TFAI_SERVER_PID=""
}
