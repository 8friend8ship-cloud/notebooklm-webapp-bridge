import {createRequire} from 'node:module';
import {fileURLToPath} from 'node:url';
const require=createRequire(import.meta.url);
const fs=require('fs'),os=require('os'),path=require('path'),assert=require('node:assert/strict'),cp=require('child_process');
const root=fs.mkdtempSync(path.join(os.tmpdir(),'governor-registration-qa-'));
try{
 const profile=path.join(root,'normal','Default'),ext=path.join(profile,'Extensions');
 const ids=['a','b','c','d','e','f','g'].map(x=>x.repeat(32));
 function make(p,name,version){fs.mkdirSync(p,{recursive:true});fs.writeFileSync(path.join(p,'manifest.json'),JSON.stringify({name,version,manifest_version:3}));}
 const old=path.join(ext,ids[0],'1.0.0_0'),newer=path.join(ext,ids[0],'2.0.0_0');make(old,'Packed','1.0.0');make(newer,'Packed','2.0.0');
 const u=path.join(root,'unpacked');make(u,'Unpacked','1.2.0');make(path.join(ext,ids[1],'9.9.9_0'),'Unpacked','9.9.9');
 const c1=path.join(root,'c1'),c2=path.join(root,'c2');make(c1,'Conflict','1.0.0');make(c2,'Conflict','2.0.0');
 make(path.join(ext,ids[3],'3.0.0_0'),'MissingRegistration','3.0.0');
 make(path.join(ext,ids[4],'4.0.0_0'),'DiskOnly','4.0.0');
 const put=(n,x)=>fs.writeFileSync(path.join(profile,n),JSON.stringify({extensions:{settings:x}}));
 put('Preferences',{[ids[0]]:{path:ids[0]+'/1.0.0_0'},[ids[1]]:{path:u},[ids[2]]:{path:c1},[ids[3]]:{path:path.join(root,'missing')},[ids[5]]:{path:path.join(root,'component-old'),location:5,manifest:{name:'Browser component',version:'1'}},[ids[6]]:{path:path.join(root,'component-conflict'),location:5}});
 put('Secure Preferences',{[ids[0]]:{path:old},[ids[2]]:{path:c2},[ids[6]]:{path:c1,location:4}});
 const args=['--normalRoot',path.join(root,'normal'),'--dedicatedUserData',path.join(root,'dedicated'),'--dedicatedExtensionRoot',path.join(root,'absent')];
 const policy=path.join(root,'policy.json'),report=path.join(root,'report.json'),inventory=path.join(root,'inv.json'),fallback=path.join(root,'fallback.json');
 fs.writeFileSync(policy,JSON.stringify({managementAudit:{scope:'OBSERVE_ONLY_NO_DISPATCH',identities:[]}}));
 cp.execFileSync(process.execPath,[fileURLToPath(new URL('../local-agent/governor/chromeGovernorFast.js',import.meta.url)),...args,'--policy',policy,'--report',report,'--inventory',inventory]);
 const fallbackMeta=JSON.parse(cp.execFileSync(process.execPath,[fileURLToPath(new URL('../local-agent/governor/scanChromeInventory.js',import.meta.url)),...args,'--output',fallback],{encoding:'utf8'}));
 const read=p=>JSON.parse(fs.readFileSync(p,'utf8'));let checks=0;
 for(const list of [read(inventory),read(fallback)]){
  assert.equal(list.length,6);checks++;
  const m=new Map(list.map(x=>[x.id,x]));
  assert.equal(m.get(ids[0]).version,'1.0.0');assert.equal(m.get(ids[0]).unpacked,false);checks++;
  assert.equal(m.get(ids[1]).version,'1.2.0');assert.equal(m.get(ids[1]).unpacked,true);checks++;
  assert.equal(m.get(ids[2]).registrationStatus,'HOLD_REGISTERED_PATH_CONFLICT');assert.equal(m.get(ids[2]).fileIntegrityOk,false);checks++;
  assert.equal(m.get(ids[3]).version,'');assert.equal(m.get(ids[3]).registrationStatus,'HOLD_REGISTERED_PATH_MISSING_OR_AMBIGUOUS');checks++;
  assert.equal(m.get(ids[4]).registrationStatus,'DISK_ONLY_REGISTRATION_UNVERIFIED');checks++;
  assert.equal(m.has(ids[5]),false);assert.equal(m.get(ids[6]).registrationStatus,'HOLD_COMPONENT_LOCATION_CONFLICT');checks++;
 }
 const r=read(report);assert.equal(r.summary.total,6);assert.equal(r.managementAudit.dispatchEnabled,false);checks++;
 for(const id of [...ids.slice(2,4),ids[6]]){const x=r.extensions.find(x=>x.id===id);assert.equal(x.classification,'REGISTRATION_HOLD');assert.equal(x.mode,'HOLD_NO_DELETE');checks++;}
 assert.equal(r.summary.browserComponentsObserved,1);assert.equal(fallbackMeta.browserComponentsObserved,1);assert.equal(r.browserComponentObservations[0].mutationAllowed,false);assert.equal(fallbackMeta.browserComponentObservations[0].runtimeVerified,false);checks++;
 console.log(JSON.stringify({pass:checks,total:19,syntheticProfiles:true,providerCalls:0}));
}finally{fs.rmSync(root,{recursive:true,force:true});}
