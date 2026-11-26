from django.contrib.auth import views as auth_views
from django.urls import path

from exceptions import views as exception_views
from sources import views as source_views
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
    # B-04 sources (FC-02.01, 02.03, 02.05)
    path("c/<uuid:company_id>/sources/", source_views.source_list, name="source_list"),
    path("c/<uuid:company_id>/sources/<uuid:source_id>/", source_views.source_detail, name="source_detail"),
    path("c/<uuid:company_id>/sources/<uuid:source_id>/download", source_views.source_download, name="source_download"),
    path("c/<uuid:company_id>/sources/<uuid:source_id>/state", source_views.source_state, name="source_state"),
    # B-08 exceptions and history (FC-09.02, 09.04)
    path("c/<uuid:company_id>/exceptions/", exception_views.exception_list, name="exception_list"),
    path("c/<uuid:company_id>/exceptions/<uuid:exception_id>/resolve", exception_views.exception_resolve,
         name="exception_resolve"),
    path("c/<uuid:company_id>/exceptions/raise", exception_views.exception_raise, name="exception_raise"),
    path("c/<uuid:company_id>/history/", exception_views.history, name="history"),
]
