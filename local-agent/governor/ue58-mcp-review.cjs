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
module.exports={SCHEMA,TARGET,URL,canonical,sha,reviewRequest,reviewReceipt};
