"""Validated short coaching from the same image-aware call as recognition."""
import copy
from collections import Counter

PROMPT_VERSION = "exam-coach-teacher-1"
ERROR_TYPES = {"pitch_error", "rhythm_error", "missing_note", "extra_note", "notation_error"}


def object_schema(properties):
    return {"type": "object", "additionalProperties": False, "properties": properties, "required": list(properties)}


COACH_SCHEMA = object_schema({
    "headline": {"type": "string"}, "detail": {"type": "string"},
    "kind": {"type": "string", "enum": ["observation", "comparison", "pattern", "positive", "no_issue", "withheld"]},
    "scope": {"type": "string", "enum": ["current", "history"]}, "history_used": {"type": "boolean"},
    "evidence": {"type": "array", "items": object_schema({"measure": {"type": "integer", "minimum": 1, "maximum": 8}, "reason": {"type": "string"}})},
    "history_evidence_ids": {"type": "array", "items": {"type": "string"}},
    "evidence_warning": {"type": "array", "items": {"type": "string"}},
})


def summarize_history(records):
    """Bounded musical observations from this learner's completed Exams."""
    summary = []
    for record in records[:8]:
        annotations = record.get("annotations") or []
        uncertain = {a.get("measure") for a in annotations if a.get("type") == "recognition_uncertain"}
        usable = [a for a in annotations if a.get("type") in ERROR_TYPES
                  and a.get("measure") is not None and None not in uncertain and a["measure"] not in uncertain]
        counts = Counter(a["type"] for a in usable)
        summary.append({"job_id": str(record["id"]), "score": record["score"],
                        "difficulty": record.get("difficulty"), "difficulty_version": record.get("difficulty_version"),
                        "error_counts": dict(counts),
                        "observations": [{"type":a["type"], "measure":a["measure"],
                                          "message":str(a.get("message") or "")[:240]} for a in usable[:12]],
                        "context": copy.deepcopy(record.get("context") or {})})
    return {"available": bool(summary), "source": "completed_exam_ai_observations", "records": summary,
            "exam_count": len(summary), "note": "AI의 오류 관찰이며 원인이나 능력에 대한 진단이 아님"}


def freeze_for_job(attempt, answer):
    from django.conf import settings
    from django.db.models import F
    from .models import GradingJob
    previous = attempt.jobs.filter(answer=answer).exclude(coaching={}).order_by("created_at").first()
    if previous and previous.coaching.get('pipeline') == 'single-call-v1':
        return {k: copy.deepcopy(v) for k, v in previous.coaching.items() if k in ("pipeline", "prompt_version", "prompt_text", "history")}
    cutoff = attempt.submitted_at or attempt.created_at
    jobs = GradingJob.objects.filter(attempt__user_id=attempt.user_id, attempt__mode="exam", status="completed",
        attempt__current_job_id=F("id"), attempt__submitted_at__lt=cutoff, score__isnull=False).exclude(attempt=attempt).select_related("attempt").order_by("-attempt__submitted_at", "-created_at")[:8]
    records = [{"id": str(j.id), "score": j.score, "annotations": j.annotations,
                "difficulty": (j.attempt.exam_rating_snapshot or {}).get("difficulty_score"),
                "difficulty_version": (j.attempt.exam_rating_snapshot or {}).get("difficulty_version"),
                "context": {k:copy.deepcopy(j.attempt.question_snapshot[k])
                            for k in ("key_signature", "time_signature", "tempo")
                            if k in j.attempt.question_snapshot}} for j in jobs]
    return {"pipeline":'single-call-v1', "prompt_version": PROMPT_VERSION,
            "prompt_text": (settings.BASE_DIR / "solfege" / "coaching-prompt-teacher-v1.txt").read_text(encoding="utf-8"),
            "history": copy.deepcopy(previous.coaching['history']) if previous and 'history' in previous.coaching else summarize_history(records)}


