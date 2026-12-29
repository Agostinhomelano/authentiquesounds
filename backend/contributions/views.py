import uuid

from django.shortcuts import get_object_or_404
from drf_spectacular.utils import OpenApiParameter, extend_schema
from rest_framework import generics
from rest_framework.exceptions import ValidationError
from rest_framework.parsers import JSONParser, MultiPartParser
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from common.permissions import IsAdministrator, IsLeader
from library.models import Resource, Status, Work
from library.serializers import ResourceSerializer
from library.views import Pagination

from . import serializers, services
from .models import Contribution, Decision, DuplicateCandidate, Removal, Report


class ContributionView(generics.ListAPIView):
    """Mes publications, et l'envoi d'une nouvelle."""

    permission_classes = [IsLeader]
    parser_classes = [MultiPartParser, JSONParser]
    serializer_class = serializers.ContributionSerializer
    pagination_class = Pagination
    queryset = Contribution.objects.none()

    def get_queryset(self):
        return (
            Contribution.objects.filter(author=self.request.user)
            .select_related(
                "resource__version__work", "resource__voice__parent", "resource__contributor__photo"
            )
            .select_related("resource__community", "resource__district", "resource__ministry")
            .prefetch_related("resource__files__media")
            .order_by("-created_at")
        )

    @extend_schema(
        request=serializers.PublishSerializer,
        responses={201: serializers.ContributionSerializer},
        parameters=[
            OpenApiParameter(
                "Idempotency-Key",
                uuid.UUID,
                OpenApiParameter.HEADER,
                required=True,
                description="Créée par le téléphone, et gardée pour chaque nouvel essai.",
            )
        ],
    )
    def post(self, request):
        try:
            key = uuid.UUID(request.headers.get("Idempotency-Key", ""))
        except ValueError as error:
            raise ValidationError({"Idempotency-Key": "En-tête absent ou invalide."}) from error
        form = serializers.PublishSerializer(data=request.data)
        form.is_valid(raise_exception=True)
        contribution, created = services.publish(request.user, key, **form.for_service())
        return Response(self.get_serializer(contribution).data, status=201 if created else 200)


class SimilarView(APIView):
    """« Ce chant existe déjà ? », pendant que le dirigeant tape le titre."""

    permission_classes = [IsLeader]

    @extend_schema(
        parameters=[OpenApiParameter("title", str, required=True)],
        responses=serializers.SimilarSerializer(many=True),
    )
    def get(self, request):
        found = services.similar_works(request.query_params.get("title", "")[:200])
        rows = [{"work": work.pk, "title": work.title, "score": score} for work, score in found]
        return Response(serializers.SimilarSerializer(rows, many=True).data)


class ResourceView(APIView):
    permission_classes = [IsLeader]

    @extend_schema(request=serializers.EditSerializer, responses=ResourceSerializer)
    def patch(self, request, pk):
        resource = get_object_or_404(Resource.objects.visible_to(request.user), pk=pk)
        form = serializers.EditSerializer(resource, data=request.data, partial=True)
        form.is_valid(raise_exception=True)
        resource = services.edit(pk, request.user, **form.validated_data)
        return Response(ResourceSerializer(resource).data)

    @extend_schema(request=None, responses={204: None})
    def delete(self, request, pk):
        """À la corbeille : un administrateur peut le restaurer."""
        get_object_or_404(Resource.objects.visible_to(request.user), pk=pk)
        services.remove_resource(pk, request.user)
        return Response(status=204)


class WorkEditView(APIView):
    """La fiche d'un chant : ce que je peux y changer, la corriger, la supprimer."""

    permission_classes = [IsLeader]

    @extend_schema(responses=serializers.RightsSerializer)
    def get(self, request, pk):
        work = get_object_or_404(Work, pk=pk)
        mine = Resource.objects.filter(version__work=work).exclude(status=Status.ARCHIVED)
        if not request.user.is_administrator:
            mine = mine.filter(contributor=request.user)
        data = {
            "work": services.may_change_work(work, request.user),
            "resources": mine.values_list("pk", flat=True),
        }
        return Response(serializers.RightsSerializer(data).data)

    @extend_schema(request=serializers.WorkEditSerializer, responses=serializers.WorkEditSerializer)
    def patch(self, request, pk):
        work = get_object_or_404(Work, pk=pk)
        form = serializers.WorkEditSerializer(work, data=request.data, partial=True)
        form.is_valid(raise_exception=True)
        work = services.edit_work(pk, request.user, **form.validated_data)
        return Response(serializers.WorkEditSerializer(work).data)

    @extend_schema(request=None, responses={204: None})
    def delete(self, request, pk):
        """À la corbeille : un administrateur peut le restaurer."""
        get_object_or_404(Work, pk=pk)
        services.remove_work(pk, request.user)
        return Response(status=204)


class TrashView(generics.ListAPIView):
    """Ce qui a été supprimé et pas encore restauré."""

    permission_classes = [IsAdministrator]
    serializer_class = serializers.RemovalSerializer
    pagination_class = Pagination
    queryset = Removal.objects.filter(restored_at=None).select_related(
        "work", "resource__voice", "resource__version", "removed_by"
    )


class TrashRestoreView(APIView):
    permission_classes = [IsAdministrator]

    @extend_schema(request=None, responses=serializers.RemovalSerializer)
    def post(self, request, pk):
        get_object_or_404(Removal, pk=pk)
        return Response(serializers.RemovalSerializer(services.restore(pk, request.user)).data)


