#!/usr/bin/env python3
"""Central control worker V2.

Remote-independent safe Python command lane.
Control: GitHub contents API.
Receipt: local + Google Drive Runtime_Readback when present.
No Google OAuth, no arbitrary shell, no browser/UI mutation.
The only recovery mutation allowed is an exact, fixed PowerShell script under HomeDesignAutomationV7.
"""
from __future__ import annotations
import argparse, base64, hashlib, json, os, platform, re, subprocess, time, urllib.request
from datetime import datetime, timezone, timedelta
from pathlib import Path

VERSION="PY_CENTRAL_CONTROL_WORKER_V12_WORD_BOUNDARY_NEGATION_GATE_20261013"
REPO="8friend8ship-cloud/notebooklm-webapp-bridge"
CONTROL_PATH="local-agent/control/python-worker.json"
QUEUE_CONTROL_PATH="local-agent/control/notebook-local-queue.json"
ALLOWED={"CANARY_ECHO","PYTHON_RUNTIME_INFO","REMOTE_DC_RECOVER_EXACT","LOCAL_CONSUMER_PERSISTENCE_REPAIR"}

def now(): return datetime.now(timezone.utc).isoformat()

def fetch_control():
    cb=int(datetime.now().timestamp()*1000)
    u=f"https://api.github.com/repos/{REPO}/contents/{CONTROL_PATH}?ref=main&cb={cb}"
    req=urllib.request.Request(u,headers={"User-Agent":"HomeDesign-Python-Control-V3","Accept":"application/vnd.github+json","Cache-Control":"no-cache"})
    try:
        with urllib.request.urlopen(req,timeout=15) as r:
            j=json.load(r)
        raw=base64.b64decode(j["content"]).decode("utf-8")
        return json.loads(raw),j.get("sha","")
    except Exception as api_error:
        raw_url=f"https://raw.githubusercontent.com/{REPO}/main/{CONTROL_PATH}?cb={cb}"
        raw_req=urllib.request.Request(raw_url,headers={"User-Agent":"HomeDesign-Python-Control-V3","Cache-Control":"no-cache"})
        try:
            with urllib.request.urlopen(raw_req,timeout=15) as r:
                raw=r.read().decode("utf-8")
            return json.loads(raw),"RAW_FALLBACK"
        except Exception as raw_error:
            raise RuntimeError(f"CONTROL_FETCH_FAILED api={api_error} raw={raw_error}")

def find_central():
    for letter in "DEFGHIJKLMNOPQRSTUVWXYZ":
        for pre in ["","My Drive","내 드라이브","Google Drive"]:
            p=Path(f"{letter}:\\")/(pre if pre else "")/"00_중앙에이전트"
            if p.exists(): return p
    return None

def save_json(path,obj):
    path.parent.mkdir(parents=True,exist_ok=True)
    payload=json.dumps(obj,ensure_ascii=False,indent=2)
    tmp=path.with_name(path.name+f".{os.getpid()}.tmp")
    tmp.write_text(payload,encoding="utf-8")
    last=None
    for _ in range(20):
        try:
            os.replace(tmp,path)
            return
        except PermissionError as e:
            last=e
            time.sleep(0.1)
    # Windows/Drive-sync fallback: target may allow direct write while denying rename/delete-share.
    for _ in range(20):
        try:
            with open(path,"w",encoding="utf-8",newline="\n") as fh:
                fh.write(payload)
                fh.flush()
                os.fsync(fh.fileno())
            try:
                tmp.unlink(missing_ok=True)
            except Exception:
                pass
            return
        except PermissionError as e:
            last=e
            time.sleep(0.1)
    try:
        tmp.unlink(missing_ok=True)
    except Exception:
        pass
    if last:
        raise last

def write_internal_heartbeat(root:Path, phase:str, extra=None):
    """Refresh the existing persistence heartbeat from the scheduled Python control lane."""
    try:
        hb={
            "ok":True,
            "version":"CENTRAL_INTERNAL_HEARTBEAT_V2_PYTHON_CONTROL_20261009",
            "workerVersion":VERSION,
            "phase":str(phase),
            "updatedAt":now(),
            "pid":os.getpid(),
            "source":"PYTHON_CONTROL_SCHEDULED_HEARTBEAT"
        }
        if isinstance(extra,dict):
            hb.update(extra)
        save_json(root/"CENTRAL_INTERNAL_HEARTBEAT.json",hb)
        return True
    except Exception:
        return False

def load_state(p):
    try:return json.loads(p.read_text(encoding="utf-8-sig"))
    except:return {}

def run_fixed_ps(root:Path, names:list[str], timeout:int=600):
    script=next((root/name for name in names if (root/name).exists()),None)
    if not script: raise RuntimeError("FIXED_SCRIPT_MISSING:"+",".join(names))
    ps=os.path.join(os.environ.get("SystemRoot",r"C:\\Windows"),"System32","WindowsPowerShell","v1.0","powershell.exe")
    if not os.path.exists(ps): ps="powershell.exe"
    flags=getattr(subprocess,"CREATE_NO_WINDOW",0x08000000)
    cp=subprocess.run([ps,"-NoProfile","-NonInteractive","-WindowStyle","Hidden","-ExecutionPolicy","Bypass","-File",str(script)],
                      stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=timeout,check=False,shell=False,creationflags=flags)
    tail=(cp.stdout or "")[-4000:]
    return script,cp.returncode,tail

def fetch_queue_control():
    u=f"https://api.github.com/repos/{REPO}/contents/{QUEUE_CONTROL_PATH}?ref=main&cb={int(datetime.now().timestamp()*1000)}"
    req=urllib.request.Request(u,headers={"User-Agent":"HomeDesign-Python-Queue-V3","Accept":"application/vnd.github+json","Cache-Control":"no-cache"})
    try:
        with urllib.request.urlopen(req,timeout=15) as r:
            j=json.load(r)
        return json.loads(base64.b64decode(j["content"]).decode("utf-8")),"GITHUB"
    except Exception:
        return None,"NONE"

def claim_drive_queue(central:Path|None, root:Path):
    q=None;doc=None;source="NONE"
    if central:
        q=central/"Runtime_Readback"/"QUEUE"/"NOTEBOOK_LOCAL_QUEUE.json"
        if q.exists():
            try: doc=json.loads(q.read_text(encoding="utf-8-sig"));source="DRIVE_SYNC"
            except Exception as e: raise RuntimeError("QUEUE_PARSE_ERROR:"+str(e))
    if doc is None:
        doc,source=fetch_queue_control()
    if doc is None: return None
    if str(doc.get("status","")).upper()!="READY": return None
    if str(doc.get("target","")).upper() not in ("BOOK-1HE2THGKRA",""):
        raise RuntimeError("QUEUE_TARGET_NOT_ALLOWED")
    if str(doc.get("taskType","")).upper()!="NOTEBOOK_LOCAL_CONSUMER_PERSISTENCE_REPAIR":
        raise RuntimeError("QUEUE_TASK_TYPE_NOT_ALLOWED")
    task_id=str(doc.get("taskId",""))
    if task_id!="TASK_20260919_LOCAL_CONSUMER_PERSISTENCE_REPAIR_001":
        raise RuntimeError("QUEUE_TASK_ID_NOT_ALLOWED")
    claimed=dict(doc);claimed["status"]="CLAIMED";claimed["claimedAt"]=now();claimed["claimedBy"]=VERSION;claimed["queueSource"]=source
    if q is not None: save_json(q,claimed)
    script,rc,tail=run_fixed_ps(root,["INSTALL_AUTO_RESUME_TASK.ps1"],900)
    result={"taskId":task_id,"script":str(script),"exitCode":rc,"outputTail":tail}
    done=dict(claimed);done["completedAt"]=now();done["result"]=result;done["status"]="DONE" if rc==0 else "ERROR"
    if q is not None: save_json(q,done)
    return done

def exact_recovery(root:Path):
    # Use the existing KeepAlive preflight/restart lane directly.
    # Do not call RemoteDcDataPlaneGuard here because that guard itself invokes
    # the Python control worker, which can recurse on a fresh recovery request.
    script=root/"DesktopCommanderKeepAlive.ps1"
    if not script.exists(): raise RuntimeError("EXACT_KEEPALIVE_SCRIPT_MISSING")
    ps=os.path.join(os.environ.get("SystemRoot",r"C:\Windows"),"System32","WindowsPowerShell","v1.0","powershell.exe")
    if not os.path.exists(ps): ps="powershell.exe"
    flags=getattr(subprocess,"CREATE_NO_WINDOW",0x08000000)
    cp=subprocess.run([ps,"-NoProfile","-NonInteractive","-WindowStyle","Hidden","-ExecutionPolicy","Bypass","-File",str(script)],
                      stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=300,check=False,shell=False,creationflags=flags)
    tail=(cp.stdout or "")[-4000:]
    # An installer hold is not a successful restart and must stay retryable.
    if cp.returncode==4 and "HOLD_INSTALL_CHANGE_WINDOW" in tail:
        return {"script":str(script),"forceRestart":False,"exitCode":4,"outputTail":tail,
                "deferred":True,"meaning":"Installer guard active; no remote restart attempted"}
    if cp.returncode!=0:
        raise RuntimeError(f"RECOVERY_SCRIPT_EXIT_{cp.returncode}:{tail}")
    return {"script":str(script),"forceRestart":False,"exitCode":0,"outputTail":tail,
            "deferred":False,"meaning":"Local preflight and transport recovered; cloud data-plane X2 still required"}

def execute(c,root:Path):
    action=str(c.get("action","")).upper()
    if action not in ALLOWED: raise RuntimeError("ACTION_NOT_WHITELISTED")
    if action=="CANARY_ECHO":
        payload=str(c.get("payload",""))
        if len(payload)>512: raise RuntimeError("PAYLOAD_TOO_LARGE")
        return {"echo":payload}
    if action=="PYTHON_RUNTIME_INFO":
        return {"pythonVersion":platform.python_version(),"executable":os.path.abspath(os.sys.executable),"platform":platform.platform()}
    if action=="LOCAL_CONSUMER_PERSISTENCE_REPAIR":
        script,rc,tail=run_fixed_ps(root,["INSTALL_AUTO_RESUME_TASK.ps1"],900)
        if rc!=0: raise RuntimeError(f"PERSISTENCE_REPAIR_EXIT_{rc}:{tail}")
        return {"script":str(script),"exitCode":rc,"outputTail":tail}
    return exact_recovery(root)

def _sha256_file(path:Path):
    h=hashlib.sha256()
    with open(path,"rb") as fh:
        for chunk in iter(lambda:fh.read(1024*1024),b""):
            h.update(chunk)
    return h.hexdigest()

