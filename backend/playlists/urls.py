from django.urls import path
from rest_framework.routers import SimpleRouter

from . import views

router = SimpleRouter()
router.register("lists", views.SongListViewSet)

urlpatterns = [
    *router.urls,
    path("lists/<uuid:pk>/works/<uuid:work>/", views.SongListWorkView.as_view()),
    path("favorites/<uuid:work>/", views.FavoriteView.as_view()),
]
