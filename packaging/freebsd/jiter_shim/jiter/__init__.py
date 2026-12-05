"""Pure-Python drop-in replacement for the `jiter` Rust extension.

Why this exists
---------------
The `openai` and `anthropic` Python SDKs depend on `jiter`, a Rust
extension with no FreeBSD wheels. On hosts without a Rust toolchain
(e.g. serv00.net FreeBSD shared hosting), the extension cannot be
compiled, which blocks installation of the SDKs entirely.

The SDKs only use a tiny slice of jiter's API surface:

* ``jiter.from_json(data, partial_mode=...)`` — fast JSON parsing with
  "partial mode" semantics that tolerate truncated JSON tails
  (used to incrementally parse streaming tool-call arguments).
* Occasionally ``jiter.from_json`` without partial_mode.
* ``jiter.to_json(value)`` — serialize to UTF-8 JSON bytes.

This shim reimplements that surface on top of the stdlib ``json``
module, with a repair step that closes dangling open brackets and
quotes so truncated streaming payloads still parse.

It is slower than the Rust original but functionally equivalent for
the SDKs' streaming code paths.

Usage (install into the venv, then install SDKs with --no-deps):

    pip install ./packaging/freebsd/jiter_shim
    pip install --no-deps openai anthropic
"""

from .parser import from_json, parse_string, to_json

__version__ = "0.2.0+freebsd-shim"

__all__ = ["from_json", "parse_string", "to_json"]
