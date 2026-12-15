'use strict';
const crypto=require('node:crypto');
const SCHEMA='UE58_MCP_REVIEW_V1';
const TARGET='BUKHANSAN_UE58_PCG_CANARY';
const URL='http://127.0.0.1:8000/mcp';
const HASH=/^[a-f0-9]{64}$/i;
const ID=/^[A-Za-z0-9_.:-]{1,160}$/;
const sha=s=>crypto.createHash('sha256').update(s).digest('hex');
function canonical(x){if(x===null||typeof x==='boolean'||typeof x==='string')return JSON.stringify(x);if(typeof x==='number'&&Number.isFinite(x))return JSON.stringify(x);if(Array.isArray(x))return '['+x.map(canonical).join(',')+']';if(x&&Object.getPrototypeOf(x)===Object.prototype)return '{'+Object.keys(x).sort().map(k=>JSON.stringify(k)+':'+canonical(x[k])).join(',')+'}';throw Error('INVALID_JSON');}
function reviewRequest(r,ctx){
 const hold=reason=>({status:'HOLD',reason,dispatchEnabled:false});
 if(!r||!ctx||r.schema!==SCHEMA)return hold('SCHEMA');
 if(!['DOT','CHAT','EXISTING_AGENT'].includes(r.origin))return hold('ORIGIN');
 if(!['taskId','nodeId','routeId','requestId','owner','leaseId'].every(k=>typeof r[k]==='string'&&ID.test(r[k])))return hold('IDENTITY');
 if(r.project!==TARGET||ctx.project!==TARGET||r.engine!=='5.8.2'||ctx.engine!==r.engine||r.endpoint!==URL)return hold('TARGET');
 if(!HASH.test(r.sourceSha||'')||r.sourceSha!==ctx.sourceSha||!HASH.test(r.inputSha||''))return hold('SOURCE');
 if(r.owner!==ctx.owner||r.leaseId!==ctx.leaseId||ctx.leaseValid!==true||ctx.approvalVerified!==true)return hold('LEASE_APPROVAL');
 if(ctx.inFlight!==false||ctx.loopbackVerified!==true||ctx.liveEditorVerified!==true||ctx.noPaidRoute!==true)return hold('DEPENDENCY');
 if(!['initialize','tools/list'].includes(r.method)||r.autoStart!==false||r.mutation!==false)return hold('METHOD');
 let input;try{input=canonical(r.input)}catch{return hold('INPUT')};
 if(input!=='{}'||sha(input)!==r.inputSha)return hold('INPUT');
 const requestKey=sha(canonical([r.project,r.taskId,r.nodeId,r.routeId,r.requestId,r.sourceSha,r.method,r.inputSha]));
 if(ctx.completedKeys?.includes(requestKey))return {status:'REUSE_EXISTING_RECEIPT',requestKey,dispatchEnabled:false};
 return {status:'REVIEW_READY_ONLY',requestKey,dispatchEnabled:false,method:r.method};
}
function reviewReceipt(r,decision,receipt){
 if(!r||!decision||decision.status!=='REVIEW_READY_ONLY'||!receipt||receipt.requestKey!==decision.requestKey||receipt.requestId!==r.requestId||receipt.project!==r.project||receipt.sourceSha!==r.sourceSha||receipt.method!==r.method||receipt.serverName!=='unreal-mcp'||receipt.transportOk!==true||receipt.jsonrpcError===true||receipt.actualAck!==true)return {status:'HOLD_RECEIPT',promotion:false};
 try{if(!HASH.test(receipt.resultSha||'')||sha(canonical(receipt.result))!==receipt.resultSha)return {status:'HOLD_RESULT_HASH',promotion:false};}catch{return {status:'HOLD_RESULT_HASH',promotion:false}}
 return {status:'RECEIPT_MATCH_REVIEW_ONLY',promotion:false,requestKey:decision.requestKey};
}
// Evidence classifier for the existing single-heavy-owner resource governor.
// Never grants an execution lease. Sampling alone cannot prove continuous idle.
function reviewHeavyAdmission(observation,context){
 const hold=reason=>({status:'HOLD',reason,launchPermitted:false,sharedOwnerLeaseVerified:false});
 if(!observation||!context)return hold('MISSING_EVIDENCE');
 if(observation.status!=='OBSERVED_HEAVY_PROCESS_IDLE_600S')return hold('OBSERVATION_NOT_COMPLETE');
 if(observation.reason!=='TRACE_AND_SAMPLES_ONLY')return hold('OBSERVATION_SCOPE');
 const start=Date.parse(observation.startUtc),end=Date.parse(observation.endUtc),now=Date.parse(context.nowUtc);
 if(![start,end,now].every(Number.isFinite)||end-start<600000||now<end||now-end>15000)return hold('OBSERVATION_TIME');
 if(!Number.isFinite(observation.elapsedSeconds)||observation.elapsedSeconds<600||!Number.isSafeInteger(observation.samples)||observation.samples<121||!Number.isFinite(observation.maxGapMs)||observation.maxGapMs<0||observation.maxGapMs>5000)return hold('OBSERVATION_COVERAGE');
 if(context.project!==TARGET||context.engine!=='5.8.2'||context.currentHeavyCount!==0||context.port8000Listeners!==0)return hold('CURRENT_RESOURCE_CONFLICT');
 if(context.traceCoverageVerified!==true)return hold('TRACE_COVERAGE_UNKNOWN');
 if(context.existingLeaseVerified!==true||typeof context.owner!=='string'||!ID.test(context.owner)||typeof context.leaseId!=='string'||!ID.test(context.leaseId))return hold('EXISTING_LEASE_REQUIRED');
 return {status:'RESOURCE_EVIDENCE_MATCH_REVIEW_ONLY',reason:'EXTERNAL_EXECUTION_GATE_REQUIRED',launchPermitted:false,sharedOwnerLeaseVerified:false};
}
module.exports={SCHEMA,TARGET,URL,canonical,sha,reviewRequest,reviewReceipt,reviewHeavyAdmission};
