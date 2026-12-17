#!/usr/bin/env python
"""TaxFinanceAI management entry point."""
import os
import sys


def main():
    os.environ.setdefault("DJANGO_SETTINGS_MODULE", "tfai_site.settings")
    from tfai_site import egress

    egress.install()  # WP00-REV-002: every Operator command runs behind the egress allowlist
    from django.core.management import execute_from_command_line

    execute_from_command_line(sys.argv)


if __name__ == "__main__":
    main()
