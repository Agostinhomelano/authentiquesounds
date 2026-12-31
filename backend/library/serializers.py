from django.urls import reverse
from drf_spectacular.utils import extend_schema_field
from rest_framework import serializers

from organizations.serializers import CleanModelSerializer

from .models import Category, Kind, Resource, ResourceFile, VoicePart, Work, WorkVersion


class CategorySerializer(CleanModelSerializer):
    class Meta:
        model = Category
        fields = ["id", "label", "position", "is_hidden"]


class VoicePartSerializer(CleanModelSerializer):
    parent = serializers.SlugRelatedField(
        "code", queryset=VoicePart.objects.all(), allow_null=True, required=False
    )

    class Meta:
        model = VoicePart
        fields = ["id", "code", "label", "position", "parent"]


class ResourceFileSerializer(serializers.ModelSerializer):
    mime = serializers.CharField(source="media.mime")
    size = serializers.IntegerField(source="media.size")
    sha256 = serializers.CharField(source="media.sha256")
    duration_ms = serializers.IntegerField(source="media.duration_ms", allow_null=True)
    page_count = serializers.IntegerField(source="media.page_count", allow_null=True)
    url = serializers.SerializerMethodField()

    class Meta:
        model = ResourceFile
        fields = ["page_no", "mime", "size", "sha256", "duration_ms", "page_count", "url"]

    def get_url(self, file) -> str:
        return reverse("resource-file", args=[file.resource_id, file.page_no])


class ResourceSerializer(serializers.ModelSerializer):
    voice = serializers.CharField(source="voice.code", default=None, allow_null=True)
    voice_label = serializers.CharField(source="voice.label", default=None, allow_null=True)
    voice_family = serializers.CharField(source="voice.family", default=None, allow_null=True)
    voice_position = serializers.IntegerField(
        source="voice.position", default=None, allow_null=True
    )
    files = ResourceFileSerializer(many=True)
    contributor = serializers.SerializerMethodField()

    class Meta:
        model = Resource
        fields = [
            "id", "version", "kind", "scope", "voice", "voice_label", "voice_family",
            "voice_position", "label", "performers", "text", "language",
            "translation", "translation_language",
            "cues", "sync_group_id", "status", "published_at", "files", "contributor",
            "row_version",
        ]  # fmt: skip

    @extend_schema_field(
        {
            "type": "object",
            "properties": {
                "name": {"type": "string"},
                "ministry": {"type": "string", "nullable": True},
                "community": {"type": "string", "nullable": True},
                "district": {"type": "string", "nullable": True},
            },
        }
    )
    def get_contributor(self, resource):
        # Jamais l'e-mail ni le téléphone.
        return {
            "name": str(resource.contributor),
            # L'adresse seulement : elle ne répond qu'aux membres connectés.
            "photo": resource.contributor.photo_url,
            "ministry": resource.ministry.label if resource.ministry else None,
            "community": resource.community.name if resource.community else None,
            "district": resource.district.name if resource.district else None,
        }


class WorkSerializer(serializers.ModelSerializer):
    """Résumé pour les listes : ce qui existe, sans les fichiers."""

    category = serializers.CharField(source="category.label", default=None, allow_null=True)
    version_count = serializers.SerializerMethodField()
    audio = serializers.SerializerMethodField()
    score = serializers.SerializerMethodField()
    has_lyrics = serializers.SerializerMethodField()
    cover = serializers.SerializerMethodField(help_text="Vide : aucune image. Change avec elle.")

    class Meta:
        model = Work
        fields = [
            "id", "title", "author", "composer", "category", "version_count", "audio", "score",
            "has_lyrics", "cover", "row_version",
        ]  # fmt: skip

    def get_cover(self, work) -> str:
        if work.cover is None:
            return ""
        return f"{reverse('work-cover', args=[work.pk])}?v={work.cover.sha256[:16]}"

    def _published(self, work):
        return [r for version in work.versions.all() for r in version.published]

    def _voices(self, work, kind):
        resources = [r for r in self._published(work) if r.kind == kind]
        order = {r.voice.code: r.voice.position for r in resources if r.voice}
        found = {r.voice.code if r.voice else "FULL" for r in resources}
        return sorted(found, key=lambda code: order.get(code, 0))

    def get_version_count(self, work) -> int:
        return sum(1 for version in work.versions.all() if version.published)

    def get_audio(self, work) -> list[str]:
        return self._voices(work, Kind.AUDIO)

    def get_score(self, work) -> list[str]:
        return self._voices(work, Kind.SCORE)

    def get_has_lyrics(self, work) -> bool:
        return any(r.kind == Kind.LYRICS for r in self._published(work))


class ChangesQuerySerializer(serializers.Serializer):
    since = serializers.IntegerField(min_value=0, max_value=2**63 - 1, default=0)


class VersionSerializer(serializers.ModelSerializer):
    resources = ResourceSerializer(source="published", many=True)

    class Meta:
        model = WorkVersion
        fields = ["id", "label", "is_original", "key_signature", "arranger", "resources"]


class WorkDetailSerializer(WorkSerializer):
    aliases = serializers.SlugRelatedField("title", many=True, read_only=True)
    versions = serializers.SerializerMethodField()

    class Meta(WorkSerializer.Meta):
        fields = [*WorkSerializer.Meta.fields, "description", "aliases", "versions"]

    @extend_schema_field(VersionSerializer(many=True))
    def get_versions(self, work):
        return VersionSerializer([v for v in work.versions.all() if v.published], many=True).data


class ChangesSerializer(serializers.Serializer):
    seq = serializers.IntegerField(help_text="À garder, et à renvoyer dans `since`.")
    more = serializers.BooleanField(help_text="Il en reste : redemander avec le nouveau `seq`.")
    reset = serializers.BooleanField(help_text="Numéro inconnu : vider le catalogue du téléphone.")
    works = WorkDetailSerializer(many=True)
    removed = serializers.ListField(child=serializers.UUIDField())
