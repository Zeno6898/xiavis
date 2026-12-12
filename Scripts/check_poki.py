"""Read-only xiavis vs Poki comparison. No checkout, build, push or source modification."""
from pathlib import Path
from datetime import datetime, timezone, timedelta
import argparse, collections, hashlib, json, os, re, subprocess, tempfile, urllib.request, zipfile

HERE = Path(__file__).resolve().parent
PROJECT = "JosssphZhou/poki"
URL = "https://github.com/" + PROJECT
HEX = r"[0-9a-f]{40}"
NOW = datetime.now(timezone(timedelta(hours=7)))
# Only paths already present in xiavis are candidates. New files are listed separately.
SCOPE = ("native/ios/", "native/ios-app/", "native/launcher/", "native/codex-voice/",
         "native/bridge/", "native/patches/", "deploy/cf-relay/", "desktop/core/", "config/")
PINNED = {"正式": ("app-0.5.3","99977e66148c5620f63b163eb128dc03434dd4a7"),
          "Beta": ("app-0.5.4-beta.1","794f2325079e43cf5602d40ab9d2987803773634"),
          "Pre-alpha": ("app-0.5.5-prealpha.3046","5d37f720f30e091bc5b706adba455b40791a378f")}
PREFIX = "UpstreamPoki/"

def git(*args, work=None, extra=None, check=True, data=None):
    env = {k:v for k,v in os.environ.items() if not k.upper().startswith("GIT_")}
    env.update({"GIT_TERMINAL_PROMPT":"0","GIT_CONFIG_NOSYSTEM":"1","GIT_CONFIG_GLOBAL":os.devnull,
                "GIT_ALLOW_PROTOCOL":"https","GIT_OPTIONAL_LOCKS":"0"})
    env.update(extra or {})
    result = subprocess.run(["git","-c","credential.helper=","-c","core.autocrlf=false",
                             "-c","core.hooksPath="+os.devnull,*args], input=data, env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=work, timeout=190)
    if check and result.returncode:
        raise RuntimeError("Git " + args[0] + " 失败。\n" + result.stderr.decode("utf8","replace")[:400])
    return result

def channels(tmp):
    # Confirm published stable/beta channels. The moving preview must point at a numbered tag.
    raw = git("ls-remote","--tags",URL+".git","refs/tags/app-*",work=tmp).stdout.decode()
    refs = dict((ref.split("/",2)[2],oid) for oid,ref in (line.split() for line in raw.splitlines()))
    def revision(tag):
        oid = refs.get(tag+"^{}",refs.get(tag))
        if not oid or not re.fullmatch(HEX,oid):
            raise ValueError("未找到可核实的上游标签 "+tag)
        return oid
    found = {}
    for page in range(1,6):
        req = urllib.request.Request(f"https://api.github.com/repos/{PROJECT}/releases?per_page=100&page={page}",
                                     headers={"User-Agent":"xiavis-local-version-check"})
        with urllib.request.urlopen(req,timeout=30) as response:
            records = json.load(response)
        for r in records:
            name = r["tag_name"]
            if r["draft"]: continue
            m = re.fullmatch(r"app-(\d+)\.(\d+)\.(\d+)(?:-beta\.(\d+))?",name)
            if not m or bool(m[4]) != bool(r["prerelease"]): continue
            key = "Beta" if m[4] else "正式"
            numbers = tuple(int(v or 0) for v in m.groups())
            if key not in found or numbers > found[key][0]: found[key] = (numbers,name)
        if len(found)==2 or len(records)<100: break
    if "正式" not in found: raise ValueError("未确认正式发布，停止以免报错版本。")
    result = {k:(found[k][1],revision(found[k][1])) for k in ("正式","Beta") if k in found}
    moving = revision("app-prealpha-latest")
    tags = [t for t in refs if re.fullmatch(r"app-\d+\.\d+\.\d+-prealpha\.\d+",t) and revision(t)==moving]
    if not tags: raise ValueError("预览标签正在变化，稍后重新对照。")
    result["Pre-alpha"] = (max(tags,key=lambda t: int(t.rsplit(".",1)[1])),moving)
    return result