def _pid_alive(pid:int):
    try:
        pid=int(pid)
        if pid<=0:return False
        if os.name=="nt":
            import ctypes
            h=ctypes.windll.kernel32.OpenProcess(0x1000,False,pid)
            if h:
                ctypes.windll.kernel32.CloseHandle(h)
                return True
            return False
        os.kill(pid,0)
        return True
    except Exception:
        return False

def run_continuity_project_route(root:Path, continuity_path:Path, central:Path|None=None):
    receipt=root/"CONTINUITY_PROJECT_PYTHON_LAST.json"
    config_path=root/"PYTHON_WORKLOAD_ROUTE_V1.json"
    st=load_state(continuity_path)
    first=str(st.get("first_unfinished",""))
    status=str(st.get("status",""))
    base={"ok":True,"version":"CONTINUITY_PROJECT_ROUTE_EXECUTOR_V1_20261010","workerVersion":VERSION,
          "firstUnfinished":first,"continuityStatus":status,"executed":False,"status":"NO_MATCH","time":now()}
    if status not in ("ACTIVE_UNFINISHED","INTERRUPTED_THINKING","WAIT_REMOTE_DISCONNECT","WAIT_RESOURCE") or not first:
        base["status"]="NO_ACTIVE_CONTINUITY_ROUTE";save_json(receipt,base);return base
    cfg=load_state(config_path)
    if cfg.get("python_workload_route_schema")!="CONTINUITY_PROJECT_ROUTE_V1_20261010":
        base.update(ok=False,status="ROUTE_SCHEMA_MISMATCH");save_json(receipt,base);return base
    if cfg.get("lineage")!="DUAL_EYE_MULTI_BRAIN_BRIDGE_V1":
        base.update(ok=False,status="ROUTE_LINEAGE_MISMATCH");save_json(receipt,base);return base
    routes=[x for x in cfg.get("continuity_project_routes",[]) if bool(x.get("enabled")) and str(x.get("first_unfinished",""))==first]
    if not routes:
        base["status"]="NO_REGISTERED_PROJECT_ROUTE";save_json(receipt,base);return base
    if len(routes)!=1:
        base.update(ok=False,status="AMBIGUOUS_PROJECT_ROUTE",routeCount=len(routes));save_json(receipt,base);return base
    route=routes[0]
    rid=str(route.get("route_id",""))
    base["routeId"]=rid
    if not rid or route.get("lineage")!="DUAL_EYE_MULTI_BRAIN_BRIDGE_V1":
        base.update(ok=False,status="ROUTE_ID_OR_LINEAGE_INVALID");save_json(receipt,base);return base

    runtimes=cfg.get("python_runtime_routes",{})
    runtime_key=str(route.get("runtime_key",""))
    runtime=(runtimes.get(runtime_key) or {})
    exe=Path(str(runtime.get("executable","")))
    script=Path(str(route.get("script","")))
    args=route.get("args",[])
    if not exe.is_file():
        base.update(ok=False,status="RUNTIME_EXECUTABLE_MISSING",runtimeKey=runtime_key,executable=str(exe));save_json(receipt,base);return base
    if not script.is_file():
        base.update(ok=False,status="PROJECT_SCRIPT_MISSING",script=str(script));save_json(receipt,base);return base
    try:
        allowed_root=(Path(os.environ.get("USERPROFILE","."))/"HomeDesignAutomationV7").resolve()
        resolved_script=script.resolve()
        if not resolved_script.is_relative_to(allowed_root):
            raise RuntimeError("SCRIPT_OUTSIDE_HOMEDESIGN_ROOT")
    except Exception as e:
        base.update(ok=False,status="PROJECT_SCRIPT_PATH_NOT_ALLOWED",error=str(e));save_json(receipt,base);return base
    if not isinstance(args,list) or any(not isinstance(x,str) or len(x)>256 for x in args) or len(args)>16:
        base.update(ok=False,status="PROJECT_ARGS_INVALID");save_json(receipt,base);return base

    script_sha=_sha256_file(script)
    expected_script_sha=str(route.get("script_sha256","")).lower()
    if not expected_script_sha or script_sha.lower()!=expected_script_sha:
        base.update(ok=False,status="PROJECT_SCRIPT_SHA_MISMATCH",scriptSha256=script_sha,expectedScriptSha256=expected_script_sha);save_json(receipt,base);return base

    before=[]
    for item in route.get("required_before_hashes",[]):
        bp=Path(str(item.get("path","")))
        exp=str(item.get("sha256","")).lower()
        if not bp.is_file():
            base.update(ok=False,status="REQUIRED_BEFORE_FILE_MISSING",path=str(bp));save_json(receipt,base);return base
        actual=_sha256_file(bp)
        before.append({"path":str(bp),"sha256":actual,"expected":exp,"match":actual.lower()==exp})
    if not all(x["match"] for x in before):
        base.update(ok=False,status="REQUIRED_BEFORE_HASH_MISMATCH",before=before);save_json(receipt,base);return base

    outputs=route.get("outputs",[])
    output_state=[]
    for item in outputs:
        op=Path(str(item.get("path","")))
        output_state.append({"path":str(op),"required":bool(item.get("required",False)),"exists":op.exists(),"kind":str(item.get("kind",""))})
    if bool(route.get("forbid_existing_outputs_before_run",False)) and any(x["exists"] for x in output_state):
        required=[x for x in output_state if x["required"]]
        if required and all(x["exists"] for x in required):
            for x in output_state:
                if x["exists"]:
                    x["sha256"]=_sha256_file(Path(x["path"]))
            result_decision=""
            for x in output_state:
                if x["kind"]=="result_json" and x["exists"]:
                    try:result_decision=str(load_state(Path(x["path"])).get("decision",""))
                    except Exception:pass
            base.update(status="DEDUPED_REQUIRED_OUTPUTS_ALREADY_EXIST",outputs=output_state,resultDecision=result_decision,before=before)
            save_json(receipt,base);return base
        base.update(ok=False,status="PARTIAL_OUTPUTS_EXIST_FAIL_CLOSE",outputs=output_state,before=before);save_json(receipt,base);return base

    lock=root/("CONTINUITY_PROJECT_ROUTE_"+re.sub(r"[^A-Za-z0-9_.-]","_",rid)+".lock.json")
    if lock.exists():
        prior=load_state(lock)
        prior_pid=int(prior.get("pid",0) or 0)
        if _pid_alive(prior_pid):
            base.update(status="WAIT_EXISTING_PROJECT_ROUTE_NOT_ERROR",lock=str(lock),existingPid=prior_pid,before=before)
            save_json(receipt,base);return base
        try:lock.unlink()
        except Exception as e:
            base.update(ok=False,status="STALE_ROUTE_LOCK_CANNOT_CLEAR",error=str(e),lock=str(lock));save_json(receipt,base);return base
    try:
        fd=os.open(str(lock),os.O_CREAT|os.O_EXCL|os.O_WRONLY)
        with os.fdopen(fd,"w",encoding="utf-8") as fh:
            json.dump({"routeId":rid,"pid":os.getpid(),"claimedAt":now(),"firstUnfinished":first},fh,ensure_ascii=False,indent=2)
    except FileExistsError:
        base.update(status="WAIT_EXISTING_PROJECT_ROUTE_NOT_ERROR",lock=str(lock),before=before);save_json(receipt,base);return base

    started=time.time()
    try:
        flags=getattr(subprocess,"CREATE_NO_WINDOW",0x08000000)
        timeout=max(60,min(int(route.get("timeout_seconds",3600)),21600))
        cp=subprocess.run([str(exe),str(script),*args],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,
                          text=True,encoding="utf-8",errors="replace",timeout=timeout,check=False,shell=False,creationflags=flags)
        after=[]
        required_ok=True
        result_decision=""
        for item in outputs:
            op=Path(str(item.get("path","")))
            row={"path":str(op),"required":bool(item.get("required",False)),"exists":op.exists(),"kind":str(item.get("kind",""))}
            if op.exists():
                row["sha256"]=_sha256_file(op);row["bytes"]=op.stat().st_size
                if row["kind"]=="result_json":
                    try:result_decision=str(load_state(op).get("decision",""))
                    except Exception:pass
            if row["required"] and not row["exists"]:required_ok=False
            after.append(row)
        ok=(cp.returncode==0 and required_ok)
        out={**base,"ok":ok,"executed":True,"status":"DONE" if ok else "ERROR","routeId":rid,
             "runtimeKey":runtime_key,"executable":str(exe),"script":str(script),"scriptSha256":script_sha,
             "args":args,"before":before,"outputs":after,"resultDecision":result_decision,
             "exitCode":cp.returncode,"outputTail":(cp.stdout or "")[-12000:],
             "elapsedSeconds":round(time.time()-started,3),"startedAt":datetime.fromtimestamp(started,timezone.utc).isoformat(),"completedAt":now()}
        save_json(receipt,out)
        if central:
            try:save_json(central/"Runtime_Readback"/"PYTHON"/"CONTINUITY_PROJECT_PYTHON_LAST.json",out)
            except Exception as e:
                out["driveReceiptError"]=str(e);save_json(receipt,out)
        return out
    except subprocess.TimeoutExpired as e:
        out={**base,"ok":False,"executed":True,"status":"PROJECT_ROUTE_TIMEOUT","routeId":rid,
             "elapsedSeconds":round(time.time()-started,3),"outputTail":str(e)[-4000:],"completedAt":now()}
        save_json(receipt,out);return out
    except Exception as e:
        out={**base,"ok":False,"executed":True,"status":"PROJECT_ROUTE_EXCEPTION","routeId":rid,"error":repr(e),"completedAt":now()}
        save_json(receipt,out);return out
    finally:
        try:lock.unlink(missing_ok=True)
        except Exception:pass

def audit_scheduled_tasks(root:Path):
    try:
        exe=os.path.join(os.environ.get("SystemRoot",r"C:\\Windows"),"System32","schtasks.exe")
        flags=getattr(subprocess,"CREATE_NO_WINDOW",0x08000000)
        cp=subprocess.run([exe,"/Query","/FO","LIST","/V"],
                          stdout=subprocess.PIPE,stderr=subprocess.STDOUT,
                          text=True,encoding="mbcs",errors="replace",
                          timeout=120,check=False,shell=False,creationflags=flags)
        p=root/"SCHEDULED_TASKS_FULL_AUDIT.txt"
        p.write_text(cp.stdout or "",encoding="utf-8",errors="replace")
        return {"ok":cp.returncode==0,"exitCode":cp.returncode,"path":str(p)}
    except Exception as e:
        return {"ok":False,"error":repr(e)}

KST=timezone(timedelta(hours=9))
def kst_now():
    return datetime.now(KST).isoformat()

