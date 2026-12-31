import uuid

from django.contrib.auth import authenticate
from django.db.models import Q
from django.utils import timezone
from drf_spectacular.types import OpenApiTypes
from drf_spectacular.utils import OpenApiParameter, extend_schema
from rest_framework import generics, status
from rest_framework.exceptions import AuthenticationFailed, NotFound, Throttled, ValidationError
from rest_framework.pagination import PageNumberPagination
from rest_framework.parsers import MultiPartParser
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.response import Response
from rest_framework.throttling import ScopedRateThrottle
from rest_framework.views import APIView
from rest_framework_simplejwt.views import TokenBlacklistView, TokenRefreshView

from common.permissions import IsAdministrator, IsLeader
from media.streaming import serve

from . import codes, leaders, portraits, serializers, services
from .models import EmailCode, LeaderRequest, Role, User

CODE_SENT = "Si cette adresse convient, un code vient d'être envoyé."
BAD_CODE = "Code faux ou expiré."
BAD_LOGIN = "E-mail ou mot de passe incorrect, ou compte momentanément bloqué."


def validated(serializer_class, request, **kwargs):
    serializer = serializer_class(data=request.data, **kwargs)
    serializer.is_valid(raise_exception=True)
    return serializer.validated_data


def challenge_response(challenge, http_status=status.HTTP_202_ACCEPTED, **extra):
    elapsed = timezone.now() - challenge.created_at
    wait = max(0, round((codes.COOLDOWN - elapsed).total_seconds()))
    return Response(
        {"detail": CODE_SENT, "challenge_id": challenge.id, "retry_after": wait, **extra},
        status=http_status,
    )


class PublicAuthView(APIView):
    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "auth"

    def get_authenticate_header(self, request):
        # Sans cet en-tête, DRF transformerait un échec de connexion (401) en 403.
        return 'Bearer realm="api"'


class RegisterView(PublicAuthView):
    """Crée un compte choriste. Un rôle envoyé dans la requête est ignoré."""

    @extend_schema(
        request=serializers.RegisterSerializer,
        responses={202: serializers.ChallengeResponseSerializer},
    )
    def post(self, request):
        return challenge_response(
            services.register(**validated(serializers.RegisterSerializer, request))
        )


class ResendCodeView(PublicAuthView):
    @extend_schema(
        request=serializers.ChallengeSerializer,
        responses={202: serializers.ChallengeResponseSerializer},
    )
    def post(self, request):
        return challenge_response(
            services.resend(**validated(serializers.ChallengeSerializer, request))
        )


class VerifyEmailView(PublicAuthView):
    """Confirme l'adresse et ouvre la session."""

    @extend_schema(
        request=serializers.VerifyEmailSerializer, responses={200: serializers.TokensSerializer}
    )
    def post(self, request):
        data = validated(serializers.VerifyEmailSerializer, request)
        device = data.pop("device")
        user = services.verify_email(**data)
        if user is None:
            raise ValidationError({"code": BAD_CODE})
        return Response(services.tokens_for(user, device))


class LoginView(PublicAuthView):
    """403 « email_not_verified » : le mot de passe est bon, il reste à saisir le code."""

    @extend_schema(
        request=serializers.LoginSerializer,
        responses={
            200: serializers.TokensSerializer,
            403: serializers.ChallengeResponseSerializer,
        },
    )
    def post(self, request):
        data = validated(serializers.LoginSerializer, request)
        user = authenticate(request, username=data["email"], password=data["password"])
        if user is None:
            raise AuthenticationFailed(BAD_LOGIN)
        if user.email_verified_at is None:
            return challenge_response(
                self._challenge(user),
                status.HTTP_403_FORBIDDEN,
                detail="Confirme d'abord ton adresse e-mail.",
                code="email_not_verified",
            )
        return Response(services.tokens_for(user, data["device"]))

    def _challenge(self, user):
        try:
            return services.request_code(user.email, EmailCode.Purpose.VERIFY)
        except Throttled:
            # Un code vient déjà de partir : on garde celui-là.
            last = (
                EmailCode.objects.filter(user=user, purpose=EmailCode.Purpose.VERIFY)
                .order_by("-created_at")
                .first()
            )
            if last is None:
                raise
            return last


