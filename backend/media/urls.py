from django.urls import path

from . import app_update

urlpatterns = [
    path("app/latest/", app_update.AppLatestView.as_view()),
    path("app/file/", app_update.AppFileView.as_view(), name="app-file"),
]
