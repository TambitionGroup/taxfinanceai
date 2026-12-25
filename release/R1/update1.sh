#!/usr/bin/env bash
# Production update 1: asks for the two database passwords (kept in this process only), then runs update1.py beside it.
# Usage: bash update1.sh prepare | update | text   (release/R1/TFAI_R1_Update1_Deployment_Plan.md, steps 1 to 6)
umask 077
source ~/tfai-neon-env.sh
set -euo pipefail
export TFAI_OPERATOR_DB_PASSWORD TFAI_DB_PASSWORD TFAI_DB_HOST TFAI_DB_NAME TFAI_DB_PORT="${TFAI_DB_PORT:-5432}"
export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator
PY="${TFAI_PYTHON:-$HOME/taxfinanceai/.venv/bin/python}"
TFAI_SECRET_KEY="$("$PY" -c 'import secrets;print(secrets.token_urlsafe(48))')"
export TFAI_SECRET_KEY
exec "$PY" "$(dirname "$0")/update1.py" "$@"
