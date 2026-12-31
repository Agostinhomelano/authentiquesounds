from django.urls import path

from . import views

urlpatterns = [
    path("auth/register/", views.RegisterView.as_view(), name="register"),
    path("auth/verify-email/", views.VerifyEmailView.as_view(), name="verify-email"),
    path("auth/resend-code/", views.ResendCodeView.as_view(), name="resend-code"),
    path("auth/login/", views.LoginView.as_view(), name="login"),
    path("auth/refresh/", views.RefreshView.as_view(), name="refresh"),
    path("auth/logout/", views.LogoutView.as_view(), name="logout"),
    path("auth/password/reset/", views.RequestResetView.as_view(), name="reset"),
    path("auth/password/reset/confirm/", views.ConfirmResetView.as_view(), name="reset-confirm"),
    path("me/", views.MeView.as_view(), name="me"),
    path("me/password/", views.ChangePasswordView.as_view(), name="change-password"),
    path("me/photo/", views.MyPhotoView.as_view(), name="my-photo"),
    path("me/leader-request/", views.MyRequestView.as_view(), name="my-leader-request"),
    path("leader-requests/", views.LeaderRequestListView.as_view(), name="leader-requests"),
    path(
        "leader-requests/<uuid:pk>/", views.LeaderRequestDetailView.as_view(), name="leader-request"
    ),
    path("leader-requests/<uuid:pk>/accept/", views.AcceptView.as_view(), name="leader-accept"),
    path("leader-requests/<uuid:pk>/refuse/", views.RefuseView.as_view(), name="leader-refuse"),
    path("users/<uuid:pk>/photo/", views.PhotoView.as_view(), name="user-photo"),
    path("users/", views.UserListView.as_view(), name="user-list"),
    path("users/<uuid:pk>/", views.UserDetailView.as_view(), name="user-detail"),
    path("users/<uuid:pk>/role/", views.ChangeRoleView.as_view(), name="user-role"),
]
