from django import forms

# FSD 1.0 FU-35 (D-04): one user, one role. The invitation, acceptance and role forms were removed; a new company
# always makes the user its Owner.


class CreateCompanyForm(forms.Form):
    legal_name = forms.CharField(max_length=200)
