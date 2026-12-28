from django.urls import path
from rest_framework.routers import SimpleRouter

from . import views

router = SimpleRouter()
router.register("categories", views.CategoryViewSet)

urlpatterns = [
    *router.urls,
    path("voices/", views.VoiceListView.as_view(), name="voice-list"),
    path("works/", views.WorkListView.as_view(), name="work-list"),
    path("works/<uuid:pk>/", views.WorkDetailView.as_view(), name="work-detail"),
    path(
        "resources/<uuid:pk>/files/<int:page_no>/",
        views.ResourceFileView.as_view(),
        name="resource-file",
    ),
    path(
        "resources/<uuid:pk>/files/<int:page_no>/download/",
        views.ResourceDownloadView.as_view(),
        name="resource-download",
    ),
]
