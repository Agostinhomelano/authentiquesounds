from django.conf import settings
from django.contrib import admin
from django.urls import include, path
from drf_spectacular.views import SpectacularAPIView, SpectacularSwaggerView
from rest_framework.permissions import AllowAny

from config import site

admin.site.site_header = "Authentic Sounds"
admin.site.site_title = "Authentic Sounds"
admin.site.index_title = "Administration"

api = [
    path("", include("accounts.urls")),
    path("", include("organizations.urls")),
    path("", include("media.urls")),
    path("", include("library.urls")),
    path("", include("contributions.urls")),
    path("", include("playlists.urls")),
    path("schema/", SpectacularAPIView.as_view(permission_classes=[AllowAny]), name="schema"),
    path("docs/", SpectacularSwaggerView.as_view(permission_classes=[AllowAny]), name="docs"),
]

urlpatterns = [
    path("admin/", admin.site.urls),
    path("api/v1/", include(api)),
]
if settings.SITE_ROOT:
    urlpatterns += [path("", site.page), path("<path:path>", site.page)]
