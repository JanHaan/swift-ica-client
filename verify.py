import subprocess as s, json,pathlib,sys
p=pathlib.Path(__file__).parent
repo="JanHaan/swift-ica-client"
sha="1bcfc1900b4dae24a399d2684cb5d0b87e35fe63"
run=sys.argv[1]
def gh(args,name,timeout=180):
 with (p/name).open("wb") as f:
  code=s.run(["gh","run",*args,"-R",repo],stdout=f,timeout=timeout).returncode
 (p/(name+".exit")).write_text(str(code)+"\n")
 return code
gh(["watch",run,"--interval","20","--exit-status"],"watch.log",1200)
assert gh(["view",run,"--json","headSha,status,conclusion,jobs,url"],"result.json")==0
r=json.loads((p/"result.json").read_text())
print(r["url"],r["headSha"],r["conclusion"],[(j["name"],j["conclusion"]) for j in r["jobs"]])
assert gh(["view",run,"--log"],"actions.log")==0
lines=[l for l in (p/"actions.log").read_text().splitlines() if "ClipboardFileWaitTests" in l or "Test run with" in l]
print(*lines,sep="\n")
assert r["headSha"]==sha and r["conclusion"]=="success" and any("Suite ClipboardFileWaitTests passed" in l for l in lines)
