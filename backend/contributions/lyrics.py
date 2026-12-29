"""Corrections et ajouts de paroles : la copie d'un membre, ou le texte de tous."""

from django.db import transaction
from django.shortcuts import get_object_or_404
from drf_spectacular.utils import extend_schema
from rest_framework import generics, serializers
from rest_framework.exceptions import ValidationError
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from audit.models import AuditLog, record
from common.permissions import IsAdministrator
from library.models import Kind, Resource, Status, WorkVersion
from library.serializers import ResourceSerializer
from library.views import Pagination

from . import services
from .models import LyricsCopy

WORDS = ("text", "translation")


class CopySerializer(serializers.ModelSerializer):
    class Meta:
        model = LyricsCopy
        fields = ["version", "text", "translation"]
        read_only_fields = ["version"]
        extra_kwargs = {"translation": {"required": False}}


class MyLyricsSerializer(serializers.Serializer):
    copies = CopySerializer(many=True)
    editable = serializers.ListField(
        child=serializers.UUIDField(), help_text="Paroles que je peux corriger pour tous."
    )


class AdminCopySerializer(CopySerializer):
    title = serializers.CharField(source="version.work.title", read_only=True)
    member = serializers.CharField(source="member.__str__", read_only=True)
    original = serializers.SerializerMethodField(help_text="Vide : le chant n'a pas de paroles.")
    original_translation = serializers.SerializerMethodField()

    class Meta(CopySerializer.Meta):
        fields = [
            "id", "title", "member", "updated_at", *CopySerializer.Meta.fields,
            "original", "original_translation",
        ]  # fmt: skip

    def get_original(self, copy) -> str:
        found = _lyrics_of(copy.version)
        return found.text if found else ""

    def get_original_translation(self, copy) -> str:
        found = _lyrics_of(copy.version)
        return found.translation if found else ""


def _lyrics_of(version):
    """Les paroles publiées d'une version, ou rien."""
    for resource in version.resources.all():
        if resource.kind == Kind.LYRICS and resource.status == Status.PUBLISHED:
            return resource
    return None


class LyricsEditSerializer(serializers.Serializer):
    """Une correction faite pour tous, avec le texte d'avant et celui d'après."""

    id = serializers.UUIDField()
    title = serializers.SerializerMethodField()
    member = serializers.CharField(source="actor.__str__")
    created_at = serializers.DateTimeField()
    before = serializers.DictField(child=serializers.CharField())
    after = serializers.DictField(child=serializers.CharField())
    is_current = serializers.SerializerMethodField(
        help_text="Faux si le texte a encore changé depuis."
    )

    def _resource(self, entry):
        found = self.context["resources"]
        return found.get(entry.object_id)

    def get_title(self, entry) -> str:
        resource = self._resource(entry)
        return resource.version.work.title if resource else "Chant supprimé"

    def get_is_current(self, entry) -> bool:
        resource = self._resource(entry)
        return bool(resource) and all(
            getattr(resource, name) == value for name, value in entry.after.items()
        )


class MyLyricsView(APIView):
    """Mes copies corrigées, et les paroles que je peux corriger pour tous."""

    permission_classes = [IsAuthenticated]

    @extend_schema(responses=MyLyricsSerializer)
    def get(self, request):
        editable = Resource.objects.none()
        if request.user.can_publish:
            editable = Resource.objects.filter(kind=Kind.LYRICS, status=Status.PUBLISHED)
            if not request.user.is_administrator:
                editable = editable.filter(contributor=request.user)
        copies = LyricsCopy.objects.filter(member=request.user)
        data = {"copies": copies, "editable": editable.values_list("pk", flat=True)}
        return Response(MyLyricsSerializer(data).data)


class MyCopyView(APIView):
    """Ma version de ces paroles. Elle ne change rien pour les autres."""

    permission_classes = [IsAuthenticated]

    @extend_schema(request=CopySerializer, responses=CopySerializer)
    def put(self, request, pk):
        visible = WorkVersion.objects.filter(resources__status=Status.PUBLISHED).distinct()
        version = get_object_or_404(visible, pk=pk)
        form = CopySerializer(data=request.data)
        form.is_valid(raise_exception=True)
        copy, _ = LyricsCopy.objects.update_or_create(
            version=version, member=request.user, defaults=form.validated_data
        )
        return Response(CopySerializer(copy).data)

    @extend_schema(request=None, responses={204: None})
    def delete(self, request, pk):
        LyricsCopy.objects.filter(version=pk, member=request.user).delete()
        return Response(status=204)


