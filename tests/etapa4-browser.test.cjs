'use strict';
// Chrome local. Somente páginas do clone, SDK e contas simulados.
const {chromium}=require('playwright');
const path=require('node:path');
const assert=require('node:assert/strict');
const root=path.join(__dirname,'..');
const allowed=['index.html','privacidade.html','termos.html','excluir-conta.html','legal.css','manifest.json'];
async function run(){
 const browser=await chromium.launch({executablePath:process.env.CHROMIUM,chromiumSandbox:true,
  headless:true,args:['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']});
 try{
  const ctx=await browser.newContext({serviceWorkers:'block',viewport:{width:390,height:844}});
  await ctx.route('**/*',route=>{
   const url=new URL(route.request().url()),file=url.pathname.slice(1);
   if(url.origin==='https://app.test'&&allowed.includes(file))return route.fulfill({path:path.join(root,file)});
   return route.abort();
  });
  const p=await ctx.newPage();
  p.setDefaultTimeout(7000);
  for(const file of allowed.slice(1,4)){
   await p.goto('https://app.test/'+file);
   assert(await p.locator('h1').isVisible());
   assert.match(await p.innerText('header'),/Minuta/);
   assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
   assert.equal(await p.locator('script,form').count(),0);
  }
  console.log('PASS public documents');
  await p.addInitScript(()=>{
   const user={id:localStorage.getItem('qaUser')||'a',email:'qa@example.invalid'};
   const session=()=>localStorage.getItem('qaUser')?{user,access_token:'qa'}:null;
   window.actions=[];
   window.supabase={createClient:(_url,_key,options)=>(window.sdkOptions=options,{
    auth:{onAuthStateChange(fn){window.dispatchAuth=fn},
     async getSession(){return {data:{session:session()}}},
     async getUser(){return {data:{user}}},
     async signOut({scope}){actions.push(scope);if(window.offlineExit)return {error:{message:'Offline'}};localStorage.removeItem('qaUser');return {error:null}}},
    from(table){return {select(){return this},eq(){return this},async maybeSingle(){
     if(table==='user_subscriptions')return {data:{plan_tier:'free',is_pro:false}};
     return {data:{data:{workouts:[{name:'Ficha '+user.id,id:user.id,exercises:[]}],history:[],activeWorkoutId:user.id},updated_at:'2026-12-01T00:00:00Z'}};
    }}},
    async rpc(name,args){
     if(name==='treinelo_account_review'){
      actions.push([name,args]);
      return {data:{subject:window.wrong?'other':user.id,reviewOnly:true,workouts:1,history:0,receipts:0,relationships:0}};
     }
     return {data:0};
    }
   })};
  });
  await p.goto('https://app.test/index.html');
  await p.waitForSelector('#authScreen:visible');
  assert.equal(await p.locator('.legalLinks a:visible').count(),3);
  await p.evaluate(()=>switchAuthMode('register'));
  assert.equal(await p.locator('.legalLinks a:visible').count(),3);
  await p.evaluate(()=>{
   localStorage.setItem('meu_treino_session_start',String(Date.now()-86400000));
   localStorage.setItem('qaUser','a');
  });
  await p.reload();
  await p.waitForSelector('#appShell:visible');
  assert(await p.evaluate(()=>{
   dispatchAuth('TOKEN_REFRESHED',{user:currentUser});
   return sdkOptions.auth.autoRefreshToken && sdkOptions.auth.persistSession &&
    WATCH_COMMAND_TTL_MS===21600000 && typeof checkSessionTimeout==='undefined';
  }));
  await p.evaluate(()=>go('settings'));
  p.once('dialog',d=>d.dismiss());
  await p.getByText('Sair de todos os dispositivos',{exact:true}).click();
  assert.equal(await p.evaluate(()=>actions.length),0);
  for(const href of ['privacidade.html','termos.html']){
   const opened=ctx.waitForEvent('page');
   await p.click('a[href="./'+href+'"]:visible');
   const doc=await opened;await doc.waitForSelector('h1');await doc.close();
  }
  await p.click('[onclick="reviewAccountRemoval()"]');
  await p.click('[onclick="loadAccountReview(this)"]');
  await p.waitForFunction(()=>by('accountReviewResult').textContent.includes('Fichas ativas: 1'));
  await p.evaluate(()=>window.wrong=true);
  await p.click('[onclick="loadAccountReview(this)"]');
  await p.waitForFunction(()=>by('accountReviewResult').textContent.includes('indisponível'));
  assert(await p.evaluate(()=>actions.every(x=>x[1]===undefined)));
  await p.evaluate(()=>hide());
  console.log('PASS internal links, own review, mismatch blocked');
  assert(await p.evaluate(async()=>{
   const original=sb.auth.getSession;
   try{
    sb.auth.getSession=async()=>({data:{session:{user:{id:'b'},access_token:'other'}}});
    await writeCloud(sync,sync.record);
    return false;
   }catch(error){return error.message.includes('Confira a sessão')}
   finally{sb.auth.getSession=original}
  }));
  console.log('PASS mismatched SDK identity blocks write');
  const old=await p.evaluate(()=>{
   Object.defineProperty(navigator,'onLine',{value:false,configurable:true});
   state.workouts[0].name='PENDENTE-A';saveState();
   localStorage.setItem(sync.key+'_watch','{"commandId":"pending"}');
   return {key:sync.key,raw:localStorage.getItem(sync.key)};
  });
  await p.evaluate(()=>logout());
  assert.match(await p.innerText('#authAlert'),/pendentes/);
  assert.equal(await p.evaluate(()=>actions.at(-1)),'local');
  await p.evaluate(()=>localStorage.setItem('qaUser','b'));
  await p.reload();
  await p.waitForSelector('#appShell:visible');
  assert.equal(await p.evaluate(()=>state.workouts[0].id),'b');
  assert.doesNotMatch(await p.innerText('body'),/PENDENTE-A/);
  const check=()=>p.evaluate(({key,raw})=>localStorage.getItem(key)===raw&&!!localStorage.getItem(key+'_watch'),old);
  assert(await check());
  console.log('PASS offline logout and A/B isolation');
  p.on('dialog',d=>d.accept());
  await p.evaluate(()=>{
   sync.storageError=true;
   localStorage.removeItem('qaUser');
   dispatchAuth('SIGNED_OUT',null);
  }).catch(e=>{if(!/context was destroyed/.test(e.message))throw e});
  await p.waitForSelector('#authScreen:visible');
  assert(await check());
  assert(!await p.locator('#appShell').isVisible());
  console.log('PASS external signout with storage error');
  await p.evaluate(()=>localStorage.setItem('qaUser','b'));
  await p.reload();
  await p.waitForSelector('#appShell:visible');
  await p.evaluate(()=>{
   Object.defineProperty(navigator,'onLine',{value:false,configurable:true});
   state.workouts[0].name='PENDENTE-B';saveState();
   reviewAccountRemoval();
   localStorage.setItem('qaUser','c');
   dispatchAuth('SIGNED_IN',{user:{id:'c'}});
  }).catch(e=>{if(!/context was destroyed/.test(e.message))throw e});
  await p.waitForFunction(()=>typeof currentUser!=='undefined'&&currentUser?.id==='c'&&isCloudLoaded);
  assert(await check());
  assert(await p.evaluate(()=>{
   const b=JSON.parse(localStorage.getItem(LOCAL_KEY+'b'));
   return b.dirty&&b.data.workouts[0].name==='PENDENTE-B'&&state.workouts[0].id==='c'&&by('overlay').hidden;
  }));
  assert.doesNotMatch(await p.innerText('body'),/PENDENTE-[AB]/);
  console.log('PASS external identity switch preserves both pending copies');
  await p.evaluate(()=>{window.offlineExit=true;go('settings')});
  await p.getByText('Sair de todos os dispositivos',{exact:true}).click();
  assert.equal(await p.evaluate(()=>actions.at(-1)),'global');
  assert.match(await p.innerText('#authAlert'),/Saída global não confirmada/);
  assert(await check());
  console.log('PASS unconfirmed logout warning');
  await p.reload();
  await p.waitForSelector('#appShell:visible');
  await p.evaluate(()=>{window.offlineExit=true;return logout()});
  assert.match(await p.innerText('#authAlert'),/pode continuar ativa/);
  await p.reload();
  await p.waitForSelector('#appShell:visible');
  assert(await p.evaluate(()=>logout('global')));
  assert(await p.evaluate(async()=>{
   const receipt={subject:'c',requestId:'qa',status:'completed'};
   localStorage.setItem(LOCAL_KEY+'c','sample');
   localStorage.setItem('meu_treino_series_c_layout','one');
   if(await clearDeletedAccount('b',receipt)||await clearDeletedAccount('c',{...receipt,status:'pending'}))return false;
   return await clearDeletedAccount('c',receipt)&&await clearDeletedAccount('c',receipt)&&
    !localStorage.getItem(LOCAL_KEY+'c')&&!localStorage.getItem('meu_treino_series_c_layout')&&!!localStorage.getItem(LOCAL_KEY+'b');
  }));
  assert(await check());
  console.log('PASS local failure, global success and selective cleanup with synthetic receipt');
 } finally {await browser.close()}
}
run().catch(e=>{console.error(e.message.slice(0,360));process.exitCode=1});
