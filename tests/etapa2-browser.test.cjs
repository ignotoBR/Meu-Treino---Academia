'use strict';
// Teste exclusivamente local: toda requisição HTTP é interceptada, nenhum SDK real é carregado.
const {chromium}=require('playwright'), fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict'),vm=require('node:vm');
const web=process.env.TREINELO_WEB || path.join(__dirname,'..'),results=[];
async function test(id,description,fn,known=false){
 try{const detail=await fn();results.push({id,description,status:known?'ALTERADO (revisar expectativa)':'PASSOU',detail:detail||''});}
 catch(e){results.push({id,description,status:known?'FALHA CONHECIDA':'FALHOU',detail:e.message.slice(0,350)});}
}
const base={workouts:[{id:'a',name:'A - Peito',exercises:[{id:'sup',name:'Supino reto',muscle:'peito',targetReps:'8',rest:90,sets:[{weight:20,reps:'8',done:false},{weight:30,reps:'8',done:false}]}]},{id:'b',name:'B - Costas',exercises:[{id:'pull',name:'Puxada',muscle:'costas',targetReps:'8',rest:90,sets:[{weight:10,reps:'8',done:false}]}]}],activeWorkoutId:'a',history:[],theme:'dark-green',timerEnabled:false};
async function fixture(browser,tier='free',logged=true,admin=false){
 const ctx=await browser.newContext({viewport:{width:390,height:844},serviceWorkers:'block'}),page=await ctx.newPage();
 let attempts=0;
 await ctx.route('**/*',route=>{const url=new URL(route.request().url());if(url.origin==='https://treinelo.test'){const file=url.pathname==='/'?'index.html':url.pathname.slice(1);if(['index.html','admin.html','personal.html','manifest.json','service-worker.js'].includes(file))return route.fulfill({path:path.join(web,file)});return route.fulfill({status:404,body:''});}attempts++;return route.fulfill({status:200,contentType:'application/javascript',body:''});});
 await ctx.addInitScript(({base,tier,logged,admin})=>{
  let user={id:'11111111-1111-4111-8111-111111111111',email:'teste@example.invalid',user_metadata:{full_name:'Conta sintética'}};
  let session=logged?{user,access_token:'synthetic'}:null;
  if(!localStorage.getItem('fixtureCloud'))localStorage.setItem('fixtureCloud',JSON.stringify({data:base,updated_at:'2026-01-01T00:00:00.000Z'}));
  window.__calls=[];window.__mockOffline=false;
  window.supabase={createClient:()=>({auth:{onAuthStateChange(){},async getSession(){return {data:{session}}},async signOut(args){window.__calls.push(['logout',args]);session=null;return {error:null}}},from(table){return {fields:{},select(){return this},eq(k,v){this.fields[k]=v;return this},is(k,v){return this.eq(k,v)},update(data){this.payload=data;return this},insert(data){this.payload=data;this.isNew=true;return this},async maybeSingle(){
   if(window.__mockOffline)throw Error('Sem rede simulada');
   if(table==='user_subscriptions')return {data:{plan_tier:tier,is_pro:tier!=='free',ai_trial_used:0,ai_trial_limit:3}};
   if(table!=='user_workouts')return {data:null};
   let old=JSON.parse(localStorage.getItem('fixtureCloud'));if(!this.payload)return {data:old};
   if(this.isNew&&old)return {error:{code:'23505'}};if(!this.isNew&&this.fields.updated_at!==old.updated_at)return {data:null};
   window.__writes=(window.__writes||0)+1;
   if(window.__fault==='deny')return {error:{code:'42501'}};
   localStorage.setItem('fixtureCloud',JSON.stringify(this.payload));
   if(window.__fault==='lost')throw Error('Resposta perdida');
   return {data:{updated_at:this.payload.updated_at}};
  }}},rpc:async(name,args)=>{window.__calls.push(['rpc',name,args?.op]);if(name==='treinelo_admin_access')return {data:admin};if(name==='treinelo_admin_report')return admin?{data:{asof:'2026-12-28',total:0,series:[],ai:[],routing:{},messages:[]}}:{error:{code:'42501'}};if(name==='mt_personal_count')return {data:0};return {data:{ok:true,links:[]}};},functions:{invoke:async(name,{body})=>{
   window.__calls.push(['edge',name]);
   if(name==='generate-workout'){
    window.__request=body;
    return {data:{workouts:Array.from({length:body.workoutCount},()=>({name:'ForcaQA',exercises:base.workouts[0].exercises}))}};
   }
   return {data:{muscles:'Peito',setup:'Posição de teste',steps:['Movimento sintético'],mistakes:[],breathing:''}};
  }}})};
 },{base,tier,logged,admin});
 await page.goto('https://treinelo.test/');
 if(logged)await page.waitForFunction(()=>typeof isCloudLoaded!=='undefined'&&isCloudLoaded&&!document.getElementById('appShell').classList.contains('hidden'),{},{timeout:10000});
 else await page.waitForFunction(()=>!document.getElementById('authScreen').classList.contains('hidden'),{},{timeout:10000});
 return {ctx,page,close:()=>ctx.close(),eval:(code)=>page.evaluate(code)};
}

