"""A psql target without its password (R1A-REV-003).

Every local user can read a program's command line (``ps``, ``/proc/<pid>/cmdline``), so no script gives psql a
connection string that holds a password. The install and upgrade scripts call psql through ``psql_env``, which runs

    python ops/pg_target.py VARIABLE

This reads the connection string (a ``postgresql://`` URI or libpq ``key=value`` pairs) from the environment variable
VARIABLE, never from the command line, and prints two lines: the password, and the same connection string without
it, as libpq ``key=value`` pairs. ``psql_env`` passes the password in psql's environment only (``PGPASSWORD``, which
on Linux only the same user and root can read, ``/proc/<pid>/environ``). When the string holds no password the first
line is the caller's ``PGPASSWORD``, if any, so a caller may give a password-free string and the password in
``PGPASSWORD``; an empty line leaves libpq to its password file. Exits 2 with ``E-PG-TARGET`` and prints nothing on
standard output when the variable is empty, is not a connection string, or holds a password with a line break.
"""
import os
import sys

from psycopg.conninfo import conninfo_to_dict, make_conninfo


def split(conninfo: str, environ=None) -> tuple[str, str]:
    """(password, connection string without it). Raises ValueError for an empty or unreadable string."""
    env = os.environ if environ is None else environ
    if not conninfo.strip():
        raise ValueError("empty")
    try:
        params = conninfo_to_dict(conninfo)
    except Exception as e:  # noqa: BLE001 - libpq refuses the string
        raise ValueError("not a connection string") from e
    password = str(params.pop("password", "") or "") or env.get("PGPASSWORD", "")
    if "\n" in password or "\r" in password:
        raise ValueError("the password holds a line break")
    return password, make_conninfo("", **params)


def main(argv=None) -> int:
    args = sys.argv[1:] if argv is None else argv
    if len(args) != 1:
        print("usage: python ops/pg_target.py VARIABLE", file=sys.stderr)
        return 2
    try:
        password, target = split(os.environ.get(args[0], ""))
    except ValueError as e:
        print(f"E-PG-TARGET: {args[0]}: {e}", file=sys.stderr)
        return 2
    sys.stdout.write(f"{password}\n{target}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
