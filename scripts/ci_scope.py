"""Select PR checks from the complete PR diff; main/manual runs stay full."""
import json
import os
from pathlib import Path
import re
import subprocess


FULL = {"backend": True, "frontend": True}
DOC_FILES = {"README.md", "AGENTS.md", "backend/README.md", "frontend/README.md"}


def classify(paths):
    selected = {"backend": False, "frontend": False}
    for path in paths:
        if path.startswith("docs/") or path in DOC_FILES:
            continue
        if path.startswith("backend/content/"):
            return dict(FULL)  # Server assets also drive online/offline app tests.
        if path.startswith(("backend/", "deploy/")) or path in {"compose.yaml", "compose.prod.yaml"}:
            selected["backend"] = True
        elif path.startswith("frontend/"):
            selected["frontend"] = True
        else:
            # Shared scripts, workflows, classical assets and unknown new roots.
            return dict(FULL)
    return selected


def changed_paths(repo, base, head):
    if not all(isinstance(sha, str) and re.fullmatch(r"(?:[0-9a-fA-F]{40}|[0-9a-fA-F]{64})", sha) for sha in (base, head)):
        raise ValueError("invalid commit SHA")
    raw = subprocess.check_output(
        ["git", "diff", "--name-only", "--no-renames", "-z", f"{base}...{head}", "--"],
        cwd=repo, stderr=subprocess.PIPE,
    )
    # No rename collapsing: both the old and new paths affect their check scopes.
    return [name.decode("utf-8") for name in raw.split(b"\0") if name]


def select(event_name, event, repo):
    if event_name != "pull_request":
        return dict(FULL), "main/manual or another non-PR run"
    try:
        pr = event["pull_request"]
        paths = changed_paths(repo, pr["base"]["sha"], pr["head"]["sha"])
        return classify(paths), f"complete PR diff: {len(paths)} paths"
    except (KeyError, TypeError, ValueError, UnicodeError, OSError, subprocess.SubprocessError):
        return dict(FULL), "diff unavailable; conservatively run all checks"


def main():
    try:
        event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text(encoding="utf-8"))
        selected, reason = select(os.environ.get("GITHUB_EVENT_NAME"), event, Path.cwd())
    except (KeyError, OSError, ValueError):
        selected, reason = dict(FULL), "event unavailable; conservatively run all checks"
    lines = "".join(f"{key}={str(value).lower()}\n" for key, value in selected.items())
    output = os.environ.get("GITHUB_OUTPUT")
    if output:
        with open(output, "a", encoding="utf-8") as stream:
            stream.write(lines)
    print(reason)
    print(lines, end="")


if __name__ == "__main__":
    main()
