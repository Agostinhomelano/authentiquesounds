from django.contrib.auth import password_validation
from django.core.exceptions import ValidationError as DjangoValidationError
from rest_framework import serializers

from organizations.models import Community, Ministry

from .models import Role, RoleChange, Sex, User, normalize_phone


def check_password_strength(password, user, field="password"):
    try:
        password_validation.validate_password(password, user)
    except DjangoValidationError as error:
        raise serializers.ValidationError({field: error.messages}) from error


class PhoneField(serializers.CharField):
    def to_internal_value(self, data):
        return normalize_phone(super().to_internal_value(data))


class ProfileSerializer(serializers.ModelSerializer):
    """Champs qu'un membre peut écrire lui-même. Le rôle n'en fait jamais partie."""

    phone = PhoneField(validators=User._meta.get_field("phone").validators)
    community = serializers.PrimaryKeyRelatedField(
        queryset=Community.objects.filter(is_archived=False)
    )
    ministry = serializers.PrimaryKeyRelatedField(
        queryset=Ministry.objects.filter(is_archived=False), required=False, allow_null=True
    )

    class Meta:
        model = User
        fields = ["nom", "postnom", "prenom", "sex", "phone", "community", "ministry"]

    def validate(self, attrs):
        sex = attrs.get("sex", getattr(self.instance, "sex", None))
        if sex == Sex.F:
            if attrs.get("ministry"):
                raise serializers.ValidationError(
                    {"ministry": "Un ministère n'est possible que pour un homme."}
                )
            attrs["ministry"] = None
        return attrs


class RegisterSerializer(ProfileSerializer):
    # Déclaré ici pour ne pas hériter du contrôle d'unicité, qui révélerait les comptes.
    email = serializers.EmailField(max_length=254)
    password = serializers.CharField(write_only=True, max_length=128, trim_whitespace=False)

    class Meta(ProfileSerializer.Meta):
        fields = ["email", "password", *ProfileSerializer.Meta.fields]

    def validate(self, attrs):
        attrs = super().validate(attrs)
        profile = {k: v for k, v in attrs.items() if k != "password"}
        check_password_strength(attrs["password"], User(**profile))
        return attrs


class CommunityDetailSerializer(serializers.ModelSerializer):
    district = serializers.CharField(source="district.name")
    field = serializers.CharField(source="district.field.name")
    flock = serializers.CharField(source="flock.name", default=None)
    # Identifiants : l'application s'en sert pour préremplir « Modifier mon compte ».
    flock_id = serializers.UUIDField(default=None)
    district_id = serializers.UUIDField()
    field_id = serializers.UUIDField(source="district.field_id")

    class Meta:
        model = Community
        fields = [
            "id", "name", "flock", "flock_id", "district", "district_id", "field", "field_id",
        ]  # fmt: skip


class MinistryDetailSerializer(serializers.ModelSerializer):
    class Meta:
        model = Ministry
        fields = ["id", "label"]


class UserSerializer(serializers.ModelSerializer):
    community = CommunityDetailSerializer()
    ministry = MinistryDetailSerializer()
    email_verified = serializers.SerializerMethodField()

    class Meta:
        model = User
        fields = [
            "id", "email", "email_verified", "phone", "nom", "postnom", "prenom", "sex",
            "role", "community", "ministry", "is_active", "created_at",
        ]  # fmt: skip
        read_only_fields = fields

    def get_email_verified(self, user) -> bool:
        return user.email_verified_at is not None


class RoleChangeSerializer(serializers.ModelSerializer):
    changed_by = serializers.CharField(source="changed_by.__str__")

    class Meta:
        model = RoleChange
        fields = ["old_role", "new_role", "reason", "changed_by", "created_at"]


class UserDetailSerializer(UserSerializer):
    role_changes = RoleChangeSerializer(many=True)

    class Meta(UserSerializer.Meta):
        fields = [*UserSerializer.Meta.fields, "role_changes"]
        read_only_fields = fields


class ChangeRoleSerializer(serializers.Serializer):
    role = serializers.ChoiceField(Role.choices)
    reason = serializers.CharField(max_length=300, min_length=3)


class EmailSerializer(serializers.Serializer):
    email = serializers.EmailField(max_length=254)


class ChallengeSerializer(serializers.Serializer):
    challenge_id = serializers.UUIDField()


class ChallengeResponseSerializer(ChallengeSerializer):
    detail = serializers.CharField()
    retry_after = serializers.IntegerField(help_text="Secondes avant un nouvel envoi possible.")


class CodeSerializer(ChallengeSerializer):
    code = serializers.RegexField(r"^\d{6}$", error_messages={"invalid": "6 chiffres attendus."})


class ResetPasswordSerializer(CodeSerializer):
    password = serializers.CharField(write_only=True, max_length=128, trim_whitespace=False)


class LoginSerializer(serializers.Serializer):
    email = serializers.EmailField()
    password = serializers.CharField(write_only=True, max_length=128, trim_whitespace=False)


class ChangePasswordSerializer(serializers.Serializer):
    current_password = serializers.CharField(write_only=True, max_length=128, trim_whitespace=False)
    password = serializers.CharField(write_only=True, max_length=128, trim_whitespace=False)


class TokensSerializer(serializers.Serializer):
    access = serializers.CharField()
    refresh = serializers.CharField()
