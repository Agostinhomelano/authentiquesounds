from rest_framework import serializers

from library.models import Category, Kind, Resource, Status, VoicePart, Work, WorkVersion
from library.serializers import ResourceSerializer
from media.streaming import listening_key

from .models import Contribution, Decision, DuplicateCandidate, Removal, Report


class PublishSerializer(serializers.Serializer):
    """Un envoi : une œuvre existante (`work`) ou nouvelle (`title`), et un seul contenu."""

    kind = serializers.ChoiceField(choices=Kind)
    work = serializers.PrimaryKeyRelatedField(queryset=Work.objects.all(), required=False)
    title = serializers.CharField(max_length=200, required=False)
    author = serializers.CharField(max_length=120, required=False, allow_blank=True)
    composer = serializers.CharField(max_length=120, required=False, allow_blank=True)
    description = serializers.CharField(max_length=2000, required=False, allow_blank=True)
    category = serializers.PrimaryKeyRelatedField(
        queryset=Category.objects.filter(is_hidden=False), required=False
    )
    version = serializers.PrimaryKeyRelatedField(queryset=WorkVersion.objects.all(), required=False)
    version_label = serializers.CharField(
        max_length=120, required=False, help_text="Créée si ce chant n'a pas de version de ce nom."
    )
    version_key = serializers.CharField(max_length=30, required=False, allow_blank=True)
    version_arranger = serializers.CharField(max_length=120, required=False, allow_blank=True)
    voice = serializers.SlugRelatedField("code", queryset=VoicePart.objects.all(), required=False)
    label = serializers.CharField(max_length=120, required=False, allow_blank=True)
    performers = serializers.CharField(max_length=200, required=False, allow_blank=True)
    text = serializers.CharField(max_length=20_000, required=False)
    language = serializers.CharField(max_length=30, required=False, allow_blank=True)
    translation = serializers.CharField(max_length=20_000, required=False, allow_blank=True)
    translation_language = serializers.CharField(max_length=30, required=False, allow_blank=True)
    similar_choice = serializers.ChoiceField(
        choices=["DISTINCT", "UNSURE"],
        required=False,
        help_text="Réponse à l'erreur similar_found.",
    )
    distinct_from = serializers.ListField(
        child=serializers.UUIDField(),
        required=False,
        max_length=10,
        help_text="Chants au titre proche déjà écartés. Un fichier identique pose encore question.",
    )
    rights = serializers.BooleanField(
        required=False, help_text="L'auteur déclare avoir le droit de partager. Gardé en preuve."
    )
    files = serializers.ListField(child=serializers.FileField(), required=False, max_length=50)

    def validate(self, attrs):
        work, version = attrs.get("work"), attrs.get("version")
        if bool(work) == ("title" in attrs):
            raise serializers.ValidationError("Choisis un chant existant ou donne un titre.")
        if not work and version:
            raise serializers.ValidationError({"version": "Un nouveau chant crée sa version."})
        if version and "version_label" in attrs:
            raise serializers.ValidationError({"version": "Choisis une version ou crée-en une."})
        if version and version.work_id != work.pk:
            raise serializers.ValidationError(
                {"version": "Cette version appartient à un autre chant."}
            )
        if attrs["kind"] == Kind.LYRICS:
            if "text" not in attrs:
                raise serializers.ValidationError({"text": "Écris les paroles."})
            if "voice" in attrs:
                raise serializers.ValidationError({"voice": "Les paroles n'ont pas de voix."})
        elif "text" in attrs:
            raise serializers.ValidationError({"text": "Le texte est réservé aux paroles."})
        elif attrs.get("translation") or attrs.get("translation_language"):
            raise serializers.ValidationError(
                {"translation": "La traduction est réservée aux paroles."}
            )
        return attrs

    def for_service(self):
        data = dict(self.validated_data)
        work_fields = ("title", "author", "composer", "description", "category")
        new_work = {k: data.pop(k) for k in work_fields if k in data}
        if "work" not in data:
            data["new_work"] = new_work
        names = {
            "label": "version_label",
            "key_signature": "version_key",
            "arranger": "version_arranger",
        }
        new_version = {k: data.pop(name) for k, name in names.items() if name in data}
        if "label" in new_version:
            data["new_version"] = new_version
        return data


class ContributionSerializer(serializers.ModelSerializer):
    resource = ResourceSerializer()
    work = serializers.UUIDField(source="resource.version.work_id")
    title = serializers.CharField(source="resource.version.work.title")

    class Meta:
        model = Contribution
        fields = ["id", "created_at", "work", "title", "resource"]


class SimilarSerializer(serializers.Serializer):
    work = serializers.UUIDField()
    title = serializers.CharField()
    score = serializers.FloatField()


class CuesSerializer(serializers.Serializer):
    lines = serializers.IntegerField(min_value=1, max_value=2000)
    at = serializers.ListField(
        child=serializers.ListField(
            child=serializers.IntegerField(min_value=0, max_value=86_400_000),
            min_length=2,
            max_length=2,
        ),
        allow_empty=False,
        max_length=2000,
        help_text="[millisecondes, numéro de ligne], dans l'ordre du chant.",
    )

    def validate(self, attrs):
        # Une correction partielle de la fiche n'autorise pas des repères partiels.
        if attrs.keys() != {"lines", "at"}:
            raise serializers.ValidationError("Il manque les lignes ou les moments.")
        times = [time for time, _ in attrs["at"]]
        if times != sorted(set(times)):
            raise serializers.ValidationError({"at": "Les moments doivent se suivre."})
        if any(line >= attrs["lines"] for _, line in attrs["at"]):
            raise serializers.ValidationError({"at": "Cette ligne n'existe pas."})
        return {"lines": attrs["lines"], "at": attrs["at"]}


