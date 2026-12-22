import json
import os
import sys

import django

os.environ.setdefault("DJANGO_SETTINGS_MODULE", "pretix.settings")
django.setup()

from django.db import transaction  # noqa: E402
from django_scopes import scopes_disabled  # noqa: E402
from pretix.base.models import Organizer, Team  # noqa: E402
from pretix.base.permissions import (  # noqa: E402
    get_all_event_permissions,
    get_all_organizer_permissions,
)
from pretix_oidc.models import OIDCTeamAssignmentRule  # noqa: E402

with open(sys.argv[1]) as f:
    data = json.load(f)

# entries without ":" are legacy names that are not stored on the team
valid = {
    "limit_event_permissions": {p for p in get_all_event_permissions() if ":" in p},
    "limit_organizer_permissions": {
        p for p in get_all_organizer_permissions() if ":" in p
    },
}
for org in data["organizers"]:
    for t in org["teams"]:
        for field, allowed in valid.items():
            unknown = set(t["permissions"][field]) - allowed
            if unknown:
                sys.exit(
                    f"pretix-oidc: unknown permissions {sorted(unknown)} for team "
                    f"'{t['name']}' of organizer '{org['slug']}'"
                )

with scopes_disabled(), transaction.atomic():
    keep = set()
    for org in data["organizers"]:
        organizer, _ = Organizer.objects.get_or_create(
            slug=org["slug"], defaults={"name": org["name"]}
        )
        if organizer.name != org["name"]:
            organizer.name = org["name"]
            organizer.save()

        for t in org["teams"]:
            team, _ = Team.objects.update_or_create(
                organizer=organizer, name=t["name"], defaults=t["permissions"]
            )
            for group in t["groups"]:
                rule, _ = OIDCTeamAssignmentRule.objects.get_or_create(
                    team=team, attribute=data["attribute"], value=group
                )
                keep.add(rule.pk)

    OIDCTeamAssignmentRule.objects.exclude(pk__in=keep).delete()
