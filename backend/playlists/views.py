from django.db import transaction
from django.db.models import Max, Q
from django.shortcuts import get_object_or_404
from drf_spectacular.utils import extend_schema
from rest_framework import viewsets
from rest_framework.exceptions import ValidationError
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from library.models import Work

from .models import SongList, SongListItem
from .serializers import MAX_SONGS, SongListSerializer

MAX_LISTS = 100


class SongListViewSet(viewsets.ModelViewSet):
    """Mes listes, et les activités montrées à tous. Seul l'auteur modifie."""

    permission_classes = [IsAuthenticated]
    http_method_names = ["get", "post", "patch", "delete", "head", "options"]
    serializer_class = SongListSerializer
    queryset = SongList.objects.none()

    def get_queryset(self):
        seen = Q(owner=self.request.user)
        if self.request.method in ("GET", "HEAD"):
            seen |= Q(is_shared=True, owner__is_active=True)
        return SongList.objects.filter(seen).select_related("owner").prefetch_related("items")

    def perform_create(self, serializer):
        if self.request.user.song_lists.count() >= MAX_LISTS:
            raise ValidationError(f"Tu as déjà {MAX_LISTS} listes.")
        serializer.save(owner=self.request.user)


@extend_schema(request=None, responses=SongListSerializer)
class SongListWorkView(APIView):
    """Ajouter ou retirer un seul chant. Recommencer ne change rien."""

    permission_classes = [IsAuthenticated]

    def _answer(self, request, song_list):
        return Response(SongListSerializer(song_list, context={"request": request}).data)

    @transaction.atomic
    def put(self, request, pk, work):
        mine = SongList.objects.select_for_update().filter(owner=request.user)
        song_list = get_object_or_404(mine, pk=pk)
        get_object_or_404(Work.objects.published(), pk=work)
        items = song_list.items
        if not items.filter(work=work).exists():
            if items.count() >= MAX_SONGS:
                raise ValidationError(f"Une liste a {MAX_SONGS} chants au plus.")
            last = items.aggregate(last=Max("position"))["last"]
            position = 0 if last is None else last + 1
            SongListItem.objects.create(song_list=song_list, work_id=work, position=position)
        return self._answer(request, song_list)

    def delete(self, request, pk, work):
        song_list = get_object_or_404(SongList, pk=pk, owner=request.user)
        song_list.items.filter(work=work).delete()
        return self._answer(request, song_list)
