from django import forms
from django.contrib import admin

from .models import ApostolicField, Community, District, Flock, Ministry


class StructureAdmin(admin.ModelAdmin):
    search_fields = ["name"]
    list_filter = ["is_archived"]

    def has_delete_permission(self, request, obj=None):
        return False


@admin.register(ApostolicField)
class ApostolicFieldAdmin(StructureAdmin):
    list_display = ["name", "is_archived"]


@admin.register(District)
class DistrictAdmin(StructureAdmin):
    list_display = ["name", "field", "is_archived"]
    list_filter = ["field", "is_archived"]
    list_select_related = ["field"]


@admin.register(Flock)
class FlockAdmin(StructureAdmin):
    list_display = ["name", "district", "is_archived"]
    list_filter = ["district", "is_archived"]
    list_select_related = ["district"]


class CommunityForm(forms.ModelForm):
    """Un seul choix pour la place : on ne peut pas mélanger deux districts."""

    place = forms.ChoiceField(
        label="rattachée à",
        help_text="Une bergerie, ou directement un district s'il n'a pas de bergerie.",
    )

    class Meta:
        model = Community
        fields = ["name", "is_archived"]

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        current = self.instance
        if current.district_id:
            self.fields["place"].initial = str(current.flock_id or current.district_id)
        self.places = {}
        groups = {}
        districts = District.objects.select_related("field").prefetch_related("flocks")
        for district in districts.order_by("field__name", "name"):
            choices = groups.setdefault(district.field.name, [])
            if not district.is_archived or district.pk == current.district_id:
                self.places[str(district.pk)] = (district, None)
                choices.append((str(district.pk), f"{district} (sans bergerie)"))
            for flock in district.flocks.all():
                archived = district.is_archived or flock.is_archived
                if not archived or flock.pk == current.flock_id:
                    self.places[str(flock.pk)] = (district, flock)
                    choices.append((str(flock.pk), f"{district} › {flock}"))
        self.fields["place"].choices = [("", "---------"), *groups.items()]

    def clean(self):
        data = super().clean()
        if data.get("name") and data.get("place"):
            self.instance.name = data["name"]
            self.instance.district, self.instance.flock = self.places[data["place"]]
            # Django ne contrôle pas seul un champ absent du formulaire.
            self.instance.validate_constraints()
        return data


@admin.register(Community)
class CommunityAdmin(StructureAdmin):
    form = CommunityForm
    fields = ["name", "place", "is_archived"]
    list_display = ["name", "district", "flock", "is_archived"]
    list_filter = ["district", "is_archived"]
    list_select_related = ["district", "flock"]


@admin.register(Ministry)
class MinistryAdmin(StructureAdmin):
    list_display = ["label", "position", "is_archived"]
    list_editable = ["position"]
    search_fields = ["label"]
