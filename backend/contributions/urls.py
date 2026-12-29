from django.urls import path

from . import lyrics, views

urlpatterns = [
    path("contributions/", views.ContributionView.as_view()),
    path("contributions/similar/", views.SimilarView.as_view()),
    path("resources/<uuid:pk>/", views.ResourceView.as_view()),
    path("works/<uuid:pk>/edit/", views.WorkEditView.as_view()),
    path("trash/", views.TrashView.as_view()),
    path("trash/<uuid:pk>/restore/", views.TrashRestoreView.as_view()),
    path("works/<uuid:pk>/cover/edit/", views.WorkCoverView.as_view()),
    path("resources/<uuid:pk>/files/", views.ResourceSheetsView.as_view()),
    path("resources/<uuid:pk>/status/", views.ResourceStatusView.as_view()),
    path("resources/<uuid:pk>/report/", views.ResourceReportView.as_view()),
    path("versions/<uuid:pk>/lyrics/mine/", lyrics.MyCopyView.as_view()),
    path("lyrics/mine/", lyrics.MyLyricsView.as_view()),
    path("lyrics/copies/", lyrics.CopyListView.as_view()),
    path("lyrics/copies/<uuid:pk>/", lyrics.CopyDetailView.as_view()),
    path("lyrics/copies/<uuid:pk>/publish/", lyrics.CopyPublishView.as_view()),
    path("lyrics/edits/", lyrics.LyricsEditListView.as_view()),
    path("lyrics/edits/<uuid:pk>/undo/", lyrics.LyricsEditUndoView.as_view()),
    path("reports/", views.ReportListView.as_view()),
    path("reports/<uuid:pk>/resolve/", views.ReportResolveView.as_view()),
    path("duplicates/", views.DuplicateListView.as_view()),
    path("duplicates/<uuid:pk>/decide/", views.DuplicateDecideView.as_view()),
    path("duplicates/<uuid:pk>/undo/", views.DuplicateUndoView.as_view()),
]
