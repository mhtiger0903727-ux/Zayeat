'use strict';
const CACHE='zayeat-offline-v1';
const OFFLINE=new URL('./offline.html',self.registration.scope).href;
self.addEventListener('install',event=>event.waitUntil(caches.open(CACHE).then(cache=>cache.add(OFFLINE))));
self.addEventListener('activate',event=>event.waitUntil((async()=>{for(const key of await caches.keys())if(key.startsWith('zayeat-offline-')&&key!==CACHE)await caches.delete(key);await self.clients.claim();})()));
// Network only for live navigations. Never intercept API calls, tokens, forms or third-party assets.
self.addEventListener('fetch',event=>{const r=event.request,u=new URL(r.url);if(r.method!=='GET'||r.mode!=='navigate'||u.origin!==self.location.origin||!u.href.startsWith(self.registration.scope))return;event.respondWith(fetch(r,{cache:'no-store'}).catch(async()=>{const page=await caches.match(OFFLINE);return page||new Response('Offline. Reconnect and reopen Alo Zayeat.',{status:503,headers:{'content-type':'text/plain;charset=utf-8'}});}));});
