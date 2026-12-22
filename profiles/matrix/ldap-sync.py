"""Sync LDAP group members into Matrix rooms.

Members of a room's LDAP groups get a Matrix account @<uid>:<server> (created
in advance, linked to the OIDC login via the entryUUID) and are joined to the
room. Everyone else is kicked from it, except the bot and exempt users.

Usage: ldap-sync.py <config.json> [--dry-run]
Needs LDAP_PASSWORD and MATRIX_TOKEN in the environment.
"""

import json
import os
import re
import ssl
import sys
import urllib.error
import urllib.parse
import urllib.request

from ldap3 import BASE, SUBTREE, Connection, Server, Tls
from ldap3.core.exceptions import LDAPNoSuchObjectResult
from ldap3.utils.conv import escape_filter_chars

LOCALPART = re.compile(r"^[a-z0-9._=/+-]+$")

errors = 0


def log(msg):
    print(msg, flush=True)


def error(msg):
    global errors
    errors += 1
    print(f"ERROR: {msg}", file=sys.stderr, flush=True)


class SyncError(Exception):
    pass


class MatrixError(Exception):
    def __init__(self, status, body):
        super().__init__(f"HTTP {status}: {body}")
        self.status = status


class Matrix:
    def __init__(self, url, token):
        self.url = url.rstrip("/")
        self.token = token

    def request(self, method, path, body=None):
        data = None if body is None else json.dumps(body).encode()
        req = urllib.request.Request(
            self.url + path,
            data=data,
            method=method,
            headers={
                "Authorization": f"Bearer {self.token}",
                "Content-Type": "application/json",
            },
        )
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                return json.load(resp)
        except urllib.error.HTTPError as e:
            raise MatrixError(e.code, e.read().decode(errors="replace")) from None


def q(value):
    return urllib.parse.quote(value, safe="")


class Directory:
    """Reads groups and people from LDAP, caching people by DN."""

    def __init__(self, cfg, password):
        tls = Tls(validate=ssl.CERT_REQUIRED, ca_certs_file=cfg["caFile"])
        server = Server(cfg["uri"], use_ssl=cfg["uri"].startswith("ldaps://"), tls=tls)
        self.conn = Connection(
            server,
            user=cfg["bindDn"],
            password=password,
            auto_bind=True,
            raise_exceptions=True,
            read_only=True,
        )
        self.group_base = cfg["groupBaseDn"]
        self.people = {}

    def entries(self):
        return [r for r in self.conn.response if r["type"] == "searchResEntry"]

    def group_members(self, cn):
        """DNs of the group's direct members (as StuMV counts them)."""
        self.conn.search(
            self.group_base,
            "(&(|(objectClass=groupOfUniqueNames)(objectClass=groupOfURLs))"
            f"(cn={escape_filter_chars(cn)}))",
            SUBTREE,
            attributes=["uniqueMember"],
        )
        found = self.entries()
        if len(found) != 1:
            raise SyncError(f"group {cn}: found {len(found)} entries below {self.group_base}")
        return found[0]["attributes"].get("uniqueMember", [])

    def person(self, dn):
        """uid, cn, mail and entryUUID of a member, None if it is no person."""
        if dn not in self.people:
            try:
                self.conn.search(
                    dn, "(objectClass=*)", BASE, attributes=["uid", "cn", "mail", "entryUUID"]
                )
                attrs = self.entries()[0]["attributes"]
            except LDAPNoSuchObjectResult:
                log(f"skipping dangling member {dn}")
                attrs = {}

            def first(name):
                value = attrs.get(name) or None
                return value[0] if isinstance(value, list) else value

            uid = first("uid")
            self.people[dn] = uid and {
                "uid": uid,
                "name": first("cn") or uid,
                "mail": first("mail"),
                "uuid": first("entryUUID"),
            }
        return self.people[dn]