class EditSerializer(serializers.ModelSerializer):
    text = serializers.CharField(max_length=20_000, required=False)
    voice = serializers.SlugRelatedField(
        "code",
        queryset=VoicePart.objects.all(),
        required=False,
        allow_null=True,
        help_text="Vide : le chœur complet.",
    )
    cues = CuesSerializer(required=False, help_text="Paroles calées sur cet audio.")

    class Meta:
        model = Resource
        fields = [
            "label", "performers", "text", "language", "translation", "translation_language",
            "voice", "cues",
        ]  # fmt: skip


class WorkEditSerializer(serializers.ModelSerializer):
    class Meta:
        model = Work
        fields = ["title", "author", "composer", "description", "category"]

    def validate_category(self, category):
        # Une catégorie masquée reste sur ses chants, mais ne se choisit plus.
        if category and category.is_hidden and category != self.instance.category:
            raise serializers.ValidationError("Cette catégorie n'est plus proposée.")
        return category


class RightsSerializer(serializers.Serializer):
    work = serializers.BooleanField(help_text="Modifier la fiche, ou supprimer le chant.")
    resources = serializers.ListField(
        child=serializers.UUIDField(), help_text="Contenus à modifier, remplacer ou supprimer."
    )


class RemovalSerializer(serializers.ModelSerializer):
    title = serializers.CharField(source="work.title")
    kind = serializers.CharField(
        source="resource.kind", default=None, allow_null=True, help_text="Vide : chant entier."
    )
    voice_label = serializers.CharField(
        source="resource.voice.label", default=None, allow_null=True
    )
    version_label = serializers.CharField(
        source="resource.version.label", default=None, allow_null=True
    )
    removed_by = serializers.StringRelatedField()

    class Meta:
        model = Removal
        fields = [
            "id", "work", "title", "resource", "kind", "voice_label", "version_label",
            "removed_by", "created_at", "restored_at",
        ]  # fmt: skip


class SheetsSerializer(serializers.Serializer):
    files = serializers.ListField(child=serializers.FileField(), allow_empty=False, max_length=100)


class ReplaceSerializer(SheetsSerializer):
    similar_choice = serializers.ChoiceField(
        choices=["DISTINCT"], required=False, help_text="Réponse à l'erreur similar_found."
    )


class CoverSerializer(serializers.Serializer):
    file = serializers.FileField()


class StatusSerializer(serializers.Serializer):
    status = serializers.ChoiceField(choices=Status)
    reason = serializers.CharField(max_length=300)


class ReportSerializer(serializers.ModelSerializer):
    work = serializers.UUIDField(source="resource.version.work_id", read_only=True)
    title = serializers.CharField(source="resource.version.work.title", read_only=True)
    kind = serializers.CharField(source="resource.kind", read_only=True)
    voice_label = serializers.CharField(
        source="resource.voice.label", default=None, allow_null=True, read_only=True
    )
    reporter = serializers.StringRelatedField()

    class Meta:
        model = Report
        fields = [
            "id", "resource", "work", "title", "kind", "voice_label", "reporter", "reason",
            "created_at", "resolved_at",
        ]  # fmt: skip
        read_only_fields = ["resource", "resolved_at"]


class SignedResourceSerializer(ResourceSerializer):
    """Un contenu en attente n'est pas public : ses adresses portent un laissez-passer."""

    def to_representation(self, resource):
        data = super().to_representation(resource)
        if resource.status != Status.PUBLISHED:
            key = listening_key(resource.pk)
            for file in data["files"]:
                file["url"] += f"?key={key}"
        return data


class VersionNameSerializer(serializers.ModelSerializer):
    class Meta:
        model = WorkVersion
        fields = ["id", "label"]


class DuplicateSerializer(serializers.ModelSerializer):
    resource = SignedResourceSerializer()
    work = serializers.UUIDField(source="resource.version.work_id")
    matched_versions = VersionNameSerializer(source="matched_work.versions", many=True)
    decided_by = serializers.StringRelatedField()
    title = serializers.CharField(source="resource.version.work.title")
    matched_title = serializers.CharField(source="matched_work.title")
    matched_resource = SignedResourceSerializer(allow_null=True)

    class Meta:
        model = DuplicateCandidate
        fields = [
            "id", "work", "title", "resource", "matched_work", "matched_title",
            "matched_versions", "matched_resource", "score", "reasons", "created_at", "decision",
            "decided_by", "decided_at",
        ]  # fmt: skip


class DecideSerializer(serializers.Serializer):
    decision = serializers.ChoiceField(choices=[c for c in Decision.choices if c[0] != "PENDING"])
    version = serializers.PrimaryKeyRelatedField(
        queryset=WorkVersion.objects.all(), required=False, help_text="Pour ATTACHED."
    )
    label = serializers.CharField(max_length=120, required=False, help_text="Pour NEW_VERSION.")

    def validate(self, attrs):
        if attrs["decision"] == Decision.NEW_VERSION and "label" not in attrs:
            raise serializers.ValidationError({"label": "Donne un nom à la nouvelle version."})
        return attrs
