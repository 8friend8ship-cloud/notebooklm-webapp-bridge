const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

function arg(name, fallback = '') { const i = process.argv.indexOf(`--${name}`); return i >= 0 && i + 1 < process.argv.length ? process.argv[i + 1] : fallback; }
function exists(p) { try { return !!p && fs.existsSync(p); } catch { return false; } }
function readJson(p) { try { return JSON.parse(fs.readFileSync(p, 'utf8').replace(/^\uFEFF/, '')); } catch { return null; } }
function dirs(p) { try { return fs.readdirSync(p, { withFileTypes: true }).filter(x => x.isDirectory()).map(x => x.name); } catch { return []; } }
function normalize(p) { try { return path.resolve(p).toLowerCase(); } catch { return String(p || '').toLowerCase(); } }
function atomicJson(p, obj) { fs.mkdirSync(path.dirname(p), { recursive: true }); const t = `${p}.tmp`; fs.writeFileSync(t, JSON.stringify(obj, null, 2), 'utf8'); fs.renameSync(t, p); }
function manifestItem(profile, id, root, unpacked, source) {
  const manifest = readJson(path.join(root, 'manifest.json')); if (!manifest) return null;
  let manifestSha256 = null; try { manifestSha256 = crypto.createHash('sha256').update(fs.readFileSync(path.join(root, 'manifest.json'))).digest('hex').toUpperCase(); } catch {}
  const errors = []; const sw = manifest?.background?.service_worker;
  if (sw && !exists(path.join(root, sw))) errors.push(`missing service_worker: ${sw}`);
  for (const spec of Array.isArray(manifest.content_scripts) ? manifest.content_scripts : []) for (const js of Array.isArray(spec?.js) ? spec.js : []) if (js && !exists(path.join(root, js))) errors.push(`missing content_script: ${js}`);
  return { profile, id, name: String(manifest.name || ''), version: String(manifest.version || ''), path: root, unpacked: !!unpacked, source, manifestVersion: manifest.manifest_version, manifestSha256, fileIntegrityOk: errors.length === 0, fileErrors: errors };
}
const browserComponentObservations=[];
function scanProfile(label, profileRoot) {
  const out = [], seen = new Set(); if (!exists(profileRoot)) return out;
  const extRoot = path.join(profileRoot, 'Extensions');
  const registered = new Map();
  for (const prefName of ['Preferences', 'Secure Preferences']) {
    const settings = readJson(path.join(profileRoot, prefName))?.extensions?.settings;
    if (!settings || typeof settings !== 'object') continue;
    for (const [id, setting] of Object.entries(settings)) {
      if (!setting?.path || typeof setting.path !== 'string') continue;
      const list = registered.get(id) || [];
      const raw=setting.path;
      const paths=path.isAbsolute(raw)?[path.resolve(raw)]:[path.resolve(extRoot,raw),path.resolve(profileRoot,raw)];
      const roots=[...new Map(paths.filter(x=>exists(path.join(x,'manifest.json'))).map(x=>[normalize(x),x])).values()];
      list.push({roots,prefName,location:setting.location,registeredName:String(setting.manifest?.name||""),registeredVersion:String(setting.manifest?.version||"")}); registered.set(id,list);
    }
  }
  for (const [id, entries] of registered) {
    const roots=[...new Map(entries.flatMap(x=>x.roots).map(x=>[normalize(x),x])).values()];
    seen.add(id);
    // Chrome manifest location 5 is a browser component, not a managed extension target.
    // Preserve the observed registration separately; do not infer current activity or file integrity.
    if(entries.every(x=>x.location===5)){
      browserComponentObservations.push({profile:label,id,status:'BROWSER_COMPONENT_OBSERVE_ONLY',registeredVersions:[...new Set(entries.map(x=>x.registeredVersion))],registeredNames:[...new Set(entries.map(x=>x.registeredName))],runtimeVerified:false,mutationAllowed:false});
      continue;
    }
    if(entries.some(x=>x.location===5)){
      const reason='HOLD_COMPONENT_LOCATION_CONFLICT';
      out.push({profile:label,id,name:'',version:'',path:'',unpacked:false,source:reason,registrationStatus:reason,fileIntegrityOk:false,fileErrors:[reason]});
      continue;
    }
    if(roots.length!==1||entries.some(x=>x.roots.length!==1)){
      const reason=roots.length>1?'HOLD_REGISTERED_PATH_CONFLICT':'HOLD_REGISTERED_PATH_MISSING_OR_AMBIGUOUS';
      out.push({profile:label,id,name:'',version:'',path:'',unpacked:false,source:reason,registrationStatus:reason,fileIntegrityOk:false,fileErrors:[reason]});
      continue;
    }
    const root=roots[0],packedRoot=normalize(path.join(extRoot,id));
    const unpacked=!(normalize(root).startsWith(packedRoot+path.sep));
    const item=manifestItem(label,id,root,unpacked,entries[0].prefName);
    if(item)out.push({...item,registrationStatus:'REGISTERED_PATH_MATCH_RUNTIME_UNVERIFIED'});
    else out.push({profile:label,id,name:'',version:'',path:'',unpacked:false,source:'HOLD_REGISTERED_MANIFEST',registrationStatus:'HOLD_REGISTERED_MANIFEST',fileIntegrityOk:false,fileErrors:['HOLD_REGISTERED_MANIFEST']});
  }
  for (const id of dirs(extRoot)) {
    if(seen.has(id))continue;
    const versions=dirs(path.join(extRoot,id)).sort((a,b)=>b.localeCompare(a,undefined,{numeric:true,sensitivity:'base'}));
    if(!versions.length)continue;
    const item=manifestItem(label,id,path.join(extRoot,id,versions[0]),false,'PROFILE_EXTENSIONS_DIR');
    if(item)out.push({...item,registrationStatus:'DISK_ONLY_REGISTRATION_UNVERIFIED'});
  }
  return out;
}

