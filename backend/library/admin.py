from django.contrib import admin

from common.text import normalize

from .models import Category, Resource, VoicePart, Work, WorkAlias, WorkVersion


class NoDelete:
    def has_delete_permission(self, request, obj=None):
        return False


class AccentFreeSearch:
    def get_search_results(self, request, queryset, search_term):
        return super().get_search_results(request, queryset, normalize(search_term))


@admin.register(Category)
class CategoryAdmin(NoDelete, admin.ModelAdmin):
    list_display = ["label", "position", "is_hidden"]
    list_editable = ["position", "is_hidden"]


class AliasInline(admin.TabularInline):
    model = WorkAlias
    extra = 0


class VersionInline(NoDelete, admin.TabularInline):
    model = WorkVersion
    extra = 0


@admin.register(VoicePart)
class VoicePartAdmin(NoDelete, admin.ModelAdmin):
    list_display = ["label", "code", "parent", "position"]
    list_select_related = ["parent"]

    def formfield_for_foreignkey(self, db_field, request, **kwargs):
        if db_field.name == "parent":
            kwargs["queryset"] = VoicePart.objects.filter(parent=None)
        return super().formfield_for_foreignkey(db_field, request, **kwargs)


@admin.register(Work)
class WorkAdmin(AccentFreeSearch, NoDelete, admin.ModelAdmin):
    list_display = ["title", "author", "composer", "category"]
    list_filter = ["category"]
    list_select_related = ["category"]
    search_fields = ["search_text"]
    inlines = [AliasInline, VersionInline]


@admin.register(Resource)
class ResourceAdmin(AccentFreeSearch, NoDelete, admin.ModelAdmin):
    """Consultation. Statut et doublons se traitent par l'API, qui les journalise."""

    list_display = ["version", "kind", "voice", "status", "contributor", "published_at"]
    list_filter = ["status", "kind", "voice", "district"]
    list_select_related = ["version__work", "voice", "contributor"]
    search_fields = ["version__work__search_text"]

    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False
