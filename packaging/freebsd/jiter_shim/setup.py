from setuptools import setup

setup(
    name="jiter",
    version="0.2.0",
    description=(
        "Pure-Python shim of the jiter Rust extension (from_json with "
        "partial_mode, to_json) for FreeBSD hosts without a Rust toolchain"
    ),
    packages=["jiter"],
    python_requires=">=3.8",
)
