"""Exercise pipeline state transitions without models, Git mutations, or app builds.

Fixtures are retained in the ignored run directory for inspection.
"""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

SKILL = Path(__file__).resolve().parents[1]
PROJECT = SKILL.parents[2]
ARTIFACTS = PROJECT / '.tmp/scratch/research-execute/validation'

# The fixture Git interface supplies a stable main checkout without creating
# branches or commits. Fingerprinting still reads and hashes a real dirty file.
GIT = '''#!/usr/bin/env python3
import hashlib, sys
args = sys.argv[1:]
if args[:1] == ['-C']:
    root = args[1]
    args = args[2:]
else:
    root = ''
if '--show-toplevel' in args:
    print(root.split('/.agents/')[0])
elif '--abbrev-ref' in args:
    print('main')
elif 'rev-parse' in args:
    print('a' * (12 if '--short=12' in args else 40))
elif 'hash-object' in args:
    print(hashlib.sha1(sys.stdin.buffer.read()).hexdigest())
elif 'status' in args:
    sys.stdout.write('?? user-file.txt\\0' if '-z' in args else '?? user-file.txt\\n')
else:
    raise SystemExit('Unexpected Git operation: ' + repr(args))
'''
# The fixture plays agy. Implementation answers with one JSON object (`--output-format json`).
AGENT = '''#!/usr/bin/env python3
import json, os
from pathlib import Path
import re, subprocess, sys, time
stage = os.environ['RESEARCH_EXECUTE_STAGE']
root = Path.cwd()
with (root / 'calls.txt').open('a') as calls:
    calls.write(stage + '\\n')
args = sys.argv[1:]
prompt = args[-1]
if stage == 'execute':
    with (root / 'exec-args.txt').open('a') as log:
        log.write('agy ' + ' '.join(args[:-1]) + '\\n')
    with (root / 'exec-prompts.txt').open('a') as log:
        log.write(prompt + '\\n----\\n')
def answer(text):
    print(json.dumps({'conversation_id': 'fixture-conv', 'status': 'SUCCESS', 'response': text}))
run = Path(re.search(r'Run directory: (.+)', prompt).group(1)) if 'Run directory:' in prompt else (root / '.tmp/scratch/research-execute/latest').resolve()
doc = next((root / 'docs/RESEARCHES').glob('*.md'))
mode = (root / 'mode.txt').read_text()
# '<stage>-idle-hang' finishes and hangs on agy's idle marker with a silent cli-*.log;
# '<stage>-idle-active' keeps writing activity lines after the marker, then completes.
if mode.startswith(stage + '-idle'):
    agy_log_path = root / 'antigravity-cli/log/cli-fixture.log'
    agy_log_path.parent.mkdir(parents=True, exist_ok=True)
    agy_log = open(agy_log_path, 'a')
    agy_log.write('INFO started\\n'); agy_log.flush()
    print('root agent idle; waiting for 1 background task(s) to finish', file=sys.stderr, flush=True)
    if mode.endswith('-hang'):
        time.sleep(30)
    for _ in range(10):
        time.sleep(0.3)
        agy_log.write('INFO streamGenerateContent\\n'); agy_log.flush()
    mode = 'complete'
if stage == 'review':
    (root / 'models.txt').write_text(args[args.index('--model') + 1])
    if mode == 'hang':
        child = subprocess.Popen(['sleep', '60'])
        (root / 'pids.txt').write_text(f'{os.getpid()} {child.pid}')
        time.sleep(60)
    if mode == 'review-question':
        (run / 'questions.md').write_text('1. Which behavior is intended?')
        print('RESULT: QUESTIONS - needs clarification')
        raise SystemExit(0)
    status = 'Plan review completed; awaiting implementation.'
    if mode == 'owner':
        status = 'Plan review completed; awaiting owner decision: select policy'
    doc.write_text('Status: ' + status + '\\n')
    doc.rename(doc.with_name('REVIEWED - ' + doc.name))
    print('RESULT: REVIEWED - ready')
    raise SystemExit(1 if mode == 'failed-review' else 0)
if mode == 'execute-hang':
    child = subprocess.Popen(['sleep', '60'])
    (root / 'pids.txt').write_text(f'{os.getpid()} {child.pid}')
    time.sleep(60)
if mode == 'execute-question':
    (run / 'questions.md').write_text('1. Which threshold applies?')
    answer('RESULT: QUESTIONS - threshold')
    raise SystemExit(0)
if mode == 'partial':
    answer('RESULT: PARTIAL - pending check')
    raise SystemExit(0)
if mode == 'agy-failed':
    print(json.dumps({'conversation_id': 'fixture-conv', 'status': 'ERROR', 'response': 'quota'}))
    raise SystemExit(0)
(root / 'docs/RESEARCHES/DONE').mkdir(exist_ok=True)
doc.write_text('Status: Implemented locally; not released.\\n')
doc.rename(root / 'docs/RESEARCHES/DONE' / ('DONE - ' + doc.name.removeprefix('REVIEWED - ')))
answer('RESULT: DONE - verified locally')
'''


