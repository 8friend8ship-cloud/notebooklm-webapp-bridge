const fs = require('fs');
const path = require('path');

function arg(name, fallback = '') {
  const i = process.argv.indexOf(`--${name}`);
  return i >= 0 && i + 1 < process.argv.length ? process.argv[i + 1] : fallback;
}
function exists(p) { try { return !!p && fs.existsSync(p); } catch { return false; } }
function readJson(p) { try { return JSON.parse(fs.readFileSync(p, 'utf8').replace(/^\uFEFF/, '')); } catch { return null; } }
function dirs(p) { try { return fs.readdirSync(p, { withFileTypes: true }).filter(x => x.isDirectory()).map(x => x.name); } catch { return []; } }
function normalize(p) { try { return path.resolve(p).toLowerCase(); } catch { return String(p || '').toLowerCase(); } }
function manifestItem(profile, id, root, unpacked, source) {
  const manifest = readJson(path.join(root, 'manifest.json'));
  if (!manifest) return null;
  const errors = [];
  const sw = manifest?.background?.service_worker;
  if (sw && !exists(path.join(root, sw))) errors.push(`missing service_worker: ${sw}`);
  for (const spec of Array.isArray(manifest.content_scripts) ? manifest.content_scripts : []) {
    for (const js of Array.isArray(spec?.js) ? spec.js : []) {
      if (js && !exists(path.join(root, js))) errors.push(`missing content_script: ${js}`);
    }
  }
  return {
    profile, id, name: String(manifest.name || ''), version: String(manifest.version || ''),
    path: root, unpacked: !!unpacked, source, fileIntegrityOk: errors.length === 0, fileErrors: errors
  };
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

const normalRoot = arg('normalRoot');
const dedicatedUserData = arg('dedicatedUserData');
const dedicatedExtensionRoot = arg('dedicatedExtensionRoot');
const output = arg('output');
if (!output) { console.error('missing --output'); process.exit(2); }

let inventory = [];
if (exists(normalRoot)) {
  const profiles = dirs(normalRoot).filter(n => n === 'Default' || /^Profile \d+$/i.test(n));
  for (const p of profiles) inventory.push(...scanProfile(`NORMAL_CHROME/${p}`, path.join(normalRoot, p)));
}
inventory.push(...scanProfile('HOMEDESIGN_CFT/Default', path.join(dedicatedUserData, 'Default')));
if (exists(path.join(dedicatedExtensionRoot, 'manifest.json'))) {
  const target = normalize(dedicatedExtensionRoot);
  if (!inventory.some(x => normalize(x.path) === target)) {
    const item = manifestItem('HOMEDESIGN_CFT/LoadedExtension', 'RESOLVE_FROM_PROFILE', dedicatedExtensionRoot, true, 'LOCAL_AGENT_EXTENSION_ROOT');
    if (item) inventory.push(item);
  }
}
const tmp = `${output}.tmp`;
fs.mkdirSync(path.dirname(output), { recursive: true });
fs.writeFileSync(tmp, JSON.stringify(inventory, null, 2), 'utf8');
fs.renameSync(tmp, output);
console.log(JSON.stringify({ ok: true, count: inventory.length, output, browserComponentsObserved:browserComponentObservations.length, browserComponentObservations }));
