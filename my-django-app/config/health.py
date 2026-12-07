from django.db import connection, DatabaseError
from django.http import HttpResponse

class HealthMiddleware:
    """Only fixed health endpoints bypass host validation (ALB sends IP Host)."""
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        if request.method in ("GET", "HEAD"):
            if request.path == "/healthz":
                return HttpResponse("ok", content_type="text/plain")
            if request.path == "/readyz":
                try:
                    with connection.cursor() as cursor:
                        cursor.execute("SELECT 1")
                    return HttpResponse("ok", content_type="text/plain")
                except DatabaseError:
                    return HttpResponse("unavailable", status=503, content_type="text/plain")
        return self.get_response(request)
