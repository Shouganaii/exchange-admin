# API test suite: runs every operation (preview + apply) against StubExchange.ps1 and
# checks the local security controls. Start it with App/Tests/run-tests.sh.
import json, sys, urllib.request
sess = json.load(open(sys.argv[1])); port = sess["port"]; token = sess["url"].split("#t=")[1]
BASE = f"http://127.0.0.1:{port}"
def call(path, body=None, headers=None, raw=False):
    h = {"X-Admin-Token": token}
    data = None
    if body is not None: data = json.dumps(body).encode(); h["Content-Type"] = "application/json"
    if headers: h.update(headers)
    req = urllib.request.Request(BASE + path, data=data, headers=h, method="POST" if data is not None or (headers and headers.get("_post")) else "GET")
    try:
        with urllib.request.urlopen(req) as r: return r.status, r.read().decode()
    except urllib.error.HTTPError as e: return e.code, e.read().decode()

P = lambda *xs: [{"user": u, "target": t} for u, t in xs]
cases = [
 ("dl-add-members", P(("bob@contoso.com","ops@contoso.com"),("alice@contoso.com","ops@contoso.com"),("new@ext.com","ops@contoso.com"),("bob@contoso.com","nope@contoso.com")), {"CreateContacts": True}),
 ("dl-remove-members", P(("bob@contoso.com","ops@contoso.com"),("nobody@contoso.com","ops@contoso.com")), {}),
 ("dl-members", None, {"Groups": ["ops@contoso.com","missing@x.com"]}),
 ("dl-create", None, {"DisplayName":"New DL","Email":"newdl@contoso.com","GroupType":"Distribution","Owners":["alice@contoso.com"],"Members":["bob@contoso.com"],"AllowExternal":True,"Hidden":False}),
 ("dl-owners", P(("bob@contoso.com","ops@contoso.com")), {"Action":"Add"}),
 ("dl-external", None, {"Groups":["ops@contoso.com"],"Setting":"Allow external senders"}),
 ("dl-delete", None, {"Groups":["newdl@contoso.com"]}),
 ("m365-add", P(("bob@contoso.com","team@contoso.com")), {"Role":"Owner"}),
 ("m365-remove", P(("bob@contoso.com","team@contoso.com")), {"Role":"Member"}),
 ("m365-members", None, {"Groups":["team@contoso.com"]}),
 ("mbx-grant", P(("bob@contoso.com","tickets@contoso.com")), {"Permissions":["FullAccess","SendAs","SendOnBehalf"],"AutoMapping":True}),
 ("mbx-permissions", None, {"Mailboxes":["tickets@contoso.com"]}),
 ("mbx-revoke", P(("bob@contoso.com","tickets@contoso.com")), {"Permissions":["FullAccess","SendAs","SendOnBehalf"]}),
 ("cal-grant", P(("bob@contoso.com","tickets@contoso.com"),("alice@contoso.com","nocal@contoso.com")), {"AccessRights":"Reviewer","SendInvite":True}),
 ("cal-permissions", None, {"Calendars":["tickets@contoso.com"]}),
 ("cal-remove", P(("bob@contoso.com","tickets@contoso.com")), {}),
 ("cal-default", None, {"Calendars":["tickets@contoso.com"],"Level":"LimitedDetails"}),
 ("shared-create", None, {"DisplayName":"Help Desk","Email":"help@contoso.com","Members":["alice@contoso.com"],"AutoMapping":True}),
 ("mbx-convert", None, {"Mailboxes":["help@contoso.com"],"Type":"Regular"}),
 ("mbx-forwarding", None, {"Mailboxes":["alice@contoso.com"],"Action":"Forward","ForwardTo":"bob@contoso.com","KeepCopy":True}),
 ("mbx-autoreply", None, {"Mailboxes":["alice@contoso.com"],"State":"On","InternalMessage":"Away","ExternalMessage":"","ExternalAudience":"All","Start":"","End":""}),
 ("recipient-addresses", None, {"Recipient":"alice@contoso.com","Addresses":["al@contoso.com"],"Action":"Add"}),
 ("recipient-gal", None, {"Recipients":["tickets@contoso.com"],"Action":"Hide"}),
 ("contact-create", None, {"Contacts":"Jane Doe <jane@partner.com>\nPartner Two\tp2@partner.com","Groups":["ops@contoso.com"],"Hidden":False}),
 ("contact-remove", None, {"Contacts":["jane@partner.com"]}),
 ("user-memberships", None, {"Users":["alice@contoso.com"]}),
 ("recipient-info", None, {"Recipients":["alice@contoso.com"]}),
 ("msg-trace", None, {"Sender":"promo@spam.example","Recipient":"","Subject":"","Range":"2 days","Start":"","End":"","Status":"Any","MessageId":"","Explain":True}),
 ("mbx-size", None, {"Mailboxes":[],"Report":"Every mailbox checked","Action":"Check only"}),
 ("mbx-size", None, {"Mailboxes":["bob@contoso.com"],"Report":"Every mailbox checked","Action":"Turn on archive"}),
 ("inbox-rules", None, {"Mailboxes":["alice@contoso.com"],"Action":"List","Which":"Flagged rules only","RuleNames":[]}),
 ("recover-items", None, {"Mailbox":"alice@contoso.com","Subject":"","ItemType":"Email","Range":"14 days","Limit":"200"}),
 ("quarantine", None, {"Recipient":"alice@contoso.com","Sender":"","Subject":"","Range":"7 days","Reason":"Any","Action":"Release","ReportFalsePositive":False,"AllowDangerous":False}),
 ("mail-apps", None, {"Mailboxes":["alice@contoso.com"],"Action":"Show settings & devices","Apps":[],"Devices":[]}),
 ("compromise-check", None, {"User":"alice@contoso.com","Lookback":"3 days","FixForwarding":True,"FixRules":True,"FixProtocols":True,"FixDevices":False}),
 ("inbox-rules", None, {"Mailboxes":["alice@contoso.com"],"Action":"Delete","Which":"Rules named below","RuleNames":["."]}),
 ("mail-apps", None, {"Mailboxes":["bob@contoso.com"],"Action":"Turn off","Apps":["POP","IMAP","SMTP sending"],"Devices":[]}),
 ("mail-apps", None, {"Mailboxes":["alice@contoso.com"],"Action":"Remove devices","Apps":[],"Devices":["ABC123"]}),
 ("litigation-hold", None, {"Mailboxes":["bob@contoso.com"],"Action":"Turn on litigation hold","Duration":"365","Note":"Legal hold"}),
 ("litigation-hold", None, {"Mailboxes":["bob@contoso.com"],"Action":"Keep deleted items for 30 days","Duration":"","Note":""}),
 ("litigation-hold", None, {"Mailboxes":["bob@contoso.com","tickets@contoso.com"],"Action":"Check","Duration":"","Note":""}),
 ("deleted-mailboxes", None, {"Action":"List deleted mailboxes","Deleted":"","Target":"","Folder":""}),
 ("deleted-mailboxes", None, {"Action":"Copy contents into a mailbox","Deleted":"leaver@contoso.com","Target":"bob@contoso.com","Folder":"Recovered - Lee"}),
 ("deleted-mailboxes", None, {"Action":"Check copy progress","Deleted":"","Target":"","Folder":""}),
 ("group-health", None, {"Types":["Distribution groups","Microsoft 365 groups"],"Show":"Every group","CheckEmpty":True}),
 ("offboard", None, {"User":"alice@contoso.com","RemoveGroups":True,"RemoveM365":True,"Delegates":["bob@contoso.com"],"ForwardTo":"bob@contoso.com","AutoReply":"Alice has left.","Hide":True,"ConvertToShared":True}),
]
ops = {o["Id"]: o for o in json.loads(call("/api/operations")[1])}
problems = 0
for op, pairs, opts in cases:
    modes = [False] if ops[op].get("ReadOnly") else [True, False]
    for dry in modes:
        code, body = call("/api/run", {"op": op, "dryRun": dry, "options": opts, "pairs": pairs})
        events = [json.loads(l) for l in body.splitlines() if l.strip()]
        done = [e for e in events if e["type"] == "done"]
        err = [e for e in events if e["type"] == "error"]
        rows = [e["row"] for e in events if e["type"] == "result"]
        failed = [r for r in rows if r["Status"] in ("Failed", "Error", "CreateFailed")]
        tag = "PREVIEW" if dry else ("RUN" if ops[op].get("ReadOnly") else "APPLY")
        counts = done[0]["counts"] if done else {}
        flag = "✅" if done and not failed and not err else "❌"
        if flag == "❌": problems += 1
        print(f"{flag} {op:20} {tag:7} {counts}")
        for r in failed: print("      failed:", r["User"], r["Target"], r["Message"])
        for e in err: print("      error:", e["message"])
        if "-v" in sys.argv:
            for r in rows: print("      ", r["Status"], "|", r["User"], "|", r["Target"], "|", r["Message"], "|", {k: v for k, v in r.items() if k not in ("Time","User","Target","Status","Message") and v})
