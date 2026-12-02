from django.contrib import admin
from django.urls import include, path
from solfege.views import sheet_asset
from solfege.public_policy import document

urlpatterns = [
    path("legal/<str:name>/", document),
    path("admin/", admin.site.urls),
    path("api/", include("api.urls")),
    path("api/v1/", include("solfege.urls")),
    path("assets/sheets/<str:layout_id>.png", sheet_asset),
]
