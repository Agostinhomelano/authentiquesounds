import uuid

from drf_spectacular.utils import OpenApiParameter, extend_schema, extend_schema_view
from rest_framework import mixins, viewsets
from rest_framework.exceptions import ValidationError

from common.permissions import IsAdministratorOrReadOnly

from . import serializers
from .models import ApostolicField, Community, District, Flock, Ministry


class StructureViewSet(
    mixins.ListModelMixin,
    mixins.RetrieveModelMixin,
    mixins.CreateModelMixin,
    mixins.UpdateModelMixin,
    viewsets.GenericViewSet,
):
    """Lecture publique, car l'inscription en a besoin. Écriture réservée à l'administrateur.

    Aucune suppression : on archive avec is_archived.
    """

    permission_classes = [IsAdministratorOrReadOnly]
    http_method_names = ["get", "post", "patch", "head", "options"]
    parents: tuple[str, ...] = ()

    def get_queryset(self):
        queryset = super().get_queryset()
        user = self.request.user
        is_admin = user.is_authenticated and user.is_administrator
        if self.action == "list" and not (
            is_admin and self.request.query_params.get("archived") == "true"
        ):
            queryset = queryset.filter(is_archived=False)
        if self.action == "list":
            for name in self.parents:
                if value := self.request.query_params.get(name):
                    try:
                        queryset = queryset.filter(**{name: uuid.UUID(value)})
                    except ValueError as error:
                        raise ValidationError({name: "Identifiant invalide."}) from error
        return queryset


ARCHIVED = OpenApiParameter(
    "archived", bool, description="Inclure les éléments archivés (administrateur)."
)


def documented(*parents):
    """Déclare les filtres d'une liste, pour le code et pour la documentation."""

    def wrap(view):
        view.parents = parents
        filters = [OpenApiParameter(name, uuid.UUID) for name in parents]
        return extend_schema_view(list=extend_schema(parameters=[*filters, ARCHIVED]))(view)

    return wrap


@documented()
class ApostolicFieldViewSet(StructureViewSet):
    queryset = ApostolicField.objects.all()
    serializer_class = serializers.ApostolicFieldSerializer


@documented("field")
class DistrictViewSet(StructureViewSet):
    queryset = District.objects.all()
    serializer_class = serializers.DistrictSerializer


@documented("district")
class FlockViewSet(StructureViewSet):
    queryset = Flock.objects.all()
    serializer_class = serializers.FlockSerializer


@documented("district", "flock")
class CommunityViewSet(StructureViewSet):
    queryset = Community.objects.all()
    serializer_class = serializers.CommunitySerializer


@documented()
class MinistryViewSet(StructureViewSet):
    queryset = Ministry.objects.all()
    serializer_class = serializers.MinistrySerializer
