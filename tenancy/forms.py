from django import forms

from .models import ROLE_CHOICES

# Role choices are exactly OWNER, USER, CPA (T01-13); no other value validates.


class CreateCompanyForm(forms.Form):
    MODES = [("SELF", "My own company (I become Owner)"), ("CPA_CLIENT", "CPA client (Owner pending)")]
    legal_name = forms.CharField(max_length=200)
    mode = forms.ChoiceField(choices=MODES)
    owner_email = forms.EmailField(required=False, help_text="Required for a CPA client: the intended first Owner.")

    def clean(self):
        data = super().clean()
        if data.get("mode") == "CPA_CLIENT" and not data.get("owner_email"):
            self.add_error("owner_email", "Required for a CPA client.")
        return data


class InviteForm(forms.Form):
    email = forms.EmailField()
    role = forms.ChoiceField(choices=ROLE_CHOICES)


class AcceptInvitationForm(forms.Form):
    token = forms.CharField(max_length=128, strip=True)
