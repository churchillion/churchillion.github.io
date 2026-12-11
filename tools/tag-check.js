// Name tag check. Puts name tags on a mocked leaderboard and saves images to $OUT (default <tmp>/tagcheck):
//   cmp/cN.png   side by side: the tag in a leaderboard row (left) | the same tag on its own (right)
//   podium-N.png the tags on the podium, three at a time
// Usage:
//   node tools/tag-check.js                  every gradient/animated tag
//   node tools/tag-check.js tag_sea,tag_rgb  only these
// Needs Playwright. Look at every image: the left side must match the right side, nothing may
// spill past the tag's border unless it does so on its own too, and nothing may cover the score.
const {chromium}=require('playwright');const http=require('http'),fs=require('fs'),path=require('path'),os=require('os');
const ROOT=path.resolve(__dirname,'..'),OUT=process.env.OUT||path.join(os.tmpdir(),'tagcheck');
fs.mkdirSync(path.join(OUT,'cmp'),{recursive:true});
const PORT=5640+Math.floor(Math.random()*200);
const srv=http.createServer((q,r)=>{const u=decodeURIComponent(q.url.split('?')[0]);const f=path.join(ROOT,u==='/'?'index.html':u);
  fs.readFile(f,(e,d)=>{if(e){r.statusCode=404;return r.end()}r.setHeader('Content-Type',f.endsWith('.html')?'text/html':'text/javascript');
  if(f.endsWith('index.html'))d=String(d).replace('acctUI();refreshProfile();','window.ITEMS=ITEMS;window.NT=nameTag;acctUI();refreshProfile();');r.end(d)})}).listen(PORT);
const ONLY=process.argv[2],WAIT=1600,DAY='2026-12-11';
const nm=id=>(id.replace('tag_','')+'_digger').slice(0,14);
const eq=id=>({skin:'digger',hat:'none',tool:'shovel',tag:id});
(async()=>{const b=await chromium.launch(),errs=[];let ROWS=[];
 const c=await b.newContext({viewport:{width:390,height:900},deviceScaleFactor:2});
 await c.clock.install({time:new Date(DAY+'T17:00:00Z')});
 await c.route(/supabase\.co/,rt=>{const u=rt.request().url(),body=rt.request().postData()||'{}';let out='null';
   if(u.includes('get_daily'))out=JSON.stringify(Array.from({length:7},(_,i)=>({p:'Test prompt '+i,t:['a','b','c','d','e']})));
   else if(u.includes('get_leaderboard'))out=JSON.parse(body).p_day===DAY?JSON.stringify(ROWS):'[]';
   rt.fulfill({status:200,headers:{'content-type':'application/json','access-control-allow-origin':'*'},body:out})});
 const p=await c.newPage();p.on('pageerror',e=>errs.push(e.message));
 await p.goto(`http://localhost:${PORT}/`);await p.waitForTimeout(1000);
 const TAGS=ONLY?ONLY.split(','):await p.evaluate(()=>Object.keys(ITEMS).filter(k=>ITEMS[k].k==='tag'&&(ITEMS[k].fx||ITEMS[k].gr)));
 // 1) list rows: three plain players hold the podium so every tag lands in the list
 ROWS=[999,998,997].map((s,i)=>({username:'pad'+i,score:s,equipped:null})).concat(TAGS.map((id,i)=>({username:nm(id),score:900-i*5,equipped:eq(id)})));
 await p.click('#lbBtn');await p.waitForTimeout(2500);
 const lis=await p.$$('#lbMain ol.lb li');
 const q=await c.newPage();q.on('pageerror',e=>errs.push(e.message));await q.goto(`http://localhost:${PORT}/`);await q.waitForTimeout(800);
 await q.evaluate(T=>{const d=document.createElement('div');d.id='sa';d.style.cssText='position:fixed;inset:0;z-index:99999;background:#1b161b;display:flex;flex-direction:column;gap:30px;padding:30px;font:800 16px Outfit;overflow:auto';
   d.innerHTML=T.map(id=>`<div style="padding:4px 20px">${NT((id.replace('tag_','')+'_digger').slice(0,14),id)}</div>`).join('');document.body.append(d)},TAGS);
 await p.waitForTimeout(WAIT);
 const pairs=[];
 for(let i=0;i<TAGS.length;i++){
   const li=lis[i];await li.evaluate(e=>e.scrollIntoView({block:'center'}));await p.waitForTimeout(60);const bb=await li.boundingBox();
   const a=await p.screenshot({clip:{x:bb.x,y:bb.y-14,width:300,height:bb.height+28}});
   const n=(await q.$$('#sa .ntx'))[i];await n.evaluate(e=>e.scrollIntoView({block:'center'}));await q.waitForTimeout(60);const nb=await n.boundingBox();
   const z=await q.screenshot({clip:{x:Math.max(0,nb.x-30),y:nb.y-22,width:300,height:nb.height+44}});
   pairs.push([TAGS[i],a.toString('base64'),z.toString('base64')]);
 }
 const v=await c.newPage();await v.setViewportSize({width:660,height:200});
 for(let k=0;k*8<pairs.length;k++){
   await v.setContent(`<body style="margin:0;background:#000;color:#fff;font:12px sans-serif">${pairs.slice(k*8,k*8+8).map(([id,a,z])=>`<div style="display:flex;gap:6px;align-items:center;border-bottom:1px solid #444"><div style="width:50px">${id.replace('tag_','')}</div><img src="data:image/png;base64,${a}" style="width:300px"><img src="data:image/png;base64,${z}" style="width:300px"></div>`).join('')}</body>`);
   await v.waitForTimeout(200);await v.screenshot({path:path.join(OUT,'cmp',`c${k}.png`),fullPage:true});
 }
 // 2) podium, three tags at a time
 for(let k=0;k*3<TAGS.length;k++){
   ROWS=TAGS.slice(k*3,k*3+3).map((id,i)=>({username:nm(id),score:900-i*5,equipped:eq(id)}));
   await p.goto(`http://localhost:${PORT}/`);await p.waitForTimeout(800);await p.click('#lbBtn');await p.waitForTimeout(2000+WAIT);
   const pd=await p.$('#lbMain .podium');await pd.evaluate(e=>e.scrollIntoView({block:'center'}));const bb=await pd.boundingBox();
   await p.screenshot({path:path.join(OUT,`podium-${k}.png`),clip:{x:0,y:Math.max(0,bb.y-40),width:390,height:bb.height+60}});
 }
 console.log('saved to',OUT,errs.length?'PAGE ERRORS: '+errs.join(' | '):'(no page errors)');await b.close();srv.close()})();