def validate_coach(value, result, history):
    if not isinstance(value, dict) or set(value) != set(COACH_SCHEMA["required"]):
        raise ValueError("invalid coaching shape")
    # Length is editorial guidance in the prompt, not a reason to discard a
    # useful answer. The client wraps/scrolls the complete returned text.
    if any(not isinstance(value[k], str) for k in ("headline", "detail")):
        raise ValueError("invalid coaching text")
    if value["kind"] not in COACH_SCHEMA["properties"]["kind"]["enum"] or value["scope"] not in ("current", "history") or type(value["history_used"]) is not bool:
        raise ValueError("invalid coaching mode")
    for key in ("history_evidence_ids", "evidence_warning"):
        if not isinstance(value[key], list) or len(value[key]) > 8 or any(not isinstance(s, str) or len(s) > 300 for s in value[key]):
            raise ValueError("invalid coaching evidence")
    known = {r["job_id"] for r in history.get("records", [])}
    ids = set(value["history_evidence_ids"])
    if not ids <= known or (value["history_used"] and (not history.get("available") or not ids)):
        raise ValueError("unsupported history")
    if (value["scope"] == "history") != value["history_used"] or (ids and not value["history_used"]):
        raise ValueError("inconsistent history")
    evidence = value["evidence"]
    if not isinstance(evidence, list) or len(evidence) > 8 or any(not isinstance(e, dict) or set(e) != {"measure", "reason"}
        or type(e["measure"]) is not int or not 1 <= e["measure"] <= 8 or not isinstance(e["reason"], str) or len(e["reason"]) > 300 for e in evidence):
        raise ValueError("invalid current evidence")
    uncertain = {a.get("measure") for a in result["annotations"] if a["type"] == "recognition_uncertain"}
    if any(None in uncertain or e["measure"] in uncertain for e in evidence):
        raise ValueError("uncertain evidence")
    if value["kind"] == "no_issue" and (result["score"] != 100 or any(a["type"] in ERROR_TYPES | {"recognition_uncertain"} for a in result["annotations"])):
        raise ValueError("no-issue conflicts with grade")
    if value["kind"] == "withheld":
        if value["headline"] or value["detail"]:
            raise ValueError("withheld text")
    elif not value["headline"].strip():
        raise ValueError("missing current evidence")
    return value


def fallback(result):
    errors = [a for a in result["annotations"] if a["type"] in ERROR_TYPES]
    uncertain = any(a["type"] == "recognition_uncertain" for a in result["annotations"])
    if result["score"] == 100 and not errors and not uncertain:
        headline = "이번에 따로 짚을 오류는 없어요."
    else:
        first = next((a for a in errors if a.get("measure")), None)
        headline = f'{first["measure"]}마디를 정답과 비교해보세요.' if first else "정답 악보와 내 악보를 비교해보세요."
    return {"headline": headline, "detail": "", "kind": "no_issue" if result["score"] == 100 and not errors and not uncertain else "observation",
            "scope": "current", "history_used": False, "evidence": [], "history_evidence_ids": [], "evidence_warning": []}


def prompt_history(metadata):
    """Musical details for coaching, without prior scores/ratings or identity."""
    history = metadata.get('history') or {}
    records = []
    for record in history.get('records', [])[:8]:
        item = {'job_id':record['job_id'], 'error_counts':record['error_counts']}
        if record.get('observations'):
            item['observations'] = copy.deepcopy(record['observations'][:12])
        if record.get('context'):
            item['context'] = {k:copy.deepcopy(record['context'][k])
                               for k in ('key_signature','time_signature','tempo') if k in record['context']}
        records.append(item)
    return {'available':bool(history.get('available')), 'source':'completed_exam_ai_observations', 'records':records}


def attach_single_call_coach(job, result, candidate):
    metadata = copy.deepcopy(job.coaching or {})
    history = metadata.get('history') or {'available':False, 'records':[]}
    errors = any(a['type'] in ERROR_TYPES | {'recognition_uncertain'} for a in result['annotations'])
    if result['score'] == 100 and not errors:
        coach = fallback(result)
        status = 'completed'
    else:
        try:
            coach = validate_coach(candidate, result, history)
            if coach['kind'] == 'withheld':
                raise ValueError('no supported coaching')
            status = 'completed'
        except (ValueError,KeyError,TypeError,AttributeError):
            coach = fallback(result)
            status = 'fallback'
    coach = {**coach, 'prompt_version':metadata.get('prompt_version',PROMPT_VERSION)}
    # Provider usage/raw response is stored once on the grading job. There is
    # no second request, second cost, or second response to account for here.
    for old in ('usage','raw_response','provider_request_id'):
        metadata.pop(old,None)
    metadata.update(status=status, result=coach, provider_calls=1)
    return {'summary':' '.join(s for s in (coach['headline'],coach['detail']) if s),
            'recommendations':[], 'coach':coach}, metadata
