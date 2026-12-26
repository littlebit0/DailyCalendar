"""The one way timetable tools write bundled JSON.

Bundled files are compact and have no trailing newline (`minify_assets.py
--check` enforces the same form), so a tool run only shows real data changes.
"""
import json
from pathlib import Path


def asset_text(data):
    return json.dumps(data, ensure_ascii=False, separators=(',', ':'))


def write_asset(path, data):
    Path(path).write_text(asset_text(data), encoding='utf-8')
