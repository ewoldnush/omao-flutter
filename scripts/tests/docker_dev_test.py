"""入口的隔离、产物和退出码契约；不需要 Docker daemon。"""

import os
from pathlib import Path
import pty
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
BASH = os.environ.get('OMAO_TEST_BASH', 'bash')


class DockerDevTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="omao docker entry ")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        (self.root / "scripts").mkdir()
        shutil.copy(ROOT / "scripts/docker_dev.sh", self.root / "scripts")
        shutil.copy(ROOT / "scripts/docker_test_color.awk", self.root / "scripts")
        for directory in ("lib", "assets", "test", "test_support", "patrol_test", "tool", "vendor", "docs"):
            (self.root / directory).mkdir()
        for name in ("pubspec.yaml", "pubspec.lock", "analysis_options.yaml", "dart_test.yaml"):
            (self.root / name).write_text("baseline\n")
        self.bin = self.root / "bin"
        self.bin.mkdir()
        docker = self.bin / "docker"
        docker.write_text('''#!/usr/bin/env python3
import json, os, pathlib, sys, tarfile
root = pathlib.Path.cwd()
args = sys.argv[1:]
with (root / "docker-calls.jsonl").open("a") as calls:
    calls.write(json.dumps(args) + "\\n")
running = root / "fake-dev-running"
if "up" in args:
    running.touch()
    sys.exit(0)
if "ps" in args:
    if running.exists(): print("fake-dev-container")
    sys.exit(0)
if "stop" in args:
    running.unlink(missing_ok=True)
    sys.exit(0)
if "run" not in args and "exec" not in args:
    sys.exit(0)
if "exec" in args and "/usr/local/bin/omao-test" not in args:
    sys.exit(0)
with tarfile.open(pathlib.Path(os.environ["OMAO_SOURCE_DIR"]) / "source.tar.gz") as source:
    (root / "archive-members.json").write_text(json.dumps(source.getnames()))
config_archive = pathlib.Path(os.environ["OMAO_SOURCE_DIR"]) / "runtime-config.tar"
(root / "runtime-members.json").unlink(missing_ok=True)
if config_archive.exists():
    with tarfile.open(config_archive) as configs:
        (root / "runtime-members.json").write_text(json.dumps(configs.getnames()))
    (root / "runtime-mode.txt").write_text(str(config_archive.stat().st_mode & 0o777))
result = root / "build_output/docker/results" / os.environ["OMAO_RUN_ID"]
result.mkdir(parents=True)
(result / "pubspec.lock").write_text("resolved dependencies\\n")
(result / "console.log").write_text("retained report\\n")
print("00:34 +1097 ~1 -2: /workspace/src/test/example_test.dart: fails", flush=True)
print("Expected: +1097; Actual: -2", flush=True)
sys.exit(int(os.environ.get("FAKE_EXIT", "0")))
''')
        docker.chmod(0o755)
        real_tar = shutil.which(os.environ.get('OMAO_TEST_TAR', 'tar'))
        self.assertIsNotNone(real_tar, 'Requested tar executable is unavailable')
        tar = self.bin / 'tar'
        tar.write_text('''#!/usr/bin/env python3
import json, os, pathlib, sys
with (pathlib.Path.cwd() / "tar-env.jsonl").open("a") as log:
    log.write(json.dumps({"COPYFILE_DISABLE": os.environ.get("COPYFILE_DISABLE")}) + "\\n")
''' + f'os.execv({real_tar!r}, [{real_tar!r}, *sys.argv[1:]])\n')
        tar.chmod(0o755)
        self.env = dict(os.environ, PATH=f"{self.bin}:{os.environ['PATH']}")
        self.env.pop('OMAO_ENV_FILE', None)

    def run_entry(self, *args, **environment):
        return subprocess.run(
            [BASH, "scripts/docker_dev.sh", *args], cwd=self.root,
            env=dict(self.env, **environment), capture_output=True, text=True,
        )

    def test_snapshot_preserves_source_and_excludes_credentials_and_generated_files(self):
        import json

        (self.root / "lib/uncommitted.dart").write_text("source")
        for name in ("model.g.dart", "model.freezed.dart", "private.env", ".env.local"):
            (self.root / "lib" / name).write_text("excluded")
        (self.root / ".env.release").write_text("credentials")
        (self.root / "lib/.dart_tool").mkdir()
        (self.root / "lib/.dart_tool/cache").write_text("host path")
        (self.root / 'assets/.DS_Store').write_text('Finder metadata')
        (self.root / 'assets/._image.png').write_text('AppleDouble metadata')
        result = self.run_entry("test")
        self.assertEqual(result.returncode, 0, result.stderr)
        members = json.loads((self.root / "archive-members.json").read_text())
        self.assertIn("lib/uncommitted.dart", members)
        self.assertFalse(any("model." in name or ".env" in name or ".dart_tool" in name for name in members))
        self.assertNotIn('assets/.DS_Store', members)
        self.assertNotIn('assets/._image.png', members)
        self.assertFalse(list((self.root / "build_output/docker/source").iterdir()))
        self.assertEqual((self.root / "lib/model.g.dart").read_text(), "excluded")

    def test_failure_preserves_exit_status_and_reports_and_removes_snapshot(self):
        result = self.run_entry("check", FAKE_EXIT="37", OMAO_TEST_COLOR="always")
        self.assertEqual(result.returncode, 37, result.stderr)
        self.assertEqual(len(list((self.root / "build_output/docker/results").glob("*/console.log"))), 1)
        self.assertFalse(list((self.root / "build_output/docker/source").iterdir()))

    def test_forced_colors_only_change_progress_counters(self):
        result = self.run_entry("test", OMAO_TEST_COLOR="always")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("00:34 \x1b[33m+1097\x1b[0m ~1 \x1b[31m-2\x1b[0m: /workspace/src/", result.stdout)
        self.assertIn("Expected: +1097; Actual: -2\n", result.stdout)
        reports = list((self.root / "build_output/docker/results").glob("*/console.log"))
        self.assertNotIn("\x1b[", reports[0].read_text())

    def test_redirected_output_auto_and_never_have_no_added_colors(self):
        for mode in ("auto", "never"):
            with self.subTest(mode=mode):
                result = self.run_entry("test", OMAO_TEST_COLOR=mode)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertNotIn("\x1b[", result.stdout)
                self.assertIn("00:34 +1097 ~1 -2:", result.stdout)

    def test_terminal_auto_colors_and_respects_no_color(self):
        for no_color in ("", "1"):
            with self.subTest(no_color=no_color):
                master, slave = pty.openpty()
                try:
                    process = subprocess.Popen(
                        [BASH, "scripts/docker_dev.sh", "test"], cwd=self.root,
                        env=dict(self.env, OMAO_TEST_COLOR="auto", TERM="xterm", NO_COLOR=no_color),
                        stdout=slave, stderr=slave,
                    )
                    os.close(slave)
                    slave = None
                    chunks = []
                    while True:
                        try:
                            chunk = os.read(master, 4096)
                        except OSError:
                            break
                        if not chunk:
                            break
                        chunks.append(chunk)
                    output = b"".join(chunks).decode()
                    self.assertEqual(process.wait(timeout=5), 0, output)
                    self.assertEqual("\x1b[33m+1097\x1b[0m" in output, not bool(no_color))
                    self.assertEqual("\x1b[31m-2\x1b[0m" in output, not bool(no_color))
                finally:
                    os.close(master)
                    if slave is not None:
                        os.close(slave)

    def test_only_explicit_lock_task_updates_host_lockfile(self):
        result = self.run_entry("test")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.root / "pubspec.lock").read_text(), "baseline\n")
        result = self.run_entry("lock")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.root / "pubspec.lock").read_text(), "resolved dependencies\n")

    def test_missing_lockfile_fails_before_starting_container(self):
        (self.root / "pubspec.lock").unlink()
        result = self.run_entry("test")
        self.assertEqual(result.returncode, 2)
        self.assertFalse((self.root / "archive-members.json").exists())

    def test_persistent_commands_require_up_and_use_exec(self):
        import json

        result = self.run_entry("dev", "test")
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("常驻容器未运行", result.stderr)
        self.assertEqual(self.run_entry("up").returncode, 0)
        result = self.run_entry("dev", "test", "test/widget_test.dart")
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = [json.loads(line) for line in (self.root / "docker-calls.jsonl").read_text().splitlines()]
        executions = [call for call in calls if "exec" in call]
        self.assertEqual(len(executions), 2)
        self.assertFalse(any("run" in call for call in calls))
        self.assertIn("PERSIST_WORKSPACE=1", executions[-1])
        self.assertEqual(executions[-1][-2:], ["test", "test/widget_test.dart"])
        self.assertEqual(self.run_entry("down").returncode, 0)
        self.assertFalse((self.root / "fake-dev-running").exists())

    def test_one_shot_stays_one_shot_with_dev_running(self):
        import json

        self.assertEqual(self.run_entry("up").returncode, 0)
        result = self.run_entry("test")
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = [json.loads(line) for line in (self.root / "docker-calls.jsonl").read_text().splitlines()]
        self.assertIn("run", calls[-1])
        self.assertIn("--rm", calls[-1])
        self.assertIn("--name", calls[-1])
        name = calls[-1][calls[-1].index("--name") + 1]
        self.assertTrue(name.startswith("omao-flutter-test-"), name)

    def test_persistent_exec_preserves_arguments_failure_and_lifecycle(self):
        import json

        self.assertEqual(self.run_entry("up").returncode, 0)
        result = self.run_entry("exec", "bash", "-lc", "exit 37", FAKE_EXIT="37")
        self.assertEqual(result.returncode, 37, result.stderr)
        self.assertTrue((self.root / "fake-dev-running").exists())
        calls = [json.loads(line) for line in (self.root / "docker-calls.jsonl").read_text().splitlines()]
        self.assertEqual(calls[-1][-4:], ["exec", "bash", "-lc", "exit 37"])

    def test_shell_syncs_before_opening_non_root_terminal(self):
        import json

        self.assertEqual(self.run_entry("up").returncode, 0)
        result = self.run_entry("shell")
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = [json.loads(line) for line in (self.root / "docker-calls.jsonl").read_text().splitlines()]
        self.assertEqual(calls[-2][-1], "sync")
        self.assertIn("--user", calls[-1])
        self.assertIn("flutter", calls[-1])
        self.assertIn("/workspace/src", calls[-1])
        self.assertEqual(calls[-1][-1], "bash")

    def test_project_configs_are_separate_private_runtime_inputs(self):
        import json

        for name in (".env.debug", ".env.staging", ".env.release", ".env.custom", "scripts/fixture.env"):
            (self.root / name).write_text("OMAO_CONFIG_SECRET=do-not-print-this-sentinel\n")
        (self.root / "scripts/build.config").write_text("pending design\n")
        result = self.run_entry("--env-file", ".env.staging", "--env-file", "scripts/fixture.env", "test")
        self.assertEqual(result.returncode, 0, result.stderr)
        configs = json.loads((self.root / "runtime-members.json").read_text())
        self.assertCountEqual(configs, [".env.staging", "scripts/fixture.env"])
        source = json.loads((self.root / "archive-members.json").read_text())
        self.assertNotIn("scripts/build.config", source)
        self.assertNotIn("scripts/fixture.env", source)
        self.assertFalse(any(name.startswith(".env") for name in source))
        self.assertEqual(int((self.root / "runtime-mode.txt").read_text()), 0o600)
        self.assertNotIn("do-not-print-this-sentinel", result.stdout + result.stderr)
        self.assertFalse(list((self.root / "build_output/docker/source").iterdir()))

    def test_persistent_tasks_receive_runtime_config_archive_path(self):
        import json

        (self.root / ".env.staging").write_text("ANDROID_KEY_ALIAS=test-only\n")
        self.assertEqual(self.run_entry("up").returncode, 0)
        result = self.run_entry("--env-file", ".env.staging", "sync")
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = [json.loads(line) for line in (self.root / "docker-calls.jsonl").read_text().splitlines()]
        self.assertTrue(any(arg.startswith("RUNTIME_CONFIG_ARCHIVE=/input/") for arg in calls[-1]))
        self.assertIn(".env.staging", json.loads((self.root / "runtime-members.json").read_text()))

    def test_configs_are_not_forwarded_without_explicit_selection(self):
        (self.root / ".env.release").write_text('PASSWORD=not-for-tests\n')
        result = self.run_entry('test')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((self.root / 'runtime-members.json').exists())

    def test_explicit_selection_overrides_default_and_deduplicates(self):
        import json

        (self.root / '.env.release').write_text('PASSWORD=release-only\n')
        (self.root / '.env.staging').write_text('PASSWORD=staging-only\n')
        result = self.run_entry('--env-file', './.env.staging', '--env-file=.env.staging', 'test', OMAO_ENV_FILE='.env.release')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads((self.root / 'runtime-members.json').read_text()), ['.env.staging'])
        result = self.run_entry('test', OMAO_ENV_FILE='.env.release')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads((self.root / 'runtime-members.json').read_text()), ['.env.release'])

    def test_missing_or_outside_config_fails_before_starting_container(self):
        for path, status in (('.env.missing', 2), ('../.env.release', 64), ('scripts/../../.env.release', 64)):
            with self.subTest(path=path):
                result = self.run_entry('--env-file', path, 'up')
                self.assertEqual(result.returncode, status, result.stderr)
                self.assertFalse((self.root / 'fake-dev-running').exists())

    def test_config_filename_with_spaces_preserves_argument_boundaries(self):
        import json

        (self.root / '.env.staging local').write_text('PASSWORD=test-only\n')
        result = self.run_entry('--env-file', '.env.staging local', 'test')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads((self.root / 'runtime-members.json').read_text()), ['.env.staging local'])

    def test_archives_disable_macos_copyfile_metadata(self):
        import json

        (self.root / '.env.staging').write_text('PASSWORD=test-only\n')
        result = self.run_entry('--env-file', '.env.staging', 'test')
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = [json.loads(line) for line in (self.root / 'tar-env.jsonl').read_text().splitlines()]
        self.assertEqual(len(calls), 2)
        self.assertTrue(all(call['COPYFILE_DISABLE'] == '1' for call in calls))

    def test_interactive_shell_does_not_require_a_nonempty_shell_args_array(self):
        import json

        self.assertEqual(self.run_entry('up').returncode, 0)
        master, slave = pty.openpty()
        try:
            process = subprocess.Popen(
                [BASH, 'scripts/docker_dev.sh', 'shell'], cwd=self.root,
                env=dict(self.env, TERM='xterm'), stdin=slave, stdout=slave, stderr=slave,
            )
            os.close(slave)
            slave = None
            chunks = []
            while True:
                try:
                    chunk = os.read(master, 4096)
                except OSError:
                    break
                if not chunk:
                    break
                chunks.append(chunk)
            output = b''.join(chunks).decode()
            self.assertEqual(process.wait(timeout=5), 0, output)
            calls = [json.loads(line) for line in (self.root / 'docker-calls.jsonl').read_text().splitlines()]
            self.assertNotIn('-T', calls[-1])
            self.assertEqual(calls[-1][-1], 'bash')
        finally:
            os.close(master)
            if slave is not None:
                os.close(slave)

    def test_init_explains_apple_silicon_emulation_without_starting_container(self):
        import json

        uname = self.bin / 'uname'
        uname.write_text('#!/bin/sh\ncase "$1" in -s) echo Darwin ;; -m) echo arm64 ;; esac\n')
        uname.chmod(0o755)
        result = self.run_entry('init')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('macOS arm64', result.stdout)
        self.assertIn('linux/amd64', result.stdout)
        calls = [json.loads(line) for line in (self.root / 'docker-calls.jsonl').read_text().splitlines()]
        self.assertFalse(any('up' in call or 'run' in call for call in calls))


if __name__ == "__main__":
    unittest.main()