class RunnerTests(unittest.TestCase):
    def setUp(self):
        ARTIFACTS.mkdir(parents=True, exist_ok=True)
        self.root = Path(tempfile.mkdtemp(prefix='runner-', dir=ARTIFACTS))
        self.skill = self.root / '.agents/skills/research-execute'
        shutil.copytree(SKILL, self.skill, ignore=shutil.ignore_patterns('tests'))
        for part in ('lib', 'bin'):
            shutil.copytree(PROJECT / '.agents' / part, self.root / '.agents' / part,
                            ignore=shutil.ignore_patterns('__pycache__'))
        self.doc = self.root / 'docs/RESEARCHES/2026-11-08_12-17_Test plan.md'
        self.doc.parent.mkdir(parents=True)
        self.doc.write_text('Status: Plan awaiting implementation.\n')
        (self.root / 'user-file.txt').write_text('Pre-existing user work.\n')
        self.mode('complete')
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        for name, content in [('git', GIT), ('agy', AGENT)]:
            path = self.bin / name
            path.write_text(content)
            path.chmod(0o755)
        self.env = {**os.environ, 'PATH': str(self.bin) + os.pathsep + os.environ['PATH']}
        for var in ('RESEARCH_EXECUTE_STAGE', 'EXEC_EFFORT', 'AGY_MODEL'):
            self.env.pop(var, None)

    def mode(self, value):
        (self.root / 'mode.txt').write_text(value)

    def run_pipeline(self, *args, expected=0, env=None, approve_plan=True):
        def run(argv):
            return subprocess.run([str(self.skill / 'run.sh'), *map(str, argv)],
                                  cwd=self.root, env={**self.env, **(env or {})}, text=True,
                                  capture_output=True, timeout=20)
        result = run(args)
        # Owner decision 2026-12-06: after review the runner stops (exit 11) for the orchestrator
        # plan check; tests of later behavior play the orchestrator and approve the plan.
        if result.returncode == 11 and expected != 11 and approve_plan:
            (self.latest() / 'answers.md').write_text('orchestrator: plan checked after review\n')
            result = run(['--resume', self.latest()])
        self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
        self.assertEqual((self.root / 'user-file.txt').read_text(), 'Pre-existing user work.\n')
        return result

    def calls(self):
        path = self.root / 'calls.txt'
        return path.read_text().splitlines() if path.exists() else []

    def latest(self):
        return (self.root / '.tmp/scratch/research-execute/latest').resolve()

    def test_review_stops_for_plan_check_with_diff(self):
        self.run_pipeline(self.doc, expected=11)
        run = self.latest()
        self.assertTrue((run / 'plan-before-review-1.md').exists())
        self.assertTrue((run / 'plan-review-1.diff').exists())
        self.assertIn('PENDING_STAGE=execute', (run / 'state.env').read_text())
        self.assertNotIn('execute', ' '.join(self.calls()))
        (run / 'answers.md').write_text('orchestrator: plan checked after review\n')
        self.run_pipeline('--resume', run)

    def test_dry_run_renders_both_stages_without_agents(self):
        original = self.doc.read_bytes()
        self.run_pipeline('--dry-run', self.doc)
        self.assertEqual(self.calls(), [])
        self.assertEqual(self.doc.read_bytes(), original)
        runs = list((self.root / '.tmp/scratch/research-execute/runs').iterdir())
        self.assertEqual(len(runs), 1)
        for stage in ['review', 'execute']:
            prompt = (runs[0] / f'{stage}-1.prompt.md').read_text()
            self.assertIn(str(self.doc), prompt)
            self.assertNotIn('{{', prompt)

    def test_complete_pipeline_preserves_user_work_and_releases_lock(self):
        self.run_pipeline(self.doc)
        self.assertEqual(self.calls(), ['review', 'execute'])
        self.assertTrue((self.doc.parent / 'DONE' / ('DONE - ' + self.doc.name)).exists())
        self.assertFalse(self.doc.exists())
        self.assertEqual(list((self.latest().parents[1] / 'locks').iterdir()), [])
        self.assertIn('no changes since startup', (self.latest() / 'summary.md').read_text())

    def exec_args(self):
        return (self.root / 'exec-args.txt').read_text().splitlines()

    def test_implementation_defaults_to_agy_neon_high(self):
        self.run_pipeline(self.doc)
        args = self.exec_args()
        self.assertEqual(len(args), 1)
        self.assertTrue(args[0].startswith('agy --dangerously-skip-permissions --model Gemini Neon (High)'), args)
        self.assertIn('--output-format json', args[0])
        run = self.latest()
        self.assertIn('RESULT: DONE', (run / 'execute-2.last.md').read_text())
        self.assertIn('implementation: agy Gemini Neon (High)', (run / 'summary.md').read_text())
        self.assertIn("EXEC_SESSION=agy:fixture-conv", (run / 'state.env').read_text())

    def test_effort_selects_matching_neon_level(self):
        for effort, model in (('medium', 'Gemini Neon (Medium)'), ('xhigh', 'Gemini Neon (XHigh)')):
            with self.subTest(effort=effort):
                result = self.run_pipeline('--dry-run', self.doc, env={'EXEC_EFFORT': effort})
                self.assertIn(f'agy implementation ({model})', result.stderr)
        for effort in ('max', 'ultra'):
            with self.subTest(effort=effort):
                result = self.run_pipeline('--dry-run', self.doc, expected=1, env={'EXEC_EFFORT': effort})
                self.assertIn('EXEC_EFFORT', result.stderr)

    def test_failed_agy_status_is_not_complete(self):
        self.mode('agy-failed')
        self.run_pipeline(self.doc, expected=12)
        self.assertIn('Exit code: 1', (self.latest() / 'summary.md').read_text())

    def test_review_uses_neon_xhigh_with_5400_second_timeout(self):
        self.run_pipeline(self.doc)
        self.assertEqual((self.root / 'models.txt').read_text(), 'Gemini Neon (XHigh)')
        summary = (self.latest() / 'summary.md').read_text()
        self.assertIn('review: agy Gemini Neon (XHigh) (timeout 5400s)', summary)

    def test_google_models_other_than_neon_xhigh_are_refused(self):
        forbidden = [f'Gemini 4 Argon ({level})' for level in ('Low', 'Medium', 'High')]
        forbidden += [f'Gemini 3.8 Flash ({level})' for level in ('Low', 'Medium', 'High')]
        forbidden += ['gemini-4-argon-high', 'gemini-3.8-flash-low', 'Gemini Carbon (High)', 'Gemini Neon (High)']
        for model in forbidden:
            with self.subTest(model=model):
                result = self.run_pipeline('--dry-run', self.doc, expected=1, env={'AGY_MODEL': model})
                self.assertIn('Forbidden agy model', result.stderr)
        self.assertFalse((self.root / '.tmp/scratch/research-execute/runs').exists())
        self.assertEqual(self.calls(), [])
        # Non-Google models launched through agy are outside the decision.
        self.run_pipeline('--dry-run', self.doc, env={'AGY_MODEL': 'Claude Opus 5.5 (High)'})

    def test_review_timeout_stops_agent_process_group(self):
        self.mode('hang')
        self.run_pipeline(self.doc, expected=1, env={'AGY_TIMEOUT': '1'})
        self.assertEqual(self.calls(), ['review'])
        self.assertIn('Timed out after 1s', (self.latest() / 'review-1.log').read_text())
        for pid in map(int, (self.root / 'pids.txt').read_text().split()):
            with self.assertRaises(ProcessLookupError):
                os.kill(pid, 0)
        self.assertEqual(list((self.latest().parents[1] / 'locks').iterdir()), [])
        self.run_pipeline('--dry-run', self.doc, expected=1, env={'AGY_TIMEOUT': '0'})

    def test_execute_timeout_stops_agent_process_group(self):
        self.mode('execute-hang')
        self.run_pipeline(self.doc, expected=12, env={'EXEC_TIMEOUT': '1'})
        self.assertEqual(self.calls(), ['review', 'execute'])
        self.assertIn('Timed out after 1s', (self.latest() / 'execute-2.log').read_text())
        for pid in map(int, (self.root / 'pids.txt').read_text().split()):
            with self.assertRaises(ProcessLookupError):
                os.kill(pid, 0)
        self.assertEqual(list((self.latest().parents[1] / 'locks').iterdir()), [])
        self.run_pipeline('--dry-run', self.doc, expected=1, env={'EXEC_TIMEOUT': '0'})

    def test_idle_watchdog_stops_hung_review_and_execute(self):
        for stage, expected in (('review', 1), ('execute', 12)):
            with self.subTest(stage=stage):
                self.mode(f'{stage}-idle-hang')
                self.run_pipeline(self.doc, expected=expected, env={'AGY_IDLE_STOP_SECONDS': '1'})
                # Execute runs in round 2: round 1 is the review that stopped for the plan check.
                log = (self.latest() / f'{stage}-{1 if stage == "review" else 2}.log').read_text()
                self.assertIn('[watchdog] agy idle for', log)
                self.assertIn('stopped (SIGTERM)', log)
                self.assertEqual(list((self.latest().parents[1] / 'locks').iterdir()), [])
                for done in (self.doc.parent / 'DONE').glob('*.md'):
                    done.unlink()
                for reviewed in self.doc.parent.glob('REVIEWED - *.md'):
                    reviewed.rename(self.doc)

    def test_idle_watchdog_keeps_agent_with_activity(self):
        self.mode('execute-idle-active')
        self.run_pipeline(self.doc, env={'AGY_IDLE_STOP_SECONDS': '1'})
        self.assertEqual(self.calls(), ['review', 'execute'])
        self.assertNotIn('[watchdog]', (self.latest() / 'execute-2.log').read_text())
        self.assertTrue((self.doc.parent / 'DONE' / ('DONE - ' + self.doc.name)).exists())

    def test_owner_status_stops_then_resumes_implementation(self):
        self.mode('owner')
        self.run_pipeline(self.doc, expected=10)
        self.assertEqual(self.calls(), ['review'])
        run = self.latest()
        self.assertIn('select policy', (run / 'questions.md').read_text())
        (run / 'answers.md').write_text('1. owner: use policy A.\n')
        self.mode('complete')
        self.run_pipeline('--resume', run)
        self.assertEqual(self.calls(), ['review', 'execute'])
        self.assertTrue((run / 'answers-1.md').exists())
        self.assertTrue((run / 'questions-1.md').exists())
        self.assertIn('owner: use policy A.', (run / 'execute-2.prompt.md').read_text())

    def test_review_questions_resume_review_before_implementation(self):
        self.mode('review-question')
        self.run_pipeline(self.doc, expected=10)
        run = self.latest()
        (run / 'answers.md').write_text('1. orchestrator: confirmed from source.\n')
        self.mode('complete')
        self.run_pipeline('--resume', run)
        self.assertEqual(self.calls(), ['review', 'review', 'execute'])

    def test_execution_questions_resume_same_session(self):
        self.mode('execute-question')
        self.run_pipeline(self.doc, expected=10)
        run = self.latest()
        (run / 'answers.md').write_text('1. owner: accepted threshold.\n')
        self.mode('complete')
        self.run_pipeline('--resume', run)
        self.assertEqual(self.calls(), ['review', 'execute', 'execute'])
        self.assertTrue((run / 'execute-2.last.md').exists())
        first, second = self.exec_args()
        self.assertNotIn('--conversation', first)
        self.assertIn('--conversation fixture-conv', second)
        # agy starts a new conversation for an unknown id, so the full prompt goes along.
        resumed = (self.root / 'exec-prompts.txt').read_text().split('----')[1]
        self.assertIn(str(self.doc.with_name('REVIEWED - ' + self.doc.name)), resumed)
        self.assertIn('owner: accepted threshold.', resumed)

    def test_review_only_stage_skips_implementation(self):
        self.run_pipeline('--stage', 'review', self.doc)
        self.assertEqual(self.calls(), ['review'])
        self.assertTrue(self.doc.with_name('REVIEWED - ' + self.doc.name).exists())

    def test_partial_is_not_complete(self):
        self.mode('partial')
        self.run_pipeline(self.doc, expected=12)
        self.assertTrue(self.doc.with_name('REVIEWED - ' + self.doc.name).exists())

    def test_failed_review_does_not_start_implementation(self):
        self.mode('failed-review')
        self.run_pipeline(self.doc, expected=1)
        self.assertEqual(self.calls(), ['review'])

    def test_completed_document_does_not_restart(self):
        done = self.doc.parent / 'DONE' / ('DONE - ' + self.doc.name)
        done.parent.mkdir()
        self.doc.rename(done)
        self.run_pipeline(done)
        self.assertEqual(self.calls(), [])

    def test_conflicts_and_nested_calls_preserve_document(self):
        original = hashlib.sha256(self.doc.read_bytes()).digest()
        copy = self.doc.with_name('REVIEWED - ' + self.doc.name)
        copy.write_bytes(self.doc.read_bytes())
        self.run_pipeline(self.doc, expected=1)
        self.assertEqual(hashlib.sha256(self.doc.read_bytes()).digest(), original)
        self.env['RESEARCH_EXECUTE_STAGE'] = 'review'
        self.run_pipeline(self.doc, expected=1)
        self.assertEqual(self.calls(), [])


if __name__ == '__main__':
    unittest.main()