class WorkCoverView(APIView):
    """L'image d'un chant. La retirer remet la photo de la partition."""

    permission_classes = [IsLeader]
    parser_classes = [MultiPartParser]

    def _change(self, request, pk, upload):
        get_object_or_404(Work, pk=pk)
        services.set_cover(pk, request.user, upload)
        return Response(status=204)

    @extend_schema(request=serializers.CoverSerializer, responses={204: None})
    def put(self, request, pk):
        form = serializers.CoverSerializer(data=request.data)
        form.is_valid(raise_exception=True)
        return self._change(request, pk, form.validated_data["file"])

    @extend_schema(request=None, responses={204: None})
    def delete(self, request, pk):
        return self._change(request, pk, None)


class ResourceSheetsView(APIView):
    """Les fichiers d'un contenu : ajouter des feuilles, ou tout remplacer."""

    permission_classes = [IsLeader]
    parser_classes = [MultiPartParser]

    @extend_schema(request=serializers.SheetsSerializer, responses=ResourceSerializer)
    def post(self, request, pk):
        resource = get_object_or_404(Resource.objects.visible_to(request.user), pk=pk)
        form = serializers.SheetsSerializer(data=request.data)
        form.is_valid(raise_exception=True)
        resource = services.add_sheets(pk, request.user, form.validated_data["files"])
        return Response(ResourceSerializer(resource).data)

    @extend_schema(request=serializers.ReplaceSerializer, responses=ResourceSerializer)
    def put(self, request, pk):
        get_object_or_404(Resource.objects.visible_to(request.user), pk=pk)
        form = serializers.ReplaceSerializer(data=request.data)
        form.is_valid(raise_exception=True)
        data = form.validated_data
        services.replace_files(pk, request.user, data["files"], data.get("similar_choice", ""))
        return Response(ResourceSerializer(Resource.objects.get(pk=pk)).data)


class ResourceStatusView(APIView):
    permission_classes = [IsAdministrator]

    @extend_schema(request=serializers.StatusSerializer, responses=ResourceSerializer)
    def post(self, request, pk):
        get_object_or_404(Resource, pk=pk)
        form = serializers.StatusSerializer(data=request.data)
        form.is_valid(raise_exception=True)
        resource = services.change_status(pk, actor=request.user, **form.validated_data)
        return Response(ResourceSerializer(resource).data)


class ResourceReportView(APIView):
    permission_classes = [IsAuthenticated]

    @extend_schema(
        request=serializers.ReportSerializer, responses={201: serializers.ReportSerializer}
    )
    def post(self, request, pk):
        resource = get_object_or_404(Resource.objects.published(), pk=pk)
        form = serializers.ReportSerializer(data=request.data)
        form.is_valid(raise_exception=True)
        item = services.report(resource, request.user, form.validated_data["reason"])
        return Response(serializers.ReportSerializer(item).data, status=201)


class ReportListView(generics.ListAPIView):
    """Les signalements à traiter."""

    permission_classes = [IsAdministrator]
    serializer_class = serializers.ReportSerializer
    pagination_class = Pagination
    queryset = (
        Report.objects.filter(resolved_at__isnull=True)
        .exclude(resource__status=Status.ARCHIVED)
        .select_related("resource__version__work", "resource__voice", "reporter")
    )


class ReportResolveView(APIView):
    permission_classes = [IsAdministrator]

    @extend_schema(request=None, responses=serializers.ReportSerializer)
    def post(self, request, pk):
        get_object_or_404(Report, pk=pk)
        return Response(
            serializers.ReportSerializer(services.resolve_report(pk, request.user)).data
        )


@extend_schema(
    parameters=[OpenApiParameter("decided", bool, description="Voir ceux déjà tranchés.")]
)
class DuplicateListView(generics.ListAPIView):
    permission_classes = [IsAdministrator]
    serializer_class = serializers.DuplicateSerializer
    pagination_class = Pagination
    queryset = DuplicateCandidate.objects.none()

    def get_queryset(self):
        queryset = DuplicateCandidate.objects.select_related("matched_work", "decided_by")
        queryset = queryset.prefetch_related("matched_work__versions")
        people = (
            "version__work",
            "voice__parent",
            "contributor__photo",
            "community",
            "district",
            "ministry",
        )
        for side in ("resource", "matched_resource"):
            queryset = queryset.select_related(*(f"{side}__{name}" for name in people))
            queryset = queryset.prefetch_related(f"{side}__files__media")
        if self.request.query_params.get("decided") == "true":
            return queryset.exclude(decision=Decision.PENDING).order_by("-decided_at")
        return queryset.filter(decision=Decision.PENDING).exclude(resource__status=Status.ARCHIVED)


class DuplicateDecideView(APIView):
    permission_classes = [IsAdministrator]

    @extend_schema(request=serializers.DecideSerializer, responses=serializers.DuplicateSerializer)
    def post(self, request, pk):
        get_object_or_404(DuplicateCandidate, pk=pk)
        form = serializers.DecideSerializer(data=request.data)
        form.is_valid(raise_exception=True)
        candidate = services.decide(pk, actor=request.user, **form.validated_data)
        return Response(serializers.DuplicateSerializer(candidate).data)


class DuplicateUndoView(APIView):
    """Revenir sur une décision, pendant 30 jours."""

    permission_classes = [IsAdministrator]

    @extend_schema(request=None, responses=serializers.DuplicateSerializer)
    def post(self, request, pk):
        get_object_or_404(DuplicateCandidate, pk=pk)
        return Response(serializers.DuplicateSerializer(services.undo(pk, request.user)).data)