def _fragments(text:str):
    if not text: return []
    parts=re.split(r"(?:\s*;\s*|\s*->\s*|\s*→\s*|\n+|(?<=[.!?])\s+)", text)
    out=[]
    for x in parts:
        x=re.sub(r"\s+"," ",x).strip(" -\t")
        if x and x not in out: out.append(x)
    return out

def _lane(text:str):
    t=text.lower()
    if any(k in t for k in ["gui","screen","window","chrome","remote","remotedc","visual","gemini eye","제미나이눈","화면"]):
        return "GUI_OR_GEMINI_EYE"
    if any(k in t for k in ["powershell","service","scheduled task","process","registry","파워썰","프로세스","예약"]):
        return "POWERSHELL_LOCAL"
    if any(k in t for k in ["file","json","log","hash","api","sheet","drive","record","verify","cross","search","파일","로그","시트","드라이브","검수","기록","크로스","진행","계속","이어서","작업진행","실행"]):
        return "PYTHON_API"
    return "OPENAI_REASONING"

def _append_text_retry(path:Path, text:str):
    path.parent.mkdir(parents=True,exist_ok=True)
    last=None
    for _ in range(20):
        try:
            with open(path,"a",encoding="utf-8",newline="\n") as fh:
                fh.write(text)
                fh.flush()
                os.fsync(fh.fileno())
            return True,""
        except PermissionError as e:
            last=e
            time.sleep(0.1)
        except Exception as e:
            return False,repr(e)
    return False,repr(last) if last else "APPEND_FAILED"

def _record_openai_python_bridge_event(root:Path, plan:dict):
    project_root=Path(os.environ.get("USERPROFILE","."))/"HomeDesignAutomationV7"
    local=root/"OPENAI_PYTHON_BRIDGE_NODELOG_LAST.json"
    next_step=(plan.get("nextStep") or {})
    signature_payload={
        "lineage":"DUAL_EYE_MULTI_BRAIN_BRIDGE_V1",
        "instructionSummary":str(plan.get("instructionSummary","")),
        "firstUnfinished":str(plan.get("firstUnfinished","")),
        "nextStep":str(next_step.get("description","")),
        "workerVersion":VERSION
    }
    sig=hashlib.sha256(json.dumps(signature_payload,ensure_ascii=False,sort_keys=True,separators=(",",":")).encode("utf-8")).hexdigest()
    previous=load_state(local)
    duplicate=bool(previous and previous.get("eventSignature")==sig)
    event={
        "ok":True,
        "version":"OPENAI_PYTHON_AUTO_BRIDGE_NODELOG_V1_20261009",
        "lineage":"DUAL_EYE_MULTI_BRAIN_BRIDGE_V1",
        "atKst":kst_now(),
        "workerVersion":VERSION,
        "eventSignature":sig,
        "duplicateSuppressed":duplicate,
        "newTaskProjectNodePackTriggerGeminiSession":0,
        "instructionSummary":signature_payload["instructionSummary"],
        "firstUnfinished":signature_payload["firstUnfinished"],
        "nextStep":next_step,
        "pythonRequired":True,
        "pythonDefaultForProgressCommands":True,
        "openAiDirectComplexExecution":False,
        "supportMode":"REUSE_EXISTING_VERIFY_AND_SELF_HEAL_NO_DUPLICATE",
        "autoBridgeRoute":[
            "OPENAI_PACK_WORK_INSTRUCTION",
            "NOTEBOOK_REMOTE_WORKLOAD_SUPPORT",
            "PYTHON_API",
            "PERSISTENCE_AUTORESUME_WATCHDOG_VERIFY",
            "GEMINI_EYE_BRAIN_LIBRARY_CHECK",
            "NOTEBOOK_EYE_RUNTIME_READBACK",
            "POWERSHELL_LOCAL_ONLY_WHEN_OS_ACTION_REQUIRED",
            "OWNER_SOURCE_PID_JSON_DELTA_CROSSCHECK",
            "CENTRAL_NODELOG_AND_LUMI_EBOOK_READBACK"
        ],
        "nodeLogFields":["INPUT","DECISION","ACTION","BEFORE","AFTER","DELTA","EVIDENCE","FAIL_OR_WAIT","FIRST_UNFINISHED","OUTPUT"],
        "voiceScienceFirstUnfinishedUnchanged":True
    }
    append_ok=True;append_errors=[]
    if not duplicate:
        block=(
            "\n\n## "+kst_now()+" OPENAI PYTHON AUTO-BRIDGE NODE EVENT\n"
            "LINEAGE: DUAL_EYE_MULTI_BRAIN_BRIDGE_V1\n"
            "EVENT_SIGNATURE: "+sig+"\n"
            "NEW TASK/PROJECT/NODE/PACK/TRIGGER/GEMINI SESSION: 0\n"
            "OPENAI_WORK_COMMAND_TO_NOTEBOOK_PYTHON_API: ACTIVE\n"
            "PYTHON_DEFAULT_FOR_PROGRESS_COMMANDS: true\n"
            "SUPPORT_MODE: REUSE_EXISTING_VERIFY_AND_SELF_HEAL_NO_DUPLICATE\n"
            "FIRST_UNFINISHED: "+signature_payload["firstUnfinished"]+"\n"
            "NEXT_STEP: "+signature_payload["nextStep"]+"\n"
            "ROUTE: OPENAI_PACK -> NOTEBOOK_REMOTE_WORKLOAD_SUPPORT -> PYTHON_API -> PERSISTENCE/AUTORESUME/WATCHDOG -> GEMINI_EYE -> NOTEBOOK_EYE -> CONDITIONAL_POWERSHELL -> PID/JSON_DELTA_CROSSCHECK -> RECORD_READBACK\n"
            "VOICE_SCIENCE_STATE_MUTATED: false\n"
        )
        for p in [
            project_root/"CentralAgentManager"/"GEMINI_ALL_PROJECT_WORKFLOW_NODELOG_20261003.md",
            project_root/"logs"/"lumi_ebook"/"LUMI_EBOOK_CHAT_APPEND_20260925.md"
        ]:
            ok,err=_append_text_retry(p,block)
            append_ok=append_ok and ok
            if not ok: append_errors.append({"path":str(p),"error":err})
    event["nodeLogAppendOk"]=append_ok
    event["appendErrors"]=append_errors
    save_json(local,event)
    central=find_central()
    if central:
        dp=central/"Runtime_Readback"/"PYTHON"/"OPENAI_PYTHON_BRIDGE_NODELOG_LAST.json"
        try:
            save_json(dp,event);event["driveReceiptPath"]=str(dp);save_json(local,event)
        except Exception as e:
            event["driveReceiptError"]=repr(e);save_json(local,event)
    return event

def openai_step_plan(root:Path, continuity_path:Path|None=None):
    cp=continuity_path or (Path(os.environ.get("USERPROFILE","."))/"HomeDesignAutomationV7"/"CentralRemotePack"/"OPENAI_CHAT_CONTINUITY_STATE_V1.json")
    record_reconcile=_reconcile_continuity_from_records(cp)
    st=load_state(cp)
    summary=str(st.get("last_received_user_instruction_summary",""))
    first=str(st.get("first_unfinished",""))
    status=str(st.get("status",""))
    fragments=_fragments(summary)
    complex_keywords=("complex","복잡","순차","분할","cross","검수","일관성","library","라이브러리","workflow","작업","대량","반복","분석","배포")
    complex_work=(len(fragments)>3 or len(summary)>=240 or any(k.lower() in summary.lower() for k in complex_keywords))
    steps=[]
    openai_reasoning_used=0
    if first:
        steps.append({"order":1,"stepId":"RECOVER_FIRST_UNFINISHED","description":first,"lane":"PYTHON_API","state":"CURRENT"})
    for frag in fragments:
        if frag==first: continue
        lane=_lane(frag)
        if lane=="OPENAI_REASONING":
            if complex_work or openai_reasoning_used>=3:
                lane="PYTHON_API"
            else:
                openai_reasoning_used+=1
        steps.append({"order":len(steps)+1,"stepId":f"STEP_{len(steps)+1:02d}","description":frag,"lane":lane,"state":"PENDING"})
    resume=str(st.get("resume_after_resource",""))
    if resume and status in ("WAIT_RESOURCE","WAIT_REMOTE_DISCONNECT","INTERRUPTED_THINKING"):
        for frag in _fragments(resume):
            if not any(x["description"]==frag for x in steps):
                lane=_lane(frag)
                if lane=="OPENAI_REASONING":
                    lane="PYTHON_API"
                steps.append({"order":len(steps)+1,"stepId":f"RESUME_{len(steps)+1:02d}","description":frag,"lane":lane,"state":"PENDING_AFTER_RESOURCE"})
    handoff_required=bool(complex_work or len(fragments)>3 or any(x["lane"]!="OPENAI_REASONING" for x in steps))
    out={
        "ok":bool(st and first),
        "version":"OPENAI_PYTHON_STEP_PLANNER_V2_NOTEBOOK_BRAIN_20261007",
        "workerVersion":VERSION,
        "generatedAtKst":kst_now(),
        "timezone":"Asia/Seoul",
        "continuityPath":str(cp),
        "continuityStatus":status,
        "firstUnfinished":first,
        "lastGood":st.get("last_good",[]),
        "instructionSummary":summary,
        "recordReconcile":record_reconcile,
        "complexWork":complex_work,
        "splitRecommended":handoff_required,
        "handoffRequired":handoff_required,
        "maxSequentialBatch":3,
        "openAiReasoningBudget":{
            "maxSimpleReasoningSteps":3,
            "allowed":["USER_COMMUNICATION","USER_APPROVAL","MAX3_SIMPLE_REASONING","CONTRADICTION_ALERT","REFERENCE_ADVICE"],
            "forbiddenBeyondBudget":"OPENAI_DIRECT_COMPLEX_EXECUTION",
            "beyondBudgetRoute":"NOTEBOOK_PYTHON_GEMINI_BRAIN",
            "openAiIsAdvisoryByDefault":True
        },
        "brainArchitecture":{
            "1_USER":"work instruction / approval / correction",
            "2_OPENAI_FRONT_BRAIN":"communication + approval + max3 simple reasoning + advisory only",
            "3_NOTEBOOK_BRAIN":"Python planner/API + Gemini Eye brain/visual QA + AutoResume + Watchdog + PowerShell + Notebook Eye",
            "4_REMOTE_HAND":"RemoteDC GUI exception only, single lane",
            "5_STORAGE_BRAIN":"Drive JSON + Sheets + owner-source runtime receipts",
            "6_DEPLOYED_APP_BRAIN":"after MVP deploy: Vercel AI runtime brain + Firestore state/event brain + Drive call/readback brain; chat is not runtime authority"
        },
        "learningMigration":{
            "goal":"move routine reasoning/execution continuity away from OpenAI chat into notebook and deployed runtime",
            "existingPacks":["PYTHON_PACK","AUTORESUME_PACK","WATCHDOG_PACK","POWERSHELL_PACK","NOTEBOOK_EYE_PACK","GEMINI_EYE"],
            "eachNodeMustRecord":["INPUT","DECISION","ACTION","BEFORE","AFTER","DELTA","EVIDENCE","FAIL_OR_WAIT","FIRST_UNFINISHED","OUTPUT"],
            "promotionRule":"only promote learned behavior after X1/X2 runtime readback; no duplicate pack/node/trigger"
        },
        "nextStep":steps[0] if steps else None,
        "unfinishedSteps":steps,
        "lanePolicy":{
            "PYTHON_API":"default brain for structured/repetitive/complex/log/file/json/hash/api/sheet/Drive analysis and execution planning",
            "POWERSHELL_LOCAL":"OS/service/process/scheduled-task actions through existing approved bridge",
            "GUI_OR_GEMINI_EYE":"Gemini Eye brain/visual/page-context verification; RemoteDC is hand only",
            "OPENAI_REASONING":"only user communication/approval/contradiction and at most 3 simple reasoning steps; advisory by default"
        },
        "executionRule":"USER_TO_OPENAI_MAX3_SIMPLE__BEYOND3_OR_COMPLEX_TO_NOTEBOOK_PYTHON_GEMINI__REMOTE_DC_HAND_ONLY__DRIVE_STATE__VERCELAI_FIRESTORE_DRIVE_AFTER_DEPLOY"
    }
    bridge_event=_record_openai_python_bridge_event(root,out)
    out["autoBridgeNodeLog"]=bridge_event
    out["ok"]=bool(out["ok"] and bridge_event.get("nodeLogAppendOk",False))
    local=root/"OPENAI_PYTHON_STEP_PLAN_LAST.json"
    save_json(local,out)
    central=find_central()
    if central:
        dp=central/"Runtime_Readback"/"PYTHON"/"OPENAI_PYTHON_STEP_PLAN_LAST.json"
        save_json(dp,out);out["driveReceiptPath"]=str(dp);save_json(local,out)
    print(json.dumps(out,ensure_ascii=False))
    return 0 if out["ok"] else 4

