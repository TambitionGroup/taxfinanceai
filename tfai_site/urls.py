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
    path("companies/new/", views.company_new, name="company_new"),
    path("invitations/accept/", views.accept_invitation, name="accept_invitation"),
    path("c/<uuid:company_id>/", views.company_home, name="company_home"),
    path("c/<uuid:company_id>/invitations/", views.invite, name="invite"),
    path("c/<uuid:company_id>/members/<int:membership_id>/", views.change_membership, name="change_membership"),
]