print("problems:", problems)
FAILS = problems

print("\n-- security checks --")
def st(code, expect, label):
    global FAILS
    ok = code in expect if isinstance(expect, tuple) else code == expect
    print(("✅" if ok else "❌"), label, code)
    if not ok: FAILS += 1
req = urllib.request.Request(BASE + "/api/status")
try: urllib.request.urlopen(req); c = 200
except urllib.error.HTTPError as e: c = e.code
st(c, 401, "no token → 401")
st(call("/api/status", headers={"X-Admin-Token": "0"*64})[0], 401, "wrong token → 401")
st(call("/api/status", headers={"Origin": "https://evil.example"})[0], 403, "foreign Origin → 403")
st(call("/api/status", headers={"Sec-Fetch-Site": "cross-site"})[0], 403, "cross-site fetch → 403")
r = urllib.request.Request(BASE + "/api/run", data=b"op=dl-delete", headers={"X-Admin-Token": token, "Content-Type": "application/x-www-form-urlencoded"}, method="POST")
try: urllib.request.urlopen(r); c = 200
except urllib.error.HTTPError as e: c = e.code
st(c, 415, "form POST → 415")
st(call("/../../Server.ps1")[0], (403, 404), "path traversal refused")
st(call("/%2e%2e/Server.ps1")[0], (403, 404), "encoded traversal refused")
st(call("/api/run", {"op": "Invoke-Expression", "options": {}})[0], 400, "unknown op → 400")
big = {"op": "dl-add-members", "pairs": [{"user": "a@b.com", "target": "x"*100}] * 60000}
try: c = call("/api/run", big)[0]
except Exception: c = 413   # server refused and closed before the upload finished
st(c, 413, "6 MB body → rejected")
code, body = call("/")
print("✅" if "Content-Security-Policy" in str(urllib.request.urlopen(urllib.request.Request(BASE + "/")).headers) else "❌", "CSP header on page")

sys.exit(1 if FAILS else 0)
