#!/usr/bin/env python3
"""Prepares App Store Connect for a TestFlight upload. Needs ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY (text of the .p8).

  appstore.py register   registers the two app IDs, checks the app record, sets up the internal test group
  appstore.py team       prints the team ID
The log of this public repository must stay free of names and addresses: print neither."""
import json, os, sys, time, urllib.error, urllib.parse, urllib.request
import jwt

APP = "com.johankoller.MeetingNotes.mobile"


def call(method, path, body=None):
    token = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"].strip(), "iat": int(time.time()), "exp": int(time.time()) + 600, "aud": "appstoreconnect-v1"},
                       os.environ["ASC_KEY"].strip(), algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"].strip()})
    r = urllib.request.Request("https://api.appstoreconnect.apple.com/v1/" + path, method=method, data=json.dumps({"data": body}).encode() if body else None,
                               headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(r, timeout=60) as f:
            return json.loads(f.read() or b"{}").get("data")
    except urllib.error.HTTPError as e:
        errors = json.loads(e.read() or b"{}").get("errors", [])
        raise RuntimeError(f"{method} {path.split('?')[0]}: {e.code} " + "; ".join(x.get("code", "") + " " + x.get("title", "") for x in errors)) from None


def find(kind, **filters):
    return call("GET", kind + "?" + urllib.parse.urlencode({f"filter[{k}]": v for k, v in filters.items()} | {"limit": 200}))


def app_id(identifier, name):
    found = [b for b in find("bundleIds", identifier=identifier) if b["attributes"]["identifier"] == identifier]   # the filter matches prefixes too
    return found[0] if found else call("POST", "bundleIds", {"type": "bundleIds", "attributes": {"identifier": identifier, "name": name, "platform": "IOS"}})


def register():
    main = app_id(APP, "MeetingNotes mobile")
    app_id(APP + ".widget", "MeetingNotes mobile widget")
    enabled = {c["attributes"]["capabilityType"] for c in call("GET", f"bundleIds/{main['id']}/bundleIdCapabilities")}
    if "ICLOUD" not in enabled:
        call("POST", "bundleIdCapabilities", {"type": "bundleIdCapabilities", "attributes": {
            "capabilityType": "ICLOUD", "settings": [{"key": "ICLOUD_VERSION", "options": [{"key": "XCODE_6"}]}]},
            "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": main["id"]}}}})
    print("::notice title=App IDs::registered")
    apps = [a for a in find("apps", bundleId=APP) if a["attributes"]["bundleId"] == APP]
    if not apps:
        sys.exit("::error title=App record::missing. Create the app in App Store Connect, then run this job again.")
    print("::notice title=App record::found")
    try:
        testers(apps[0]["id"])
    except RuntimeError as e:   # can also be done by hand in App Store Connect
        print(f"::warning title=Test group::{e}")


def testers(app):
    groups = [g for g in find("betaGroups", app=app) if g["attributes"]["isInternalGroup"]]
    group = groups[0] if groups else call("POST", "betaGroups", {"type": "betaGroups", "attributes": {
        "name": "Me", "isInternalGroup": True, "hasAccessToAllBuilds": True}, "relationships": {"app": {"data": {"type": "apps", "id": app}}}})
    if call("GET", f"betaGroups/{group['id']}/betaTesters?limit=1"):
        return
    owner = next(u["attributes"] for u in call("GET", "users?limit=200") if "ACCOUNT_HOLDER" in u["attributes"]["roles"])
    call("POST", "betaTesters", {"type": "betaTesters", "attributes": {"email": owner["username"], "firstName": owner["firstName"], "lastName": owner["lastName"]},
                                 "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": group["id"]}]}}})
    print("::notice title=Test group::ready")


if sys.argv[1] == "register":
    register()
else:
    print(app_id(APP, "MeetingNotes mobile")["attributes"]["seedId"])
