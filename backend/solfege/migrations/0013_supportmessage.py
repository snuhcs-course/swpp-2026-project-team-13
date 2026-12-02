from django.conf import settings
from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("sori", "0012_ai_sharing_consent"),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]
    operations = [migrations.CreateModel(
        name="SupportMessage",
        fields=[
            ("id", models.UUIDField(editable=False, primary_key=True, serialize=False)),
            ("title", models.CharField(max_length=120)),
            ("body", models.TextField(max_length=4000)),
            ("resolved", models.BooleanField(default=False)),
            ("created_at", models.DateTimeField(auto_now_add=True, db_index=True)),
            ("user", models.ForeignKey(blank=True, null=True, on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL)),
        ],
        options={"ordering": ["-created_at"]},
    )]
