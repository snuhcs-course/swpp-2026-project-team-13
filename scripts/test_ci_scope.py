"""Check selective CI, cumulative diffs and safe fallback without dependencies."""
import contextlib
import io
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import ci_scope


@unittest.skipUnless(os.name == 'posix', 'Workflow shell gates run in Linux CI')
class WorkflowGateTests(unittest.TestCase):
    def check_gate(self, scope, keys):
        workflow = (Path(__file__).resolve().parents[1] / '.github/workflows/ci.yml').read_text(encoding='utf-8')
        block = re.search(r'(?ms)^  '+scope+r':\n(.*?)(?=^  [a-z][a-z-]*:|\Z)', workflow).group(1)
        lines = block.split('        run: |\n', 1)[1].splitlines()
        script = []
        for line in lines:
            if line and not line.startswith('          '):
                break
            script.append(line[10:])
        for required, results, selection in [
            ('true', ['success'] * len(keys), 'success'),
            ('false', ['skipped'] * len(keys), 'success'),
            ('true', ['failure'] + ['success'] * (len(keys)-1), 'success'),
            ('true', ['cancelled'] + ['success'] * (len(keys)-1), 'success'),
            ('true', ['skipped'] * len(keys), 'success'),
            ('false', ['success'] * len(keys), 'success'),
            ('', ['skipped'] * len(keys), 'success'),
            ('false', ['skipped'] * len(keys), 'failure'),
        ]:
            with self.subTest(scope=scope, required=required, results=results, selection=selection):
                env = dict(os.environ, SCOPE_RESULT=selection, **{scope.upper()+'_REQUIRED': required}, **dict(zip(keys, results)))
                result = subprocess.run(['bash', '-e', '-c', '\n'.join(script)], env=env, capture_output=True, timeout=10)
                expected = selection == 'success' and ((required == 'true' and all(r == 'success' for r in results)) or (required == 'false' and all(r == 'skipped' for r in results)))
                self.assertEqual(result.returncode == 0, expected, result.stdout.decode(errors='replace'))

    def test_backend_required_check_gate(self):
        self.check_gate('backend', ['TEST_RESULT'])

    def test_frontend_required_check_gate(self):
        self.check_gate('frontend', ['PACKAGE_RESULT', 'INTEGRATION_RESULT', 'ONLINE_RESULT'])


class ScopeTests(unittest.TestCase):
    def test_server_changes_do_not_build_the_app(self):
        for path in ("backend/solfege/grading.py", "backend/requirements.txt", "backend/policies/privacy-v2.txt", "deploy/nginx/sori.conf", "compose.yaml"):
            with self.subTest(path=path):
                self.assertEqual(ci_scope.classify([path]), {"backend": True, "frontend": False})

    def test_frontend_changes_do_not_run_django(self):
        for path in ("frontend/IPadApp/IPadApp/Views/SettingsView.swift", "frontend/Package.swift", "frontend/Tests/SolfegeCoreTests/ClientTests.swift"):
            with self.subTest(path=path):
                self.assertEqual(ci_scope.classify([path]), {"backend": False, "frontend": True})

    def test_shared_and_unknown_paths_run_both(self):
        for path in ("backend/content/catalog.json", "scripts/test_playback.py", "scripts/ci_scope.py", ".github/workflows/ci.yml", ".github/actions/prepare-frontend/action.yml", "classical-library/score.xml", ".gitattributes", "new-module/file.py"):
            with self.subTest(path=path):
                self.assertEqual(ci_scope.classify([path]), ci_scope.FULL)

    def test_documentation_needs_neither_heavy_suite(self):
        self.assertEqual(ci_scope.classify(["docs/handoff.md", "README.md", "backend/README.md"]), {"backend": False, "frontend": False})

    def test_mixed_changes_need_both(self):
        self.assertEqual(ci_scope.classify(["backend/solfege/views.py", "frontend/Package.swift"]), ci_scope.FULL)

    def test_main_and_manual_runs_are_always_full(self):
        with patch.object(ci_scope, "changed_paths") as diff:
            for event in ("push", "workflow_dispatch", "merge_group"):
                self.assertEqual(ci_scope.select(event, {}, Path.cwd())[0], ci_scope.FULL)
            diff.assert_not_called()

    def test_missing_or_unreadable_pr_diff_never_skips_checks(self):
        self.assertEqual(ci_scope.select("pull_request", {}, Path.cwd())[0], ci_scope.FULL)
        pr = {"pull_request": {"base": {"sha": "a" * 40}, "head": {"sha": "b" * 40}}}
        with patch.object(ci_scope, "changed_paths", side_effect=subprocess.CalledProcessError(1, "git")):
            self.assertEqual(ci_scope.select("pull_request", pr, Path.cwd())[0], ci_scope.FULL)
        with self.assertRaises(ValueError):
            ci_scope.changed_paths(Path.cwd(), "--invalid", "b" * 40)

    def test_complete_pr_history_includes_earlier_frontend_changes_and_cross_scope_renames(self):
        with tempfile.TemporaryDirectory(prefix="ci-scope-") as directory:
            root = Path(directory)
            def git(*args):
                return subprocess.check_output(["git", "-c", "user.name=CI test", "-c", "user.email=ci@example.invalid", "-c", "commit.gpgsign=false", *args], cwd=root, stderr=subprocess.PIPE).decode().strip()
            def commit(path, value):
                target = root / path; target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(value, encoding="utf-8")
                git("add", "--all"); git("commit", "-qm", "fixture")
                return git("rev-parse", "HEAD")
            git("init", "-q")
            base = commit("README.md", "base")
            middle = commit("frontend/view.swift", "app")
            head = commit("backend/handler.py", "server")
            paths = ci_scope.changed_paths(root, base, head)
            self.assertEqual(set(paths), {"frontend/view.swift", "backend/handler.py"})
            self.assertEqual(ci_scope.classify(paths), ci_scope.FULL)
            self.assertEqual(ci_scope.classify(ci_scope.changed_paths(root, middle, head)), {"backend": True, "frontend": False})
            (root / "frontend/view.swift").rename(root / "backend/renamed.swift")
            git("add", "--all"); git("commit", "-qm", "rename")
            renamed = ci_scope.changed_paths(root, head, git("rev-parse", "HEAD"))
            self.assertIn("frontend/view.swift", renamed)
            self.assertIn("backend/renamed.swift", renamed)
            self.assertEqual(ci_scope.classify(renamed), ci_scope.FULL)

    def test_output_is_explicit_and_malformed_events_default_to_full(self):
        with tempfile.TemporaryDirectory(prefix="ci-output-") as directory:
            event = Path(directory) / "event.json"; output = Path(directory) / "output.txt"
            event.write_text("invalid JSON", encoding="utf-8")
            with patch.dict(os.environ, {"GITHUB_EVENT_PATH": str(event), "GITHUB_OUTPUT": str(output), "GITHUB_EVENT_NAME": "pull_request"}), contextlib.redirect_stdout(io.StringIO()):
                ci_scope.main()
            self.assertEqual(output.read_text(encoding="utf-8"), "backend=true\nfrontend=true\n")


if __name__ == "__main__":
    unittest.main()
