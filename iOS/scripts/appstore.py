#!/usr/bin/env python3
"""Prepares App Store Connect for a TestFlight upload. Needs ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY (text of the .p8).

  appstore.py register   registers the two app IDs, checks the app record, sets up the internal test group
  appstore.py team       prints the team ID
  appstore.py signing D  makes a distribution certificate and two profiles in folder D
  appstore.py revoke D   removes exactly those again (uploaded builds are not affected)
The log of this public repository must stay free of names and addresses: print neither."""
import base64, json, os, sys, time, urllib.error, urllib.parse, urllib.request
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
    for b in call("GET", f"builds?filter[app]={apps[0]['id']}&sort=-uploadedDate&limit=1"):
        print(f"::notice title=Newest build::{b['attributes']['version']} {b['attributes']['processingState']}")
    try:   # an upload Apple refused never becomes a build; the reason is only here and in a mail
        for u in call("GET", f"apps/{apps[0]['id']}/buildUploads?limit=3"):
            a = u["attributes"]
            print(f"::notice title=Upload {a.get('cfBundleVersion')}::{json.dumps(a.get('state'))[:1500]}")
    except RuntimeError as e:
        print(f"::warning title=Uploads::{e}")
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


def signing(folder):
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization as ser
    from cryptography.hazmat.primitives.asymmetric import rsa
    from cryptography.x509.oid import NameOID
    key = rsa.generate_private_key(65537, 2048)
    csr = x509.CertificateSigningRequestBuilder().subject_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "MeetingNotes CI")])).sign(key, hashes.SHA256())
    cert = call("POST", "certificates", {"type": "certificates", "attributes": {
        "certificateType": "DISTRIBUTION", "csrContent": csr.public_bytes(ser.Encoding.PEM).decode()}})
    made = ["certificates/" + cert["id"]]
    write(folder, "made.json", json.dumps(made).encode())   # at once: revoke must find it whatever happens next
    write(folder, "key.pem", key.private_bytes(ser.Encoding.PEM, ser.PrivateFormat.TraditionalOpenSSL, ser.NoEncryption()))
    write(folder, "cert.cer", base64.b64decode(cert["attributes"]["certificateContent"]))
    for file, identifier in (("app", APP), ("widget", APP + ".widget")):
        profile = call("POST", "profiles", {"type": "profiles", "attributes": {"name": f"MeetingNotes CI {file} {int(time.time())}", "profileType": "IOS_APP_STORE"},
                       "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": app_id(identifier, "MeetingNotes mobile")["id"]}},
                                         "certificates": {"data": [{"type": "certificates", "id": cert["id"]}]}}})
        made.insert(0, "profiles/" + profile["id"])
        write(folder, "made.json", json.dumps(made).encode())
        write(folder, file + ".mobileprovision", base64.b64decode(profile["attributes"]["profileContent"]))
        write(folder, file + ".uuid", profile["attributes"]["uuid"].encode())


def write(folder, name, data):
    with open(os.open(os.path.join(folder, name), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "wb") as f:
        f.write(data)


def revoke(folder):
    for path in json.load(open(os.path.join(folder, "made.json"))):
        call("DELETE", path)


command, *rest = sys.argv[1:]
if command == "team":
    print(app_id(APP, "MeetingNotes mobile")["attributes"]["seedId"])
else:
    {"register": register, "signing": signing, "revoke": revoke}[command](*rest)