def read_source(src):
    def allowed(name):
        return name.startswith((PREFIX,"Integration/","Xiavis/","PokiHistoryPreview/")) or name in ("Docs/Upstream.md","Poki.lock.json")
    if src.is_dir():
        if not (src/PREFIX).is_dir(): raise ValueError("请指定完整版源码根目录。")
        files = {}
        root=src.resolve()
        for base in [src/PREFIX,src/"Xiavis",src/"Integration",src/"PokiHistoryPreview",src/"Poki.lock.json",src/"Docs"/"Upstream.md"]:
            for f in ([base] if base.is_file() else base.rglob("*")):
                if not f.is_file() or f.is_symlink() or not f.resolve().is_relative_to(root): continue
                name=f.relative_to(src).as_posix()
                if set(Path(name).parts) & {".git","build","target",".deps",".build","DerivedData","xcuserdata"}: continue
                if allowed(name): files[name]=f.read_bytes()
        label="本地源码目录（按磁盘内容）"
    else:
        digest=hashlib.sha256(src.read_bytes()).hexdigest()
        with zipfile.ZipFile(src) as z:
            if sum(i.file_size for i in z.infolist())>250_000_000: raise ValueError("源码包过大。")
            keys=[n[:-len("Docs/Upstream.md")] for n in z.namelist() if n.endswith("Docs/Upstream.md")]
            if len(keys)!=1: raise ValueError("无法确认唯一源码根目录。")
            root=keys[0]
            files={n[len(root):]:z.read(n) for n in z.namelist() if n.startswith(root) and not n.endswith("/") and allowed(n[len(root):])}
            label="源码包 SHA-256 `"+digest+"`"
    lock=json.loads(files.get("Poki.lock.json",b"{}"))
    if lock:
        base=lock["base"]
        patched=lock["lab"]["patch"]
        lab_id=lock["lab"]["commit"]
        if lock.get("repository")!=PROJECT or lock.get("schema")!=1: raise ValueError("不支持的来源清单")
    else:
        match=re.search(rb"/JosssphZhou/poki/tree/([0-9a-f]{40})",files["Docs/Upstream.md"])
        if not match: raise ValueError("缺少上游固定提交。")
        base=match[1].decode()
        prep=files.get("PokiHistoryPreview/prepare.py",b"").decode()
        patch=re.search(r'"(poki-[A-Za-z0-9.-]+\.patch)"',prep)
        lab=re.search(r'BASE = "([0-9a-f]{40})"',prep)
        patched=patch[1] if patch else ""
        lab_id=lab[1] if lab else None
    for oid in [base,*lock.get("origins",{}).values()]:
        if not re.fullmatch(HEX,oid): raise ValueError("引用必须为完整上游提交")
    local={}
    for path,body in files.items():
        if path.startswith((PREFIX,"Xiavis/","Integration/")):
            name=path.split("/",1)[1]
            if name in local:raise ValueError("重复的分层文件 "+name)
            local[name]=body
    if "native/ios-app/Poki/XiaToday/XiaTodayView.swift" not in local: raise ValueError("未找到 xiavis 完整版。")
    if not src.is_dir() and re.fullmatch(r"xiavis-full-[a-z0-9.-]+-source\.zip",src.name):
        label=src.name+" · "+label
    return local,base,label,files.get("PokiHistoryPreview/"+patched),lab_id,lock

def tree(repo,sha):
    entries = git("--git-dir="+str(repo),"ls-tree","-r","-z",sha,work=repo.parent).stdout.split(b"\0")
    result={}
    for line in entries:
        if not line: continue
        meta,name=line.split(b"\t",1)
        mode,kind,oid=meta.decode().split()
        if kind=="blob":result[name.decode("utf-8","strict")]=(oid,mode)
    return result

def object_id(data):
    return hashlib.sha1(b"blob "+str(len(data)).encode()+b"\0"+data).hexdigest()

