import { chromium } from 'playwright';

const browser = await chromium.launch({ headless: true });
const page = await browser.newPage({ viewport: { width: 390, height: 844 } });
const errors = [];
page.on('pageerror', error => errors.push(error.stack || error.message));
page.on('framenavigated', frame => { if (frame === page.mainFrame()) console.log('NAVIGATED:', frame.url()); });
page.on('console', msg => { if (msg.type() === 'error') errors.push(msg.text()); });

try {
  await page.goto('http://127.0.0.1:4173/', { waitUntil: 'commit', timeout: 30000 });
  await page.locator('#home').waitFor({ state: 'attached', timeout: 15000 });
  await page.waitForTimeout(5500);
  console.log('DEBUG:', JSON.stringify(await page.evaluate(() => ({url:location.href,title:document.title,readyState:document.readyState,homeCount:document.querySelectorAll('#home').length,bodyStart:document.body?.innerText?.slice(0,400),bodyHtmlStart:document.body?.innerHTML?.slice(0,600)}))));
  console.log('PAGE ERRORS SO FAR:', JSON.stringify(errors));
  const splashVisible = await page.locator('#zayeatSplash').isVisible().catch(() => false);
  if (splashVisible) throw new Error('Splash screen did not close.');
  if (!await page.locator('#home').evaluate(el => el.classList.contains('active'))) {
    throw new Error('Home page is not active after splash.');
  }
  for (const id of ['products', 'request', 'register', 'contact', 'panelLogin']) {
    await page.locator('#zayeatDock button[data-page="' + id + '"]').click();
    await page.waitForTimeout(1000);
    const expected = id === 'request' ? 'customerAccess' : id;
    if (!await page.locator('#' + expected).evaluate(el => el.classList.contains('active'))) {
      throw new Error('Navigation failed for page: ' + id + '; active=' + await page.locator('.page.active').evaluate(el => el.id).catch(() => 'none') + '; showPage=' + await page.evaluate(() => typeof window.showPage) + '; errors=' + errors.join(' | '));
    }
  }
  // Referral UI contract test: mock only the referral RPC; no real user/data writes.
  const ownCode = '8c3f6b11-628a-413b-8adc-0a7000000001';
  const friendCode = '8c3f6b11-628a-413b-8adc-0a7000000002';
  let claimCount = 0;
  await page.route('**/rest/v1/rpc/customer_referral', async route => {
    const headers = {'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'POST, OPTIONS','content-type':'application/json'};
    if (route.request().method() === 'OPTIONS') return route.fulfill({status:204,headers});
    const body = route.request().postDataJSON();
    if (body.p_code === friendCode) claimCount++;
    await route.fulfill({status:200,headers,json:{code:ownCode,claimed:claimCount>0,eligible:claimCount===0,invited:2,completed:1}});
  });
  await page.evaluate(() => sessionStorage.setItem('zayeat_last_phone','test-only'));
  await page.locator('#zayeatDock button[data-page="request"]').click();
  await page.locator('#referralLoad').click();
  await page.locator('#referralDetails').waitFor({state:'visible',timeout:15000});
  if (!(await page.locator('#referralLink').inputValue()).includes(ownCode)) throw new Error('Referral link missing code');
  await page.locator('#referralCode').fill(friendCode);
  await page.locator('#referralClaim button[type="submit"]').click();
  await page.locator('#referralClaim').waitFor({state:'hidden',timeout:15000});
  if (claimCount !== 1) throw new Error('Referral claim not sent exactly once');
  // Test capacity rendering using an isolated mocked availability response.
  await page.route('**/rest/v1/rpc/collection_booking_availability', async route => {
    const headers={'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'POST, OPTIONS','content-type':'application/json'};
    if (route.request().method()==='OPTIONS') return route.fulfill({status:204,headers});
    await route.fulfill({status:200,headers,json:[{slot:'صبح',capacity:1,used:1,remaining:0,open:true},{slot:'ظهر',capacity:2,used:0,remaining:2,open:true}]});
  });
  const date=await page.locator('#pickupDate').getAttribute('min');
  await page.locator('#pickupDate').fill(date);
  await page.waitForFunction(()=>!document.querySelector('#pickupSlot option[value="ظهر"]').disabled);
  if (!await page.locator('#pickupSlot option[value="صبح"]').isDisabled()) throw new Error('Full booking slot selectable');
  await page.locator('#pickupSlot').selectOption('ظهر');
  if (await page.locator('#pickupSlot').inputValue()!=='ظهر') throw new Error('Available booking slot not selectable');
  await page.locator('#pickupDate').fill('');
  if (await page.locator('#pickupSlot').inputValue()!=='') throw new Error('Unscheduled request option not restored');
  console.log('PASS: booking UI prevents full slot selection and supports optional booking (mock RPC).');
  // Notification center UI with mock RPC; the database integration test covers access rules.
  let notificationRead=false;
  const notificationId='8c3f6b11-628a-413b-8adc-0a7000000003';
  for(const name of ['notification_center','notification_mark_read']){
    await page.route('**/rest/v1/rpc/'+name,async route=>{
      const headers={'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'POST, OPTIONS','content-type':'application/json'};
      if(route.request().method()==='OPTIONS')return route.fulfill({status:204,headers});
      if(name==='notification_mark_read'){const body=route.request().postDataJSON();if(body.p_audience==='customer'&&body.p_event_id===notificationId)notificationRead=true;}
      await route.fulfill({status:200,headers,json:{unread:notificationRead?0:1,items:[{id:notificationId,request_id:ownCode,kind:'request_status',request_status:'accepted',created_at:new Date().toISOString(),is_read:notificationRead}]}});
    });
  }
  await page.locator('#customerNotificationLoad').click();
  await page.locator('#customerNotificationList').getByRole('button',{name:'خواندم'}).click();
  await page.waitForFunction(()=>document.querySelector('#customerNotificationAll').disabled&&document.querySelector('#customerNotificationList').innerText.includes('تأیید شده')&&!document.querySelector('#customerNotificationList').innerText.includes('خواندم'));
  if(!notificationRead)throw new Error('Notification mark RPC not sent');
  console.log('PASS: notification center renders events and marks one read (mock RPC).');
  let driverRated=false;
  for(const name of ['driver_rating_tasks','driver_rating_submit']){
    await page.route('**/rest/v1/rpc/'+name,async route=>{
      const headers={'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'POST, OPTIONS','content-type':'application/json'};
      if(route.request().method()==='OPTIONS')return route.fulfill({status:204,headers});
      if(name==='driver_rating_submit'&&route.request().postDataJSON().p_score===4)driverRated=true;
      await route.fulfill({status:200,headers,json:[{request_id:ownCode,driver_name:'راننده آزمون',updated_at:new Date().toISOString(),score:driverRated?4:null}]});
    });
  }
  await page.locator('#driverRatingLoad').click();
  await page.locator('#driverRatingTasks select').selectOption('4');
  await page.locator('#driverRatingTasks button').click();
  await page.waitForFunction(()=>document.querySelector('#driverRatingTasks').innerText.includes('امتیاز ثبت‌شده'));
  if(!driverRated)throw new Error('Driver rating not submitted');
  console.log('PASS: driver rating UI submits one score (mock RPC).');
  await page.evaluate(() => sessionStorage.removeItem('zayeat_last_phone'));
  console.log('PASS: referral panel generates share link and submits one claim (mock RPC).');
  for(const name of ['waste_price_history_catalog','waste_price_history']){
    await page.route('**/rest/v1/rpc/'+name,async route=>{
      const headers={'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'POST, OPTIONS','content-type':'application/json'};
      if(route.request().method()==='OPTIONS')return route.fulfill({status:204,headers});
      await route.fulfill({status:200,headers,json:name==='waste_price_history_catalog'?[{source:'daily',source_id:ownCode,item_name:'فلز آزمون'}]:[{id:1,price_text:'35000',numeric_price:35000,event:'initial',recorded_at:new Date().toISOString()}]});
    });
  }
  await page.locator('#zayeatDock button[data-page="products"]').click();
  await page.locator('#priceHistoryLoad').click();
  await page.locator('#priceHistorySelect').selectOption('0');
  await page.waitForFunction(()=>document.querySelector('#priceHistoryRows').innerText.includes('35000'));
  console.log('PASS: public price history displays a recorded price (mock RPC).');
  await page.route('**/rest/v1/rpc/wholesale_lots',r=>r.fulfill({status:200,contentType:'application/json',body:JSON.stringify([{id:ownCode,title:'محموله آزمایشی',available:50,price:1000}]),headers:{'access-control-allow-origin':'*'}}));
  await page.locator('#wholesalePublicLoad').click();
  await page.locator('#wholesalePublicRows').getByText('محموله آزمایشی',{exact:false}).waitFor();
  await page.route('**/rest/v1/rpc/auction_catalog',r=>r.fulfill({status:200,contentType:'application/json',body:JSON.stringify([{id:ownCode,title:'مزایده آزمایشی',kg:40,minimum:5000,increment:100,ends_at:'2099-01-01T00:00:00Z',closed:false,expired:false,highest:null}]),headers:{'access-control-allow-origin':'*'}}));
  await page.locator('#auctionPublicLoad').click();
  await page.locator('#auctionPublicRows').getByText('مزایده آزمایشی',{exact:false}).waitFor();
  await page.route('**/rest/v1/rpc/request_heatmap',r=>r.fulfill({status:200,contentType:'application/json',body:'[]',headers:{'access-control-allow-origin':'*'}}));
  await page.evaluate(()=>document.getElementById('heatmapLoad').click());
  await page.waitForFunction(()=>document.getElementById('heatmapMsg').textContent.includes('داده کافی'));
  await page.route('**/rest/v1/rpc/active_campaigns',r=>r.fulfill({status:200,contentType:'application/json',body:JSON.stringify([{id:ownCode,title:'کمپین آزمایشی',body:'پیشنهاد آزمون',ends_at:'2099-01-01T00:00:00Z'}]),headers:{'access-control-allow-origin':'*'}}));
  await page.locator('#campaignPublicLoad').click();
  await page.locator('#campaignPublicRows').getByText('کمپین آزمایشی',{exact:false}).waitFor();
  await page.route('**/rest/v1/rpc/admin_smart_report',r=>r.fulfill({status:200,contentType:'application/json',body:JSON.stringify({from:'2026-01-01',to:'2026-01-07',current:{total:2,completed:1,rejected:0,open:1,customers:2,kg:15,rated:0,avg_rating:null,unassigned:1},previous:{total:0},daily:[{report_date:'2026-01-01',total:2,completed:1}]}),headers:{'access-control-allow-origin':'*'}}));
  await page.evaluate(()=>document.getElementById('smartReportLoad').click());
  await page.waitForFunction(()=>document.getElementById('smartReportRows').textContent.includes('بدون راننده')&&!document.getElementById('smartReportExport').disabled);
  await page.route('**/rest/v1/rpc/admin_site_health',r=>r.fulfill({status:200,contentType:'application/json',body:JSON.stringify({checked_at:'2026-12-04T12:00:00Z',modules:[{key:'health',present:true}],protection:{private_tables:4,rls_enabled:4,direct_anon_access:0,direct_authenticated_access:0},email_queue:{pending:0,failed:0,older_than_day:0},quality:{customers_without_account:1,customers_without_location:0,open_requests_without_driver:0}}),headers:{'access-control-allow-origin':'*'}}));
  await page.evaluate(()=>document.getElementById('siteHealthLoad').click());
  await page.waitForFunction(()=>document.getElementById('siteHealthRows').textContent.includes('پاسخ دیتابیس')&&document.getElementById('siteHealthMsg').textContent.includes('بدون خطای'));
  if (errors.length) throw new Error('Browser errors: ' + errors.join(' | '));
  await page.waitForFunction(()=>navigator.serviceWorker.controller!==null,{},{timeout:20000});
  const pwa=await page.evaluate(async()=>{const m=await (await fetch('./manifest.webmanifest')).json();const results=await Promise.all(m.icons.map(i=>new Promise((resolve,reject)=>{const img=new Image();img.onload=()=>resolve(img.naturalWidth+'x'+img.naturalHeight);img.onerror=reject;img.src=i.src;})));return {display:m.display,results,keys:await caches.keys()};});
  if(pwa.display!=='standalone'||!pwa.results.includes('192x192')||!pwa.results.includes('512x512')||!pwa.keys.includes('zayeat-offline-v1'))throw new Error('PWA setup failed');
  const cached=await page.evaluate(async()=> (await (await caches.open('zayeat-offline-v1')).keys()).map(r=>new URL(r.url).pathname));
  if(cached.length!==1||!cached[0].endsWith('/offline.html'))throw new Error('Unexpected offline cache');
  // A separate real HTTP origin gives a deterministic network failure for the worker.
  // Browser offline emulation alone need not apply to service-worker fetches.
  const {createServer}=await import('node:http');
  const {readFile}=await import('node:fs/promises');
  const worker=await readFile(new URL('../sw.js',import.meta.url));
  const offline=await readFile(new URL('../offline.html',import.meta.url));
  let disconnect=false;
  const server=createServer((req,res)=>{
    res.setHeader('Cache-Control','no-store');
    if(req.url==='/sw.js'){res.setHeader('Content-Type','application/javascript');res.end(worker);}
    else if(req.url==='/offline.html'){res.setHeader('Content-Type','text/html; charset=utf-8');res.end(offline);}
    else if(disconnect){req.socket.destroy();}
    else {res.setHeader('Content-Type','text/html; charset=utf-8');res.end('<!doctype html><meta charset="utf-8"><script>navigator.serviceWorker.register("/sw.js")</script>');}
  });
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const offlinePage=await browser.newPage();
  try{
    const origin='http://127.0.0.1:'+server.address().port;
    await offlinePage.goto(origin+'/');
    await offlinePage.waitForFunction(()=>navigator.serviceWorker.controller!==null,{},{timeout:20000});
    disconnect=true;
    await offlinePage.goto(origin+'/?pwa-offline-test=1');
    await offlinePage.locator('#offlineNotice').waitFor({state:'visible',timeout:15000});
  }finally{await offlinePage.close();server.closeAllConnections();await new Promise(resolve=>server.close(resolve));}
  console.log('PASS: PWA manifest/icons, service worker, offline fallback, restricted cache.');
  console.log('PASS: splash closes, home loads, and all primary navigation buttons work.');
} finally {
  await browser.close();
}
