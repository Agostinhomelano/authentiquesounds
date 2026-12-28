from django.urls import path

from . import views

urlpatterns = [
    path("contributions/", views.ContributionView.as_view()),
    path("contributions/similar/", views.SimilarView.as_view()),
    path("resources/<uuid:pk>/", views.ResourceView.as_view()),
    path("resources/<uuid:pk>/status/", views.ResourceStatusView.as_view()),
    path("resources/<uuid:pk>/report/", views.ResourceReportView.as_view()),
    path("reports/", views.ReportListView.as_view()),
    path("reports/<uuid:pk>/resolve/", views.ReportResolveView.as_view()),
    path("duplicates/", views.DuplicateListView.as_view()),
    path("duplicates/<uuid:pk>/decide/", views.DuplicateDecideView.as_view()),
    path("duplicates/<uuid:pk>/undo/", views.DuplicateUndoView.as_view()),
]