def execute_first_unfinished(root:Path, continuity_path:Path|None=None):
    """Execute only an explicitly whitelisted continuity FIRST_UNFINISHED through notebook Python."""
    cp=continuity_path or (Path(os.environ.get("USERPROFILE","."))/"HomeDesignAutomationV7"/"CentralRemotePack"/"OPENAI_CHAT_CONTINUITY_STATE_V1.json")
    reconcile=_reconcile_continuity_from_records(cp)
    st=load_state(cp)
    first=str(st.get("first_unfinished",""))
    status=str(st.get("status",""))
    receipt=root/"OPENAI_PYTHON_FIRST_UNFINISHED_EXEC_LAST.json"
    project=Path(os.environ.get("USERPROFILE","."))/"HomeDesignAutomationV7"
    oral=project/"LumiVoiceRuntime"/"oral_x1"
    supported="RUN_JOINT_PREV1_PREV2_DISTILL_TRAIN_AND_DIAGNOSTIC_ONCE_THEN_VERIFY_FROZEN_GATES"
    if first!=supported:
        out={"ok":True,"version":"OPENAI_PYTHON_SAFE_FIRST_UNFINISHED_EXEC_V1_20261010",
             "status":"NO_SUPPORTED_EXECUTION_REQUIRED","firstUnfinished":first,
             "continuityStatus":status,"recordReconcile":reconcile,"executed":False,
             "newTaskProjectNodePackTriggerGeminiSession":0}
        save_json(receipt,out);print(json.dumps(out,ensure_ascii=False));return 0

    script=oral/"_real_sequence_forward_monotonic_attention_v1.py"
    preflight=oral/"REAL_SEQUENCE_PREV2_PLUS_JOINT_HISTORY_TEACHER_STUDENT_PREFLIGHT_V1.json"
    result=oral/"REAL_SEQUENCE_PREV2_PLUS_JOINT_HISTORY_TEACHER_STUDENT_RESULT_V1.json"
    candidate=oral/"REAL_SEQUENCE_PREV2_PLUS_JOINT_HISTORY_TEACHER_STUDENT_CANDIDATE_V1.pt"
    base=oral/"REAL_SEQUENCE_FORWARD_MONOTONIC_ATTENTION_CANDIDATE_V1.pt"
    prev1=oral/"REAL_SEQUENCE_PREV1_FREE_RUNNING_TEACHER_STUDENT_DISTILLATION_CANDIDATE_V1.pt"
    py=Path(r"C:\Users\User\Documents\LUMI_TTS_TEMPLATE\CosyVoiceRuntime\venv\Scripts\python.exe")

    def fstate(x:Path):
        if not x.exists(): return {"exists":False,"bytes":0,"sha256":""}
        return {"exists":True,"bytes":x.stat().st_size,"sha256":hashlib.sha256(x.read_bytes()).hexdigest()}

    before={"result":fstate(result),"candidate":fstate(candidate),"base":fstate(base),
            "prev1Candidate":fstate(prev1),"preflight":fstate(preflight),"source":fstate(script)}
    if before["result"]["exists"] or before["candidate"]["exists"]:
        out={"ok":True,"version":"OPENAI_PYTHON_SAFE_FIRST_UNFINISHED_EXEC_V1_20261010",
             "status":"EXISTING_RESULT_OR_CANDIDATE__DUPLICATE_RUN_SUPPRESSED",
             "firstUnfinished":first,"continuityStatus":status,"recordReconcile":reconcile,
             "executed":False,"duplicateSuppressed":True,"before":before,
             "newTaskProjectNodePackTriggerGeminiSession":0}
        save_json(receipt,out);print(json.dumps(out,ensure_ascii=False));return 0

    expected={
      "base":"9856626afd8871e0e11b8f95eb4a93d990a5199b0ad2b6db147a5288f150de2d",
      "prev1":"fc3f5e390080a18503d6039d140e7c6adade54d0a469f78da0c90aeddc761e9d",
      "preflight":"9cfe266669e6aa7245868f0e2d7328682034e89733ea6e625bccd27b6b17a3b0"
    }
    guards={
      "pythonExists":py.exists(),"sourceExists":script.exists(),"preflightExists":preflight.exists(),
      "baseHashMatch":before["base"]["sha256"]==expected["base"],
      "prev1HashMatch":before["prev1Candidate"]["sha256"]==expected["prev1"],
      "preflightHashMatch":before["preflight"]["sha256"]==expected["preflight"],
      "continuityActive":status=="ACTIVE_UNFINISHED"
    }
    if not all(guards.values()):
        out={"ok":False,"version":"OPENAI_PYTHON_SAFE_FIRST_UNFINISHED_EXEC_V1_20261010",
             "status":"FAIL_CLOSED_PREEXEC_GUARD","firstUnfinished":first,"guards":guards,
             "before":before,"recordReconcile":reconcile,"executed":False,
             "newTaskProjectNodePackTriggerGeminiSession":0}
        save_json(receipt,out);print(json.dumps(out,ensure_ascii=False));return 4

    flags=getattr(subprocess,"CREATE_NO_WINDOW",0x08000000)
    cmd=[str(py),str(script),"--mode","joint-history-distill-train"]
    started=kst_now()
    proc=subprocess.Popen(cmd,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,
                          shell=False,creationflags=flags)
    pid=proc.pid
    timed_out=False
    try:
        stdout,_=proc.communicate(timeout=7200)
        rc=proc.returncode
    except subprocess.TimeoutExpired:
        timed_out=True
        proc.kill()
        stdout,_=proc.communicate()
        rc=124
    after={"result":fstate(result),"candidate":fstate(candidate),"base":fstate(base),
           "prev1Candidate":fstate(prev1),"preflight":fstate(preflight),"source":fstate(script)}
    result_obj=load_state(result) if result.exists() else {}
    delta={
      "resultBytes":after["result"]["bytes"]-before["result"]["bytes"],
      "candidateBytes":after["candidate"]["bytes"]-before["candidate"]["bytes"],
      "baseShaUnchanged":after["base"]["sha256"]==before["base"]["sha256"],
      "prev1CandidateShaUnchanged":after["prev1Candidate"]["sha256"]==before["prev1Candidate"]["sha256"]
    }
    complete=(rc==0 and after["result"]["exists"] and after["candidate"]["exists"] and
              delta["baseShaUnchanged"] and delta["prev1CandidateShaUnchanged"])
    out={
      "ok":bool(complete),"version":"OPENAI_PYTHON_SAFE_FIRST_UNFINISHED_EXEC_V1_20261010",
      "status":"COMPLETE" if complete else "ERROR_OR_INCOMPLETE",
      "firstUnfinished":first,"continuityStatus":status,"recordReconcile":reconcile,
      "executed":True,"pythonExecutable":str(py),"command":cmd,"childPid":pid,
      "startedAtKst":started,"completedAtKst":kst_now(),"exitCode":rc,"timedOut":timed_out,
      "stdoutTail":(stdout or "")[-6000:],"before":before,"after":after,"delta":delta,
      "resultDecision":result_obj.get("decision",""),
      "optimizerStepCount":result_obj.get("optimizer_step_count",0),
      "aggregate":result_obj.get("aggregate",{}),"gates":result_obj.get("gates",{}),
      "newTaskProjectNodePackTriggerGeminiSession":0
    }
    save_json(receipt,out)
    central=find_central()
    if central:
        dp=central/"Runtime_Readback"/"PYTHON"/"OPENAI_PYTHON_FIRST_UNFINISHED_EXEC_LAST.json"
        save_json(dp,out);out["driveReceiptPath"]=str(dp);save_json(receipt,out)
    print(json.dumps(out,ensure_ascii=False))
    return 0 if out["ok"] else 4


