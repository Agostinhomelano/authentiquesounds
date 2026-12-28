from django import forms
from django.contrib import admin
from django.contrib.auth.models import Group
from django.db import transaction
from django.http import HttpResponseRedirect
from rest_framework.exceptions import ValidationError as ApiValidationError

from . import services
from .models import Role, RoleChange, User

admin.site.unregister(Group)  # les droits viennent du rôle, pas des groupes


class UserForm(forms.ModelForm):
    new_role = forms.ChoiceField(label="rôle", choices=Role)
    role_reason = forms.CharField(
        label="motif du changement de rôle", max_length=300, required=False
    )

    class Meta:
        model = User
        fields = ["nom", "postnom", "prenom", "sex", "phone", "community", "ministry", "is_active"]

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.fields["new_role"].initial = self.instance.role

    def clean(self):
        data = super().clean()
        if data.get("new_role") != self.instance.role and not data.get("role_reason"):
            self.add_error("role_reason", "Indique le motif du changement.")
        return data


@admin.register(User)
class UserAdmin(admin.ModelAdmin):
    form = UserForm
    list_display = ["nom", "prenom", "email", "role", "community", "is_active"]
    list_filter = ["role", "is_active", "community__district"]
    list_select_related = ["community"]
    search_fields = ["nom", "postnom", "prenom", "email", "community__name"]
    autocomplete_fields = ["community"]
    readonly_fields = ["email", "email_verified_at", "created_at"]
    fields = [
        "email", "email_verified_at", "nom", "postnom", "prenom", "sex", "phone",
        "community", "ministry", "new_role", "role_reason", "is_active", "created_at",
    ]  # fmt: skip

    def has_add_permission(self, request):
        return False  # un compte se crée par l'inscription, avec un e-mail vérifié

    def has_delete_permission(self, request, obj=None):
        return False

    def changeform_view(self, request, object_id=None, form_url="", extra_context=None):
        # Une règle refusée annule tout l'enregistrement et s'affiche en haut de la page.
        try:
            with transaction.atomic():
                return super().changeform_view(request, object_id, form_url, extra_context)
        except ApiValidationError as error:
            detail = error.detail
            values = detail.values() if isinstance(detail, dict) else [detail]
            for messages in values:
                self.message_user(request, " ".join(map(str, messages)), level="ERROR")
            return HttpResponseRedirect(request.path)

    def save_model(self, request, obj, form, change):
        if "is_active" in form.changed_data and not obj.is_active:
            if obj.role == Role.ADMIN:
                services.ensure_not_last_admin(obj)
            services.close_sessions(obj)
        super().save_model(request, obj, form, change)
        if form.cleaned_data["new_role"] != obj.role:
            services.change_role(
                obj.pk,
                form.cleaned_data["new_role"],
                form.cleaned_data["role_reason"],
                request.user,
            )


@admin.register(RoleChange)
class RoleChangeAdmin(admin.ModelAdmin):
    list_display = ["user", "old_role", "new_role", "changed_by", "reason", "created_at"]
    list_select_related = ["user", "changed_by"]

    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False

    def has_delete_permission(self, request, obj=None):
        return False