function scanInventory(normalRoot, dedicatedUserData, dedicatedExtensionRoot) {
  const inventory = [];
  if (exists(normalRoot)) for (const p of dirs(normalRoot).filter(n => n === 'Default' || /^Profile \d+$/i.test(n))) inventory.push(...scanProfile(`NORMAL_CHROME/${p}`, path.join(normalRoot, p)));
  inventory.push(...scanProfile('HOMEDESIGN_CFT/Default', path.join(dedicatedUserData, 'Default')));
  if (exists(path.join(dedicatedExtensionRoot, 'manifest.json')) && !inventory.some(x => normalize(x.path) === normalize(dedicatedExtensionRoot))) {
    const item = manifestItem('HOMEDESIGN_CFT/LoadedExtension', 'RESOLVE_FROM_PROFILE', dedicatedExtensionRoot, true, 'LOCAL_AGENT_EXTENSION_ROOT'); if (item) inventory.push(item);
  }
  return inventory;
}
function classify(inventory, policy) {
  const managed = Array.isArray(policy?.managedExtensions) ? policy.managedExtensions : [];
  const security = new Set(Array.isArray(policy?.securityHoldNames) ? policy.securityHoldNames : []);
  const observe = new Set(Array.isArray(policy?.observeOnlyNames) ? policy.observeOnlyNames : []);
  return inventory.map(item => {
    const rule = managed.find(x => String(x.name || '') === String(item.name || ''));
    let classification='UNREGISTERED_OBSERVE_ONLY', mode='OBSERVE_ONLY', expectedVersion='', action='OBSERVE_ONLY';
    if (rule) {
      classification='CENTRAL_MANAGED'; mode=String(rule.mode||''); expectedVersion=String(rule.canonicalVersion||'');
      if (!item.fileIntegrityOk) action='REPAIR_FILES_REQUIRED';
      else if (mode === 'LOCAL_AGENT_STABLE') action='OWNED_BY_LOCAL_AGENT';
      else if (expectedVersion && String(item.version) !== expectedVersion) action='VERSION_DIFF_HOLD_OR_CANONICAL_UPDATE';
      else action='CHECK_OK';
    } else if (security.has(String(item.name))) { classification='SECURITY_HOLD'; mode='HOLD_NO_DELETE'; action='USER_REVIEW_REQUIRED_NO_AUTO_DELETE'; }
    else if (observe.has(String(item.name))) { classification='THIRD_PARTY_OBSERVE_ONLY'; mode='OBSERVE_ONLY'; action='NO_AUTO_CHANGE'; }
    else if (item.unpacked) { classification='UNPACKED_UNREGISTERED_HOLD'; mode='HOLD_NO_DELETE'; action='REGISTER_SOURCE_BEFORE_UPDATE'; }
    // Exact, read-only audit binding overrides ambiguous legacy name rules.
    const audit=policy?.managementAudit;
    const scoped=Array.isArray(audit?.identities)?audit.identities.filter(r=>['FLOW_NORMAL','FLOW_MANAGED','SOCIAL_CAPTURE'].includes(r.service)):[];
    const exact=scoped.filter(r=>r.id===item.id&&r.profile===item.profile);
    const scopedName=['Flow Agent Bridge','Central Tab → Drive + Sheets Bridge'].includes(item.name);
    if (audit?.scope==='OBSERVE_ONLY_NO_DISPATCH' && (exact.length||scopedName)) {
      const b=exact.length===1?exact[0]:null;
      const matched=b&&item.fileIntegrityOk&&item.manifestVersion===3&&item.version===b.observedVersion&&item.manifestSha256===b.manifestSha256;
      if (!matched) {
        classification='UNPACKED_UNREGISTERED_HOLD';mode='HOLD_NO_DELETE';expectedVersion=b?.observedVersion||'';action='REGISTER_SOURCE_BEFORE_UPDATE';
      } else if (b.service==='SOCIAL_CAPTURE') {
        classification='REGISTERED_OBSERVE_ONLY';mode='OBSERVE_ONLY';expectedVersion=b.observedVersion;action='NO_AUTO_CHANGE';
      } else {
        classification='CENTRAL_MANAGED';mode='VERIFY_ONLY_EXACT_PROFILE_BASELINE';expectedVersion=b.observedVersion;action='CHECK_OK';
      }
    }
    if(String(item.registrationStatus||'').startsWith('HOLD_')){classification='REGISTRATION_HOLD';mode='HOLD_NO_DELETE';action='REGISTER_SOURCE_BEFORE_UPDATE';}
    return { registrationStatus:item.registrationStatus??'REGISTRATION_UNVERIFIED', profile:item.profile, id:item.id, name:item.name, installedVersion:item.version, expectedVersion, classification, mode, action, fileIntegrityOk:!!item.fileIntegrityOk, path:item.path, unpacked:!!item.unpacked, source:item.source, fileErrors:item.fileErrors||[] };
  });
}
function duplicateKey(x) {
  const name = String(x.name || '');
  if (!name) return '';
  if (/^__MSG_[A-Za-z0-9_]+__$/i.test(name)) return x.id ? `ID:${String(x.id)}` : '';
  return `NAME:${name}`;
}
function duplicates(items) {
  const m = new Map();
  for (const x of items) { const key=duplicateKey(x); if (!key) continue; const a=m.get(key)||[]; a.push(x); m.set(key,a); }
  return [...m.entries()].filter(([,a])=>a.length>1).map(([key,a])=>({key,name:String(a[0]?.name||''),count:a.length,items:a.map(x=>({profile:x.profile,id:x.id,installedVersion:x.installedVersion,path:x.path}))}));
}

