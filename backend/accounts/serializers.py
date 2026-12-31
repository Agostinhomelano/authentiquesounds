from django.contrib.auth import password_validation
from django.core.exceptions import ValidationError as DjangoValidationError
from rest_framework import serializers

from organizations.models import Community, Ministry

from . import services
from .models import LeaderRequest, Level, Role, RoleChange, Sex, User, normalize_phone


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
        fields = ["nom", "postnom", "prenom", "sex", "voice", "phone", "community", "ministry"]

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
    leader_request = serializers.BooleanField(
        required=False, help_text="Demande à être dirigeant. Le compte reste choriste."
    )

    class Meta(ProfileSerializer.Meta):
        fields = ["email", "password", "leader_request", *ProfileSerializer.Meta.fields]

    def validate(self, attrs):
        attrs = super().validate(attrs)
        profile = {k: v for k, v in attrs.items() if k not in ("password", "leader_request")}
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
    leads = serializers.CharField(default=None, allow_null=True, help_text="Structure dirigée.")
    photo = serializers.CharField(source="photo_url", allow_null=True)

    class Meta:
        model = User
        fields = [
            "id", "email", "email_verified", "phone", "nom", "postnom", "prenom", "sex",
            "voice", "role", "level", "leads", "photo", "community", "ministry", "is_active",
            "created_at",
        ]  # fmt: skip
        read_only_fields = fields

    def get_email_verified(self, user) -> bool:
        return user.email_verified_at is not None


class RoleChangeSerializer(serializers.ModelSerializer):
    changed_by = serializers.CharField(source="changed_by.__str__")

    class Meta:
        model = RoleChange
        fields = ["old_role", "new_role", "level", "reason", "changed_by", "created_at"]


class UserDetailSerializer(UserSerializer):
    role_changes = RoleChangeSerializer(many=True)

    class Meta(UserSerializer.Meta):
        fields = [*UserSerializer.Meta.fields, "role_changes"]
        read_only_fields = fields


class ChangeRoleSerializer(serializers.Serializer):
    role = serializers.ChoiceField(Role.choices)
    level = serializers.ChoiceField(
        Level.choices, required=False, help_text="Pour un dirigeant. Par défaut : sa communauté."
    )
    reason = serializers.CharField(max_length=300, min_length=3)


class AskSerializer(serializers.ModelSerializer):
    class Meta:
        model = LeaderRequest
        fields = ["message", "status", "reason", "created_at", "decided_at"]
        read_only_fields = ["status", "reason", "created_at", "decided_at"]


class RefuseSerializer(serializers.Serializer):
    reason = serializers.CharField(max_length=300, required=False, allow_blank=True)


class LeaderRequestSerializer(serializers.ModelSerializer):
    """Ce qu'il faut pour reconnaître la personne. Ni e-mail, ni téléphone."""

    user = serializers.UUIDField(source="user_id")
    name = serializers.CharField(source="user.__str__")
    photo = serializers.CharField(source="user.photo_url", allow_null=True)
    ministry = serializers.CharField(source="user.ministry.label", default=None)
    community = serializers.CharField(source="user.community.name", default=None)
    flock = serializers.CharField(source="user.community.flock.name", default=None)
    district = serializers.CharField(source="user.community.district.name", default=None)

    class Meta:
        model = LeaderRequest
        fields = [
            "id", "user", "name", "photo", "ministry", "community", "flock", "district",
            "message", "created_at",
        ]  # fmt: skip


class ApplicantSerializer(serializers.ModelSerializer):
    """Tout ce que la personne a déclaré, pour vérifier qui elle est avant de répondre."""

    community = CommunityDetailSerializer()
    ministry = MinistryDetailSerializer()
    photo = serializers.CharField(source="photo_url", allow_null=True)

    class Meta:
        model = User
        fields = [
            "id", "nom", "postnom", "prenom", "sex", "voice", "email", "phone", "photo",
            "community", "ministry", "created_at",
        ]  # fmt: skip
        read_only_fields = fields


class LeaderRequestDetailSerializer(serializers.ModelSerializer):
    user = ApplicantSerializer()
    past = AskSerializer(many=True, help_text="Ses demandes déjà acceptées ou refusées.")

    class Meta:
        model = LeaderRequest
        fields = ["id", "message", "created_at", "user", "past"]


class PhotoSerializer(serializers.Serializer):
    file = serializers.FileField()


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


class VerifyEmailSerializer(CodeSerializer):
    device = serializers.ChoiceField(services.Device.choices, required=False, default="")


class LoginSerializer(serializers.Serializer):
    device = serializers.ChoiceField(services.Device.choices, required=False, default="")
    email = serializers.EmailField()
    password = serializers.CharField(write_only=True, max_length=128, trim_whitespace=False)


class ChangePasswordSerializer(serializers.Serializer):
    current_password = serializers.CharField(write_only=True, max_length=128, trim_whitespace=False)
    password = serializers.CharField(write_only=True, max_length=128, trim_whitespace=False)


class RefreshSerializer(serializers.Serializer):
    refresh = serializers.CharField()
    access = serializers.CharField(read_only=True)
    device = serializers.ChoiceField(
        services.Device.choices, required=False, default="", write_only=True
    )

    def validate(self, attrs):
        return services.renew(attrs["refresh"], attrs["device"])


class LogoutSerializer(serializers.Serializer):
    refresh = serializers.CharField(write_only=True)

    def validate(self, attrs):
        services.log_out(attrs["refresh"])
        return {}


class TokensSerializer(serializers.Serializer):
    access = serializers.CharField()
    refresh = serializers.CharField()
