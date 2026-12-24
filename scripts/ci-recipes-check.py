#!/usr/bin/env python3
"""Check the copyable app workflows, docs/recipes/*.md, and skill with the docs build's Python dependencies."""
import json
from pathlib import Path
import re
import subprocess
import sys

import yaml


def check_shell(source, script):
    result = subprocess.run(["bash", "-n"], input=script, text=True)
    if result.returncode:
        sys.exit(f"Invalid Bash in {source}")


def check_yaml_shell_steps(source, doc):
    if not isinstance(doc, dict):
        return
    # GitHub Actions / CircleCI jobs
    jobs = doc.get("jobs")
    if isinstance(jobs, dict):
        for job, spec in jobs.items():
            if not isinstance(spec, dict):
                continue
            for step in spec.get("steps") or []:
                if not isinstance(step, dict):
                    continue
                run_val = step.get("run")
                if isinstance(run_val, str):
                    check_shell(f"{source} ({job}, {step.get('name', 'run')})", run_val)
                elif isinstance(run_val, dict) and isinstance(run_val.get("command"), str):
                    check_shell(f"{source} ({job}, {run_val.get('name', 'run')})", run_val["command"])
                elif isinstance(step.get("command"), str):
                    check_shell(f"{source} ({job}, {step.get('name', 'command')})", step["command"])
    # Top-level steps (Azure Pipelines / Buildkite)
    for step in doc.get("steps") or []:
        if not isinstance(step, dict):
            continue
        for key in ("script", "command"):
            if isinstance(step.get(key), str):
                check_shell(f"{source} ({step.get('displayName') or step.get('label') or key})", step[key])
    # GitLab CI job dicts and standalone CircleCI job fragments
    for job, spec in doc.items():
        if not isinstance(spec, dict):
            continue
        if isinstance(spec.get("script"), list):
            lines = "\n".join(str(x) for x in spec["script"])
            check_shell(f"{source} ({job})", lines)
        if isinstance(spec.get("steps"), list):
            for step in spec["steps"]:
                if not isinstance(step, dict):
                    continue
                run_step = step.get("run")
                if isinstance(run_step, dict) and isinstance(run_step.get("command"), str):
                    check_shell(f"{source} ({job}, {run_step.get('name', 'run')})", run_step["command"])
                elif isinstance(run_step, str):
                    check_shell(f"{source} ({job}, run)", run_step)
    # Codemagic / Bitrise workflows
    workflows = doc.get("workflows")
    if isinstance(workflows, dict):
        for wf, spec in workflows.items():
            if not isinstance(spec, dict):
                continue
            for item in spec.get("scripts") or []:
                if isinstance(item, dict) and isinstance(item.get("script"), str):
                    check_shell(f"{source} ({wf}, {item.get('name', 'script')})", item["script"])
            for step in spec.get("steps") or []:
                if not isinstance(step, dict):
                    continue
                for step_name, body in step.items():
                    if isinstance(body, dict):
                        for inp in body.get("inputs") or []:
                            if isinstance(inp, dict) and isinstance(inp.get("content"), str):
                                check_shell(f"{source} ({wf}, {step_name})", inp["content"])


def check_markdown_recipes(root):
    recipes_dir = root / "docs/recipes"
    expected = {
        "README.md",
        "compose.md",
        "flutter.md",
        "react-native.md",
        "github-actions.md",
        "gitlab-ci.md",
        "circleci.md",
        "other-ci.md",
    }
    found = {p.name for p in recipes_dir.glob("*.md")}
    missing = sorted(expected - found)
    assert not missing, f"Missing recipes under {recipes_dir}: {missing}"

    fenced = re.compile(r"^```([a-zA-Z0-9_-]*)\n(.*?)^```$", re.S | re.M)
    link_re = re.compile(r"\]\(([^)\s]+)\)")
    circleci_expr = re.compile(r"<<\s*[^>]+\s*>>")

    for path in sorted(recipes_dir.glob("*.md")):
        text = path.read_text()
        # Check relative links outside code blocks
        stripped = fenced.sub("", text)
        for url in link_re.findall(stripped):
            if re.match(r"^[a-z][a-z0-9+.-]*:", url) or url.startswith("#"):
                continue
            target_part = url.split("#", 1)[0]
            if not target_part:
                continue
            resolved = (path.parent / target_part).resolve()
            assert resolved.exists(), f"{path}: broken relative link {url}"

        for lang, body in fenced.findall(text):
            lang = lang.lower()
            if lang in ("bash", "sh"):
                check_shell(path, body)
            elif lang == "json":
                json.loads(body)
            elif lang in ("yaml", "yml"):
                cleaned = circleci_expr.sub("0.105.0", body)
                docs = list(yaml.safe_load_all(cleaned))
                assert docs, f"Empty YAML block in {path}"
                for doc in docs:
                    check_yaml_shell_steps(path, doc)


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

check_markdown_recipes(root)

for tool, flags in {
    "instrument.py": [
        "--shards", "--shard", "--workers", "--suites", "--xml", "--bundles",
        "--isolate", "--group-size", "--isolate-classes", "--retry-isolated",
        "--recycle-tests", "--timings", "--test-timeout", "--grant-permissions",
        "--shard-label", "--coverage", "--mapping", "--source-prefix",
        "--record-deps", "--affected-by", "--record", "--record-dir",
    ],
    "throughput.py": ["--arms", "--rounds", "--logs", "--json", "--markdown", "--compare-xml", "--machine"],
    "snapshot.py": ["--apk", "--update", "--out", "--screens", "--goldens"],
    "journey.py": ["--start", "--apk", "--xml", "--timeout", "--start-timeout"],
    "compat.py": ["--json"],
    "maestro.py": ["--client"],
}.items():
    usage = subprocess.check_output([sys.executable, root / "scripts" / tool, "--help"], text=True)
    for flag in flags:
        assert flag in usage, f"CI recipes need {tool} {flag}"

launcher_help = subprocess.check_output([str(root / "apksim"), "--help"], text=True)
for token in ("compat", "gles", "maestro", "--prepare", "--headless", "--fresh", "--no-network", "--timeout", "--anr-timeout", "--train"):
    assert token in launcher_help, f"CI recipes need apksim {token}"
launcher_src = (root / "apksim").read_text()
for flag in ("--max-fps)", "--anim-scale)", "--audio)", "--video)"):
    assert flag in launcher_src, f"CI recipes need apksim {flag[:-1]}"