function auditManagement(inventory, policy) {
  const config=policy?.managementAudit;
  if(config?.scope!=='OBSERVE_ONLY_NO_DISPATCH'||!Array.isArray(config.identities)) return {status:'HOLD_AUDIT_POLICY_MISSING',dispatchEnabled:false,identities:[],capabilities:[]};
  const identities=config.identities.map(rule=>{
    const matching=inventory.filter(item=>item.id===rule.id&&item.profile===rule.profile);
    const item=matching.length===1?matching[0]:null;
    let status='HOLD_ID_PROFILE_NOT_FOUND';
    if(matching.length>1)status='HOLD_AMBIGUOUS_ID_PROFILE';
    else if(item){
      if(!item.fileIntegrityOk||item.manifestVersion!==3)status='HOLD_MANIFEST_OR_FILES';
      else if(item.version!==rule.observedVersion)status='HOLD_VERSION_CHANGED';
      else if(!item.manifestSha256||item.manifestSha256.toUpperCase()!==rule.manifestSha256)status='HOLD_MANIFEST_SHA_CHANGED';
      else status='BASELINE_FILE_MATCH_RUNTIME_UNVERIFIED';
    }
    return {service:rule.service,id:rule.id,profile:rule.profile,role:rule.role,status,observedVersion:item?.version??null,manifestSha256:item?.manifestSha256??null,dependency:rule.dependency??null,runtimeVerified:false,dispatchEnabled:false};
  });
  const reviewBindings=(config.reviewBindings??[]).map(rule=>{
    const base={service:rule.service,id:rule.id,profile:rule.profile,scope:'REVIEW_ONLY_NO_DISPATCH',dispatchEnabled:false,runtimeVerified:false,productionPromotion:false,deleteAllowed:false};
    if(rule.scope!=='REVIEW_ONLY_NO_DISPATCH')return {...base,status:'HOLD_REVIEW_SCOPE'};
    const matches=inventory.filter(x=>x.id===rule.id&&x.profile===rule.profile);
    if(matches.length!==1)return {...base,status:'HOLD_REVIEW_ID_PROFILE'};
    const x=matches[0];
    if(!x.fileIntegrityOk||!x.unpacked||x.manifestVersion!==3||x.version!==rule.version||x.manifestSha256!==rule.manifestSha256||!String(x.path).replace(/\\/g,'/').toLowerCase().endsWith(rule.pathSuffix.toLowerCase()))return {...base,status:'HOLD_REVIEW_MANIFEST_OR_PATH'};
    try{
      const hash=name=>crypto.createHash('sha256').update(fs.readFileSync(path.join(x.path,name))).digest('hex');
      if(hash('service-worker.js')!==rule.workerSha256||hash('content/gemini.js')!==rule.contentSha256)return {...base,status:'HOLD_REVIEW_SOURCE_DRIFT'};
    }catch{return {...base,status:'HOLD_REVIEW_SOURCE_READ'};}
    return {...base,status:'REVIEW_FILE_BINDING_MATCH',historicalEvidence:rule.historicalEvidence};
  });
  return {status:'READ_ONLY_AUDIT',dispatchEnabled:false,identities,reviewBindings,capabilities:(config.capabilityGroups??[]).map(g=>({service:g.service,features:g.features,binding:g.binding,gate:g.gate,runtimeVerified:false,dispatchEnabled:false})),runtimeGates:config.runtimeGates??[],preserve:config.preserve??[]};
}

