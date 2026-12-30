from django.db import transaction
from rest_framework import serializers

from library.models import Work

from .models import ListKind, SongList, SongListItem

MAX_SONGS = 200
MAX_FAVORITES = 1000


class SongListSerializer(serializers.ModelSerializer):
    id = serializers.UUIDField(
        required=False,
        help_text="Choisi par l'appareil : envoyer deux fois la même liste n'en crée qu'une.",
    )
    works = serializers.ListField(
        child=serializers.UUIDField(),
        required=False,
        write_only=True,
        max_length=MAX_SONGS,
        help_text="Tous les chants de la liste, dans l'ordre.",
    )
    owner = serializers.StringRelatedField()
    mine = serializers.SerializerMethodField()

    class Meta:
        model = SongList
        fields = ["id", "kind", "title", "date", "is_shared", "owner", "mine", "works"]

    def get_mine(self, song_list) -> bool:
        return song_list.owner_id == self.context["request"].user.pk

    def to_representation(self, song_list):
        works = [str(item.work_id) for item in song_list.items.all()]
        if song_list.kind == ListKind.FAVORITE:
            works.reverse()  # le dernier aimé d'abord
        return {**super().to_representation(song_list), "works": works}

    def validate_works(self, ids):
        if len(set(ids)) != len(ids):
            raise serializers.ValidationError("Un chant est présent deux fois.")
        if Work.objects.filter(pk__in=ids).count() != len(ids):
            raise serializers.ValidationError("Un de ces chants n'existe plus.")
        return ids

    def validate(self, attrs):
        def value(name, default=None):
            return attrs.get(name, getattr(self.instance, name, default))

        if self.instance and attrs.get("kind", self.instance.kind) != self.instance.kind:
            raise serializers.ValidationError({"kind": "Le type d'une liste ne change pas."})
        if value("kind") == ListKind.FAVORITE:
            raise serializers.ValidationError({"kind": "Les favoris se remplissent avec le cœur."})
        if value("kind", ListKind.PLAYLIST) == ListKind.PLAYLIST:
            if value("is_shared") or value("date"):
                raise serializers.ValidationError("Une playlist est personnelle et sans date.")
        if attrs.get("is_shared") and not self.context["request"].user.can_publish:
            raise serializers.ValidationError(
                {"is_shared": "Seul un dirigeant peut montrer une liste à tous les membres."}
            )
        return attrs

    @transaction.atomic
    def create(self, data):
        works = data.pop("works", [])
        song_list = super().create(data)
        self._fill(song_list, works)
        return song_list

    @transaction.atomic
    def update(self, song_list, data):
        data.pop("id", None)
        works = data.pop("works", None)
        song_list = super().update(song_list, data)
        if works is not None:
            song_list.items.all().delete()
            self._fill(song_list, works)
        return song_list

    @staticmethod
    def _fill(song_list, works):
        SongListItem.objects.bulk_create(
            SongListItem(song_list=song_list, work_id=pk, position=i) for i, pk in enumerate(works)
        )
        # Une lecture faite avant ce changement ne vaut plus.
        getattr(song_list, "_prefetched_objects_cache", {}).clear()
