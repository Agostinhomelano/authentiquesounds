from django.core.exceptions import ValidationError as DjangoValidationError
from rest_framework import serializers

from .models import ApostolicField, Community, District, Flock, Ministry


class CleanModelSerializer(serializers.ModelSerializer):
    """Applique les règles du modèle, les mêmes que dans l'administration Django."""

    def validate(self, attrs):
        instance = self.Meta.model()
        if self.instance:
            for field in self.Meta.model._meta.concrete_fields:
                setattr(instance, field.attname, getattr(self.instance, field.attname))
            instance._state.adding = False
        for name, value in attrs.items():
            setattr(instance, name, value)
        try:
            instance.full_clean()
        except DjangoValidationError as error:
            raise serializers.ValidationError(serializers.as_serializer_error(error)) from error
        return attrs


class ApostolicFieldSerializer(CleanModelSerializer):
    class Meta:
        model = ApostolicField
        fields = ["id", "name", "is_archived"]


class DistrictSerializer(CleanModelSerializer):
    class Meta:
        model = District
        fields = ["id", "name", "field", "is_archived"]


class FlockSerializer(CleanModelSerializer):
    class Meta:
        model = Flock
        fields = ["id", "name", "district", "is_archived"]


class CommunitySerializer(CleanModelSerializer):
    """Donner une bergerie suffit : son district suit."""

    class Meta:
        model = Community
        fields = ["id", "name", "district", "flock", "is_archived"]
        extra_kwargs = {"district": {"required": False}}

    def validate(self, attrs):
        flock = attrs.get("flock")
        if "district" not in attrs:
            if flock:
                attrs["district"] = flock.district
            elif self.instance is None:
                raise serializers.ValidationError(
                    {"district": "Choisis un district ou une bergerie."}
                )
        elif "flock" not in attrs and self.instance and self.instance.flock:
            # Changer de district fait quitter la bergerie de l'ancien.
            if self.instance.flock.district_id != attrs["district"].pk:
                attrs["flock"] = None
        return super().validate(attrs)


class MinistrySerializer(CleanModelSerializer):
    class Meta:
        model = Ministry
        fields = ["id", "label", "position", "is_archived"]
