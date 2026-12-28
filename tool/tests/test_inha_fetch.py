import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest import mock

spec = importlib.util.spec_from_file_location('fetch_inha_public', Path(__file__).parents[1] / 'timetable/fetch_inha_public.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

PAGE = '''
<span id="lblYearTerm">2026 학년도 2학기</span>
<select name="ddlDept"><option value="1" selected>기계공학과</option><option value="2">수학과</option></select>
<select name="ddlKita"><option value="7" selected>교양필수</option></select>
<select name="ddlTime1"><option value="1" selected>1교시</option></select>
<table id="dgList"><tr>{}</tr></table>
'''.format('<td>x</td>' * 14)


class InhaFetchTest(unittest.TestCase):
    def test_manifest_names_every_published_filter(self):
        class Opener:
            def open(self, request, timeout):
                response = io.BytesIO(PAGE.encode())
                response.status = 200
                return response

        with tempfile.TemporaryDirectory() as folder, \
                mock.patch.object(module, 'build_opener', lambda *_: Opener()), \
                mock.patch.object(module.time, 'sleep'), mock.patch('builtins.print'):
            module.fetch(Path(folder), 2026, '2')
            manifest = json.loads((Path(folder) / 'manifest.json').read_text(encoding='utf-8'))
            rows = json.loads((Path(folder) / 'department-2.json').read_text(encoding='utf-8'))
        self.assertEqual(manifest['queries'], [
            {'kind': 'department', 'code': '1', 'label': '기계공학과'},
            {'kind': 'department', 'code': '2', 'label': '수학과'},
            {'kind': 'other', 'code': '7', 'label': '교양필수'},
        ])
        self.assertTrue(manifest['complete'])
        self.assertEqual(rows['label'], '수학과')
        self.assertEqual(len(rows['rows']), 1)


if __name__ == '__main__':
    unittest.main()
