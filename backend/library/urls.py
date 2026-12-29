from django.urls import path
from rest_framework.routers import SimpleRouter

from . import views

router = SimpleRouter()
router.register("categories", views.CategoryViewSet)
router.register("voices", views.VoiceViewSet)

urlpatterns = [
    *router.urls,
    path("works/", views.WorkListView.as_view(), name="work-list"),
    path("works/changes/", views.WorkChangesView.as_view(), name="work-changes"),
    path("works/<uuid:pk>/", views.WorkDetailView.as_view(), name="work-detail"),
    path("works/<uuid:pk>/cover/", views.WorkCoverView.as_view(), name="work-cover"),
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
