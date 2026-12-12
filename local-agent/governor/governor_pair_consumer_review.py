"""Read-only pinned evidence consumer. No scheduling, provider dispatch or promotion."""
import hashlib, json, collections, datetime, pathlib, sys
RECORD='CHROME_GOVERNOR_P23_CLOUD_REVIEW_HANDOFF_X2_20261212_P24'
PINS={'report':'1e79995ca179fd803877a2f75829ddd5457dd8ae3866c574701f9a11e4ce28a8','inventory':'d6c524065057b99f31327b46ca1d83ec60bf3c436f693c258b58db881c883d4b'}
IDS={'report':'1x45_z4jN8MnFC9SsxZDe3zi-3oqMTlgv','inventory':'1pJ4HRChp-8l65Q2P1wqBJgiliUpm_xUn'}
BASE={'record':RECORD,'dispatchAllowed':False,'productionPromotion':False,'automaticConsumerAck':False,'liveRuntimeVerified':False}
def require(ok,reason):
    if not ok: raise ValueError(reason)
def key(x,v):return x['profile'],x['id'],x[v]
def validate(rb,ib,now,*,pins=PINS):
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
