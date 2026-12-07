#!/usr/bin/env python3
"""Prevent unrelated resource deletion during the Function App state move."""
import json
import sys


def main():
    plan = json.load(sys.stdin)
    changes = plan.get("resource_changes", [])
    migration = any(
        change.get("previous_address") == "azurerm_function_app_flex_consumption.function_app"
        and change["address"] == "azapi_resource.function_app"
        for change in changes
    )
    if migration:
        deletions = [
            change["address"]
            for change in changes
            if "delete" in change["change"]["actions"]
        ]
        if deletions:
            print("Function App migration plan includes deletions; review it before applying:", file=sys.stderr)
            for address in deletions:
                print(f"  {address}", file=sys.stderr)
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
