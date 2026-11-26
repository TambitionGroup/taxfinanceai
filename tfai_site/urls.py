from django.contrib.auth import views as auth_views
from django.urls import path

from tenancy import views

# No django.contrib.admin route exists (FC-01.09, T01-12). No self-registration route.
urlpatterns = [
    path("", views.root, name="root"),
    path("healthz", views.healthz, name="healthz"),
    path("accounts/login/", auth_views.LoginView.as_view(), name="login"),
    path("accounts/logout/", auth_views.LogoutView.as_view(), name="logout"),
    path("companies/", views.companies, name="companies"),
    path("c/<uuid:company_id>/", views.company_home, name="company_home"),
]
