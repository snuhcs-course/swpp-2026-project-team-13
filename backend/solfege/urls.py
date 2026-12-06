from django.urls import path
from . import views
from . import rhythm_views
from . import minigame_views
from . import auth_views
from . import content_delivery
from . import ai_consent, activity, support
from . import attempt_lifecycle, account_consents
urlpatterns = [
    path("support/messages/", support.messages),
    path("content/manifest/", content_delivery.manifest),
    path("content/assets/<str:digest>/", content_delivery.asset),
    path("drills/rhythm/plays/", rhythm_views.plays),
    path("drills/plays/", minigame_views.plays),
    path("auth/signup-availability/", auth_views.signup_availability),
    path("auth/consent-requirements/", account_consents.requirements),
    path("auth/username-check/", auth_views.username_check),
    path("auth/signup/", auth_views.signup),
    path("auth/login/", auth_views.login),
    path("auth/logout/", auth_views.logout),
    path("me/", views.me),
    path("me/ai-consent/", ai_consent.consent),
    path("me/consents/", account_consents.consents),
    path("me/activity/", activity.activity),
    path("questions/", views.questions),
    path("exam/recommendations/", views.exam_recommendations),
    path("exam/progress/", attempt_lifecycle.exam_progress),
    path("exam/level-test/", views.level_test_state),
    path("exam/level-test/next/", views.level_test_next),
    path("exam/level-test/finish/", views.level_test_finish),
    path("exam/level-test/skip/", views.level_test_skip),
    path("questions/recommended/", views.recommended_question),
    path("questions/<uuid:question_id>/", views.question_detail),
    path("questions/<uuid:question_id>/versions/<int:version>/scores/<str:kind>/", views.score_asset),
    path("questions/<uuid:question_id>/versions/<int:version>/display/", views.score_display),
    path("attempts/", views.create_attempt),
    path("attempts/<uuid:attempt_id>/", views.attempt_detail),
    path("attempts/<uuid:attempt_id>/start/", views.start_attempt),
    path("attempts/<uuid:attempt_id>/answers/", views.upload_answer),
    path("attempts/<uuid:attempt_id>/answers/<uuid:answer_id>/image/", views.answer_image),
    path("attempts/<uuid:attempt_id>/submit/", views.submit_attempt),
    path("attempts/<uuid:attempt_id>/result/", views.result),
    path("attempts/<uuid:attempt_id>/result-viewed/", attempt_lifecycle.view_result),
    path("attempts/<uuid:attempt_id>/feedback-rating/", views.save_feedback_rating),
    path("attempts/<uuid:attempt_id>/self-assessment/", views.save_self_assessment),
    path("attempts/<uuid:attempt_id>/grading-retries/", views.retry_grading),
]
