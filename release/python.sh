# Sourced by release/upgrade.sh and release/rollback.sh (REL-R1-REV-008, REL-R1-VER-003): the interpreter both use.
# TFAI_PYTHON when set (a relative path is taken from the checkout), else the checkout's own .venv/bin/python, else
# the main checkout's .venv/bin/python when this checkout is a detached worktree without a .venv (.venv is not in
# Git). Prints the absolute path, or nothing when none is found; the caller checks that it runs and imports
# psycopg and django before it changes anything.
tfai_python() {
  local repo="$1" py="${TFAI_PYTHON:-}" main c
  if [ -z "$py" ]; then
    main="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" && main="$(dirname "$main")"
    for c in "$repo/.venv/bin/python" "${main:+$main/.venv/bin/python}"; do
      if [ -n "$c" ] && [ -x "$c" ]; then py="$c"; break; fi
    done
  fi
  case "$py" in ""|/*) ;; *) py="$repo/$py" ;; esac
  printf '%s\n' "$py"
}
# true when the interpreter runs and has the release's packages
tfai_python_usable() {
  [ -n "$1" ] && [ -x "$1" ] && "$1" -c 'import psycopg, django' 2>/dev/null
}