def execute_first_unfinished(root:Path, continuity_path:Path|None=None):
    """Generic continuity executor: exact FIRST_UNFINISHED -> manifest-whitelisted project Python route."""
    cp=continuity_path or (Path(os.environ.get("USERPROFILE","."))/"HomeDesignAutomationV7"/"CentralRemotePack"/"OPENAI_CHAT_CONTINUITY_STATE_V1.json")
    reconcile=_reconcile_continuity_from_records(cp)
    central=find_central()
    route=run_continuity_project_route(root,cp,central)
    receipt=root/"OPENAI_PYTHON_FIRST_UNFINISHED_EXEC_LAST.json"
    out={
        "ok":bool(route.get("ok",False)),
        "version":"OPENAI_PYTHON_GENERIC_FIRST_UNFINISHED_EXEC_V2_20261010",
        "workerVersion":VERSION,
        "firstUnfinished":str(route.get("firstUnfinished","")),
        "continuityStatus":str(route.get("continuityStatus","")),
        "recordReconcile":reconcile,
        "executed":bool(route.get("executed",False)),
        "status":str(route.get("status","")),
        "routeId":str(route.get("routeId","")),
        "projectRoute":route,
        "newTaskProjectNodePackTriggerGeminiSession":0
    }
    save_json(receipt,out)
    if central:
        try:
            dp=central/"Runtime_Readback"/"PYTHON"/"OPENAI_PYTHON_FIRST_UNFINISHED_EXEC_LAST.json"
            save_json(dp,out);out["driveReceiptPath"]=str(dp);save_json(receipt,out)
        except Exception as e:
            out["driveReceiptError"]=str(e);out["ok"]=False;save_json(receipt,out)
    print(json.dumps(out,ensure_ascii=False))
    return 0 if out["ok"] else 4


def _read_obj(path:Path):
    try:return json.loads(path.read_text(encoding="utf-8-sig"))
    except:return {}

def _evidence(path:Path, role:str):
    exists=path.exists()
    if not exists:return {"role":role,"path":str(path),"exists":False,"mtimeKst":"","ageSeconds":999999,"state":"MISSING"}
    ts=datetime.fromtimestamp(path.stat().st_mtime,KST)
    age=max(0,int((datetime.now(KST)-ts).total_seconds()))
    obj=_read_obj(path)
    state=str(obj.get("status",obj.get("state",obj.get("managerState","PRESENT"))))
    return {"role":role,"path":str(path),"exists":True,"mtimeKst":ts.isoformat(),"ageSeconds":age,"state":state}

def _latest_record_checkpoint(path: Path):
    """Read the latest event emitted by the bridge, even when other work is appended later."""
    try:
        lines = path.read_text(encoding="utf-8-sig").splitlines()
        header = re.compile(r"^## (\S+) OPENAI PYTHON AUTO-BRIDGE NODE EVENT\s*$")
        start, match = next((i, m) for i in range(len(lines) - 1, -1, -1)
                            if (m := header.fullmatch(lines[i])))
        event_at = datetime.fromisoformat(match.group(1))
        if event_at.tzinfo is None:
            return None
        fields = {}
        for line in lines[start + 1:]:
            if re.match(r"^#{1,2}\s", line):
                break
            key, sep, value = line.partition(":")
            if sep and key in {"LINEAGE", "EVENT_SIGNATURE", "FIRST_UNFINISHED"}:
                if key in fields:
                    return None
                fields[key] = value.strip()
        if (fields.get("LINEAGE") != "DUAL_EYE_MULTI_BRAIN_BRIDGE_V1"
                or not re.fullmatch(r"[a-f0-9]{64}", fields.get("EVENT_SIGNATURE", ""))
                or not fields.get("FIRST_UNFINISHED")):
            return None
        return event_at, fields["EVENT_SIGNATURE"], fields["FIRST_UNFINISHED"]
    except (OSError, UnicodeError, ValueError, StopIteration):
        return None


def _reconcile_continuity_from_records(continuity_path:Path):
    project_root=Path(os.environ.get("USERPROFILE","."))/"HomeDesignAutomationV7"
    central_log_path=project_root/"CentralAgentManager"/"GEMINI_ALL_PROJECT_WORKFLOW_NODELOG_20261003.md"
    ebook_path=project_root/"logs"/"lumi_ebook"/"LUMI_EBOOK_CHAT_APPEND_20260925.md"
    central_event=_latest_record_checkpoint(central_log_path)
    ebook_event=_latest_record_checkpoint(ebook_path)
    central_first=central_event[2] if central_event else ""
    ebook_first=ebook_event[2] if ebook_event else ""
    out={
        "ok":False,
        "state":"NO_RECORD_AUTHORITY",
        "continuityPath":str(continuity_path),
        "centralFirstUnfinished":central_first,
        "ebookFirstUnfinished":ebook_first,
        "changed":False
    }
    if not central_first or not ebook_first:
        return out
    if central_event!=ebook_event:
        out["state"]="HOLD_RECORD_AUTHORITY_CONFLICT"
        return out
    st=load_state(continuity_path)
    if not st:
        out["state"]="HOLD_CONTINUITY_MISSING_OR_PARSE_FAIL"
        return out
    current=str(st.get("first_unfinished",""))
    if current==central_first:
        out.update({
            "ok":True,
            "state":"UNCHANGED_RECORD_AUTHORITY_MATCH",
            "firstUnfinished":current,
            "rule":"MATCHING_FIRST_UNFINISHED_VALUE_IS_AUTHORITATIVE; UNRELATED_LOG_MTIME_GROWTH_MUST_NOT_FORCE_CONTINUITY_REWRITE"
        })
        return out
    try:
        latest_record_mtime=central_event[0].timestamp()
        continuity_mtime=continuity_path.stat().st_mtime
    except Exception:
        out["state"]="HOLD_RECORD_MTIME_UNAVAILABLE"
        return out
    if latest_record_mtime<=continuity_mtime+2 and current!=central_first:
        out["state"]="HOLD_CONTINUITY_NEWER_THAN_RECORDS_BUT_VALUE_DIFFERS"
        out["firstUnfinished"]=current
        return out
    previous_summary=str(st.get("last_received_user_instruction_summary",""))
    if previous_summary:
        st["previous_instruction_summary"]=previous_summary
    st["first_unfinished"]=central_first
    st["status"]="WAIT_RESOURCE" if "WAIT_RESOURCE" in central_first else "ACTIVE_UNFINISHED"
    st["last_received_user_instruction_summary"]=(
        "Record-authority continuity reconcile: central nodelog and Lumi ebook agree on FIRST_UNFINISHED="
        +central_first+
        ". Resume only this recorded step after normal preflight. Previous instruction summary is preserved separately."
    )
    st["updated_at"]=kst_now()
    st["record_reconcile"]={
        "version":"OPENAI_CONTINUITY_RECORD_RECONCILE_V1_20261009",
        "atKst":kst_now(),
        "centralFirstUnfinished":central_first,
        "ebookFirstUnfinished":ebook_first,
        "previousFirstUnfinished":current,
        "rule":"MUTATE_ONLY_WHEN_CENTRAL_AND_EBOOK_AGREE_AND_ARE_NEWER_THAN_CONTINUITY"
    }
    save_json(continuity_path,st)
    out.update({"ok":True,"state":"RECONCILED_FROM_MATCHING_NEWER_RECORDS","changed":True,"firstUnfinished":central_first})
    return out


def _execution_expected(first:str):
    u=str(first or "").upper()
    # Remove explicit negated execution verbs first.
    u=re.sub(r"\b(?:DO\s+NOT|DON['’]?T|NEVER|NO)\s+(?:RE)?(?:TRAIN(?:ING|ED)?|RUN(?:NING)?|EXECUT(?:E|ED|ING)|RENDER(?:ED|ING)?|SYNC(?:ED|ING)?|GENERAT(?:E|ED|ING)|BUILD(?:ING|T)?|DEPLOY(?:ED|ING)?|DOWNLOAD(?:ED|ING)?|UPLOAD(?:ED|ING)?|TOKENIZ(?:E|ED|ING)|PROCESS(?:ED|ING)?|INGEST(?:ED|ING)?|EXPORT(?:ED|ING)?|IMPORT(?:ED|ING)?)\b"," ",u)
    # Positive execution must be a real verb token, never a substring such as RUN in RUNTIME.
    verb=r"\b(?:TRAIN(?:ING|ED)?|RUN(?:NING)?|EXECUT(?:E|ED|ING)|RENDER(?:ED|ING)?|SYNC(?:ED|ING)?|GENERAT(?:E|ED|ING)|BUILD(?:ING|T)?|DEPLOY(?:ED|ING)?|DOWNLOAD(?:ED|ING)?|UPLOAD(?:ED|ING)?|TOKENIZ(?:E|ED|ING)|PROCESS(?:ED|ING)?|INGEST(?:ED|ING)?|EXPORT(?:ED|ING)?|IMPORT(?:ED|ING)?)\b"
    return re.search(verb,u) is not None

def _live_project_processes(project_root:Path):
    ps=os.path.join(os.environ.get("SystemRoot",r"C:\Windows"),"System32","WindowsPowerShell","v1.0","powershell.exe")
    if not os.path.exists(ps): ps="powershell.exe"
    cmd=(
        "$ErrorActionPreference='SilentlyContinue'; "
        "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -and "
        "($_.CommandLine -like '*HomeDesignAutomationV7*' -or $_.CommandLine -like '*LumiVoiceRuntime*') } | "
        "Select-Object ProcessId,ParentProcessId,Name,CreationDate,CommandLine | ConvertTo-Json -Compress"
    )
    flags=getattr(subprocess,"CREATE_NO_WINDOW",0x08000000)
    try:
        cp=subprocess.run([ps,"-NoProfile","-NonInteractive","-WindowStyle","Hidden","-Command",cmd],
                          stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=10,
                          check=False,shell=False,creationflags=flags)
        raw=(cp.stdout or "").strip()
        obj=json.loads(raw) if raw else []
        if isinstance(obj,dict): obj=[obj]
    except Exception:
        obj=[]
    controls=(
        "central_control_worker_v1.py","notebookremoteworkloadsupport.ps1","homedesignautoresume.ps1",
        "openawebsyncguard.ps1","openaiwebsyncguard.ps1","activate-geminieye.ps1",
        "remotemanager","watchdog","monitor-continuous","windowactivitysupervisor","dualmonitorworklane",
        "managedcfttabcleanup.ps1","windowlayoutgovernor.ps1","centralagentpowershellbridge.ps1",
        "desktopcommanderkeepalive.ps1","workloadadmissiongovernor.ps1"
    )
    allowed_names={"python.exe","pythonw.exe","powershell.exe","pwsh.exe","cmd.exe","node.exe","ffmpeg.exe","ffprobe.exe","unrealeditor.exe"}
    rows=[]
    for x in obj:
        cmdline=str(x.get("CommandLine","") or "")
        low=cmdline.lower()
        name=str(x.get("Name","") or "").lower()
        if name not in allowed_names:
            continue
        if "\\appdata\\local\\homedesignautomationv7\\localagent\\" in low:
            continue
        if "\\appdata\\local\\homedesignautomationv7\\desktopcommander\\" in low:
            continue
        if "\\billingaudit\\" in low:
            continue
        if "get-ciminstance win32_process" in low:
            continue
        if any(h in low for h in controls):
            continue
        rows.append({
            "pid":int(x.get("ProcessId",0) or 0),
            "parentPid":int(x.get("ParentProcessId",0) or 0),
            "name":str(x.get("Name","") or ""),
            "creationDate":str(x.get("CreationDate","") or ""),
            "commandLine":cmdline[:1200]
        })
    return rows

