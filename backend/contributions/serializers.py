from rest_framework import serializers

from library.models import Category, Kind, Resource, Status, VoicePart, Work, WorkVersion
from library.serializers import ResourceSerializer

from .models import Contribution, Decision, DuplicateCandidate, Report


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
    version_label = serializers.CharField(max_length=120, required=False)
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
    files = serializers.ListField(child=serializers.FileField(), required=False, max_length=50)

    def validate(self, attrs):
        work, version = attrs.get("work"), attrs.get("version")
        if bool(work) == ("title" in attrs):
            raise serializers.ValidationError("Choisis un chant existant ou donne un titre.")
        if not work and (version or "version_label" in attrs):
            raise serializers.ValidationError({"version": "Un nouveau chant crée sa version."})
        if version and "version_label" in attrs:
            raise serializers.ValidationError({"version": "Choisis une version ou crée-en une."})
        if version and version.work_id != work.pk:
            raise serializers.ValidationError(
                {"version": "Cette version appartient à un autre chant."}
            )
        label = attrs.get("version_label")
        if label and work.versions.filter(label__iexact=label).exists():
            raise serializers.ValidationError(
                {"version_label": "Cette version existe déjà pour ce chant."}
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


class EditSerializer(serializers.ModelSerializer):
    text = serializers.CharField(max_length=20_000, required=False)

    class Meta:
        model = Resource
        fields = [
            "label", "performers", "text", "language", "translation", "translation_language",
        ]  # fmt: skip


class SheetsSerializer(serializers.Serializer):
    files = serializers.ListField(child=serializers.FileField(), allow_empty=False, max_length=100)


class CoverSerializer(serializers.Serializer):
    file = serializers.FileField()


class StatusSerializer(serializers.Serializer):
    status = serializers.ChoiceField(choices=Status)
    reason = serializers.CharField(max_length=300)


class ReportSerializer(serializers.ModelSerializer):
    title = serializers.CharField(source="resource.version.work.title", read_only=True)
    reporter = serializers.StringRelatedField()

    class Meta:
        model = Report
        fields = ["id", "resource", "title", "reporter", "reason", "created_at", "resolved_at"]
        read_only_fields = ["resource", "resolved_at"]


class DuplicateSerializer(serializers.ModelSerializer):
    resource = ResourceSerializer()
    title = serializers.CharField(source="resource.version.work.title")
    matched_title = serializers.CharField(source="matched_work.title")
    matched_resource = ResourceSerializer(allow_null=True)

    class Meta:
        model = DuplicateCandidate
        fields = [
            "id", "title", "resource", "matched_work", "matched_title", "matched_resource",
            "score", "reasons", "decision", "decided_at",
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
