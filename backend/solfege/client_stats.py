"""The per-attempt behaviour summary the app sends with its submission (docs/TELEMETRY-DESIGN.md 4.2).

Counts only: no handwriting, coordinates or free text. Every key is required and bounded,
and unknown keys are rejected so the schema can only grow through a new version.
"""

LIMITS = {
    "pause_count": 1000,
    "skip_wait_count": 1000,
    "tutorial_open_count": 1000,
    "background_count": 1000,
    "writing_active_ms": 6 * 60 * 60 * 1000,
    "stroke_count": 100_000,
    "stroke_removed_count": 100_000,
}
VERSION = 1


def normalize_client_stats(value):
    if not isinstance(value, dict) or set(value) != set(LIMITS) | {"version"}:
        raise ValueError("client_stats keys")
    if type(value["version"]) is not int or value["version"] != VERSION:
        raise ValueError("client_stats version")
    for key, cap in LIMITS.items():
        if type(value[key]) is not int or not 0 <= value[key] <= cap:
            raise ValueError(f"client_stats {key}")
    return {"version": VERSION, **{key: value[key] for key in LIMITS}}
