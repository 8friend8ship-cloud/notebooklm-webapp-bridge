'use strict';
const {reviewRequest,reviewReceipt,canonical,sha,URL}=require('./ue58-mcp-review.cjs');
// A review-only client. No process launch, config writes, credentials or tool execution.
async function handshake({request,context,verifyLease,transport=globalThis.fetch,protocolVersion='2025-11-25'}){
 const hold=reason=>({status:'HOLD',reason,actualMcpVerified:false,promotion:false});
 if(request?.method!=='tools/list'||typeof verifyLease!=='function'||typeof transport!=='function')return hold('CONTRACT');
 const supported=new Set(['2025-11-25','2025-06-18','2024-11-05']);
 if(!supported.has(protocolVersion))return hold('PROTOCOL_VERSION');
 const init={...request,method:'initialize'};
 const di=reviewRequest(init,context),dl=reviewRequest(request,context);
 if(dl.status==='REUSE_EXISTING_RECEIPT')return {status:dl.status,requestKey:dl.requestKey,actualMcpVerified:false,promotion:false};
 if(di.status!=='REVIEW_READY_ONLY'||dl.status!=='REVIEW_READY_ONLY')return hold('REQUEST_GATE');
 let session,version;
 async function post(method,params,id){
  if(await verifyLease({project:request.project,owner:request.owner,leaseId:request.leaseId,requestId:request.requestId})!==true)throw Error('LEASE_LOST');
  const headers={'content-type':'application/json','accept':'application/json, text/event-stream'};
  if(session){headers['Mcp-Session-Id']=session;headers['Mcp-Protocol-Version']=version;}
  const body={jsonrpc:'2.0',method};if(params!==undefined)body.params=params;if(id!==undefined)body.id=id;
  const response=await transport(URL,{method:'POST',headers,body:JSON.stringify(body),redirect:'error',signal:AbortSignal.timeout(5000)});
  if(!response.ok)throw Error('HTTP_'+response.status);
  if(id===undefined){if(response.status!==202&&response.status!==204)throw Error('NOTIFICATION_STATUS');return null;}
  if(!/^application\/json(?:;|$)/i.test(response.headers.get('content-type')||''))throw Error('UNSUPPORTED_RESPONSE');
  const reader=response.body?.getReader();if(!reader)throw Error('NO_BODY');
  const chunks=[];let bytes=0;try{while(true){const x=await reader.read();if(x.done)break;bytes+=x.value.byteLength;if(bytes>1024*1024)throw Error('RESPONSE_TOO_LARGE');chunks.push(Buffer.from(x.value));}}finally{await reader.cancel().catch(()=>{});}
  const value=JSON.parse(Buffer.concat(chunks).toString('utf8'));if(value.jsonrpc!=='2.0'||value.id!==id||value.error||!value.result||typeof value.result!=='object')throw Error('RPC_RESPONSE');
  return {result:value.result,sessionId:response.headers.get('Mcp-Session-Id')};
 }
 try{
  const i=await post('initialize',{protocolVersion,capabilities:{},clientInfo:{name:'homedesign-ue58-review',version:'1.0.0'}},1);
  if(i.result.serverInfo?.name!=='unreal-mcp'||!supported.has(i.result.protocolVersion)||!i.sessionId||i.sessionId.length>256||/[\r\n]/.test(i.sessionId))return hold('SERVER_IDENTITY');
  version=i.result.protocolVersion;session=i.sessionId;
  await post('notifications/initialized',undefined,undefined);
  const tools=[],names=new Set(),cursors=new Set();let cursor;
  for(let page=0;page<8;page++){
   const l=await post('tools/list',cursor===undefined?{}:{cursor},page+2);
   if(!Array.isArray(l.result.tools)||l.result.tools.some(t=>!t||typeof t.name!=='string'||!t.name))return hold('TOOL_SCHEMA');
   for(const tool of l.result.tools){if(names.has(tool.name))return hold('DUPLICATE_TOOL');names.add(tool.name);tools.push(tool);if(tools.length>4096)return hold('TOOL_LIMIT');}
   cursor=l.result.nextCursor;
   if(cursor===undefined)break;
   if(typeof cursor!=='string'||!cursor||cursor.length>2048||cursors.has(cursor))return hold('CURSOR_INVALID');
   cursors.add(cursor);
   if(page===7)return hold('PAGE_LIMIT');
  }
  const l={result:{tools}};
  const receipt={requestKey:dl.requestKey,requestId:request.requestId,project:request.project,sourceSha:request.sourceSha,method:request.method,serverName:i.result.serverInfo.name,transportOk:true,jsonrpcError:false,actualAck:true,evidenceScope:'TRANSPORT_REVIEW_ONLY',result:l.result,resultSha:sha(canonical(l.result))};
  const reviewed=reviewReceipt(request,dl,receipt);
  return {status:reviewed.status,requestKey:dl.requestKey,protocolVersion:version,toolCount:l.result.tools.length,resultSha:receipt.resultSha,actualMcpVerified:false,promotion:false,receipt};
 }catch(e){return hold(String(e.message).slice(0,100));}
}
module.exports={handshake};
