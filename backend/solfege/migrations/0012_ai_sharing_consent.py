from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("solfege", "0011_remove_learning_goal")]
    operations = [
        migrations.AddField(model_name="userprofile", name="ai_consent_version", field=models.CharField(blank=True, max_length=80)),
        migrations.AddField(model_name="userprofile", name="ai_consented_at", field=models.DateTimeField(blank=True, null=True)),
        migrations.AddField(model_name="userprofile", name="age_confirmed_at", field=models.DateTimeField(blank=True, null=True)),
        migrations.AddField(model_name="gradingjob", name="consent_snapshot", field=models.JSONField(default=dict)),
    ]