function auditLegacyReconciliation(inventory, extensions, groups, managementAudit) {
  const identities=managementAudit?.identities??[];
  const match=x=>identities.filter(r=>r.id===x.id&&r.profile===x.profile);
  const legacyDiscrepancies=extensions.filter(x=>x.classification==='CENTRAL_MANAGED'&&!['CHECK_OK','OWNED_BY_LOCAL_AGENT'].includes(x.action)||x.classification==='UNPACKED_UNREGISTERED_HOLD'&&match(x).length>0).map(x=>{
    const rows=match(x),r=rows.length===1?rows[0]:null;
    let reason='HOLD_REVIEW_LEGACY_RULE';
    if(r?.status==='BASELINE_FILE_MATCH_RUNTIME_UNVERIFIED'){
      if(r.service==='FLOW_MANAGED'&&x.action==='VERSION_DIFF_HOLD_OR_CANONICAL_UPDATE')reason='PROFILE_SPECIFIC_FLOW_BASELINE_NO_DOWNGRADE';
      else if(r.service==='GOOGLE_AI_LOCAL'&&x.action==='VERSION_DIFF_HOLD_OR_CANONICAL_UPDATE')reason='SOURCE_COMPARISON_REQUIRED_NO_AUTO_UPGRADE';
      else if(r.service==='SOCIAL_CAPTURE'&&x.classification==='UNPACKED_UNREGISTERED_HOLD')reason='EXACT_ID_REGISTERED_IN_AUDIT_LEGACY_NAME_RULE_PENDING';
    }
    return {service:r?.service??null,id:x.id,profile:x.profile,legacyAction:x.action,reason,dispatchEnabled:false,mutationAllowed:false};
  });
  const duplicateReview=groups.map(g=>{
    const items=Array.isArray(g.items)?g.items:[];
    const ids=new Set(items.map(x=>x.id)),pairs=new Set(items.map(x=>JSON.stringify([x.id,x.profile])));
    let reason='HOLD_UNCLASSIFIED_DUPLICATE';
    if(pairs.size<items.length)reason='HOLD_REPEATED_ID_PROFILE';
    else if(items.length>1&&ids.size===1&&items[0]?.id)reason='CROSS_PROFILE_SAME_ID_KEEP';
    else if(items.length===2&&items.every(x=>match(x).length===1)&&new Set(items.map(x=>match(x)[0].service)).size===2&&items.every(x=>['FLOW_NORMAL','FLOW_MANAGED'].includes(match(x)[0].service)))reason='FLOW_DISTINCT_PROFILE_ROLES_SHARED_SERVICE_LOCK_REQUIRED';
    else if(items.length>1)reason='HOLD_SAME_NAME_DISTINCT_ID';
    return {key:g.key,reason,count:items.length,items:items.map(x=>({id:x.id,profile:x.profile,version:x.installedVersion})),deleteAllowed:false,dispatchEnabled:false};
  });
  return {status:'OBSERVE_ONLY_RECONCILIATION',legacyDiscrepancies,duplicateReview,mutationAllowed:false,dispatchEnabled:false};
}

