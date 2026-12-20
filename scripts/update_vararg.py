#!/usr/bin/env python3
"""Regenerate the fixed-arity Lua helpers from any working directory."""
from pathlib import Path
import subprocess

from jinja2 import Environment, FileSystemLoader, StrictUndefined

SCRIPTS = Path(__file__).resolve().parent
ROOT = SCRIPTS.parent
OUTPUT = ROOT / "lua/plenary/vararg/rotate.lua"


def main():
    env = Environment(loader=FileSystemLoader(SCRIPTS / "vararg"), undefined=StrictUndefined)
    lua = env.get_template(OUTPUT.name).render(amount=16)
    # Format in memory so a failed render or formatter leaves the source intact.
    result = subprocess.run(["stylua", "-"], cwd=ROOT, input=lua.encode(),
                            stdout=subprocess.PIPE, check=True)
    OUTPUT.write_bytes(result.stdout)


if __name__ == "__main__":
    main()
