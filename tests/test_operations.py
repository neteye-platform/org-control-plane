"""Tests of catalog/units/repository-category/operations.sh."""

from __future__ import annotations

import hashlib
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = (
    Path(__file__).resolve().parent.parent
    / "catalog"
    / "units"
    / "repository-category"
    / "operations.sh"
)

STATE = """\
data.github_rest_api.rulesets["old"]
github_issue_labels.labels["old"]
github_issue_labels.labels["old-other"]
github_organization_role_team.roles["old/security_manager"]
github_repository.repos["gone"]
github_repository.repos["old"]
github_repository.repos["old-other"]
github_repository_collaborators.access["old"]
github_repository_dependabot_security_updates.repos["old"]
github_repository_ruleset.rulesets["gone/main"]
github_repository_ruleset.rulesets["old/a \\"quoted\\" name"]
github_repository_ruleset.rulesets["old-other/main"]
"""


def forgotten(address: str) -> str:
    digest = hashlib.sha256(address.encode()).hexdigest()[:16]
    return f"{address.split('.')[0]}.forget_{digest}"


def move(address: str, to: str) -> str:
    return f"moved {{\n  from = {address}\n  to   = {to}\n}}\n\n"


def remove(address: str) -> str:
    return (
        f"removed {{\n  from = {address}\n\n"
        "  lifecycle {\n    destroy = false\n  }\n}\n\n"
    )


def forget(address: str) -> str:
    return move(address, forgotten(address)) + remove(forgotten(address))


class OperationsTest(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.root)
        (self.root / "bin").mkdir()

    def run_script(
        self, *args: str, state: str = STATE, exit_code: int = 0
    ) -> subprocess.CompletedProcess:
        (self.root / "state").write_text(state, encoding="utf-8")
        terraform = self.root / "bin" / "terraform"
        terraform.write_text(
            f'#!/bin/sh\n[ "$*" = "state list" ] || exit 9\ncat "{self.root / "state"}"\n'
            f"exit {exit_code}\n",
            encoding="utf-8",
        )
        terraform.chmod(0o755)
        return subprocess.run(
            ["bash", str(SCRIPT), *args],
            cwd=self.root,
            env={"PATH": f"{self.root / 'bin'}:/usr/bin:/bin"},
            capture_output=True,
            text=True,
            check=False,
        )

    def blocks(self) -> str:
        return (self.root / "operations.tf").read_text(encoding="utf-8")

    def test_no_operation_empties_the_file(self):
        (self.root / "operations.tf").write_text("stale", encoding="utf-8")
        self.assertEqual(self.run_script().returncode, 0)
        self.assertEqual(self.blocks(), "")

    def test_rename(self):
        self.assertEqual(self.run_script("--rename", "old", "new").returncode, 0)
        self.assertEqual(
            self.blocks(),
            forget('github_issue_labels.labels["old"]')
            + forget('github_organization_role_team.roles["old/security_manager"]')
            + move('github_repository.repos["old"]', 'github_repository.repos["new"]')
            + move(
                'github_repository_collaborators.access["old"]',
                'github_repository_collaborators.access["new"]',
            )
            + forget('github_repository_dependabot_security_updates.repos["old"]')
            + move(
                'github_repository_ruleset.rulesets["old/a \\"quoted\\" name"]',
                'github_repository_ruleset.rulesets["new/a \\"quoted\\" name"]',
            ),
        )

    def test_forget(self):
        self.assertEqual(self.run_script("--forget", "gone").returncode, 0)
        self.assertEqual(
            self.blocks(),
            forget('github_repository.repos["gone"]')
            + forget('github_repository_ruleset.rulesets["gone/main"]'),
        )

    def test_names_are_never_split(self):
        state = 'github_team.teams["a=b"]\ngithub_team.teams["a"]\n'
        self.assertEqual(self.run_script("--forget", "a=b", state=state).returncode, 0)
        self.assertEqual(self.blocks(), forget('github_team.teams["a=b"]'))

    def test_an_instance_not_in_the_state_gives_no_block(self):
        result = self.run_script("--forget", "missing", "--rename", "absent", "new")
        self.assertEqual(result.returncode, 0)
        self.assertEqual(self.blocks(), "")

    def test_instances_left_by_a_failed_apply_stay_on_github(self):
        left = forgotten('github_repository.repos["gone"]')
        self.assertEqual(self.run_script(state=f"{left}\n").returncode, 0)
        self.assertEqual(self.blocks(), remove(left))

    def test_a_new_category_has_no_state(self):
        result = self.run_script(
            "--forget", "gone", state="No state file was found!\n", exit_code=1
        )
        self.assertEqual(result.returncode, 0)
        self.assertEqual(self.blocks(), "")

    def test_a_state_error_fails(self):
        result = self.run_script(
            "--forget", "gone", state="Error: access denied\n", exit_code=1
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("access denied", result.stderr)

    def test_an_unknown_argument_fails(self):
        self.assertNotEqual(self.run_script("gone").returncode, 0)


if __name__ == "__main__":
    unittest.main()
