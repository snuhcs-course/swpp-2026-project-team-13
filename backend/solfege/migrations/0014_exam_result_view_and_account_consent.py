from django.conf import settings
from django.db import migrations, models
import django.db.models.deletion


def preserve_existing_completed_results(apps, schema_editor):
    Attempt = apps.get_model('sori','Attempt')
    Job = apps.get_model('sori','GradingJob')
    completed_at = Job.objects.filter(pk=models.OuterRef('current_job_id')).values('updated_at')[:1]
    Attempt.objects.filter(mode='exam',status='submitted',current_job__status='completed',
                           exam_result_viewed_at__isnull=True).update(exam_result_viewed_at=models.Subquery(completed_at))


class Migration(migrations.Migration):
    dependencies = [('sori','0013_supportmessage'), migrations.swappable_dependency(settings.AUTH_USER_MODEL)]
    operations = [
        migrations.AddField(model_name='attempt',name='exam_result_viewed_at',
                            field=models.DateTimeField(null=True,blank=True)),
        migrations.RunPython(preserve_existing_completed_results,migrations.RunPython.noop),
        migrations.CreateModel(name='AccountConsent',fields=[
            ('id',models.BigAutoField(auto_created=True,primary_key=True,serialize=False,verbose_name='ID')),
            ('kind',models.CharField(max_length=20,choices=[('terms','terms'),('privacy','privacy'),('telemetry','telemetry')])),
            ('version',models.CharField(max_length=80)), ('accepted',models.BooleanField()),
            ('created_at',models.DateTimeField(auto_now_add=True)),
            ('user',models.ForeignKey(to=settings.AUTH_USER_MODEL,on_delete=django.db.models.deletion.CASCADE,related_name='service_consents')),
        ],options={'indexes':[models.Index(fields=['user','kind','-id'],name='consent_user_kind_latest')]})
    ]