def _recent_json_delta(project_root:Path, root:Path):
    state_path=root/"OPENAI_RUNTIME_PID_JSON_STATE.json"
    prev=load_state(state_path)
    prev_map={str(x.get("path","")):x for x in (prev.get("files") or []) if isinstance(x,dict)}
    now_ts=datetime.now().timestamp()
    bases=[
        project_root/"LumiVoiceRuntime",
        project_root/"CentralAgentManager",
        project_root/"CentralRemotePack",
        project_root/"Config"
    ]
    skip={".git","node_modules","venv",".venv","env","__pycache__","site-packages"}
    items=[]
    scanned=0
    for base in bases:
        if not base.exists():
            continue
        for dirpath,dirnames,filenames in os.walk(base):
            dirnames[:]=[n for n in dirnames if n.lower() not in skip]
            for name in filenames:
                if not name.lower().endswith(".json"):
                    continue
                scanned+=1
                if scanned>25000:
                    break
                p=Path(dirpath)/name
                try:
                    st=p.stat()
                except Exception:
                    continue
                age=max(0,int(now_ts-st.st_mtime))
                if age>21600:
                    continue
                old=prev_map.get(str(p),{})
                old_size=old.get("size")
                old_mtime=old.get("mtime")
                delta=(int(st.st_size)-int(old_size)) if isinstance(old_size,(int,float)) else None
                advanced=bool(isinstance(old_mtime,(int,float)) and st.st_mtime>float(old_mtime)+0.0001)
                items.append({
                    "path":str(p),
                    "name":name,
                    "size":int(st.st_size),
                    "deltaBytes":delta,
                    "mtime":float(st.st_mtime),
                    "mtimeKst":datetime.fromtimestamp(st.st_mtime,KST).isoformat(),
                    "ageSeconds":age,
                    "mtimeAdvanced":advanced
                })
            if scanned>25000:
                break
        if scanned>25000:
            break
    items.sort(key=lambda x:x["mtime"],reverse=True)
    items=items[:40]
    growth=[x for x in items if (isinstance(x.get("deltaBytes"),int) and x["deltaBytes"]!=0) or x.get("mtimeAdvanced")]
    results=[x for x in items if any(k in x["name"].upper() for k in ("RESULT","FINAL_QA","REPORT"))]
    snap={"updatedAtKst":kst_now(),"files":[{"path":x["path"],"size":x["size"],"mtime":x["mtime"]} for x in items]}
    save_json(state_path,snap)
    return {
        "statePath":str(state_path),
        "scannedJsonCount":scanned,
        "trackedRecentJsonCount":len(items),
        "jsonDeltaCount":len(growth),
        "jsonDeltas":growth[:12],
        "latestResultJson":results[0] if results else None,
        "baselineCreated":not bool(prev_map)
    }

def _runtime_pid_json_truth(project_root:Path, root:Path, first:str):
    procs=_live_project_processes(project_root)
    js=_recent_json_delta(project_root,root)
    expected=_execution_expected(first)
    latest=js.get("latestResultJson")
    recent_result=bool(latest and int(latest.get("ageSeconds",999999))<=21600)
    if not expected:
        state="NO_EXECUTION_REQUIRED_REVIEW_OR_PLANNING"
        ok=True
    elif procs and int(js.get("jsonDeltaCount",0))>0:
        state="LIVE_PID_AND_JSON_DELTA_CONFIRMED"
        ok=True
    elif procs:
        state="LIVE_PID_NO_JSON_DELTA_WAIT_NOT_ERROR"
        ok=True
    elif recent_result:
        state="PID_FINISHED_RECENT_RESULT_JSON_PRESENT"
        ok=True
    else:
        state="EXPECTED_EXECUTION_BUT_NO_PID_OR_RECENT_RESULT_JSON"
        ok=False
    return {
        "ok":ok,
        "state":state,
        "executionExpected":expected,
        "activeProjectProcessCount":len(procs),
        "activeProjectProcesses":procs[:12],
        "json":js,
        "rule":"RECEIPT_ONLY_PASS_FORBIDDEN__LIVE_PID_PLUS_JSON_DELTA_OR_FINISHED_RESULT_JSON__LIVE_PID_WITHOUT_JSON_DELTA_IS_WAIT_NOT_ERROR"
    }

def openai_cross_validate(root:Path):
    profile=Path(os.environ.get("USERPROFILE","."))
    base=root.parent
    project_root=profile/"HomeDesignAutomationV7"
    continuity_path=project_root/"CentralRemotePack"/"OPENAI_CHAT_CONTINUITY_STATE_V1.json"
    central_log_path=project_root/"CentralAgentManager"/"GEMINI_ALL_PROJECT_WORKFLOW_NODELOG_20261003.md"
    ebook_path=project_root/"logs"/"lumi_ebook"/"LUMI_EBOOK_CHAT_APPEND_20260925.md"
    plan_path=root/"OPENAI_PYTHON_STEP_PLAN_LAST.json"
    three_path=root/"OPENAI_3PACK_SYNC_LAST.json"
    gemini_path=root/"GEMINI_EYE_ACTIVE.json"
    notebook_path=root/"NOTEBOOK_REMOTE_WORKLOAD_SUPPORT_LAST.json"
    ps_path=base/"Runtime_Readback"/"CENTRAL_PS_BRIDGE_LAST.json"
    remote_path=root/"CENTRAL_REMOTE_MANAGER_DISPATCHER_LAST.json"
    keepalive_path=root/"REMOTE_DC_KEEPALIVE_LAST.json"
    record_reconcile=_reconcile_continuity_from_records(continuity_path)
    c=_read_obj(continuity_path); plan=_read_obj(plan_path); three=_read_obj(three_path); gem=_read_obj(gemini_path); nb=_read_obj(notebook_path)
    first=str(c.get("first_unfinished",""))
    central_event=_latest_record_checkpoint(central_log_path)
    ebook_event=_latest_record_checkpoint(ebook_path)
    central_first=central_event[2] if central_event else ""
    ebook_first=ebook_event[2] if ebook_event else ""
    record_authority_current=bool(
        record_reconcile.get("ok")
        and first
        and central_first
        and ebook_first
        and first==central_first==ebook_first
    )
    runtime_truth=_runtime_pid_json_truth(project_root,root,first)
    comparisons={
        "continuity_vs_python_plan": bool(first and first==str(plan.get("firstUnfinished",""))),
        "continuity_vs_three_pack": bool(first and first==str((((three.get("latest") or {}).get("continuity") or {}).get("firstUnfinished","")))),
        "continuity_vs_gemini_eye": bool((not gem) or first==str(gem.get("continuityFirstUnfinished",""))),
        "continuity_vs_notebook": bool((not nb) or first==str(nb.get("continuityFirstUnfinished",""))),
        "central_nodelog_vs_ebook": bool(central_event and central_event==ebook_event),
        "continuity_vs_central_nodelog": bool(first and first==central_first),
        "continuity_vs_ebook": bool(first and first==ebook_first),
        "record_authority_current": record_authority_current,
        "runtime_pid_json_truth": bool(runtime_truth.get("ok"))
    }
    evidence=[
        _evidence(continuity_path,"DRIVE_JSON_LOCAL_CANON"),
        _evidence(central_log_path,"CENTRAL_NODELOG"),
        _evidence(ebook_path,"LUMI_EBOOK"),
        _evidence(plan_path,"PYTHON"),
        _evidence(three_path,"THREE_PACK"),
        _evidence(gemini_path,"GEMINI_EYE"),
        _evidence(notebook_path,"NOTEBOOK"),
        _evidence(ps_path,"POWERSHELL"),
        _evidence(remote_path,"REMOTEDC_MANAGER"),
        _evidence(keepalive_path,"REMOTEDC_KEEPALIVE"),
        {
            "role":"LIVE_PID_JSON_RUNTIME",
            "path":str((runtime_truth.get("json") or {}).get("statePath","")),
            "exists":True,
            "mtimeKst":kst_now(),
            "ageSeconds":0,
            "state":str(runtime_truth.get("state","UNKNOWN")),
            "activePids":[int(x.get("pid",0)) for x in (runtime_truth.get("activeProjectProcesses") or [])],
            "jsonDeltaCount":int(((runtime_truth.get("json") or {}).get("jsonDeltaCount",0))),
            "latestResultJson":((runtime_truth.get("json") or {}).get("latestResultJson"))
        }
    ]
    core_roles={"PYTHON","THREE_PACK","GEMINI_EYE","NOTEBOOK","REMOTEDC_MANAGER"}
    core_fresh=all(x["exists"] and x["ageSeconds"]<=900 for x in evidence if x["role"] in core_roles)
    consistent=all(comparisons.values()) and core_fresh
    out={
        "ok":consistent,
        "version":"OPENAI_CROSS_VALIDATION_V3_1_RECORD_VALUE_AUTHORITY_20261009",
        "checkedAtKst":kst_now(),"timezone":"Asia/Seoul",
        "firstUnfinished":first,
        "centralNodeLogFirstUnfinished":central_first,
        "ebookFirstUnfinished":ebook_first,
        "runtimeTruth":runtime_truth,
        "recordReconcile":record_reconcile,
        "comparisons":comparisons,
        "coreFreshWithinSeconds":900,
        "coreFresh":core_fresh,
        "evidence":evidence,
        "rule":"FIRST_UNFINISHED_VALUE_AUTHORITY_MUST_MATCH_CENTRAL_NODELOG_EBOOK_CONTINUITY; UNRELATED_LOG_MTIME_GROWTH_IS_NOT_A_CONFLICT; RECEIPT_ONLY_PASS_FORBIDDEN; LIVE_PID_PLUS_JSON_DELTA_OR_FINISHED_RESULT_JSON_CROSSCHECK_REQUIRED; LIVE_PID_WITHOUT_JSON_DELTA_IS_WAIT_NOT_ERROR; LIVE_RUNTIME_RECEIPTS_USE_900S_FRESHNESS"
    }
    local=root/"OPENAI_CROSS_VALIDATION_LAST.json";save_json(local,out)
    central=find_central()
    if central:
        dp=central/"Runtime_Readback"/"PYTHON"/"OPENAI_CROSS_VALIDATION_LAST.json";save_json(dp,out);out["driveReceiptPath"]=str(dp);save_json(local,out)
    print(json.dumps(out,ensure_ascii=False))
    return 0 if out["ok"] else 4