def trial(tmp,repo,ours,base,new,cache):
    if any(r[1] not in ("100644","100755") for r in [base,new]): return "需检查文件类型"
    for oid,mode in (base,new):
        if oid not in cache: cache[oid]=git("--git-dir="+str(repo),"cat-file","blob",oid,work=tmp).stdout
    items = [ours,cache[base[0]],cache[new[0]]]
    if any(b"\0" in b for b in items):return "二进制"
    for n,b in zip(("ours","base","theirs"),items): (tmp/n).write_bytes(b)
    # Ask Git to stream the result into memory and discard it. Never write into the source tree.
    rc=git("merge-file","-p","--","ours","base","theirs",work=tmp,check=False).returncode
    if rc==0: return "文本可合并"
    if rc in range(1,128): return "文本冲突"
    raise RuntimeError("git merge-file 无法完成检查")

def lab_check(tmp,repo,sha,patch):
    if not patch:return "未找到 Lab 补丁"
    def index(*args,**kwargs):
        return git("--git-dir="+str(repo),*args,work=tmp,extra={"GIT_INDEX_FILE":str(tmp/"check.index")},**kwargs)
    index("read-tree",sha)
    rc=index("apply","--cached","--check","--whitespace=error","-",check=False,data=patch).returncode
    return "现有 Lab 补丁上下文匹配" if rc==0 else "现有 Lab 补丁不匹配"

