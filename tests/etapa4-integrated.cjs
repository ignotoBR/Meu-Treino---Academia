'use strict';
// Exclusively disposable QA. No host ports, remote endpoints or existing volumes.
const {spawnSync}=require('node:child_process'), crypto=require('node:crypto'), fs=require('node:fs'),assert=require('node:assert/strict');
const read=p=>fs.readFileSync(p,'utf8'), random=()=>crypto.randomBytes(32).toString('hex');
const prefix='qa4del-'+random().slice(0,10),db=prefix+'-pg',secret=random(),pass=random(),names=[];
const pause=ms=>new Promise(r=>setTimeout(r,ms));
function docker(args,input='',env={}){
 const p=spawnSync('docker',args,{input,encoding:'utf8',timeout:35000,env:{...process.env,...env}});
 if(p.status!==0)throw Error(args[0]+' '+(p.stderr||'').split('\n').filter(x=>!x.includes('LINE')).slice(0,2).join(' ').slice(0,180));
 return p.stdout.trim()
}
function launch(id,image,env,extra=[],cmd=[]){
 const name=prefix+'-'+id;
 docker(['run','--pull=never','--rm','-d','--name',name,'--network',id==='pg'?'none':'container:'+db,
 '--security-opt=no-new-privileges',...extra,...Object.keys(env).flatMap(k=>['-e',k]),image,...cmd],'',env);
 names.push(name)
}
const sql=input=>docker(['exec','-i',db,'psql','-XqAt','-v','ON_ERROR_STOP=1','-U','postgres','-d','treinelo_qa32'],input);
const authUrl='http://127.0.0.1:9999',restUrl='http://127.0.0.1:3000';
function http(url,method='GET',token,body){
 assert([authUrl,restUrl].includes(new URL(url).origin));
 const result=docker(['exec','-i',prefix+'-node','node','-e',`
 let raw='';process.stdin.on('data',c=>raw+=c).on('end',async()=>{
 const {url,method,token,body}=JSON.parse(raw);
 const res=await fetch(url,{method,headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body),redirect:'error'});
 const text=await res.text();let data;try{data=JSON.parse(text)}catch{}
 console.log(JSON.stringify({status:res.status,data}))})`],JSON.stringify({url,method,token,body}));
 return JSON.parse(result)
}
async function ready(fn){for(let i=0;i<25;i++){try{if(fn())return}catch{}await pause(400)}throw Error('readiness')}
async function boot(){
 const fixture=read(process.env.FIX);
 assert.equal(crypto.createHash('sha256').update(fixture).digest('hex').toUpperCase(),'2BBFE498EFD5DC3754E7DE20CF32AC97645F5BC3ECFA28A2F12696DC46DEA7C5');
 launch('pg','00bac32e99d4',{POSTGRES_PASSWORD:pass,POSTGRES_DB:'treinelo_qa32'},['--tmpfs','/var/lib/postgresql/data:rw','--tmpfs','/var/lib/postgresql/17/docker:rw']);
 await ready(()=>sql('select 1')==='1');await pause(800);
 sql('create schema auth;');
 const uri='postgres://postgres:'+pass+'@127.0.0.1:5432/treinelo_qa32';
 const flags=['--read-only','--cap-drop=ALL'];
 launch('node','9e8b1147e80a',{},flags,['sleep','1800']);
 launch('auth','d802683e5904',{GOTRUE_API_HOST:'127.0.0.1',GOTRUE_API_PORT:'9999',API_EXTERNAL_URL:authUrl,
 GOTRUE_SITE_URL:'http://127.0.0.1',GOTRUE_DB_DRIVER:'postgres',GOTRUE_DB_DATABASE_URL:uri+'?search_path=auth',
 GOTRUE_JWT_SECRET:secret,GOTRUE_JWT_AUD:'authenticated',GOTRUE_JWT_DEFAULT_GROUP_NAME:'authenticated',GOTRUE_JWT_ADMIN_ROLES:'service_role',
 GOTRUE_EXTERNAL_EMAIL_ENABLED:'true',GOTRUE_MAILER_AUTOCONFIRM:'true',GOTRUE_RATE_LIMIT_EMAIL_SENT:'100'},flags);
 await ready(()=>http(authUrl+'/health').status===200);
 console.log('GoTrue ready');
 sql("SET treinelo.qa.stage32='isolated-fictitious';\n"+fixture.replace(/^CREATE (SCHEMA auth;|FUNCTION auth\.(jwt|uid).*|TABLE auth\.(users|sessions) .*)/gm,'')+'\nCREATE TABLE qa32.source_snapshot AS SELECT oid,prosrc FROM pg_proc;\n'+
 ['etapa32_permissions','etapa33','etapa34','etapa4_account_review'].map(x=>read('supabase/proposals/'+x+'.sql')).join('\n')+'\n'+read('tests/etapa4-deletion.sql'));
 console.log('cumulative SQL ready');
}
const auth=(p,...args)=>http(authUrl+p,...args),rest=(p,...args)=>http(restUrl+p,...args);
function jwt(){
 const enc=x=>Buffer.from(JSON.stringify(x)).toString('base64url');
 const base=enc({alg:'HS256',typ:'JWT'})+'.'+enc({role:'service_role',exp:Math.floor(Date.now()/1000)+1800});
 return base+'.'+crypto.createHmac('sha256',secret).update(base).digest('base64url');
}
const password=random(),email=n=>'qa'+n+'@example.invalid';
function login(n,path='/token?grant_type=password'){
 const r=auth(path,'POST',null,{email:email(n),password});
 if(!r.data?.access_token)throw Error('login '+r.status+' '+r.data?.error_code);
 return r.data;
}
function parallelSQL(input){
 return new Promise((resolve,reject)=>{
  const c=require('node:child_process').spawn('docker',['exec','-i',db,'psql','-XqAt','-v','ON_ERROR_STOP=1','-U','postgres','-d','treinelo_qa32'],{windowsHide:true});
  let out='';
  c.stdout.on('data',x=>out+=x);
  c.on('exit',code=>code?reject(Error('parallel SQL')):resolve(out.trim()));
  c.stdin.end(input);
 });
}
async function main(){
 await boot();
 launch('rest','ffef8afee67c',{PGRST_DB_URI:'postgres://postgres:'+pass+'@127.0.0.1:5432/treinelo_qa32',
 PGRST_DB_ANON_ROLE:'anon',PGRST_DB_PRE_REQUEST:'public.qa_access',PGRST_JWT_SECRET:secret,PGRST_SERVER_HOST:'127.0.0.1'},['--read-only','--cap-drop=ALL']);
 await ready(()=>rest('/').status===200);
 const service=()=>require('./etapa4-service.cjs')({sql,auth,rest,admin:jwt(),secret});
 const {handle,resume}=service();
 const a=login(1,'/signup'),b=login(2,'/signup'),other=login(1);
 const u=a.user.id,v=b.user.id,t=a.access_token;
 const seed=read('tests/etapa33.sql').split(/\r?\n/).slice(24,32).join('\n').replaceAll('qa33.uid(2)',"'"+u+"'::uuid").replaceAll('qa33.uid(1)',"'"+v+"'::uuid");
 sql('create table delqa.snapshot as select user_id,data from public.user_workouts with no data;'+seed+"insert into delqa.snapshot select user_id,data from public.user_workouts; insert into mt_coach.plans(id,link) select plan_id,link_id from mt_coach.receipts;"+"\ninsert into mt_coach.links(trainer,label,coach,goal,freq) values('"+u+"','QA','QA','QA',3);"+
 "insert into mt_coach.feedback(link,plan_id,session_id,session_date,rating,message) select link_id,plan_id,'synthetic-session','2026-01-01','Na medida','discard-qa' from mt_coach.receipts;");
 console.log('seed ready');
 assert.equal(handle('impact',t).subject,u);
 assert.throws(()=>handle('impact',null));
 const prove=()=>handle('proof',t,{password}),confirm=(token,p,extra={})=>handle('confirm',token,{requestId:p.requestId,confirmation:'EXCLUIR',...extra});
 const old=prove();
 sql("update delqa.proof set expires=now()-interval '1 minute'");
 assert.throws(()=>confirm(t,old));
 const p=prove(),q=prove();
 assert.throws(()=>confirm(t,p,{user_id:v}));
 assert.throws(()=>confirm(b.access_token,p));
 assert.throws(()=>confirm(other.access_token,p));
 assert.throws(()=>confirm(t,{requestId:crypto.randomUUID()}));
 assert.throws(()=>handle('confirm',t,{requestId:p.requestId}));
 console.log('identity and proof OK');
 const sid=JSON.parse(Buffer.from(t.split('.')[1],'base64url')).session_id;
 const enqueue=proof=>"select delqa.enqueue('"+u+"','"+sid+"','"+proof.requestId+"');";
 const ids=await Promise.all([parallelSQL("begin;"+enqueue(p)+"select pg_sleep(1);commit;"),parallelSQL(enqueue(q))]);
 assert.equal(ids[0],ids[1]);
 const job=ids[0]===p.requestId?p:q;
 assert.equal(sql('select count(*) from delqa.jobs'),'1');
 console.log('PASS concurrent PostgreSQL sessions');
 assert.throws(()=>confirm(t,p));
 assert.throws(()=>confirm(t,q));
 sql("update delqa.control set enabled=false");
 assert.throws(()=>handle('proof',b.access_token,{password}),/paused/);
 assert.equal(service().handle('status',null,job).status,'queued');
 sql("update delqa.control set enabled=true");
 console.log('PASS pause and restart with queued request');
 assert.equal(handle('status',null,job).status,'queued');
 assert.throws(()=>handle('status',null,{...job,cap:random()}));
 assert.equal(rest('/user_workouts','GET',t).status,403);
 resume(job.requestId,'ban',t);
 console.log('sessions after ban',sql("select count(*) from auth.sessions where user_id='"+u+"'"));
 sql("update mt_coach.feedback set message='review-qa'");
 assert.throws(()=>service().resume(job.requestId,'lost'),/retention review/);
 assert.equal(sql('select count(*) from mt_coach.links'),'2');
 sql("update mt_coach.feedback set message='discard-qa'");
 service().resume(job.requestId,'lost');
 assert.equal(handle('status',null,job).status,'prepared');
 service().resume(job.requestId);
 resume(job.requestId);
 assert.equal(handle('status',null,job).status,'completed');
 assert.equal(sql('select closed,cancelled from delqa.jobs'),'1|1');
 assert.equal(sql('select count(*) from delqa.history'),'1');
 assert.equal(sql('select count(*) from mt_coach.links'),'0');
 assert.equal(sql('select count(*) from public.user_workouts w join mt_coach.receipts r on r.member=w.user_id where w.data= (select data from delqa.snapshot) and r.plan_id::text=w.data#>>\'{workouts,3,id}\' and r.link_id::text=w.data#>>\'{workouts,3,ptLink}\''),'1');
 assert.equal(handle('impact',b.access_token).workouts,4);
 assert.equal(sql("begin; select public.workout_ai_checked(member,'reserve',gen_random_uuid(),1,false,3,1,jsonb_build_array('a','b','c',plan_id))->>'code' from mt_coach.receipts;rollback;"),'PLAN_LIMIT');
 console.log('PASS third-party FREE limits and unknown text blocked');
 assert.equal(rest('/user_workouts','GET',t).status,403);
 assert.throws(()=>login(1));
 for(const sess of [a,other])assert(auth('/token?grant_type=refresh_token','POST',null,{refresh_token:sess.refresh_token}).status>=400);
 console.log('PASS integrated deletion');
 login(3,'/signup');
 await require('./etapa4-web.cjs')({auth,service:service(),password,email:email(3)});
}
main().catch(e=>{console.error(e.message.slice(0,200),e.stack.split('\n').filter(x=>x.includes('at ')).slice(0,3));process.exitCode=1}).finally(()=>{for(const n of names.reverse())try{docker(['stop','-t','1',n])}catch{console.log('check',n)}})
