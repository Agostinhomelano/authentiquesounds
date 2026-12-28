from rest_framework.permissions import SAFE_METHODS, BasePermission


class IsAdministrator(BasePermission):
    """Le rôle est relu en base à chaque requête, jamais dans le jeton."""

    message = "Cette action est réservée aux administrateurs."

    def has_permission(self, request, view):
        return bool(request.user.is_authenticated and request.user.is_administrator)


class IsAdministratorOrReadOnly(IsAdministrator):
    def has_permission(self, request, view):
        return request.method in SAFE_METHODS or super().has_permission(request, view)


class IsLeader(BasePermission):
    """Dirigeant ou administrateur."""

    message = "Seul un dirigeant peut publier."

    def has_permission(self, request, view):
        user = request.user
        return bool(user.is_authenticated and user.can_publish)
