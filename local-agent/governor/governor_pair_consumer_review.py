"""Read-only pinned evidence consumer. No scheduling, provider dispatch or promotion."""
import hashlib, json, collections, datetime, pathlib, sys
RECORD='CHROME_GOVERNOR_P23_CLOUD_REVIEW_HANDOFF_X2_20261212_P24'
PINS={'report':'1e79995ca179fd803877a2f75829ddd5457dd8ae3866c574701f9a11e4ce28a8','inventory':'d6c524065057b99f31327b46ca1d83ec60bf3c436f693c258b58db881c883d4b'}
IDS={'report':'1x45_z4jN8MnFC9SsxZDe3zi-3oqMTlgv','inventory':'1pJ4HRChp-8l65Q2P1wqBJgiliUpm_xUn'}
BASE={'record':RECORD,'dispatchAllowed':False,'productionPromotion':False,'automaticConsumerAck':False,'liveRuntimeVerified':False}
def require(ok,reason):
    if not ok: raise ValueError(reason)
def key(x,v):return x['profile'],x['id'],x[v]
def validate(rb,ib,now,*,pins=PINS,_allow_gemini_review=False):
    try:
        for name,b in [('report',rb),('inventory',ib)]:
            require(isinstance(b,bytes) and len(b)<=2_000_000,'SIZE_OR_TYPE')
            require(hashlib.sha256(b).hexdigest()==pins[name],'SOURCE_HASH_MISMATCH')
        r=json.loads(rb);i=json.loads(ib);require(isinstance(r,dict) and isinstance(i,list),'PAIR_SHAPE')
        require(r['ok'] is True and not r['scanError'],'SCAN_FAILURE')
        e=r['extensions'];s=r['summary'];require(s['total']==len(e)==len(i)>0,'COUNT_MISMATCH')
        require(len({(x['profile'],x['id']) for x in i})==len(i),'DUPLICATE_PROFILE_ID')
        require(collections.Counter(key(x,'version') for x in i)==collections.Counter(key(x,'installedVersion') for x in e),'IDENTITY_MISMATCH')
        m=r['managementAudit']; require(m['dispatchEnabled'] is False,'DISPATCH_FLAG')
        require('reviewBindings' not in m or _allow_gemini_review,'REVIEW_SCHEMA_REQUIRES_SEPARATE_VALIDATOR')
        ids=m['identities'];caps=m['capabilities'];require(len(ids)==8 and len({x['service'] for x in ids})==8,'MANAGEMENT_SCOPE')
        lookup={(x['profile'],x['id']):x for x in i}
        for x in ids:
            item=lookup[(x['profile'],x['id'])]
            require(x['status']=='BASELINE_FILE_MATCH_RUNTIME_UNVERIFIED' and item['fileIntegrityOk'] is True and x['observedVersion']==item['version'] and x['manifestSha256']==item['manifestSha256'],'BASELINE_MISMATCH')
        require(all(x['runtimeVerified'] is False and x['dispatchEnabled'] is False for x in ids+caps),'RUNTIME_OR_DISPATCH_FLAG')
        rec=m['reconciliation'];require(rec['mutationAllowed'] is False and rec['dispatchEnabled'] is False,'MUTATION_FLAG')
        require(all(x['deleteAllowed'] is False and x['dispatchEnabled'] is False for x in rec['duplicateReview']),'DELETE_FLAG')
        generated=datetime.datetime.fromisoformat(r['generatedAt'].replace('Z','+00:00'))
        age=(now-generated).total_seconds();require(age>=-60,'FUTURE_TIMESTAMP')
        return {**BASE,'status':'PINNED_HISTORICAL_PAIR_VERIFIED','fileIds':IDS,'sourceHashes':dict(pins),'count':len(i),'baselineCount':len(ids),'capabilityGroups':len(caps),'featureCount':sum(len(x['features']) for x in caps),'generatedAt':r['generatedAt'],'ageSeconds':round(age,3),'freshnessWithin15m':0<=age<=900,'manualEvidenceReadback':True}
    except (KeyError,TypeError,ValueError,AttributeError) as exc:
        return {**BASE,'status':'HOLD_PAIR','reason':str(exc)[:100]}
if __name__=='__main__':
    rb=pathlib.Path(sys.argv[1]).read_bytes();ib=pathlib.Path(sys.argv[2]).read_bytes()
    print(json.dumps(validate(rb,ib,datetime.datetime.now(datetime.timezone.utc)),sort_keys=True))

