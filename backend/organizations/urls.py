from rest_framework.routers import SimpleRouter

from . import views

router = SimpleRouter()
router.register("fields", views.ApostolicFieldViewSet)
router.register("districts", views.DistrictViewSet)
router.register("flocks", views.FlockViewSet)
router.register("communities", views.CommunityViewSet)
router.register("ministries", views.MinistryViewSet)

urlpatterns = router.urls