(async()=>{
 const browser=await chromium.launch({executablePath:process.env.CHROMIUM,headless:true,chromiumSandbox:true,args:['--disable-dev-shm-usage','--disable-background-networking']});
 const use=async(fn)=>{const f=await fixture(browser,'pro');try{return await fn(f)}finally{await f.close()}};
 const fault=async f=>f.eval("window.__write=Storage.prototype.setItem;Storage.prototype.setItem=function(k,v){if(k===sync.key)throw new DOMException('QA quota','QuotaExceededError');return __write.call(this,k,v)}");
 const restore=async f=>f.eval('Storage.prototype.setItem=__write');
 try{
 await test('UI01','Tabela: clique real em concluir falha, alerta, retry e recarga',()=>use(async f=>{
  await f.eval("state.timerEnabled=true;saveState()");
  await fault(f);await f.page.getByRole('button',{name:'Concluir série 1',exact:true}).click();
  assert.equal(await f.page.getByRole('button',{name:'Concluir série 1',exact:true}).getAttribute('aria-pressed'),'false');
  assert.match(await f.page.locator('#syncPill').innerText(),/Não salvo/);assert.equal(await f.eval('timer'),0);
  await restore(f);await f.page.getByRole('button',{name:'Concluir série 1',exact:true}).click();
  assert.equal(await f.page.getByRole('button',{name:'Desmarcar série 1',exact:true}).getAttribute('aria-pressed'),'true');
  assert(await f.eval('timer>0'));await f.page.reload();await f.page.waitForFunction(()=>isCloudLoaded&&!by('appShell').classList.contains('hidden'));
  assert.equal(await f.page.getByRole('button',{name:'Desmarcar série 1',exact:true}).getAttribute('aria-pressed'),'true');
 }));
 await test('UI02','Tabela: edição rejeitada restaura campo e não confirma valor',()=>use(async f=>{
  await fault(f);const input=f.page.getByLabel('Carga em kg da série 1',{exact:true});await input.fill('85');await input.press('Enter');
  assert.equal(await input.inputValue(),'20');assert.equal(await f.eval('getActiveWorkout().exercises[0].sets[0].weight'),20);
  await restore(f);await input.fill('85');await input.press('Enter');assert.equal(await f.eval('getActiveWorkout().exercises[0].sets[0].weight'),85);
 }));
 await test('UI03','Uma por vez: formulário mantém rascunho, concluir falha, retry grava dados',()=>use(async f=>{
  await f.page.getByRole('button',{name:'Uma por vez',exact:true}).click();await fault(f);
  await f.page.locator('#liveReps').fill('11');await f.page.locator('#liveKg').fill('37');
  await f.page.locator('#markOne').click();assert.match(await f.page.locator('#markOne').innerText(),/Concluir série 1/);
  assert.equal(await f.page.locator('#liveReps').inputValue(),'11');assert.equal(await f.eval('getActiveWorkout().exercises[0].sets[0].done'),false);
  await restore(f);await f.page.locator('#markOne').click();
  assert.deepEqual(await f.eval('getActiveWorkout().exercises[0].sets[0]'),{reps:'11',weight:37,done:true});
 }));
 await test('UI04','Perda de conexão e fechamento: histórico local sobrevive e sincroniza uma vez',()=>use(async f=>{
  await f.eval("window.__mockOffline=true;toggleSetDone('sup',0);finishWorkout()");
  assert.equal(await f.eval('state.history.length'),1);
  await f.page.reload();await f.page.waitForFunction(()=>isCloudLoaded&&!by('appShell').classList.contains('hidden'));
  await f.eval('pushCloudStateNow()');
  assert.equal(await f.eval("JSON.parse(localStorage.getItem('fixtureCloud')).data.history.length"),1);
  assert.equal(await f.eval('sync.record.dirty'),false);
 }));
 base.workouts.push({...base.workouts[1],id:crypto.randomUUID(),ptLink:crypto.randomUUID(),name:'RecebidaQA'});
 for(const mode of ['local','deny','lost','ack']){
  await test('AI-'+mode,'Substituição após confirmação da prévia',()=>use(async f=>{
   const p=f.page;
   p.on('dialog',d=>d.accept());
   const snapshot=()=>p.evaluate(()=>({
    ui:JSON.parse(JSON.stringify(state.workouts)),disk:JSON.parse(localStorage.getItem(sync.key)).data.workouts,
    cloud:JSON.parse(localStorage.fixtureCloud).data.workouts
   }));
   const before=await snapshot();
   assert.equal(before.ui.length,3);
   await p.click('[onclick="trainingOptions()"]:visible');
   await p.click('[onclick*="handleOpenAIModal"]:visible');
   await p.check('#aiReplaceWorkouts');
   await p.selectOption('#aiCount','1');
   await p.click('#aiSubmitBtn');
   await p.waitForSelector('#aiPreview:visible');
   assert.deepEqual(await snapshot(),before);
   const req=await p.evaluate(()=>window.__request);
   assert.deepEqual([req.replaceOwn,req.receivedCount,req.retainedCount,req.existingIds],
    [true,1,0,before.ui.map(w=>w.id)]);
   if(mode==='local')await fault(f);
   if(mode==='ack')await p.evaluate(()=>{
    window.__write=Storage.prototype.setItem;
    Storage.prototype.setItem=function(k,v){
     if(k===sync.key&&window.__writes)throw Error('QA confirmação local');
     return __write.call(this,k,v);
    };
   });
   await p.evaluate(m=>window.__fault=m,mode);
   const accept=()=>p.click('[onclick="acceptAITraining()"]');
   await accept();
   if(mode!=='lost'){
    await p.waitForSelector('#aiError:visible');
    const failed=await snapshot();
    assert.deepEqual(failed.ui,before.ui);assert.deepEqual(failed.disk,before.disk);
    if(mode==='ack')assert.equal(failed.cloud.length,2);
    else assert.deepEqual(failed.cloud,before.cloud);
    assert.doesNotMatch(await p.innerText('#toast'),/Treino salvo/);
    assert.match(await p.innerText('#aiError'),/aparelho|mantidas/);
    if(mode!=='deny')await restore(f);
    await p.evaluate(()=>window.__fault=null);
    await accept();
   }
   await p.waitForFunction(()=>!aiPreview&&!sync.record.dirty);
   const after=await snapshot();
   assert.equal(after.ui.length,2);
   assert.deepEqual(after.ui.find(w=>w.ptLink),before.ui[2]);
   assert.deepEqual(after.disk,after.ui);assert.deepEqual(after.cloud,after.ui);
   assert.match(await p.innerText('body'),/ForcaQA/);
   assert.equal(await p.evaluate(()=>window.__writes),mode==='deny'?2:1);
   assert.equal(await p.evaluate(()=>__calls.filter(c=>c[1]==='generate-workout').length),1);
  }));
 }
 }finally{await browser.close()}
 const report={date:'2026-12-29',baseCommit:'6afa797ce7d1a13932a4d6a6c68f9541ee2425c6',method:'Chromium 390x844; DOM e localStorage reais, SDK/servidor simulados; rede interceptada, SW bloqueado.',results};
 if(process.env.TREINELO_REPORT)fs.writeFileSync(process.env.TREINELO_REPORT,JSON.stringify(report,null,2));
 for(const r of results)console.log(r.id,r.status,r.description,r.detail);
 process.exitCode=results.some(r=>r.status!=='PASSOU')?1:0;
})().catch(e=>{console.error(e);process.exitCode=1});
