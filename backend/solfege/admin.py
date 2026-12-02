from django.contrib import admin
from django.contrib.auth import get_user_model
from django.contrib.auth.admin import UserAdmin
from django.contrib.auth.forms import AdminUserCreationForm, UserChangeForm
from django.core.exceptions import ValidationError
from .models import UserProfile, Question, QuestionVersion, Attempt, Answer, GradingJob, usernames_differing_by_case
from .models import AIFeedbackRating, SupportMessage, AccountConsent


@admin.register(AccountConsent)
class AccountConsentAdmin(admin.ModelAdmin):
    list_display = ('user','kind','version','accepted','created_at')
    list_filter = ('kind','accepted')
    readonly_fields = ('user','kind','version','accepted','created_at')

    def has_add_permission(self, request): return False
    def has_change_permission(self, request, obj=None): return False
    def has_delete_permission(self, request, obj=None): return False


@admin.register(SupportMessage)
class SupportMessageAdmin(admin.ModelAdmin):
    list_display = ("title", "user", "resolved", "created_at")
    list_filter = ("resolved",)
    search_fields = ("title", "body", "user__username")
    readonly_fields = ("id", "user", "title", "body", "created_at")
    list_select_related = ("user",)

    def has_add_permission(self, request):
        return False


@admin.register(AIFeedbackRating)
class AIFeedbackRatingAdmin(admin.ModelAdmin):
    list_display = ("job", "stars", "reason", "updated_at")
    list_filter = ("stars",)
    search_fields = ("reason", "job__attempt__user__username", "job__prompt_version", "job__model")
    readonly_fields = ("job", "stars", "reason", "feedback_id", "feedback_snapshot", "created_at", "updated_at")
    list_select_related = ("job",)

    def has_add_permission(self, request):
        return False

class CaseInsensitiveUsernameForm:
    # Reports what would otherwise be a unique index violation and a 500.
    def clean_username(self):
        username = self.cleaned_data["username"]
        if usernames_differing_by_case(username).exclude(pk=self.instance.pk).exists():
            raise ValidationError("대소문자만 다른 아이디가 이미 있습니다.", code="unique")
        return username

class SolfegeUserCreationForm(CaseInsensitiveUsernameForm, AdminUserCreationForm):
    pass

class SolfegeUserChangeForm(CaseInsensitiveUsernameForm, UserChangeForm):
    pass

class SolfegeUserAdmin(UserAdmin):
    add_form = SolfegeUserCreationForm
    form = SolfegeUserChangeForm

class UserProfileAdmin(admin.ModelAdmin):
    list_display = ("user", "display_name", "created_via")
    list_filter = ("created_via",)

admin.site.unregister(get_user_model())
admin.site.register(get_user_model(), SolfegeUserAdmin)
admin.site.register(UserProfile, UserProfileAdmin)
for model in (Question, QuestionVersion, Attempt, Answer, GradingJob):
    admin.site.register(model)
