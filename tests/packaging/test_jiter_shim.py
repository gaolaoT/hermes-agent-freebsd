"""Tests for the pure-Python jiter shim (packaging/freebsd/jiter_shim).

The shim is not installed as a package in the test environment, so it is
imported from its source directory (prepended to ``sys.path``, exactly
how ``pip install ./packaging/freebsd/jiter_shim`` would expose it).
"""

import json
import sys
from pathlib import Path

import pytest

SHIM_DIR = Path(__file__).resolve().parents[2] / "packaging" / "freebsd" / "jiter_shim"


@pytest.fixture(scope="module")
def jiter():
    sys.path.insert(0, str(SHIM_DIR))
    try:
        import jiter

        yield jiter
    finally:
        sys.path.remove(str(SHIM_DIR))
        for name in ("jiter", "jiter.parser"):
            sys.modules.pop(name, None)


def test_version_bumped(jiter):
    assert jiter.__version__.startswith("0.2.0")


def test_to_json_returns_bytes(jiter):
    out = jiter.to_json({"a": 1, "b": [True, None]})
    assert isinstance(out, bytes)
    assert json.loads(out) == {"a": 1, "b": [True, None]}


def test_to_json_round_trips_through_from_json(jiter):
    value = {"tool": "search", "args": {"q": "hello", "n": 3}}
    assert jiter.from_json(jiter.to_json(value)) == value


def test_to_json_keeps_non_ascii_unescaped(jiter):
    # The Rust original returns UTF-8 bytes without \\uXXXX escaping.
    out = jiter.to_json({"msg": "你好"})
    assert "你好".encode("utf-8") in out
    assert b"\\u4f60" not in out


def test_to_json_indent(jiter):
    out = jiter.to_json({"a": 1}, indent=2)
    assert out == b'{\n  "a": 1\n}'


def test_to_json_falls_back_to_str_for_unserializable(jiter):
    import datetime

    out = jiter.to_json({"at": datetime.datetime(2026, 12, 5, 9, 0, 0)})
    assert json.loads(out)["at"].startswith("2026-12-05")


def test_from_json_strict_still_works(jiter):
    assert jiter.from_json(b'{"a": 1}') == {"a": 1}
    assert jiter.from_json('{"a": 1}', partial_mode="off") == {"a": 1}


def test_from_json_partial_trailing_string(jiter):
    # Truncated streaming payload: repair closes the dangling string.
    assert jiter.from_json(
        '{"a": "hello', partial_mode="trailing-strings"
    ) == {"a": "hello"}


def test_from_json_partial_mode_on_drops_truncated_value(jiter):
    assert jiter.from_json('{"a": 1, "b": ', partial_mode="on") == {"a": 1}