def ensure_account(matrix, cfg, mxid, person, dry_run):
    """True if the account exists, is active and is linked to the person's OIDC login."""
    external_id = {"auth_provider": cfg["authProvider"], "external_id": person["uuid"]}
    try:
        user = matrix.request("GET", f"/_synapse/admin/v2/users/{q(mxid)}")
    except MatrixError as e:
        if e.status != 404:
            raise
        user = None

    if user is None:
        log(f"creating {mxid}")
        if not dry_run:
            body = {"displayname": person["name"], "external_ids": [external_id]}
            if person["mail"]:
                body["threepids"] = [{"medium": "email", "address": person["mail"]}]
            matrix.request("PUT", f"/_synapse/admin/v2/users/{q(mxid)}", body)
        return True

    if user.get("deactivated"):
        error(f"{mxid} is deactivated, not joining")
        return False
    if external_id not in user.get("external_ids", []):
        error(f"{mxid} exists, but is not linked to {person['uuid']} ({cfg['authProvider']}), not joining")
        return False
    return True


def sync_room(matrix, cfg, room, room_cfg, desired, accounts, dry_run):
    room_id = room
    if room.startswith("#"):
        room_id = matrix.request("GET", f"/_matrix/client/v3/directory/room/{q(room)}")["room_id"]

    state = matrix.request("GET", f"/_synapse/admin/v1/rooms/{q(room_id)}/state")["state"]
    membership = {
        ev["state_key"]: ev["content"].get("membership")
        for ev in state
        if ev["type"] == "m.room.member"
    }
    if membership.get(cfg["botUser"]) != "join":
        raise SyncError(f"{room}: {cfg['botUser']} is not in the room")

    present = {u for u, m in membership.items() if m in ("join", "invite", "knock")}
    joined = {u for u, m in membership.items() if m == "join"}
    keep = desired | set(cfg["exempt"]) | set(room_cfg["exempt"]) | {cfg["botUser"]}

    for mxid in sorted(desired - joined):
        if not accounts.get(mxid):
            continue
        log(f"{room}: joining {mxid}")
        if not dry_run:
            try:
                matrix.request("POST", f"/_synapse/admin/v1/join/{q(room_id)}", {"user_id": mxid})
            except MatrixError as e:
                error(f"{room}: joining {mxid}: {e}")

    for mxid in sorted(present - keep):
        log(f"{room}: kicking {mxid} ({membership[mxid]})")
        if not dry_run:
            try:
                matrix.request(
                    "POST",
                    f"/_matrix/client/v3/rooms/{q(room_id)}/kick",
                    {"user_id": mxid, "reason": "Nicht in den LDAP-Gruppen des Raums"},
                )
            except MatrixError as e:
                error(f"{room}: kicking {mxid}: {e}")


def main():
    args = sys.argv[1:]
    dry_run = "--dry-run" in args
    args = [a for a in args if a != "--dry-run"]
    if len(args) != 1:
        sys.exit(__doc__)
    with open(args[0]) as f:
        cfg = json.load(f)
    if dry_run:
        log("dry run, nothing is changed")

    directory = Directory(cfg["ldap"], os.environ["LDAP_PASSWORD"])
    matrix = Matrix(cfg["matrixUrl"], os.environ["MATRIX_TOKEN"])

    # LDAP first: a room whose groups can't be read completely is skipped,
    # so an LDAP problem never empties it.
    rooms = {}
    people = {}
    for room, room_cfg in sorted(cfg["rooms"].items()):
        try:
            desired = set()
            for group in room_cfg["groups"]:
                for dn in directory.group_members(group):
                    person = directory.person(dn)
                    if person is None:
                        continue
                    localpart = person["uid"].lower()
                    if not LOCALPART.match(localpart) or not person["uuid"]:
                        error(f"{group}: {dn} has an unusable uid or no entryUUID, skipping")
                        continue
                    mxid = f"@{localpart}:{cfg['serverName']}"
                    desired.add(mxid)
                    people[mxid] = person
            rooms[room] = desired
        except Exception as e:
            error(f"{room}: reading LDAP groups failed, room skipped: {e}")

    accounts = {}
    for mxid, person in sorted(people.items()):
        try:
            accounts[mxid] = ensure_account(matrix, cfg, mxid, person, dry_run)
        except Exception as e:
            error(f"{mxid}: {e}")

    for room, desired in rooms.items():
        try:
            sync_room(matrix, cfg, room, cfg["rooms"][room], desired, accounts, dry_run)
        except Exception as e:
            error(f"{room}: {e}")

    if errors:
        sys.exit(f"{errors} error(s)")


if __name__ == "__main__":
    main()
