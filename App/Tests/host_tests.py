# Pipe protocol tests for the native app's engine (App/Host.ps1) against StubExchange.ps1.
# Started by App/Tests/run-tests.sh; no real tenant is contacted.
import json, subprocess, sys
MARK = "\x1eXA:"
data_dir, workspace = sys.argv[1], sys.argv[2]   # workspace holds throwaway copies of the workbooks
import os
engine_exe = os.environ.get("XA_ENGINE_EXE")   # Windows CI: the test build of ExchangeAdmin.exe hosts the engine itself
cmd = ([engine_exe, "--engine", "--data", data_dir, "--workspace", workspace, "--stub", os.path.abspath("App/Tests/StubExchange.ps1")] if engine_exe else
       ["pwsh", "-NoProfile", "-Command", f". ./App/Tests/StubExchange.ps1; & ./App/Host.ps1 -DataPath '{data_dir}' -WorkspaceRoot '{workspace}'"])
p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1, encoding="utf-8")
n = 0
def call(cmd, args=None, raw=None):
    global n; n += 1
    p.stdin.write((raw if raw is not None else json.dumps({"id": n, "cmd": cmd, "args": args or {}})) + "\n"); p.stdin.flush()
    events = []
    for line in p.stdout:
        if not line.startswith(MARK): continue
        m = json.loads(line[len(MARK):])
        if m["id"] == 0 and "event" in m: continue
        if "event" in m: events.append(m["event"]); continue
        return m, events
problems = 0
def check(name, ok, detail=""):
    global problems
    print(("✅ " if ok else "❌ ") + name, detail)
    if not ok: problems += 1

r, _ = call("operations"); check("catalog over the pipe", r["ok"] and len(r["data"]) == 38, len(r["data"]))
pro = sorted(o["Id"] for o in r["data"] if o.get("Pro"))
check("Pro tasks are exactly the troubleshooting and advanced areas", len(pro) == 10 and all(o["Category"] in ("Mail troubleshooting", "Advanced management") for o in r["data"] if o.get("Pro")), pro)
r, ev = call("run", {"op": "dl-add-members", "dryRun": True, "pairs": [{"user": "bob@contoso.com", "target": "ops@contoso.com"}], "options": {}})
check("run streams events, then replies", r["ok"] and [e["type"] for e in ev][0] == "start" and ev[-1]["type"] == "done", [e["type"] for e in ev])
r, _ = call("run", {"op": "nope"}); check("unknown operation refused", not r["ok"], r.get("error"))
r, _ = call("bogus"); check("unknown command refused", not r["ok"], r.get("error"))
r, _ = call("open", {"what": "/etc/passwd"}); check("open accepts fixed keywords only", not r["ok"], r.get("error"))
r, _ = call("workbook", {"source": "distro"}); before = len(r["data"]["pairs"]) if r["ok"] else -1
r, _ = call("clear-workbook", {"source": "distro"})
check("clear-workbook empties the copy and keeps a backup", r["ok"] and r["data"]["backup"].endswith(".xlsx"), r.get("data") or r.get("error"))
r, _ = call("workbook", {"source": "distro"}); check("workbook has no rows afterwards", r["ok"] and len(r["data"]["pairs"]) == 0, f"{before} → {len(r['data']['pairs'])}")
messy = 'Team list\n\nFull Name,Work Email,Distribution List\n"Doe, Jane",Jane.Doe@Contoso.com,ops@contoso.com; finance@contoso.com\nBob,BOB@contoso.com,ops@contoso.com\nBob,bob@contoso.com,it@contoso.com\nNo Email,,ops@contoso.com\n'
r, _ = call("import-preview", {"text": messy})
st = r["data"]["stats"] if r["ok"] else {}
check("import finds the header under a title row and maps columns", r["ok"] and r["data"]["mapping"]["UserEmail"] == 1 and r["data"]["mapping"]["DistributionGroup1"] == 2, r.get("data", {}).get("mapping") or r.get("error"))
check("import merges people, lower-cases and splits groups", st.get("people") == 2 and st.get("noEmail") == 1 and r["data"]["rows"][1]["DistributionGroup2"] == "it@contoso.com", st)
r, _ = call("import-workbook", {"text": messy, "mode": "append"})
check("import writes rows into the workbook copy", r["ok"] and r["data"]["imported"] == 2, r.get("data") or r.get("error"))
r, _ = call("workbook", {"source": "distro"}); check("imported rows load as pairs", r["ok"] and len(r["data"]["pairs"]) == 4, len(r["data"]["pairs"]) if r["ok"] else r.get("error"))
r, _ = call("import-preview", {"text": messy, "mode": "append"}); check("re-importing the same data adds nobody", r["ok"] and r["data"]["stats"]["rows"] == 0 and r["data"]["stats"]["alreadyInWorkbook"] == 2, r["data"]["stats"] if r["ok"] else r.get("error"))
r, _ = call("import-workbook", {"text": messy, "mode": "append"}); check("re-import is refused with a clear message", not r["ok"] and "already in the workbook" in r.get("error", ""), r.get("error"))
r, _ = call("import-preview", {"path": "/etc/hosts.xls"}); check("import refuses unsupported files", not r["ok"], r.get("error"))
r, _ = call("clear-workbook", {"source": "../../etc"}); check("clear-workbook accepts fixed keywords only", not r["ok"], r.get("error"))
r, _ = call(None, raw="not json"); check("malformed line answered, engine keeps running", not r["ok"])
r, _ = call("status"); check("still serving after bad input", r["ok"])
p.stdin.close(); p.wait(timeout=60)
check("closing the pipe stops the engine", p.returncode == 0, f"exit {p.returncode}")
print("problems:", problems)
sys.exit(1 if problems else 0)