IDENTITY_POLICY_SHA='73b11a15c06b919dccdc45799d9dfd238ab16b305de53b85c22adc25af7b71b2'
CAPABILITY_POLICY_SHA='e8cbaac5e2e9bd2e1d9c913b5ed55269f70cecb9f552d01e300ab7e7f4190f9c'
# Dynamic review requires a separately pinned handoff, not hashes from the payload.
def validate_next(rb, ib, now, handoff_bytes, expected_handoff_sha, previous_generated_at):
    base={**BASE,'record':'CHROME_GOVERNOR_DYNAMIC_PAIR_REVIEW_V1','cursorAdvanceAllowed':False}
    try:
        require(isinstance(handoff_bytes,bytes) and len(handoff_bytes)<=65536,'HANDOFF_SIZE')
        require(hashlib.sha256(handoff_bytes).hexdigest()==expected_handoff_sha,'HANDOFF_HASH_MISMATCH')
        h=json.loads(handoff_bytes)
        require(h['schema']=='GOVERNOR_PAIR_REVIEW_V1' and h['runner']=='RUN-CHROME-GOV-001' and h['scope']=='OBSERVE_ONLY_NO_DISPATCH','HANDOFF_SCOPE')
        require(h['reportId']!=h['inventoryId'] and all(isinstance(h[k],str) and h[k] for k in ('reportId','inventoryId','runId')),'HANDOFF_ID')
        require(h['policyBlob']=='036f2e9802a9f5abe9ad17928bc70e393d6ec65e','POLICY_DRIFT')
        v=validate(rb,ib,now,pins=h['hashes'])
        require(v['status']=='PINNED_HISTORICAL_PAIR_VERIFIED','PAIR_'+v.get('reason','INVALID'))
        require(v['generatedAt']==h['generatedAt'],'TIMESTAMP_MISMATCH')
        require(v['freshnessWithin15m'],'STALE_PAIR')
        new=datetime.datetime.fromisoformat(v['generatedAt'].replace('Z','+00:00'))
        prev=datetime.datetime.fromisoformat(previous_generated_at.replace('Z','+00:00'))
        require(new>prev,'REPLAY_OR_OUT_OF_ORDER')
        r=json.loads(rb); m=r['managementAudit']
        # Freeze exact approved review baseline separately from new payload content.
        fingerprint=lambda rows,fields:hashlib.sha256(json.dumps(sorted(tuple(x[k] for k in fields) for x in rows),ensure_ascii=True,separators=(',',':')).encode()).hexdigest()
        require(fingerprint(m['identities'],('service','id','profile','observedVersion','manifestSha256','role'))==IDENTITY_POLICY_SHA,'IDENTITY_POLICY_DRIFT')
        require(fingerprint([{'service':x['service'],'features':tuple(x['features'])} for x in m['capabilities']],('service','features'))==CAPABILITY_POLICY_SHA,'CAPABILITY_POLICY_DRIFT')
        return {**base,'status':'FRESH_REVIEW_PAIR_VERIFIED','runId':h['runId'],'fileIds':{'report':h['reportId'],'inventory':h['inventoryId']},'sourceHashes':h['hashes'],'generatedAt':v['generatedAt'],'count':v['count'],'baselineCount':v['baselineCount'],'capabilityGroups':v['capabilityGroups'],'featureCount':v['featureCount'],'nextCursorCandidate':v['generatedAt'],'manualEvidenceReadback':True}
    except (KeyError,TypeError,ValueError,AttributeError,OverflowError) as exc:
        return {**base,'status':'HOLD_PAIR','reason':str(exc)[:120]}

# Local pointer review only: pointer hashes do not establish independent authority.
def validate_local_pair_pointer(root, now):
    import re
    base={**BASE,"record":"GOVERNOR_LOCAL_PAIR_POINTER_REVIEW_V1","cursorAdvanceAllowed":False,"cloudVerified":False,"consumerAck":False}
    try:
        root=pathlib.Path(root).resolve();pointer=root/"PAIR_REVIEW_CURRENT.json"
        require(pointer.resolve().parent==root,"POINTER_PATH")
        require(pointer.stat().st_size<=65536,"POINTER_SIZE")
        pb=pointer.read_bytes();h=json.loads(pb)
        require(h["schema"]=="GOVERNOR_LOCAL_PAIR_REVIEW_V1","POINTER_SCHEMA")
        require(all(h[k] is False for k in ("cloudVerified","consumerAck","dispatchEnabled")),"POINTER_AUTH_FLAG")
        a,b=h["reportSha256"],h["inventorySha256"]
        require(all(isinstance(x,str) and re.fullmatch(r"[0-9A-F]{64}",x) for x in (a,b)),"HASH_FORMAT")
        key=hashlib.sha256((a+":"+b).encode()).hexdigest()
        require(h["pairKey"]==key and h["directory"]=="pair-"+key,"PAIR_KEY_MISMATCH")
        d=root/("pair-"+key);require(d.resolve().parent==root and d.resolve()==d,"PAIR_DIRECTORY")
        paths=[d/"CHROME_EXTENSION_GOVERNOR_RESULT.json",d/"CHROME_EXTENSION_INVENTORY.json"]
        require(all(p.resolve()==p and p.stat().st_size<=2000000 for p in paths),"PAIR_FILE_PATH_OR_SIZE")
        rb,ib=[p.read_bytes() for p in paths]
        v=validate(rb,ib,now,pins={"report":a.lower(),"inventory":b.lower()})
        require(v["status"]=="PINNED_HISTORICAL_PAIR_VERIFIED","PAIR_"+v.get("reason","INVALID"))
        require(pointer.read_bytes()==pb,"POINTER_CHANGED")
        require(all(hashlib.sha256(p.read_bytes()).hexdigest()==x.lower() for p,x in zip(paths,(a,b))),"PAIR_CHANGED")
        return {**base,"status":"LOCAL_PAIR_CONSISTENCY_VERIFIED_ONLY","pairKey":key,"count":v["count"],"freshnessWithin15m":v["freshnessWithin15m"],"generatedAt":v["generatedAt"],"independentAuthorityVerified":False}
    except (OSError,ValueError,KeyError,TypeError,AttributeError,OverflowError):
        return {**base,"status":"HOLD_LOCAL_PAIR"}

