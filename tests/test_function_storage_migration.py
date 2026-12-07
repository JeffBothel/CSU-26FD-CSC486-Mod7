"""Exercise the Function App migration safeguards without Azure."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
CLEANUP = ROOT / "scripts" / "remove-legacy-function-storage-setting.sh"
PLAN_CHECK = ROOT / "scripts" / "check-function-migration-plan.py"


class FunctionStorageCleanupTests(unittest.TestCase):
    def run_cleanup(self, mode):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            az = root / "az"
            az.write_text("""#!/usr/bin/env bash
set -eu
case "$*" in
  *"appsettings list"*AzureWebJobsStorage__accountName*)
    if [[ "$TEST_MODE" == "wrong-account" ]]; then echo wrong; else echo expected; fi ;;
  *"appsettings list"*)
    if [[ "$TEST_MODE" == "list-error" ]]; then echo "list failed" >&2; exit 1; fi
    if [[ "$TEST_MODE" == "missing" || -f "$TEST_STATE" && "$TEST_MODE" != "still-present" ]]; then echo 0; else echo 1; fi ;;
  *"appsettings delete"*)
    [[ "$*" == *"--setting-names AzureWebJobsStorage"* && "$*" == *"--output none"* ]]
    if [[ "$TEST_MODE" == "delete-error" ]]; then echo "delete failed" >&2; exit 1; fi
    touch "$TEST_STATE" ;;
  *) exit 2 ;;
esac
""")
            az.chmod(0o755)
            env = {
                **os.environ,
                "PATH": f"{root}{os.pathsep}{os.environ['PATH']}",
                "FUNCTION_APP_NAME": "app",
                "RESOURCE_GROUP": "rg",
                "SUBSCRIPTION_ID": "sub",
                "STORAGE_ACCOUNT": "expected",
                "TEST_MODE": mode,
                "TEST_STATE": str(root / "deleted"),
            }
            result = subprocess.run(
                ["bash", str(CLEANUP)], env=env, capture_output=True, text=True, timeout=10,
            )
            return result, (root / "deleted").exists()

    def test_removes_existing_setting_and_skips_missing_setting(self):
        for mode, deleted in (("present", True), ("missing", False)):
            with self.subTest(mode=mode):
                result, was_deleted = self.run_cleanup(mode)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(was_deleted, deleted)

    def test_reports_failure_without_silently_continuing(self):
        for mode in ("wrong-account", "list-error", "delete-error", "still-present"):
            with self.subTest(mode=mode):
                result, _ = self.run_cleanup(mode)
                self.assertNotEqual(result.returncode, 0)
                self.assertTrue(result.stderr)


class FunctionMigrationPlanTests(unittest.TestCase):
    def run_check(self, changes):
        return subprocess.run(
            ["python3", str(PLAN_CHECK)],
            input=json.dumps({"resource_changes": changes}),
            capture_output=True,
            text=True,
            timeout=10,
        )

    def test_blocks_deletions_only_during_migration(self):
        move = {
            "previous_address": "azurerm_function_app_flex_consumption.function_app",
            "address": "azapi_resource.function_app",
            "change": {"actions": ["update"]},
        }
        deletion = {"address": "azurerm_role_assignment.example", "change": {"actions": ["delete", "create"]}}
        self.assertEqual(self.run_check([move]).returncode, 0)
        result = self.run_check([move, deletion])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(deletion["address"], result.stderr)
        self.assertEqual(self.run_check([deletion]).returncode, 0)


if __name__ == "__main__":
    unittest.main()