class RequestResetView(PublicAuthView):
    @extend_schema(
        request=serializers.EmailSerializer,
        responses={202: serializers.ChallengeResponseSerializer},
    )
    def post(self, request):
        data = validated(serializers.EmailSerializer, request)
        return challenge_response(services.request_code(data["email"], EmailCode.Purpose.RESET))


class ConfirmResetView(PublicAuthView):
    """Change le mot de passe et ferme toutes les sessions ouvertes."""

    @extend_schema(request=serializers.ResetPasswordSerializer, responses={204: None})
    def post(self, request):
        data = validated(serializers.ResetPasswordSerializer, request)
        serializers.check_password_strength(data["password"], None)
        if services.reset_password(**data) is None:
            raise ValidationError({"code": BAD_CODE})
        return Response(status=status.HTTP_204_NO_CONTENT)


class RefreshView(TokenRefreshView):
    serializer_class = serializers.RefreshSerializer
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "auth"


class LogoutView(TokenBlacklistView):
    """Annule le jeton de renouvellement de cet appareil."""

    serializer_class = serializers.LogoutSerializer


class MeView(APIView):
    permission_classes = [IsAuthenticated]

    @extend_schema(responses=serializers.UserSerializer)
    def get(self, request):
        return Response(serializers.UserSerializer(request.user).data)

    @extend_schema(
        request=serializers.ProfileSerializer(partial=True), responses=serializers.UserSerializer
    )
    def patch(self, request):
        serializer = serializers.ProfileSerializer(request.user, data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        return Response(serializers.UserSerializer(serializer.save()).data)


class MyPhotoView(APIView):
    permission_classes = [IsAuthenticated]
    parser_classes = [MultiPartParser]

    @extend_schema(request=serializers.PhotoSerializer, responses=serializers.UserSerializer)
    def put(self, request):
        upload = validated(serializers.PhotoSerializer, request)["file"]
        user = portraits.set_photo(request.user, upload)
        return Response(serializers.UserSerializer(user).data)

    @extend_schema(request=None, responses=serializers.UserSerializer)
    def delete(self, request):
        return Response(serializers.UserSerializer(portraits.set_photo(request.user, None)).data)


@extend_schema(responses={(200, "image/jpeg"): OpenApiTypes.BINARY})
class PhotoView(APIView):
    """La photo d'un membre, pour les membres connectés seulement."""

    permission_classes = [IsAuthenticated]

    def get(self, request, pk):
        user = User.objects.select_related("photo").filter(pk=pk, is_active=True).first()
        if user is None or user.photo is None:
            raise NotFound
        return serve(request, user.photo, "photo.jpg")


class MyRequestView(APIView):
    """Ma dernière demande pour devenir dirigeant, ou rien."""

    permission_classes = [IsAuthenticated]

    @extend_schema(responses=serializers.AskSerializer(allow_null=True))
    def get(self, request):
        last = request.user.leader_requests.order_by("-created_at", "-id").first()
        return Response(serializers.AskSerializer(last).data if last else None)

    @extend_schema(request=serializers.AskSerializer, responses=serializers.AskSerializer)
    def post(self, request):
        data = validated(serializers.AskSerializer, request)
        return Response(serializers.AskSerializer(leaders.ask(request.user, **data)).data)

    @extend_schema(request=None, responses={204: None})
    def delete(self, request):
        leaders.cancel(request.user)
        return Response(status=status.HTTP_204_NO_CONTENT)


class ChangePasswordView(APIView):
    """Ferme les autres sessions et renvoie de nouveaux jetons pour cet appareil."""

    permission_classes = [IsAuthenticated]
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "auth"

    @extend_schema(
        request=serializers.ChangePasswordSerializer,
        responses={200: serializers.TokensSerializer},
    )
    def post(self, request):
        data = validated(serializers.ChangePasswordSerializer, request)
        if not request.user.check_password(data["current_password"]):
            raise ValidationError({"current_password": "Mot de passe actuel incorrect."})
        serializers.check_password_strength(data["password"], request.user)
        services.set_password(request.user, data["password"])
        return Response(services.tokens_for(request.user, request.auth.get("device", "")))


class UserPagination(PageNumberPagination):
    page_size = 25


USERS = User.objects.select_related(
    "community__district__field",
    "community__flock",
    "ministry",
    "photo",
    "led_community__district",
    "led_community__flock",
)


class LeaderRequestListView(generics.ListAPIView):
    """Les demandes en attente auxquelles je peux répondre."""

    permission_classes = [IsLeader]
    serializer_class = serializers.LeaderRequestSerializer
    pagination_class = UserPagination
    queryset = LeaderRequest.objects.none()

    def get_queryset(self):
        waiting = leaders.visible_to(self.request.user).filter(status=leaders.Status.PENDING)
        return waiting.select_related(
            "user__community__district", "user__community__flock", "user__ministry", "user__photo"
        )


class LeaderRequestDetailView(APIView):
    """La fiche complète de la personne, le temps de répondre à sa demande.

    Seulement pour ceux qui peuvent y répondre : les autres reçoivent 404.
    """

    permission_classes = [IsLeader]

    @extend_schema(responses=serializers.LeaderRequestDetailSerializer)
    def get(self, request, pk):
        waiting = (
            leaders.visible_to(request.user)
            .filter(pk=pk, status=leaders.Status.PENDING)
            .select_related(
                "user__community__district__field",
                "user__community__flock",
                "user__ministry",
                "user__photo",
            )
            .first()
        )
        if waiting is None:
            raise NotFound
        waiting.past = waiting.user.leader_requests.filter(
            status__in=(leaders.Status.ACCEPTED, leaders.Status.REFUSED)
        ).order_by("-created_at")[:10]
        return Response(serializers.LeaderRequestDetailSerializer(waiting).data)


class AcceptView(APIView):
    permission_classes = [IsLeader]

    @extend_schema(request=None, responses={204: None})
    def post(self, request, pk):
        leaders.answer(pk, request.user, accept=True)
        return Response(status=status.HTTP_204_NO_CONTENT)


class RefuseView(APIView):
    permission_classes = [IsLeader]

    @extend_schema(request=serializers.RefuseSerializer, responses={204: None})
    def post(self, request, pk):
        leaders.answer(
            pk, request.user, accept=False, **validated(serializers.RefuseSerializer, request)
        )
        return Response(status=status.HTTP_204_NO_CONTENT)


@extend_schema(
    parameters=[
        OpenApiParameter("search", str, description="Nom, e-mail ou communauté."),
        OpenApiParameter("role", str, enum=Role.values),
        OpenApiParameter("community", uuid.UUID),
    ]
)
class UserListView(generics.ListAPIView):
    permission_classes = [IsAdministrator]
    serializer_class = serializers.UserSerializer
    pagination_class = UserPagination
    queryset = USERS

    def get_queryset(self):
        params = self.request.query_params
        queryset = super().get_queryset().order_by("nom", "prenom", "id")
        for word in params.get("search", "").split():
            queryset = queryset.filter(
                Q(nom__icontains=word)
                | Q(postnom__icontains=word)
                | Q(prenom__icontains=word)
                | Q(email__icontains=word)
                | Q(community__name__icontains=word)
            )
        if role := params.get("role"):
            queryset = queryset.filter(role=role)
        if community := params.get("community"):
            try:
                queryset = queryset.filter(community=uuid.UUID(community))
            except ValueError as error:
                raise ValidationError({"community": "Identifiant invalide."}) from error
        return queryset


class UserDetailView(generics.RetrieveAPIView):
    permission_classes = [IsAdministrator]
    serializer_class = serializers.UserDetailSerializer
    queryset = USERS.prefetch_related("role_changes__changed_by")


class ChangeRoleView(APIView):
    """Attribue ou retire un rôle, avec un motif. Les administrateurs : par le principal."""

    permission_classes = [IsAdministrator]

    @extend_schema(
        request=serializers.ChangeRoleSerializer, responses=serializers.UserDetailSerializer
    )
    def post(self, request, pk):
        user = generics.get_object_or_404(User, pk=pk)
        data = validated(serializers.ChangeRoleSerializer, request)
        services.change_role(
            user.pk, data["role"], data["reason"], request.user, data.get("level", "")
        )
        return Response(serializers.UserDetailSerializer(UserDetailView.queryset.get(pk=pk)).data)
