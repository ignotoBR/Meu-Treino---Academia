'use strict';
const http=require('node:http'),assert=require('node:assert/strict'),fs=require('node:fs');
const {chromium}=require('playwright');
module.exports=async function({auth,service,password,email}){
 let origin;
 const server=http.createServer(async(req,res)=>{
  try{
   if(req.headers.host!==new URL(origin).host)throw Error();
   const path=req.url.slice(1)||'index.html';
   if(req.method==='POST'){
    if(req.headers.origin!==origin||req.headers['content-type']!=='application/json')throw Error();
    let raw='';for await(const chunk of req){raw+=chunk;if(raw.length>4096)throw Error()}
    const body=JSON.parse(raw),token=req.headers.authorization?.slice(7);
    const action=path.slice(3);
    let result;
    if(path==='qa/login'){
     if(body.email!==email)throw Error();
     result=auth('/token?grant_type=password','POST',null,body).data;
     if(!result.access_token)throw Error();
    }else{
     result=service.handle(action,token,body);
     if(action==='confirm')service.resume(result.requestId,'',token);
    }
    res.writeHead(200,{'Content-Type':'application/json','Cache-Control':'no-store'});
    return res.end(JSON.stringify(result));
   }
   if(!/^(index\.html|personal\.html|excluir-conta\.html|legal\.css|service-worker\.js|manifest\.json|icon\.svg|treinelo-[\w-]+\.png)$/.test(path))throw Error();
   const ext=path.split('.').pop();
   res.setHeader('Content-Type',({html:'text/html; charset=utf-8',js:'application/javascript',png:'image/png',css:'text/css'})[ext]||'application/octet-stream');
   const raw=fs.readFileSync(path);
   res.end(ext==='html'?raw.toString().replace('<head>','<head><meta name="treinelo-qa" content="local">'):raw);
  }catch{res.writeHead(403);res.end()}
 });
 await new Promise(r=>server.listen(0,'127.0.0.1',r));
 origin='http://127.0.0.1:'+server.address().port;
 let browser;
 try{
  browser=await chromium.launch({executablePath:process.env.CHROMIUM,chromiumSandbox:true,args:['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1']});
  const ctx=await browser.newContext({viewport:{width:390,height:844}});
  await ctx.route('**/*',r=>new URL(r.request().url()).origin===origin?r.continue():r.abort());
  const page=await ctx.newPage();
  page.setDefaultTimeout(45000);
  // Adapter only for login transport and UI data. Deletion service uses real GoTrue.
  await page.addInitScript(()=>{
   let session;
   window.supabase={createClient:()=>({auth:{
    onAuthStateChange(){},async getSession(){return {data:{session}}},
    async signInWithPassword({email,password}){
     session=await (await fetch('/qa/login',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email,password})})).json();
     return {data:session};
    },async signOut(){session=null;return {error:null}},
    async getUser(){return {data:{user:session.user}}}
   },from(table){return {select(){return this},eq(){return this},async maybeSingle(){
    return {data:table==='user_subscriptions'?{plan_tier:'free'}:{data:{workouts:[{id:'qa',name:'QA',exercises:[]}],history:[]},updated_at:'2026-01-01T00:00:00Z'}};
   }}},async rpc(){return {data:0}}})};
  });
  const messages=[];
  page.on('dialog',async d=>{messages.push(d.message());await d.accept()});
  await page.goto(origin+'/excluir-conta.html');
  await page.click('#qaDelete');
  await page.fill('#loginEmail',email);
  await page.fill('#loginPassword',password);
  await page.click('#loginSubmitBtn');
  await page.waitForSelector('#deleteWord');
  console.log('web login and settings ready');
  await page.evaluate(()=>{hide();go('settings')});
  await page.click('[onclick="reviewAccountRemoval()"]');
  const key=await page.evaluate(async()=>{
   await navigator.serviceWorker.ready;
   const cache=await caches.open('treinelo-watch-v1');
   for(const id of ['mine','other'])await cache.put('./watch-'+id,new Response('pending'));
   localStorage.setItem(sync.key+'_watch',JSON.stringify({commandId:'mine'}));
   localStorage.setItem(LOCAL_KEY+'other','retain');
   return sync.key;
  });
  await page.waitForFunction(()=>navigator.serviceWorker.controller!==null);
  await page.fill('#deletePassword',password);
  await page.fill('#deleteWord','EXCLUIR');
  await page.click('[onclick="submitDeletion(this)"]');
  await page.waitForFunction(k=>!localStorage.getItem(k+'_watch'),key);
  assert(await page.evaluate(async k=>{
   const cache=await caches.open('treinelo-watch-v1');
   return !localStorage.getItem(k)&&!await cache.match('./watch-mine')&&!!await cache.match('./watch-other')&&localStorage.getItem(LOCAL_KEY+'other')==='retain';
  },key));
  assert(messages.some(x=>x.includes('Exclusão confirmada')));
  console.log('PASS web, settings, service worker and selective cleanup');
 }finally{await browser?.close();server.close()}
};
