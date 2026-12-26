"""Rules every timetable data tool keeps (#1401)."""
import ast
import importlib.util
import json
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOOLS = sorted((ROOT / 'tool' / 'timetable').glob('*.py'))
# Work that must only happen when a tool is run, never when it is imported.
RUN_ONLY = ('sys.argv', 'parse_args', 'write_text', 'write_asset', 'mkdir',
            'makedirs', 'urlopen', 'subprocess.run')


def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / 'tool' / 'timetable' / f'{name}.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def import_time_statements(source):
    for node in ast.parse(source).body:
        if isinstance(node, (ast.FunctionDef, ast.ClassDef, ast.Import, ast.ImportFrom)):
            continue
        if isinstance(node, ast.Expr) and isinstance(node.value, ast.Constant):
            continue
        if isinstance(node, ast.If) and '__name__' in ast.unparse(node.test):
            continue
        yield node


class TimetableToolsTest(unittest.TestCase):
    def test_importing_a_tool_does_not_run_it(self):
        problems = []
        for path in TOOLS:
            for node in import_time_statements(path.read_text(encoding='utf-8')):
                text = ast.unparse(node)
                if isinstance(node, (ast.For, ast.While, ast.With)) or any(word in text for word in RUN_ONLY):
                    problems.append(f'{path.name}:{node.lineno} {text[:60]}')
        self.assertEqual(problems, [])

    def test_bundled_assets_are_compact(self):
        result = subprocess.run(
            [sys.executable, str(ROOT / 'tool/timetable/minify_assets.py'), '--check'],
            cwd=ROOT, capture_output=True, text=True, encoding='utf-8')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_shared_save_writes_the_bundled_form(self):
        path = ROOT / 'assets/timetable/konkuk-glocal-2026-2.json'
        raw = path.read_text(encoding='utf-8')
        self.assertEqual(load('asset_json').asset_text(json.loads(raw)), raw)

    def test_konkuk_glocal_tool_keeps_finished_data(self):
        tool = load('apply_konkuk_glocal_intensive')
        saved = {}
        tool.GLOCAL, tool.SEOUL = (ROOT / tool.GLOCAL, ROOT / tool.SEOUL)
        tool.write_asset = lambda path, data: saved.update({path: data})
        tool.main()
        self.assertEqual(set(saved), {tool.GLOCAL, tool.SEOUL})
        for path, data in saved.items():
            self.assertEqual(data, json.loads(path.read_text(encoding='utf-8')), path.name)


if __name__ == '__main__':
    unittest.main()