def render(tmp,repo,source,targets,offline):
    local,base,label,patch,lab,lock=source
    original=tree(repo,base)
    origins=lock.get("origins",{})
    snapshots={sha:tree(repo,sha) for sha in set(origins.values())}
    for p,sha in origins.items():
        original[p]=snapshots[sha][p]
    for p,oid in {**lock.get("vendor",{}),**lock.get("bridges",{})}.items():
        if p not in local or original[p][0]!=oid:raise ValueError("清单与上游不匹配 "+p)
        if p in lock.get("vendor",{}) and object_id(local[p])!=oid:raise ValueError("底层文件需复核 "+p)
    hashes={p:object_id(b) for p,b in local.items()}
    own=[p for p in local if p not in original]
    modified=[p for p in local if p in original and original[p][0]!=hashes[p]]
    lines=["# xiavis 与 Poki 源码对照","",NOW.strftime("%Y-%m-%d %H:%M UTC+7")+
           (" · 固定快照，未查新" if offline else " · 已查询官方发布和 Git 标签"),"",
           label,"",f"完整版基线 [{base[:9]}]({URL}/tree/{base})，Lab 固定在 `{(lab or '未知')[:9]}`。",
           f"当前合成工程共 {len(local)} 个文件，其中 {len(modified)} 个同路径有改动，{len(own)} 个是基线没有的本地文件。","",
           "| 渠道 | 固定提交 | 仅上游改变 | 双方均变且仍有差异 | 文本冲突 | 需另审的新增文件 |",
           "|---|---|---:|---:|---:|---:|"]
    cache,attempts={},{}
    sections=[]
    for channel,(tag,sha) in targets.items():
        target=tree(repo,sha)
        changes=collections.defaultdict(list)
        for p,oid in hashes.items():
            if p in origins and sha in lock["reviewed"].values():
                order=[lock["reviewed"][k] for k in ("base","stable","beta","preview")]
                if origins[p] in order and order.index(sha)<order.index(origins[p]):
                    changes["已单独移入较新版本，保留"].append(p)
                    continue
            before,after=original.get(p),target.get(p)
            was=before[0] if before else None
            now=after[0] if after else None
            if was==now or oid==now:continue
            if now is None: group="上游删除且本地修改" if oid!=was else "上游已删除或移动"
            elif was is None: group="同名新增"
            elif oid==was: group="仅上游变化"
            else:
                key=(oid,before,after)
                if key not in attempts: attempts[key]=trial(tmp,repo,local[p],before,after,cache)
                group=attempts[key]
            changes[group].append(p)
        added=sorted(p for p in target if p.startswith(SCOPE) and p not in original and p not in local)
        both=sum(len(changes[group]) for group in ("文本冲突","文本可合并","二进制","需检查文件类型","同名新增","上游删除且本地修改"))
        lines.append(f"| {channel} {tag} | [{sha[:9]}]({URL}/tree/{sha}) | {len(changes['仅上游变化'])} | {both} | {len(changes['文本冲突'])} | {len(added)} |")
        sections.extend(["",f"## {channel} · {tag}","",f"[查看上游变化]({URL}/compare/{base}...{sha}) · "+lab_check(tmp,repo,sha,patch),""])
        for key in ["已单独移入较新版本，保留","文本冲突","二进制","需检查文件类型","同名新增","上游删除且本地修改","上游已删除或移动","文本可合并","仅上游变化","新增文件"]:
            names=added if key=="新增文件" else sorted(changes[key])
            if names: sections.extend([f"### {key}（{len(names)}）",""]+["- `"+p.replace("`","").replace("\n"," ")+"`" for p in names]+[""])
    lines+=["","双方均变包括同名新增和上游删除且本地修改。文本冲突仅统计三方文本合并报冲突的文件数。改名、依赖、编译条件、权限、运行行为仍需验证。新增文件限 iOS、桥接、启动器、语音、补丁、中继、配置及桌面核心目录。未导入品牌素材、未合并文件、未构建。",
            "","Lab 只检查现有补丁能否套用。其准备脚本仍要求指定提交，并会额外核对配置。补丁能套用也不能证明新版可以编译运行。",
            "","升级时优先检查历史授权、MCP 读写范围、自动解锁开关、独立 App 标识、数据库、品牌图与许可证。"]+sections
    return "\n".join(lines)

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--source",type=Path,help="完整版源码目录或上一次交付的源代码 ZIP")
    ap.add_argument("--offline",type=Path,help="含 2026-12-12 固定快照的本地裸仓库，仅用于离线复查")
    ap.add_argument("--output",type=Path)
    args=ap.parse_args()
    if args.source:
        src=args.source
    elif (HERE.parent/"Poki.lock.json").is_file():
        src=HERE.parent
    elif (Path.cwd()/PREFIX).is_dir():
        src=Path.cwd()
    else:
        packages=[p for p in HERE.parent.glob("xiavis-full-*/*-source.zip") if p.name==p.parent.name+"-source.zip"]
        if not packages:raise SystemExit("请指定 --source 完整版目录或源码压缩包")
        src=max(packages,key=lambda f:f.stat().st_mtime_ns)
    print("本次对照来源",src.name,flush=True)
    dest=HERE.parent/"build"/"reviews" if (HERE.parent/"Poki.lock.json").is_file() else HERE
    if not args.output:dest.mkdir(parents=True,exist_ok=True)
    out=args.output or dest/("Poki-"+NOW.strftime("%Y%m%d-%H%M%S")+".md")
    if out.exists():raise ValueError("输出文件已存在，请换一个名称。")
    source=read_source(src.resolve())
    with tempfile.TemporaryDirectory(prefix="xiavis-check-") as folder:
        tmp=Path(folder)
        if args.offline:
            targets=PINNED
            repo=args.offline.resolve()
        else:
            targets=channels(tmp)
            repo=tmp/"official.git"
            git("init","--bare",str(repo),work=tmp)
            oids={source[1]} | {v[1] for v in targets.values()} | set(source[5].get("origins",{}).values())
            refs=[f"{oid}:refs/heads/review{i}" for i,oid in enumerate(sorted(oids))]
            git("--git-dir="+str(repo),"fetch","--no-tags","--depth=1",URL+".git",*refs,work=tmp)
        report=render(tmp,repo,source,targets,args.offline is not None)
    with out.open("x",encoding="utf-8") as f:f.write(report)
    print("\n".join(report.splitlines()[:14]))
    print(out)

if __name__=="__main__":
    main()
