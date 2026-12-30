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

from .models import ListKind, SongList, SongListItem
from .serializers import MAX_FAVORITES, MAX_SONGS, SongListSerializer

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
        else:
            seen &= ~Q(kind=ListKind.FAVORITE)
        return SongList.objects.filter(seen).select_related("owner").prefetch_related("items")

    def perform_create(self, serializer):
        if key := serializer.validated_data.get("id"):
            known = SongList.objects.filter(pk=key).first()
            if known and known.owner_id == self.request.user.pk:
                serializer.instance = known  # la première réponse s'était perdue
                return
            if known:
                raise ValidationError({"id": "Ce numéro est déjà pris."})
        if self.request.user.song_lists.exclude(kind=ListKind.FAVORITE).count() >= MAX_LISTS:
            raise ValidationError(f"Tu as déjà {MAX_LISTS} listes.")
        serializer.save(owner=self.request.user)


@extend_schema(request=None, responses=SongListSerializer)
class SongListWorkView(APIView):
    """Ajouter ou retirer un seul chant. Recommencer ne change rien."""

    permission_classes = [IsAuthenticated]

    @staticmethod
    def _add(song_list, work):
        get_object_or_404(Work.objects.published(), pk=work)
        items = song_list.items
        if items.filter(work=work).exists():
            return
        most = MAX_FAVORITES if song_list.kind == ListKind.FAVORITE else MAX_SONGS
        if items.count() >= most:
            raise ValidationError(f"Une liste a {most} chants au plus.")
        last = items.aggregate(last=Max("position"))["last"]
        position = 0 if last is None else last + 1
        SongListItem.objects.create(song_list=song_list, work_id=work, position=position)

    def _answer(self, request, song_list):
        return Response(SongListSerializer(song_list, context={"request": request}).data)

    @transaction.atomic
    def put(self, request, pk, work):
        mine = SongList.objects.select_for_update().filter(owner=request.user)
        song_list = get_object_or_404(mine, pk=pk)
        self._add(song_list, work)
        return self._answer(request, song_list)

    def delete(self, request, pk, work):
        song_list = get_object_or_404(SongList, pk=pk, owner=request.user)
        song_list.items.filter(work=work).delete()
        return self._answer(request, song_list)


@extend_schema(request=None, responses=SongListSerializer)
class FavoriteView(SongListWorkView):
    """Le cœur : aimer un chant, ou ne plus l'aimer. La liste se crée toute seule."""

    @transaction.atomic
    def put(self, request, work):
        favorites = self._favorites(request)
        self._add(favorites, work)
        return self._answer(request, favorites)

    @transaction.atomic
    def delete(self, request, work):
        favorites = self._favorites(request)
        favorites.items.filter(work=work).delete()
        return self._answer(request, favorites)

    @staticmethod
    def _favorites(request):
        made, _ = SongList.objects.get_or_create(
            owner=request.user, kind=ListKind.FAVORITE, defaults={"title": "Favoris"}
        )
        return SongList.objects.select_for_update().get(pk=made.pk)