# Completed local Gemini review pairs are separate from historical Drive handoffs.
# The exact report and inventory hashes are pinned to the verified PR42 revision.
GEMINI_REVIEW_POLICY_BLOB='822d789ae15e768a762e9a596eed014548d2bc2a'
GEMINI_REVIEW_PAIRS={
    1:{'report':'e8d1059c28dd263d8dcf783f61ee116603853773b4a4ba0fa51eb3dddc2c8ae7','inventory':'701751c8d27c08b5837fda902cd74b959c6e745136c2156ecd47630fffccc4d4'},
    2:{'report':'47be6e505b35dfdbccaf853a63ea4645b93ea2929b7604566a6523133fcfa89d','inventory':'701751c8d27c08b5837fda902cd74b959c6e745136c2156ecd47630fffccc4d4'}}
def _check_gemini_review_binding(r,i):
    m=r['managementAudit']
    b=m['reviewBindings']
    require(isinstance(b,list) and len(b)==1,'REVIEW_BINDING_COUNT')
    x=b[0]
    require((x['service'],x['id'],x['profile'],x['scope'],x['status'],x['historicalEvidence'])==('GEMINI_WEB','amiblihgjeadigeodljlhokamblfiidj','HOMEDESIGN_CFT/Default','REVIEW_ONLY_NO_DISPATCH','REVIEW_FILE_BINDING_MATCH','COMPLETED_TEST_EXTENSION_ACK_46dc19d66f90'),'REVIEW_BINDING_IDENTITY')
    require(all(x[k] is False for k in ('dispatchEnabled','runtimeVerified','productionPromotion','deleteAllowed')),'REVIEW_BINDING_AUTH_FLAG')
    matches=[a for a in i if (a['id'],a['profile'])==(x['id'],x['profile'])]
    require(len(matches)==1,'REVIEW_INVENTORY_IDENTITY')
    a=matches[0]
    require(a['fileIntegrityOk'] is True and a['unpacked'] is True and a['manifestVersion']==3 and a['version']=='1.0.2' and a['manifestSha256']=='8A55E18303C68CF64ABB0C147B759BF94E53E2A15509445D46C0F76D8A20C1C8','REVIEW_INVENTORY_MANIFEST')
    require(isinstance(a['path'],str) and a['path'].replace('\\','/').lower().endswith('/homedesignautomationv7/verify/google_ai_bridge_contract_20261212_candidate/extension_review'),'REVIEW_INVENTORY_PATH')
    fp=lambda rows,fields:hashlib.sha256(json.dumps(sorted(tuple(x[k] for k in fields) for x in rows),ensure_ascii=True,separators=(',',':')).encode()).hexdigest()
    require(fp(m['identities'],('service','id','profile','observedVersion','manifestSha256','role'))==IDENTITY_POLICY_SHA,'IDENTITY_POLICY_DRIFT')
    require(fp([{'service':x['service'],'features':tuple(x['features'])} for x in m['capabilities']],('service','features'))==CAPABILITY_POLICY_SHA,'CAPABILITY_POLICY_DRIFT')
def validate_gemini_review_pair(rb,ib,now,run):
    base={**BASE,'record':'GOVERNOR_GEMINI_LOCAL_REVIEW_PAIR_V1','cursorAdvanceAllowed':False,'cloudVerified':False,'consumerAck':False,'independentAuthorityVerified':False}
    try:
        require(type(run) is int and run in GEMINI_REVIEW_PAIRS,'UNKNOWN_REVIEW_RUN')
        pins=GEMINI_REVIEW_PAIRS[run]
        v=validate(rb,ib,now,pins=pins,_allow_gemini_review=True)
        require(v['status']=='PINNED_HISTORICAL_PAIR_VERIFIED','PAIR_'+v.get('reason','INVALID'))
        _check_gemini_review_binding(json.loads(rb),json.loads(ib))
        return {**base,'status':'PINNED_LOCAL_GEMINI_REVIEW_PAIR_VERIFIED','policyBlob':GEMINI_REVIEW_POLICY_BLOB,'run':run,'sourceHashes':dict(pins),'count':v['count'],'baselineCount':v['baselineCount'],'featureCount':v['featureCount'],'generatedAt':v['generatedAt'],'freshnessWithin15m':v['freshnessWithin15m'],'reviewBindingCount':1,'manualEvidenceReadback':True}
    except (OSError,ValueError,KeyError,TypeError,AttributeError,OverflowError):
        return {**base,'status':'HOLD_GEMINI_REVIEW_PAIR'}
