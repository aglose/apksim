#!/usr/bin/env python3
"""Check the copyable app workflows, docs/recipes/*.md, and skill with the docs build's Python dependencies."""
import json
from pathlib import Path
import re
import subprocess
import sys
import textwrap

import yaml


def check_shell(source, script):
    result = subprocess.run(["bash", "-n"], input=script, text=True)
    if result.returncode:
        sys.exit(f"Invalid Bash in {source}")


def slugify_heading(text):
    text = re.sub(r"`|\*\*|__|\[([^\]]*)\]\([^)]*\)", lambda m: m.group(1) or "", text)
    text = re.sub(r"[^\w\- ]", "", text.strip().lower())
    return text.replace(" ", "-")


def markdown_anchors(path):
    anchors = set()
    seen = {}
    in_fence = None
    for line in path.read_text().splitlines():
        m = re.match(r"^[ \t]*(```+|~~~+)", line)
        if in_fence is None and m:
            in_fence = m.group(1)[0] * 3
            continue
        if in_fence is not None:
            if m and m.group(1).startswith(in_fence) and line.strip().strip("`~") == "":
                in_fence = None
            continue
        hm = re.match(r"^#{1,6}\s+(.*?)\s*#*\s*$", line)
        if hm:
            s = slugify_heading(hm.group(1))
            n = seen.get(s, 0)
            seen[s] = n + 1
            anchors.add(s if n == 0 else f"{s}-{n}")
    return anchors


def extract_fences(text):
    """Yield (lang, dedented_body) for both top-level and indented fenced code blocks."""
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        m = re.match(r"^([ \t]*)(```+|~~~+)([a-zA-Z0-9_-]*)\s*$", lines[i])
        if not m:
            i += 1
            continue
        indent, marker, lang = m.group(1), m.group(2)[0] * 3, m.group(3)
        body = []
        i += 1
        while i < len(lines):
            end = re.match(r"^[ \t]*(```+|~~~+)\s*$", lines[i])
            if end and end.group(1).startswith(marker):
                i += 1
                break
            body.append(lines[i])
            i += 1
        yield lang.lower(), textwrap.dedent("\n".join(body))


def strip_fences(text):
    lines = text.splitlines()
    out = []
    in_fence = None
    for line in lines:
        m = re.match(r"^[ \t]*(```+|~~~+)", line)
        if in_fence is None and m:
            in_fence = m.group(1)[0] * 3
            continue
        if in_fence is not None:
            if m and m.group(1).startswith(in_fence) and line.strip().strip("`~") == "":
                in_fence = None
            continue
        out.append(line)
    return "\n".join(out)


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

    mac_packaged = set(re.findall(r'scripts/([A-Za-z0-9._-]+)', (root / "scripts/package-release.sh").read_text()))
    docker_packaged = {
        line.strip()
        for line in (root / "docker/scripts.list").read_text().splitlines()
        if line.strip() and not line.strip().startswith("#")
    }

    link_re = re.compile(r"\]\(([^)\s]+)\)")
    circleci_expr = re.compile(r"<<\s*[^>]+\s*>>")
    anchor_cache = {}

    for path in sorted(recipes_dir.glob("*.md")):
        text = path.read_text()
        # Verify every macOS `$scripts/<file>` reference is shipped in package-release.sh
        for script_name in re.findall(r'\$scripts/([A-Za-z0-9._-]+)', text):
            assert script_name in mac_packaged, (
                f"{path}: references $scripts/{script_name}, which is not copied by scripts/package-release.sh"
            )
        # Verify every Docker `--entrypoint <script.py>` is shipped in docker/scripts.list
        for script_name in re.findall(r'--entrypoint\s+([A-Za-z0-9._-]+\.py)\b', text):
            assert script_name in docker_packaged, (
                f"{path}: references --entrypoint {script_name}, which is not listed in docker/scripts.list"
            )

        # Check relative links and heading anchors outside fenced blocks
        stripped = strip_fences(text)
        for url in link_re.findall(stripped):
            if re.match(r"^[a-z][a-z0-9+.-]*:", url):
                continue
            target_part, _, anchor = url.partition("#")
            resolved = path if not target_part else (path.parent / target_part).resolve()
            assert resolved.exists(), f"{path}: broken relative link {url}"
            if anchor and resolved.suffix == ".md":
                if resolved not in anchor_cache:
                    anchor_cache[resolved] = markdown_anchors(resolved)
                assert anchor in anchor_cache[resolved], (
                    f"{path}: broken anchor #{anchor} in {resolved.relative_to(root)}"
                )

        for lang, body in extract_fences(text):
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


def has_flag(text, flag):
    return re.search(rf"(?<![A-Za-z0-9_-]){re.escape(flag)}(?![A-Za-z0-9_-])", text) is not None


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
examples = [body for lang, body in extract_fences(instructions) if lang == "bash"]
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
        "--record-deps", "--affected-by", "--changed", "--repo", "--record", "--record-dir",
    ],
    "throughput.py": ["--arms", "--arm", "--rounds", "--logs", "--json", "--markdown", "--compare-xml", "--table", "--machine"],
    "snapshot.py": ["--apk", "--update", "--out", "--screens", "--goldens", "-j"],
    "journey.py": ["--start", "--apk", "--xml", "--timeout"],
    "compat.py": ["--json"],
    "maestro.py": ["--client"],
}.items():
    usage = subprocess.check_output([sys.executable, root / "scripts" / tool, "--help"], text=True)
    for flag in flags:
        assert has_flag(usage, flag), f"CI recipes need {tool} {flag}"

launcher_help = subprocess.check_output([str(root / "apksim"), "--help"], text=True)
for token in ("compat", "gles", "maestro", "--prepare", "--headless", "--fresh", "--no-network", "--timeout", "--anr-timeout", "--train", "--uia"):
    assert has_flag(launcher_help, token), f"CI recipes need apksim {token}"
launcher_src = (root / "apksim").read_text()
for flag in ("--max-fps)", "--anim-scale)", "--audio)", "--video)"):
    assert flag in launcher_src, f"CI recipes need apksim {flag[:-1]}"