try {
  const normalRoot=arg('normalRoot'), dedicatedUserData=arg('dedicatedUserData'), dedicatedExtensionRoot=arg('dedicatedExtensionRoot');
  const policy=readJson(arg('policy'))||{}, release=readJson(arg('release'))||{}, agent=readJson(arg('agentState'))||{};
  const reportPath=arg('report'), inventoryPath=arg('inventory'); if(!reportPath||!inventoryPath) throw new Error('missing output paths');
  const inventory=scanInventory(normalRoot,dedicatedUserData,dedicatedExtensionRoot); const extensions=classify(inventory,policy); const dups=duplicates(extensions);
  const managementAudit=auditManagement(inventory,policy);
  managementAudit.reconciliation=auditLegacyReconciliation(inventory,extensions,dups,managementAudit);
  const managedProblems=extensions.filter(x=>x.classification==='CENTRAL_MANAGED'&&!['CHECK_OK','OWNED_BY_LOCAL_AGENT'].includes(x.action));
  const report={ ok:true, version:'CHROME_EXTENSION_GOVERNOR_NODE_FAST_V4_20260824', mode:'AGENT_5MIN_NODE_DIRECT', generatedAt:new Date().toISOString(), scanEngine:'NODE_DIRECT', scanError:'', policyUpdatedAt:String(policy.updatedAt||''), notebookLocalAgent:{agentVersion:agent.agentVersion??null,installedVersion:agent.extensionVersion??null,hostVersion:agent.commandHostVersion??null,hostHealthy:agent.hostHealthy??null,targetBridgeVersion:release.version??null}, summary:{total:extensions.length,centralManaged:extensions.filter(x=>x.classification==='CENTRAL_MANAGED').length,securityHold:extensions.filter(x=>x.classification==='SECURITY_HOLD').length,unpackedUnregistered:extensions.filter(x=>x.classification==='UNPACKED_UNREGISTERED_HOLD').length,duplicates:dups.length,managedProblems:managedProblems.length}, extensions, duplicates:dups, managementAudit, policy:{noDelete:true,noCredentialRead:true,noNewOAuth:true,noNormalChromeRestart:true} };
  report.browserComponentObservations=browserComponentObservations; report.summary.browserComponentsObserved=browserComponentObservations.length;
  atomicJson(inventoryPath,inventory); atomicJson(reportPath,report); console.log(JSON.stringify({ok:true,scanEngine:'NODE_DIRECT',count:inventory.length,summary:report.summary,reportPath,inventoryPath}));
} catch (e) { console.error(String(e?.stack||e)); process.exit(2); }
