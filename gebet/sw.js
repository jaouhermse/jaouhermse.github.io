const V='gebet-1',F=['./','adhan.js','moscheen.js','data.json','manifest.json','icon-192.png',...[1,2,3,4,5,6,7,8].map(i=>'quran-'+i+'.json')];
self.addEventListener('install',e=>e.waitUntil(caches.open(V).then(c=>c.addAll(F)).then(()=>self.skipWaiting())));
self.addEventListener('activate',e=>e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(x=>x.startsWith('gebet-')&&x!=V).map(x=>caches.delete(x)))).then(()=>self.clients.claim())));
self.addEventListener('fetch',e=>{const u=new URL(e.request.url);if(e.request.method!='GET'||u.pathname.includes('/kalender/')||!(u.origin==location.origin||/fonts\.(googleapis|gstatic)\.com/.test(u.host)))return;
const net=()=>fetch(e.request).then(r=>{if(r.ok){const c=r.clone();e.waitUntil(caches.open(V).then(x=>x.put(e.request,c)))}return r});
e.respondWith(e.request.mode=='navigate'?net().catch(()=>caches.match('./')):caches.match(e.request).then(r=>r||net()))});
