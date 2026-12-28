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


@admin.register(Community)
class CommunityAdmin(StructureAdmin):
    list_display = ["name", "district", "flock", "is_archived"]
    list_filter = ["district", "is_archived"]
    list_select_related = ["district", "flock"]


@admin.register(Ministry)
class MinistryAdmin(StructureAdmin):
    list_display = ["label", "position", "is_archived"]
    list_editable = ["position"]
    search_fields = ["label"]