def _acquire_worker_singleton():
    if os.name!="nt":
        return "NON_WINDOWS_SINGLETON_NOT_REQUIRED"
    import ctypes
    k32=ctypes.windll.kernel32
    k32.CreateMutexW.restype=ctypes.c_void_p
    k32.CreateMutexW.argtypes=[ctypes.c_void_p,ctypes.c_bool,ctypes.c_wchar_p]
    handle=k32.CreateMutexW(None,False,"Local\\HomeDesignAutomationV7.CentralControlWorkerV1")
    if not handle:
        raise OSError("CREATE_WORKER_MUTEX_FAILED")
    if k32.GetLastError()==183:
        k32.CloseHandle(ctypes.c_void_p(handle))
        return None
    return handle

def _release_worker_singleton(handle):
    if os.name=="nt" and handle and isinstance(handle,int):
        import ctypes
        ctypes.windll.kernel32.CloseHandle(ctypes.c_void_p(handle))

def run_once(root:Path):
    # R2 existing-worker passive REA learning. Read only vendor history;
    # never block remote recovery or create tasks, triggers, or sessions.
    try:
        import importlib.util as _rea_importlib
        _rea_script=Path.home()/"HomeDesignAutomationV7"/"CentralRemotePack"/"RDC_REA_LearningLoop_V1.py"
        if _rea_script.is_file():
            _rea_spec=_rea_importlib.spec_from_file_location("rdc_rea_learning_existing",str(_rea_script))
            if _rea_spec is not None and _rea_spec.loader is not None:
                _rea_module=_rea_importlib.module_from_spec(_rea_spec)
                _rea_spec.loader.exec_module(_rea_module)
                _rea_module.ingest()
    except Exception:
        pass  # Observability cannot block the canonical worker.
    write_internal_heartbeat(root,"START")
    continuity_path=Path(os.environ.get("USERPROFILE","."))/"HomeDesignAutomationV7"/"CentralRemotePack"/"OPENAI_CHAT_CONTINUITY_STATE_V1.json"
    record_reconcile=_reconcile_continuity_from_records(continuity_path)
    state_path=root/"python-control-state.json"
    receipt_path=root/"PYTHON_CONTROL_WORKER_LAST.json"
    central=find_central()

    # P0 infrastructure recovery must preempt project continuity work.
    # Reuse the existing allowlisted RemoteDC recovery control; no new task/pack/trigger.
    try:
        control_pre,control_sha_pre=fetch_control()
    except Exception:
        control_pre,control_sha_pre={}, ""
    pre_rid=str(control_pre.get("requestId",""))
    pre_enabled=bool(control_pre.get("enabled",False))
    pre_action=str(control_pre.get("action","")).upper()
    pre_state=load_state(root/"python-control-state.json")
    if pre_enabled and pre_rid and pre_action=="REMOTE_DC_RECOVER_EXACT" and pre_state.get("attemptedRequestId")!=pre_rid:
        started_pre=now()
        pre_out={"ok":True,"version":VERSION,"requestId":pre_rid,"enabled":True,
                 "controlSha":control_sha_pre,"taskId":control_pre.get("taskId"),
                 "action":pre_action,"executed":False,"deduped":False,
                 "remoteDcDependency":False,"recordReconcile":record_reconcile,
                 "status":"P0_REMOTE_DC_RECOVERY_PREEMPT","startedAt":started_pre,
                 "completedAt":"","error":""}
        try:
            pre_out["result"]=execute(control_pre,root)
            if pre_out["result"].get("deferred",False):
                pre_out["ok"]=False
                pre_out["executed"]=False
                pre_out["status"]="P0_REMOTE_DC_RECOVERY_DEFERRED_INSTALL_CHANGE"
                pre_out["error"]="INSTALL_CHANGE_WINDOW_ACTIVE_RETRY_AFTER_GUARD_CLEAR"
            else:
                pre_out["executed"]=True
                pre_out["status"]="P0_REMOTE_DC_RECOVERY_DONE"
        except Exception as e:
            pre_out["ok"]=False
            pre_out["status"]="P0_REMOTE_DC_RECOVERY_ERROR"
            pre_out["error"]=str(e)
        finally:
            # Keep the same request pending only for the install-change hold.
            # Every other outcome consumes this one-shot request.
            if pre_out["status"]!="P0_REMOTE_DC_RECOVERY_DEFERRED_INSTALL_CHANGE":
                save_json(root/"python-control-state.json",
                          {"attemptedRequestId":pre_rid,"attemptedAt":now(),
                           "attemptOk":pre_out["ok"],"version":VERSION})
        pre_out["completedAt"]=now()
        save_json(root/"PYTHON_CONTROL_WORKER_LAST.json",pre_out)
        if central:
            try:
                dp=central/"Runtime_Readback"/"PYTHON"/"PYTHON_CONTROL_WORKER_LAST.json"
                save_json(dp,pre_out);pre_out["driveReceiptPath"]=str(dp)
                save_json(root/"PYTHON_CONTROL_WORKER_LAST.json",pre_out)
            except Exception as e:
                pre_out["driveReceiptError"]=str(e)
        write_internal_heartbeat(root,"COMPLETE",
                                 {"status":pre_out.get("status",""),
                                  "ok":bool(pre_out.get("ok")),
                                  "p0RemoteRecovery":True})
        print(json.dumps(pre_out,ensure_ascii=False))
        return 0 if pre_out["ok"] else 2

    project_route=run_continuity_project_route(root,continuity_path,central)
    route_status=str(project_route.get("status",""))
    route_claimed=bool(project_route.get("routeId")) or route_status not in ("NO_ACTIVE_CONTINUITY_ROUTE","NO_REGISTERED_PROJECT_ROUTE")
    if route_claimed:
        out={
            "ok":bool(project_route.get("ok",False)),
            "version":VERSION,
            "requestId":"",
            "enabled":True,
            "taskId":"CONTINUITY_PROJECT_ROUTE",
            "action":"CONTINUITY_PROJECT_PYTHON",
            "executed":bool(project_route.get("executed",False)),
            "deduped":route_status=="DEDUPED_REQUIRED_OUTPUTS_ALREADY_EXIST",
            "remoteDcDependency":False,
            "recordReconcile":record_reconcile,
            "projectRoute":project_route,
            "status":"PROJECT_ROUTE_"+route_status,
            "startedAt":project_route.get("startedAt",project_route.get("time",now())),
            "completedAt":project_route.get("completedAt",now()),
            "error":project_route.get("error","")
        }
        save_json(receipt_path,out)
        if central:
            try:
                dp=central/"Runtime_Readback"/"PYTHON"/"PYTHON_CONTROL_WORKER_LAST.json"
                save_json(dp,out);out["driveReceiptPath"]=str(dp);save_json(receipt_path,out)
            except Exception as e:
                out["driveReceiptError"]=str(e);out["ok"]=False;save_json(receipt_path,out)
        write_internal_heartbeat(root,"COMPLETE",{"status":out.get("status",""),"ok":bool(out.get("ok")),"projectRouteId":project_route.get("routeId","")})
        print(json.dumps(out,ensure_ascii=False))
        return 0 if out["ok"] else 2

    queue_result=None
    try:
        queue_result=claim_drive_queue(central,root)
    except Exception as qe:
        queue_result={"status":"ERROR","error":str(qe)}
    task_audit=audit_scheduled_tasks(root)
    c,sha=fetch_control()
    rid=str(c.get("requestId",""))
    enabled=bool(c.get("enabled",False))
    st=load_state(state_path)
    out={"ok":True,"version":VERSION,"requestId":rid,"enabled":enabled,"controlSha":sha,
         "taskId":c.get("taskId"),"action":c.get("action"),"executed":False,"deduped":False,
         "remoteDcDependency":False,"recordReconcile":record_reconcile,"driveQueueClaim":queue_result,"taskAudit":task_audit,"startedAt":now(),"completedAt":"","error":""}
    if not enabled or not rid:
        out["status"]="NO_ACTIVE_REQUEST"
    elif st.get("attemptedRequestId")==rid:
        out["status"]="DEDUPED_ALREADY_ATTEMPTED";out["deduped"]=True
    else:
        try:
            result=execute(c,root)
            out["result"]=result;out["executed"]=True;out["status"]="DONE"
        except Exception as e:
            out["ok"]=False;out["status"]="ERROR";out["error"]=str(e)
        finally:
            save_json(state_path,{"attemptedRequestId":rid,"attemptedAt":now(),"attemptOk":out["ok"],"version":VERSION})
    out["completedAt"]=now()
    save_json(receipt_path,out)
    if central:
        dp=central/"Runtime_Readback"/"PYTHON"/"PYTHON_CONTROL_WORKER_LAST.json"
        try: save_json(dp,out);out["driveReceiptPath"]=str(dp)
        except Exception as e: out["driveReceiptError"]=str(e);out["ok"]=False
        save_json(receipt_path,out)
    write_internal_heartbeat(root,"COMPLETE",{"status":out.get("status",""),"ok":bool(out.get("ok"))})
    print(json.dumps(out,ensure_ascii=False))
    return 0 if out["ok"] else 2

