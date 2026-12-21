#!/usr/bin/env python3
"""Check the copyable app workflows and skill with the docs build's Python dependencies."""
from pathlib import Path
import re
import subprocess
import sys

import yaml


def check_shell(source, script):
    result = subprocess.run(["bash", "-n"], input=script, text=True)
    if result.returncode:
        sys.exit(f"Invalid Bash in {source}")


root = Path(__file__).resolve().parents[1]
for recipe in ("device-tests", "parallel-tests"):
    path = root / "docs/examples" / (recipe + ".yml")
    workflow = yaml.safe_load(path.read_text())
    for job, spec in workflow["jobs"].items():
        for step in spec["steps"]:
            if "run" in step:
                check_shell(f"{path} ({job}, {step.get('name', 'run')})", step["run"])

skill = root / "docs/skills/apksim-ci/SKILL.md"
_, metadata, instructions = skill.read_text().split("---", 2)
info = yaml.safe_load(metadata)
assert info["name"] == skill.parent.name and info["description"]
examples = re.findall(r"^```bash\n(.*?)^```$", instructions, re.S | re.M)
assert examples, f"No Bash examples in {skill}"
for example in examples:
    check_shell(skill, example)

for tool, flags in {
    "instrument.py": ["--shards", "--workers", "--suites", "--xml", "--bundles"],
    "throughput.py": ["--arms", "--rounds", "--logs", "--json", "--markdown", "--compare-xml"],
}.items():
    usage = subprocess.check_output([sys.executable, root / "scripts" / tool, "--help"], text=True)
    for flag in flags:
        assert flag in usage, f"CI recipes need {tool} {flag}"
