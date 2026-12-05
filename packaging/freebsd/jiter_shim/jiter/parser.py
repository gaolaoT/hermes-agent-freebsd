"""Pure-Python implementation of the jiter API subset used by the
openai / anthropic SDKs.

Semantics replicated
--------------------
``from_json(data, partial_mode=...)``

``partial_mode="trailing-strings"``:
    If the JSON document is truncated (common while streaming tool-call
    arguments), attempt to repair it and return whatever prefix parsed
    successfully, including a trailing incomplete string value.

``partial_mode="on"``:
    Same repair, but a dangling truncated item that cannot be completed
    into a value is dropped instead of being returned as a string.

``partial_mode="off"`` / not provided:
    Strict standard JSON parsing (``json.loads``).
"""

from __future__ import annotations

import json
from typing import Any, Optional, Union

_STR_SEP = ('"', "'")


def _repair_truncated_json(text: str) -> Optional[str]:
    """Best-effort repair of a truncated JSON document.

    Strategy: walk the string tracking structural state (in-string,
    escape, depth). At the end, close any open string, drop a trailing
    incomplete token (key without value / value after comma), and close
    open brackets so the result parses as the longest valid prefix.
    """
    if not text:
        return None

    in_string = False
    escape = False
    stack = []  # tracks '[', '{'
    i = 0
    n = len(text)

    while i < n:
        ch = text[i]
        if in_string:
            if escape:
                escape = False
            elif ch == "\\":
                escape = True
            elif ch == '"':
                in_string = False
        else:
            if ch == '"':
                in_string = True
            elif ch in "[{":
                stack.append(ch)
            elif ch in "]}":
                if stack:
                    stack.pop()
        i += 1

    repaired = text

    # Close an unterminated string first.
    if in_string:
        if escape:
            # Drop the dangling escape char (e.g. truncated \uXXXX)
            repaired = repaired[:-1]
        repaired += '"'

    # Now strip any trailing structural junk: a dangling comma, a key
    # with no value ("{"a": 1, "b"' → drop ' "b"'), or a dangling colon.
    while True:
        stripped = repaired.rstrip()
        if not stripped:
            return None
        if stripped[-1] == ",":
            repaired = stripped[:-1]
            continue
        if stripped[-1] == ":":
            # "key": with no value — remove the key too if possible.
            repaired = stripped[:-1].rstrip()
            if repaired.endswith(","):
                repaired = repaired[:-1]
            continue
        break

    # Close open containers.
    repaired = repaired.rstrip()
    for opener in reversed(stack):
        repaired += "]" if opener == "[" else "}"

    return repaired


def _truncate_to_last_complete_element(text: str) -> Optional[str]:
    """Fallback repair: cut back to the last ',' or container start and close."""
    # Find the last position where cutting produces valid JSON
    for cut in range(len(text) - 1, 0, -1):
        if text[cut] == ",":
            candidate = text[:cut]
            repaired = _repair_truncated_json(candidate)
            if repaired is not None:
                try:
                    json.loads(repaired)
                    return repaired
                except (json.JSONDecodeError, ValueError):
                    continue
    return None


def parse_string(data: Union[str, bytes], *, partial_mode: Optional[str] = None) -> Any:
    """Parse JSON, mirroring jiter.parse_string / from_json semantics."""
    if isinstance(data, bytes):
        data = data.decode("utf-8", errors="replace")

    # Strict path first — valid JSON needs no repair.
    try:
        return json.loads(data)
    except (json.JSONDecodeError, ValueError):
        if partial_mode in (None, "off"):
            raise

    if partial_mode == "on":
        # "on" drops a trailing incomplete value instead of returning it
        # as a string: cut back to the last structural boundary first.
        dropped = _truncate_to_last_complete_element(data)
        if dropped is not None:
            try:
                return json.loads(dropped)
            except (json.JSONDecodeError, ValueError):
                pass
        if not data.strip():
            return {}
        try:
            return json.loads(_repair_truncated_json(data) or "null")
        except (json.JSONDecodeError, ValueError):
            return {}

    repaired = _repair_truncated_json(data)
    if repaired is not None:
        try:
            return json.loads(repaired)
        except (json.JSONDecodeError, ValueError):
            pass

    repaired = _truncate_to_last_complete_element(data)
    if repaired is not None:
        try:
            return json.loads(repaired)
        except (json.JSONDecodeError, ValueError):
            pass

    raise json.JSONDecodeError("unparseable truncated JSON", data, 0)


def from_json(data: Union[str, bytes], *, partial_mode: Optional[str] = None) -> Any:
    """Alias for parse_string — the API the SDKs call."""
    return parse_string(data, partial_mode=partial_mode)


def to_json(
    value: Any,
    *,
    indent: Optional[Union[int, str]] = None,
    ensure_ascii: bool = False,
) -> bytes:
    """Serialize to JSON bytes, mirroring ``jiter.to_json``.

    The Rust original returns UTF-8 bytes and does not escape non-ASCII
    by default; match that so callers that round-trip through ``to_json``
    see the same bytes they would get from the real extension. Values
    that are not natively JSON-serializable fall back to ``str(value)``
    (the shim has no Rust fast path for datetimes/bytes, so this keeps
    serialization total instead of raising mid-stream).
    """
    return json.dumps(
        value, indent=indent, ensure_ascii=ensure_ascii, default=str
    ).encode("utf-8")
