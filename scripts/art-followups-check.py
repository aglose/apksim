"""Exercise the art-later tracker against a local stand-in for the GitHub issues endpoint."""
import runpy
from pathlib import Path

from subprocess import CompletedProcess
from unittest.mock import patch

module = runpy.run_path(str(Path(__file__).with_name("art-followups.py")))
track = module["track"]
for status in (404, 410):
    with patch("subprocess.run", return_value=CompletedProcess([], 1, "", f"gh: unavailable (HTTP {status})")):
        assert module["api"]("repos/test/repo/issues/99") is None


def pull(n, ref="", state="open", merged=None):
    return dict(number=n, body=ref, state=state, pull_request={"merged_at": merged})


pages = [[pull(1, "Fixes #42"), pull(2, "ART follow-up: #42\r\n"), pull(3, state="closed")],
         [pull(4, state="closed", merged="today"), pull(5, "ART follow-up: #2"), pull(6, "ART follow-up: #404")]]
posted = []


def api(path, *args):
    if "?" in path:
        assert "labels=art-later&state=all" in path and "--paginate" in args
        return pages
    if path.endswith("/42"):
        return dict(number=42)
    if path.endswith("/404"):
        return None
    if path.endswith("/2"):
        return pull(2)
    assert path == "repos/test/repo/issues" and "labels[]=art-later" in args
    body = next(arg[5:] for arg in args if arg.startswith("body="))
    posted.append(body)
    item = dict(number=100 + len(posted), user={"login": "github-actions[bot]"}, state="closed", body=body)
    pages[-1].append(item)
    return item


track("test/repo", True, api)
assert not posted
track("test/repo", False, api)
assert len(posted) == 4 and all(f"art-later-pr:{n} " in body for n, body in zip([1, 4, 5, 6], posted))
track("test/repo", False, api)
assert len(posted) == 4
print("art-later issue tracking passed")