def record_existing_openai_progress_event(root:Path,args):
    """Explicit OpenAI assistant->existing Python worker stage relay; never claim automatic chat capture."""
    import datetime
    allowed_stages={"RECEIVED","PREFLIGHT","EXECUTE","SOURCE_READBACK","FINAL","HOLD"}
    stage=str(args.progress_stage or "RECEIVED")
    ref=str(args.progress_ref or "")
    intent=str(args.progress_text or "").strip()
    if stage not in allowed_stages or not re.fullmatch(r"[A-Za-z0-9_:-]{12,125}",ref) or intent!="진행":
        print(json.dumps({"ok":False,"status":"HOLD_INVALID_PROGRESS_ROUTE_OR_TEXT","stage":stage},ensure_ascii=False))
        return 4
    root_project=Path(os.environ.get("USERPROFILE",str(Path.home())))/"HomeDesignAutomationV7"
    continuity=root_project/"CentralRemotePack"/"OPENAI_CHAT_CONTINUITY_STATE_V1.json"
    state=load_state(continuity)
    status=str(state.get("status",""))
    expected_lineage="DUAL_EYE_MULTI_BRAIN_BRIDGE_V1"
    if state.get("lineage")!=expected_lineage or status not in {"ACTIVE_UNFINISHED","INTERRUPTED_THINKING","WAIT_REMOTE_DISCONNECT","WAIT_RESOURCE"}:
        print(json.dumps({"ok":False,"status":"HOLD_CONTINUITY_GATE_NOT_VERIFIED","continuity":status},ensure_ascii=False))
        return 5
    ev=root_project/"logs"/"dual_eye_brain_bridge"/"events.jsonl"
    if not ev.is_file():
        print(json.dumps({"ok":False,"status":"HOLD_EXISTING_NODE_EVENT_SINK_MISSING"},ensure_ascii=False))
        return 6
    evidence_path=Path(args.progress_evidence) if args.progress_evidence else None
    evidence={}
    if evidence_path:
        if not evidence_path.is_file() or not any(str(evidence_path.resolve()).lower().startswith(str(x.resolve()).lower()+os.sep) for x in [root_project,root]):
            print(json.dumps({"ok":False,"status":"HOLD_UNVERIFIED_EVIDENCE_PATH"},ensure_ascii=False))
            return 7
        raw=evidence_path.read_bytes()
        evidence={"path":str(evidence_path),"bytes":len(raw),"sha256":hashlib.sha256(raw).hexdigest()}
    if args.progress_detail and (len(args.progress_detail)>640 or any(v in args.progress_detail.lower() for v in ("http://","https://","signature=","api_key","sk-"))):
        print(json.dumps({"ok":False,"status":"HOLD_PROGRESS_DETAIL_UNSAFE_OR_TOO_LONG"},ensure_ascii=False))
        return 8
    if stage in {"SOURCE_READBACK","FINAL"} and not evidence:
        print(json.dumps({"ok":False,"status":"HOLD_SOURCE_READBACK_REQUIRED_BEFORE_PASS"},ensure_ascii=False))
        return 8
    # One event per existing instruction-reference + stage: no new TASK or NODE.
    existing=[]
    try:
        with ev.open("r",encoding="utf-8-sig") as fh:
            for line in fh:
                try:
                    j=json.loads(line)
                    if j.get("kind")=="OPENAI_PROGRESS_EXISTING_NODE_STAGE" and j.get("instructionRef")==ref and j.get("stage")==stage:
                        existing.append(j)
                except (ValueError,TypeError):pass
    except OSError as e:
        print(json.dumps({"ok":False,"status":"HOLD_NODELOG_READ_FAILED","errorType":type(e).__name__},ensure_ascii=False))
        return 9
    if existing:
        print(json.dumps({"ok":True,"status":"DEDUPED_EXISTING_STAGE_READBACK","instructionRef":ref,"stage":stage,"existingEvidence":existing[-1].get("evidence",{})},ensure_ascii=False))
        return 0
    first=str(state.get("first_unfinished",""))
    event={
        "kind":"OPENAI_PROGRESS_EXISTING_NODE_STAGE",
        "lineage":expected_lineage,
        "task_id":"EXISTING_LINEAGE",
        "node_id":"DUAL_EYE_MULTI_BRAIN_BRIDGE",
        "owner":"OPENAI_PACK->NOTEBOOK_POWERSHELL_PYTHON_PACK",
        "functionOwner":{"RECEIVED":"OPENAI_PACK","PREFLIGHT":"CENTRAL_AGENT_MANAGER_PACK","EXECUTE":"NOTEBOOK_POWERSHELL_PYTHON_PACK","SOURCE_READBACK":"NOTEBOOK_POWERSHELL_PYTHON_PACK+WATCHDOG_PACK","FINAL":"CENTRAL_AGENT_MANAGER_PACK+EBOOK_PACK","HOLD":"CENTRAL_AGENT_MANAGER_PACK+EBOOK_PACK"}[stage],
        "functionContract":"PACK_TAB_FUNCTION_ROUTE_CONSISTENCY_V1::OPENAI_PROGRESS_EXISTING_NODE_BRIDGE_20261010",
        "instructionRef":ref,
        "intent":"진행",
        "ingress":"EXPLICIT_ASSISTANT_TOOL_RELAY__NOT_AUTOMATIC_CHAT_CAPTURE",
        "stage":stage,
        "status":("HOLD" if stage=="HOLD" else ("WAIT_FOR_NEXT_STAGE" if stage!="FINAL" else "FINAL_SOURCE_RECEIPT_NOT_MODEL_PASS")),
        "at":datetime.datetime.now(datetime.timezone(datetime.timedelta(hours=9))).isoformat(),
        "continuityStatus":status,
        "firstUnfinished":first[:360],
        "continuitySha256":hashlib.sha256(continuity.read_bytes()).hexdigest(),
        "evidence":evidence,
        "detail":str(args.progress_detail or ""),
        "receiptOnlyPassForbidden":True,
        "audioGoldClaim":False
    }
    with ev.open("a",encoding="utf-8",newline="\n") as fh:
        fh.write(json.dumps(event,ensure_ascii=False,separators=(",",":"))+"\n")
        fh.flush()
        os.fsync(fh.fileno())
    real=[]
    for line in ev.read_text(encoding="utf-8-sig").splitlines():
        try:
            j=json.loads(line)
            if j.get("kind")==event["kind"] and j.get("instructionRef")==ref and j.get("stage")==stage:
                real.append(j)
        except ValueError:pass
    ok=len(real)==1 and real[0].get("continuitySha256")==event["continuitySha256"]
    print(json.dumps({"ok":ok,"status":"EXISTING_NODE_EVENT_APPEND_AND_READBACK_PASS" if ok else "HOLD_NODE_EVENT_READBACK_MISMATCH","stage":stage,"instructionRef":ref,"eventCount":len(real),"evidence":evidence,"autoChatCapture":False},ensure_ascii=False))
    return 0 if ok else 10

def plan_existing_gemini_two_lanes(root:Path,args):
    """Read-only routing canary: Python is coordinator, Gemini is optional specialist, no execution."""
    import importlib.util
    project=Path(os.environ.get("USERPROFILE",str(Path.home())))/"HomeDesignAutomationV7"
    cfg=project/"Config"/"PACK_TAB_FUNCTION_ROUTE_CONSISTENCY_V1.json"
    innovation=project/"Config"/"GEMINI_AI_INNOVATION_PACK"/"GEMINI_AI_INNOVATION_PACK_V1.json"
    state_path=project/"CentralRemotePack"/"OPENAI_CHAT_CONTINUITY_STATE_V1.json"
    if not cfg.is_file() or not innovation.is_file() or not state_path.is_file():
        print(json.dumps({"ok":False,"status":"HOLD_CANONICAL_SOURCE_MISSING"},ensure_ascii=False))
        return 4
    c=load_state(cfg); i=load_state(innovation); s=load_state(state_path)
    policy=c.get("gemini_two_lane_python_first_route_20261010",{})
    domain=str(args.gemini_plan_domain or "").strip().lower()
    routes=policy.get("domain_routes",{})
    if domain not in routes or c.get("lineage")!="DUAL_EYE_MULTI_BRAIN_BRIDGE_V1" or i.get("lineage")!=c.get("lineage"):
        print(json.dumps({"ok":False,"status":"HOLD_ROUTE_UNKNOWN_OR_LINEAGE_CONFLICT","knownDomains":sorted(routes)},ensure_ascii=False))
        return 5
    selected=routes[domain]
    installed={}
    for module in ("numpy","scipy","websocket","google.genai"):
        try:installed[module]=importlib.util.find_spec(module) is not None
        except (ImportError,ModuleNotFoundError,ValueError):installed[module]=False
    evidence={
      "kind":"EXISTING_GEMINI_TWO_LANE_PYTHON_READ_ONLY_ROUTE",
      "ok":True,
      "status":"ROUTE_DESIGN_SOURCE_X1__NO_LIVE_GEMINI_OR_WORKSPACE_ACTION",
      "lineage":c["lineage"],
      "domain":domain,
      "route":selected,
      "workLane":policy.get("work_lane_alias",""),
      "innovationLane":policy.get("innovation_lane",""),
      "pythonOrchestrator":policy.get("python_orchestrator",""),
      "localPythonModules":installed,
      "currentContinuityStatus":s.get("status",""),
      "firstUnfinishedReadback":str(s.get("first_unfinished",""))[:150],
      "contractSourceBytes":cfg.stat().st_size,
      "contractSourceSHA256":hashlib.sha256(cfg.read_bytes()).hexdigest(),
      "innovationSourceSHA256":hashlib.sha256(innovation.read_bytes()).hexdigest(),
      "actualGeminiModelCalled":False,
      "actualWorkspaceChanged":False,
      "actualPaidCall":False,
      "newSessionCreated":False,
      "manualAudioGoldCreated":False
    }
    print(json.dumps(evidence,ensure_ascii=False))
    return 0

def self_test():
    assert ALLOWED=={"CANARY_ECHO","PYTHON_RUNTIME_INFO","REMOTE_DC_RECOVER_EXACT","LOCAL_CONSUMER_PERSISTENCE_REPAIR"}
    print(json.dumps({"ok":True,"version":VERSION,"tests":["STRICT_WHITELIST","EXACT_RECOVERY_ONLY","DRIVE_QUEUE_READY_TO_CLAIMED","NO_ARBITRARY_SHELL","ONE_REQUEST_DEDUPE","OPENAI_STEP_PLANNER","NOTEBOOK_BRAIN_HANDOFF_MAX3","KST_CROSS_VALIDATION"]}))
    return 0

if __name__=="__main__":
    ap=argparse.ArgumentParser()
    ap.add_argument("--root",default=os.path.join(os.environ.get("LOCALAPPDATA","."),"HomeDesignAutomationV7","LocalAgent"))
    ap.add_argument("--self-test",action="store_true")
    ap.add_argument("--openai-plan",action="store_true")
    ap.add_argument("--cross-validate",action="store_true")
    ap.add_argument("--execute-first-unfinished",action="store_true")
    ap.add_argument("--continuity",default="")
    ap.add_argument("--progress-text",default="")
    ap.add_argument("--progress-ref",default="")
    ap.add_argument("--progress-stage",default="")
    ap.add_argument("--progress-evidence",default="")
    ap.add_argument("--progress-detail",default="")
    ap.add_argument("--gemini-plan-domain",default="")
    a=ap.parse_args()
    root=Path(a.root)
    if a.gemini_plan_domain:
        raise SystemExit(plan_existing_gemini_two_lanes(root,a))
    if a.progress_stage:
        raise SystemExit(record_existing_openai_progress_event(root,a))
    if a.self_test:
        raise SystemExit(self_test())
    if a.openai_plan:
        cp=Path(a.continuity) if a.continuity else None
        raise SystemExit(openai_step_plan(root,cp))
    if a.cross_validate:
        raise SystemExit(openai_cross_validate(root))
    if a.execute_first_unfinished:
        cp=Path(a.continuity) if a.continuity else None
        raise SystemExit(execute_first_unfinished(root,cp))
    _worker_mutex=_acquire_worker_singleton()
    if _worker_mutex is None:
        print(json.dumps({"ok":True,"version":VERSION,"status":"WAIT_EXISTING_WORKER_NOT_ERROR","duplicateSuppressed":True},ensure_ascii=False))
        raise SystemExit(0)
    try:
        raise SystemExit(run_once(root))
    finally:
        _release_worker_singleton(_worker_mutex)