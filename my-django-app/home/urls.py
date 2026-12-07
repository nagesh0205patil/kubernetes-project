from django.urls import path

from . import views

urlpatterns = [
    path("", views.home, name="home"),
    path("api/signup/", views.SignupView.as_view(), name="api-signup"),
    path("api/login/", views.LoginView.as_view(), name="api-login"),
]
