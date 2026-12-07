"""Exercise Foundry RBAC polling without Azure credentials or real delays."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

WAITER = Path(__file__).resolve().parents[1] / "scripts" / "wait-for-foundry-rbac.sh"


class FoundryRbacReadinessTests(unittest.TestCase):
    def run_waiter(self, mode):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            az = root / "az"
            az.write_text("""#!/usr/bin/env bash
set -eu
[[ "$*" == "rest --method get --url https://example.test/api/projects/test/agents?api-version=v1 --resource https://ai.azure.com --only-show-errors --output none" ]]
count=0
if [[ -f "$TEST_STATE" ]]; then read -r count < "$TEST_STATE"; fi
count=$((count + 1))
printf '%s\\n' "$count" > "$TEST_STATE"
case "$TEST_MODE" in
  ready) exit 0 ;;
  delayed) if (( count >= 3 )); then exit 0; fi ;;
  firewall) printf 'ForbiddenByFirewall\\n' >&2; exit 1 ;;
  login) printf 'Please run az login\\n' >&2; exit 1 ;;
esac
printf '(Forbidden) Permission denied\\n' >&2
exit 1
""")
            az.chmod(0o755)
            sleeper = root / "sleep"
            sleeper.write_text('#!/usr/bin/env bash\nprintf "sleep\\n" >> "$TEST_SLEEPS"\n')
            sleeper.chmod(0o755)
            environment = {
                **os.environ,
                "PATH": f"{root}{os.pathsep}{os.environ['PATH']}",
                "FOUNDRY_PROJECT_ENDPOINT": "https://example.test/api/projects/test",
                "TEST_STATE": str(root / "attempts"),
                "TEST_SLEEPS": str(root / "sleeps"),
                "TEST_MODE": mode,
            }
            result = subprocess.run(
                ["bash", str(WAITER)], env=environment, capture_output=True, text=True, timeout=10,
            )
            attempts = int((root / "attempts").read_text())
            sleeps = (root / "sleeps").read_text().splitlines() if (root / "sleeps").exists() else []
            return result, attempts, len(sleeps)

    def test_ready_and_delayed(self):
        for mode, expected in (("ready", (0, 1, 0)), ("delayed", (0, 3, 2))):
            with self.subTest(mode=mode):
                result, attempts, sleeps = self.run_waiter(mode)
                self.assertEqual((result.returncode, attempts, sleeps), expected)

    def test_timeout_is_bounded(self):
        result, attempts, sleeps = self.run_waiter("never")
        self.assertEqual((result.returncode, attempts, sleeps), (1, 61, 60))
        self.assertIn("Timed out", result.stderr)

    def test_non_rbac_errors_fail_immediately(self):
        for mode in ("firewall", "login"):
            with self.subTest(mode=mode):
                result, attempts, sleeps = self.run_waiter(mode)
                self.assertEqual((result.returncode, attempts, sleeps), (1, 1, 0))


if __name__ == "__main__":
    unittest.main()