class CopyListView(generics.ListAPIView):
    """Pour l'administrateur : les versions personnelles de tous les membres."""

    permission_classes = [IsAdministrator]
    serializer_class = AdminCopySerializer
    pagination_class = Pagination
    queryset = (
        LyricsCopy.objects.select_related("version__work", "member")
        .prefetch_related("version__resources")
        .order_by("-updated_at", "id")
    )


class CopyDetailView(APIView):
    permission_classes = [IsAdministrator]

    @extend_schema(request=CopySerializer, responses=AdminCopySerializer)
    @transaction.atomic
    def patch(self, request, pk):
        copy = get_object_or_404(LyricsCopy.objects.select_for_update(), pk=pk)
        form = CopySerializer(copy, data=request.data, partial=True)
        form.is_valid(raise_exception=True)
        before = {name: getattr(copy, name) for name in form.validated_data}
        copy = form.save()
        record(request.user, "edit_copy", copy, before, form.validated_data)
        return Response(AdminCopySerializer(copy).data)

    @extend_schema(request=None, responses={204: None})
    @transaction.atomic
    def delete(self, request, pk):
        copy = get_object_or_404(LyricsCopy.objects.select_for_update(), pk=pk)
        before = {name: getattr(copy, name) for name in WORDS}
        record(request.user, "delete_copy", copy, {**before, "member": str(copy.member_id)})
        copy.delete()
        return Response(status=204)


class CopyPublishView(APIView):
    """La version d'un membre devient celle de tous."""

    permission_classes = [IsAdministrator]

    @extend_schema(request=None, responses=ResourceSerializer)
    @transaction.atomic
    def post(self, request, pk):
        copy = get_object_or_404(LyricsCopy.objects.select_for_update(), pk=pk)
        words = {name: getattr(copy, name) for name in WORDS}
        if known := _lyrics_of(copy.version):
            resource = services.edit(known.pk, request.user, **words)
        else:
            contribution, _ = services.publish(
                request.user,
                copy.pk,
                kind=Kind.LYRICS,
                work=copy.version.work,
                version=copy.version,
                similar_choice="DISTINCT",
                **words,
            )
            resource = contribution.resource
        copy.delete()
        return Response(ResourceSerializer(resource).data)


def _edits():
    # Le journal garde aussi les corrections d'un nom ou d'une langue.
    return AuditLog.objects.filter(
        action="edit", object_type="resource", after__has_any_keys=list(WORDS)
    )


class LyricsEditListView(generics.ListAPIView):
    """Pour l'administrateur : les corrections faites pour tous."""

    permission_classes = [IsAdministrator]
    serializer_class = LyricsEditSerializer
    pagination_class = Pagination
    queryset = _edits().select_related("actor").order_by("-created_at", "-id")

    def get_serializer(self, page=(), **kwargs):
        ids = [entry.object_id for entry in page]
        context = kwargs.pop("context", None) or self.get_serializer_context()
        context["resources"] = Resource.objects.select_related("version__work").in_bulk(ids)
        return LyricsEditSerializer(page, context=context, **kwargs)


class LyricsEditUndoView(APIView):
    """Remet le texte d'avant. Le journal garde la correction et son retrait."""

    permission_classes = [IsAdministrator]

    @extend_schema(request=None, responses=ResourceSerializer)
    @transaction.atomic
    def post(self, request, pk):
        entry = get_object_or_404(_edits(), pk=pk)
        resource = get_object_or_404(Resource.objects.select_for_update(), pk=entry.object_id)
        if any(getattr(resource, name) != value for name, value in entry.after.items()):
            raise ValidationError("Ces paroles ont encore changé depuis. Annule d'abord la suite.")
        resource = services.edit(resource.pk, request.user, **entry.before)
        return Response(ResourceSerializer(resource).data)
