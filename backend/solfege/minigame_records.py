"""Memory run and Echo Dragon plays uploaded by the app (docs/TELEMETRY-DESIGN.md 4.3).

Like rhythm plays, every record is bounded and regraded here: the stored result never
trusts the app's own score. Memory run is checked against the published catalog it names;
Echo Dragon stages are generated on the device from a fixed seed, so only their shape and
consistency can be checked.
"""
import json
import math
import re
import uuid
from datetime import datetime
from functools import lru_cache
from pathlib import Path

ECHO_VERSION = "echo-interval-stages-1"
ECHO_QUESTIONS = 10
ECHO_LIVES = 3
SOURCES = ("stairs", "daily", "menu")
COMMON = {"client_play_id", "game", "source", "started_at", "active_ms"}
MEMORY = COMMON | {"catalog_sha256", "excerpt_id", "level", "mode", "first", "bars", "quarter_bpm", "expected",
                   "given_indices", "actual", "outcome", "listen_starts", "listen_completed", "interruptions",
                   "replay_with_count_in", "replay_direct", "prior_exposures", "prior_pattern_exposures",
                   "input_policy", "retry_of"}
ECHO = COMMON | {"stage", "version", "distances", "errors", "solved", "outcome"}


def _int(value, low, high, name):
    if type(value) is not int or not low <= value <= high:
        raise ValueError(f"invalid_{name}")
    return value


def _label(value, name):
    if not isinstance(value, str) or not value or len(value) > 40:
        raise ValueError(f"invalid_{name}")
    return value


def _uuid(value, name):
    if not isinstance(value, str):
        raise ValueError(f"invalid_{name}")
    return str(uuid.UUID(value))


def _common(payload):
    _uuid(payload["client_play_id"], "client_play_id")
    if payload["source"] not in SOURCES:
        raise ValueError("invalid_source")
    if not isinstance(payload["started_at"], str) or len(payload["started_at"]) > 40:
        raise ValueError("invalid_date")
    if datetime.fromisoformat(payload["started_at"].replace("Z", "+00:00")).tzinfo is None:
        raise ValueError("date_requires_timezone")
    _int(payload["active_ms"], 0, 86_400_000, "active_ms")


@lru_cache(maxsize=4)
def _memory_catalog(path):
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    return {e["id"]: (e["first"], e["bars"]) for e in data["excerpts"]}


def memory_catalogs(content_root, manifest):
    """sha256 -> catalog path for every published memory-run catalog."""
    found = {}
    for name, entry in manifest["assets"].items():
        if re.fullmatch(r"memory-run-v\d+\.json", name):
            found[entry["sha256"]] = str(Path(content_root) / manifest["files"][entry["sha256"]]["path"])
    return found


def validate_memory(payload, catalogs):
    if set(payload) != MEMORY:
        raise ValueError("invalid_record_fields")
    _common(payload)
    path = catalogs.get(payload["catalog_sha256"])
    if path is None:
        raise ValueError("catalog_version_mismatch")
    excerpt = _memory_catalog(path).get(payload["excerpt_id"])
    if excerpt is None:
        raise ValueError("unknown_excerpt")
    if (_int(payload["first"], 1, 1000, "first"), _int(payload["bars"], 1, 64, "bars")) != tuple(excerpt):
        raise ValueError("excerpt_mismatch")
    _label(payload["level"], "level"); _label(payload["mode"], "mode"); _label(payload["input_policy"], "input_policy")
    bpm = payload["quarter_bpm"]
    if type(bpm) not in (int, float) or not math.isfinite(bpm) or not 20 <= bpm <= 400:
        raise ValueError("invalid_quarter_bpm")
    expected, actual, given = payload["expected"], payload["actual"], payload["given_indices"]
    if not isinstance(expected, list) or not 1 <= len(expected) <= 400 or any(type(m) is not int or not 0 <= m <= 127 for m in expected):
        raise ValueError("invalid_expected")
    if not isinstance(actual, list) or len(actual) != len(expected) or any(m is not None and (type(m) is not int or not 0 <= m <= 127) for m in actual):
        raise ValueError("invalid_actual")
    if not isinstance(given, list) or len(set(given)) != len(given) or any(type(i) is not int or not 0 <= i < len(expected) for i in given):
        raise ValueError("invalid_given_indices")
    if payload["outcome"] not in ("submitted", "abandoned", "technical_error"):
        raise ValueError("invalid_outcome")
    for key in ("listen_starts", "listen_completed", "interruptions", "replay_with_count_in", "replay_direct"):
        _int(payload[key], 0, 10_000, key)
    for key in ("prior_exposures", "prior_pattern_exposures"):
        _int(payload[key], 0, 1_000_000, key)
    if payload["retry_of"] is not None:
        _uuid(payload["retry_of"], "retry_of")
    graded = [i for i in range(len(expected)) if i not in set(given)]
    correct = sum(actual[i] == expected[i] for i in graded)
    # Same rounding as the app (half away from zero), not Python's banker's rounding.
    accuracy = math.floor(correct * 100 / len(graded) + 0.5) if graded else 0
    return payload["catalog_sha256"], dict(
        source="deterministic", outcome=payload["outcome"], graded_notes=len(graded), correct_notes=correct,
        accuracy=accuracy if payload["outcome"] == "submitted" else None,
        clear=payload["outcome"] == "submitted" and accuracy == 100)


def validate_echo(payload):
    if set(payload) != ECHO:
        raise ValueError("invalid_record_fields")
    _common(payload)
    if payload["version"] != ECHO_VERSION:
        raise ValueError("catalog_version_mismatch")
    _int(payload["stage"], 1, 10, "stage")
    distances, errors, solved = payload["distances"], payload["errors"], payload["solved"]
    if (not isinstance(distances, list) or len(distances) != ECHO_QUESTIONS
            or any(type(d) is not int or d == 0 or abs(d) > 24 for d in distances)):
        raise ValueError("invalid_distances")
    if not isinstance(errors, list) or len(errors) != ECHO_QUESTIONS or any(type(e) is not int or not 0 <= e <= ECHO_LIVES for e in errors):
        raise ValueError("invalid_errors")
    if not isinstance(solved, list) or len(solved) != ECHO_QUESTIONS or any(type(v) is not bool for v in solved):
        raise ValueError("invalid_solved")
    # A run moves to the next question only after solving the current one.
    reached = solved.index(False) if False in solved else ECHO_QUESTIONS
    if any(solved[reached:]) or any(errors[reached + 1:]):
        raise ValueError("invalid_progress")
    mistakes = sum(errors)
    if mistakes > ECHO_LIVES:
        raise ValueError("invalid_errors")
    expected = "failed" if mistakes == ECHO_LIVES else "complete" if reached == ECHO_QUESTIONS else "quit"
    if payload["outcome"] != expected:
        raise ValueError("outcome_mismatch")
    return "", dict(source="deterministic", outcome=expected, solved=reached, mistakes=mistakes,
                    clear=expected == "complete",
                    first_try=sum(1 for i in range(reached) if errors[i] == 0))
