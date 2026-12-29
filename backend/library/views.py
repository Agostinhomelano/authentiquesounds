import uuid

from django.db.models import Exists, OuterRef, Prefetch, Q
from django.utils.decorators import method_decorator
from django.views.decorators.gzip import gzip_page
from drf_spectacular.types import OpenApiTypes
from drf_spectacular.utils import OpenApiParameter, extend_schema
from rest_framework import generics, viewsets
from rest_framework.exceptions import NotFound, ValidationError
from rest_framework.pagination import PageNumberPagination
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from common.permissions import IsAdministratorOrReadOnly
from common.text import normalize
from media.streaming import key_opens, serve

from . import serializers
from .models import (
    CatalogueState,
    Category,
    Kind,
    Resource,
    ResourceFile,
    Status,
    VoicePart,
    Work,
    WorkChange,
    WorkVersion,
)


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


class VoiceViewSet(viewsets.ModelViewSet):
    """L'administrateur ajoute des voix ou des divisions. Rien ne se supprime."""

    permission_classes = [IsAdministratorOrReadOnly]
    http_method_names = ["get", "post", "patch", "head", "options"]
    serializer_class = serializers.VoicePartSerializer
    queryset = VoicePart.objects.select_related("parent")


def works():
    published = (
        Resource.objects.published()
        .select_related("voice__parent", "contributor__photo", "community", "district", "ministry")
        .prefetch_related("files__media")
    )
    versions = WorkVersion.objects.prefetch_related(
        Prefetch("resources", queryset=published, to_attr="published")
    )
    return (
        Work.objects.published()
        .select_related("category", "cover")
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
        OpenApiParameter(
            "voice",
            str,
            description="Code d'une voix, divisions comprises. Ignoré pour les paroles.",
        ),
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
            wanted = Q(**place)
            if kind:
                wanted &= Q(kind=kind)
            if voice and kind != Kind.LYRICS:
                # Soprano comprend Soprano 1 et Soprano 2.
                wanted &= Q(voice__code=voice) | Q(voice__parent__code=voice)
            if wanted:
                queryset = queryset.filter(
                    Exists(
                        Resource.objects.published()
                        .filter(version__work=OuterRef("pk"))
                        .filter(wanted)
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


@method_decorator(gzip_page, name="dispatch")
class WorkChangesView(APIView):
    """Le catalogue pour le hors ligne : seulement ce qui a changé après `since`.

    `removed` : chants supprimés, ou dont plus rien n'est publié.
    """

    permission_classes = [AllowAny]
    page_size = 100

    @extend_schema(
        parameters=[serializers.ChangesQuerySerializer], responses=serializers.ChangesSerializer
    )
    def get(self, request):
        query = serializers.ChangesQuerySerializer(data=request.query_params)
        query.is_valid(raise_exception=True)
        since = query.validated_data["since"]
        last = CatalogueState.objects.values_list("seq", flat=True).first() or 0
        # Base restaurée ou recréée : le téléphone connaît un numéro jamais donné.
        if reset := since > last:
            since = 0
        rows = list(WorkChange.objects.filter(seq__gt=since).order_by("seq")[: self.page_size + 1])
        page = rows[: self.page_size]
        visible = works().prefetch_related("aliases").in_bulk([row.work_id for row in page])
        data = {
            "seq": page[-1].seq if page else since,
            "more": len(rows) > len(page),
            "reset": reset,
            "works": list(visible.values()),
            "removed": [row.work_id for row in page if row.work_id not in visible],
        }
        return Response(serializers.ChangesSerializer(data).data)


@extend_schema(responses={(200, "image/jpeg"): OpenApiTypes.BINARY})
class WorkCoverView(APIView):
    permission_classes = [AllowAny]

    def get(self, request, pk):
        work = Work.objects.published().select_related("cover").filter(pk=pk).first()
        if work is None or work.cover is None:
            raise NotFound
        return serve(request, work.cover, "image.jpg")


@extend_schema(responses={(200, "application/octet-stream"): OpenApiTypes.BINARY})
class ResourceFileView(APIView):
    """Écouter ou lire en ligne, ouvert au visiteur. Accepte Range pour avancer dans l'audio."""

    permission_classes = [AllowAny]
    download = False

    def get(self, request, pk, page_no):
        allowed = Resource.objects.visible_to(request.user)
        if key_opens(request.query_params.get("key", ""), pk):
            allowed = Resource.objects.exclude(status=Status.ARCHIVED)
        file = (
            ResourceFile.objects.select_related(
                "media", "resource__version__work", "resource__voice"
            )
            .filter(resource__in=allowed)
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
