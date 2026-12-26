"""只模拟 Git 和 GitHub 的查询，不创建提交、标签或远程版本。"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SHA = "a" * 40
REPO = "jackieonway/neweratv-client-src"


@unittest.skipUnless(shutil.which("bash"), "工作流脚本需要 Bash")
class WorkflowTest(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.env = dict(
            os.environ,
            GITHUB_REPOSITORY=REPO, SOURCE_REPO=REPO,
            GITHUB_OUTPUT=str(self.root / "outputs"), PUBLIC_REPO="owner/public",
            GITHUB_EVENT_NAME="pull_request", GITHUB_BASE_REF="main",
            GITHUB_REF_NAME="v1.2.3", GITHUB_HEAD_REF="dev",
            GITHUB_SHA=SHA, HEAD_SHA=SHA, BASE_SHA="b" * 40,
        )
        (self.root / "pubspec.yaml").write_text("version: 1.2.3+25\n")
        page = self.root / "lib/features/settings/settings_page.dart"
        page.parent.mkdir(parents=True)
        page.write_text("const _appVersion = '1.2.3';\n")
        (self.root / "RELEASE_NOTES.md").write_text("## v1.2.3\n本版\n## v1.0.0\n旧版\n")

    def run_script(self, name, **changes):
        stubs = """
        git() {
          case "$1" in
            rev-parse) echo "$GITHUB_SHA" ;;
            merge-base) [[ "${INTEGRATED:-yes}" == yes ]] ;;
            rev-list) echo 0 ;;
            *) return 2 ;;
          esac
        }
        gh() {
          case "$*" in
            *commits/main*) echo "${MAIN_SHA:-$GITHUB_SHA}" ;;
            *workflow_dispatch*) echo "${DEPLOYMENT:-success}" ;;
            *branch=dev*) echo "${DEV_RESULT:-success}" ;;
            *runs*) echo "${RESULT:-success}" ;;
            *) return 2 ;;
          esac
        }
        """
        script = (ROOT / "tool" / name).read_text()
        return subprocess.run(["bash", "-c", stubs + script], cwd=self.root,
                              env={**self.env, **changes}, capture_output=True, text=True)

    def test_verified_release_extracts_only_current_version(self):
        result = self.run_script("verify_release.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        notes = (self.root / "release.md").read_text()
        self.assertIn("本版", notes)
        self.assertNotIn("旧版", notes)
        self.assertIn("version=1.2.3", (self.root / "outputs").read_text())

    def test_rejects_invalid_or_unverified_tags(self):
        for change in [{"GITHUB_REF_NAME": "v1.2.3-rc1"},
                       {"GITHUB_REF_NAME": "v1.2.4"}, {"MAIN_SHA": "c" * 40},
                       {"RESULT": "failure"}, {"RESULT": "pending"}]:
            with self.subTest(change=change):
                self.assertNotEqual(self.run_script("verify_release.sh", **change).returncode, 0)

    def test_routine_release_requires_deployment_and_checks(self):
        self.assertEqual(self.run_script("check_merge.sh").returncode, 0)
        for change in [{"DEPLOYMENT": "pending"}, {"DEV_RESULT": "failure"},
                       {"GITHUB_HEAD_REF": "feature/example"}, {"SOURCE_REPO": "other/src"}]:
            with self.subTest(change=change):
                self.assertNotEqual(self.run_script("check_merge.sh", **change).returncode, 0)

    def test_fix_requires_both_checks_and_integration(self):
        self.env["GITHUB_HEAD_REF"] = "fix/player"
        self.assertEqual(self.run_script("check_merge.sh").returncode, 0)
        for change in [{"INTEGRATED": "no"}, {"RESULT": "failure"}, {"DEV_RESULT": "failure"}]:
            with self.subTest(change=change):
                self.assertNotEqual(self.run_script("check_merge.sh", **change).returncode, 0)

    def test_deployment_confirmation_is_bound_to_dev_commit(self):
        self.env.update(GITHUB_EVENT_NAME="workflow_dispatch", GITHUB_REF="refs/heads/dev",
                        DEPLOYED_SHA=SHA)
        self.assertEqual(self.run_script("check_merge.sh").returncode, 0)
        self.assertNotEqual(self.run_script("check_merge.sh", DEPLOYED_SHA="d" * 40).returncode, 0)
        self.assertNotEqual(self.run_script("check_merge.sh", GITHUB_REF="refs/heads/main").returncode, 0)
