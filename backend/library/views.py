import uuid

from django.db.models import Exists, OuterRef, Prefetch
from drf_spectacular.types import OpenApiTypes
from drf_spectacular.utils import OpenApiParameter, extend_schema
from rest_framework import generics, viewsets
from rest_framework.exceptions import NotFound, ValidationError
from rest_framework.pagination import PageNumberPagination
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.views import APIView

from common.permissions import IsAdministratorOrReadOnly
from common.text import normalize
from media.streaming import serve

from . import serializers
from .models import Category, Kind, Resource, ResourceFile, VoicePart, Work, WorkVersion


class Pagination(PageNumberPagination):
    page_size = 30


class CategoryViewSet(viewsets.ModelViewSet):
    """Une catégorie se masque avec is_hidden, elle ne se supprime pas."""

    permission_classes = [IsAdministratorOrReadOnly]
    http_method_names = ["get", "post", "patch", "head", "options"]
    serializer_class = serializers.CategorySerializer
    queryset = Category.objects.all()

    def get_queryset(self):
        user = self.request.user
        if user.is_authenticated and user.is_administrator:
            return super().get_queryset()
        return super().get_queryset().filter(is_hidden=False)


class VoiceListView(generics.ListAPIView):
    permission_classes = [AllowAny]
    serializer_class = serializers.VoicePartSerializer
    queryset = VoicePart.objects.all()


def works():
    published = (
        Resource.objects.published()
        .select_related("voice", "contributor", "community", "district", "ministry")
        .prefetch_related("files__media")
    )
    versions = WorkVersion.objects.prefetch_related(
        Prefetch("resources", queryset=published, to_attr="published")
    )
    return (
        Work.objects.published()
        .select_related("category")
        .prefetch_related(Prefetch("versions", queryset=versions))
    )


def parse_uuid(params, name):
    try:
        return uuid.UUID(params[name]) if params.get(name) else None
    except ValueError as error:
        raise ValidationError({name: "Identifiant invalide."}) from error


@extend_schema(
    parameters=[
        OpenApiParameter("search", str, description="Titre, auteur, compositeur ou paroles."),
        OpenApiParameter(
            "kind", str, enum=Kind.values, many=True, description="Répéter pour exiger plusieurs."
        ),
        OpenApiParameter("voice", str, description="S, A, T ou B. Ne filtre pas les paroles."),
        OpenApiParameter("category", uuid.UUID),
        OpenApiParameter("district", uuid.UUID, description="District du contributeur."),
        OpenApiParameter("community", uuid.UUID, description="Communauté du contributeur."),
        OpenApiParameter("ordering", str, enum=["title", "recent"]),
    ]
)
class WorkListView(generics.ListAPIView):
    permission_classes = [AllowAny]
    serializer_class = serializers.WorkSerializer
    pagination_class = Pagination
    queryset = Work.objects.none()

    def get_queryset(self):
        params = self.request.query_params
        queryset = works().search(params.get("search", ""))
        if category := parse_uuid(params, "category"):
            queryset = queryset.filter(category=category)

        # Tous les critères doivent porter sur la même ressource : un audio, alto, de ce district.
        place = {
            name: value for name in ("district", "community") if (value := parse_uuid(params, name))
        }
        kinds, voice = params.getlist("kind"), params.get("voice")
        if set(kinds) - set(Kind.values):
            raise ValidationError({"kind": "Type inconnu."})
        for kind in kinds or [None]:
            wanted = dict(place)
            if kind:
                wanted["kind"] = kind
            if voice and kind != Kind.LYRICS:
                wanted["voice__code"] = voice
            if wanted:
                queryset = queryset.filter(
                    Exists(
                        Resource.objects.published().filter(version__work=OuterRef("pk"), **wanted)
                    )
                )
        if params.get("ordering") == "recent":
            return queryset.order_by("-created_at", "id")
        if words := normalize(params.get("search", "")):
            # Les titres qui commencent par la recherche passent devant.
            starts = Work.objects.filter(pk=OuterRef("pk"), title_normalized__startswith=words)
            return queryset.annotate(starts=Exists(starts)).order_by(
                "-starts", "title_normalized", "id"
            )
        return queryset


class WorkDetailView(generics.RetrieveAPIView):
    permission_classes = [AllowAny]
    serializer_class = serializers.WorkDetailSerializer

    def get_queryset(self):
        return works().prefetch_related("aliases")


@extend_schema(responses={(200, "application/octet-stream"): OpenApiTypes.BINARY})
class ResourceFileView(APIView):
    """Écouter ou lire en ligne, ouvert au visiteur. Accepte Range pour avancer dans l'audio."""

    permission_classes = [AllowAny]
    download = False

    def get(self, request, pk, page_no):
        file = (
            ResourceFile.objects.select_related(
                "media", "resource__version__work", "resource__voice"
            )
            .filter(resource__in=Resource.objects.visible_to(request.user))
            .filter(resource=pk, page_no=page_no)
            .first()
        )
        if file is None:
            raise NotFound
        extension = file.media.storage_key.rsplit(".", 1)[-1]
        voice = file.resource.voice.label if file.resource.voice else "complet"
        name = normalize(f"{file.resource.version.work.title} {voice}").replace(" ", "-")
        suffix = f"-{page_no}" if page_no > 1 else ""
        return serve(request, file.media, f"{name}{suffix}.{extension}", self.download)


class ResourceDownloadView(ResourceFileView):
    """Télécharger pour le hors ligne : un compte est nécessaire (décision D5)."""

    permission_classes = [IsAuthenticated]
    download = True
