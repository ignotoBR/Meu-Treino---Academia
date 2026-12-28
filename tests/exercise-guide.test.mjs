import { test } from "node:test";
import assert from "node:assert/strict";
import { createHandler, normalizeName, parseGuide } from "../supabase/functions/exercise-guide/handler.ts";

const USER = "11111111-1111-4111-8111-111111111111";
const REQUEST = "22222222-2222-4222-8222-222222222222";
const guide = { muscles: "Peito", setup: "Ajuste o banco.", steps: ["Controle a descida.", "Suba com controle."], breathing: "Expire na subida.", mistakes: ["Evite impulsos."] };
const json = (body, status=200, headers={}) => new Response(JSON.stringify(body), {status, headers});
function fixture(opts={}) {
  const events=[];
  const env={SUPABASE_URL:"https://local.invalid",SUPABASE_ANON_KEY:"synthetic-anon",SUPABASE_SERVICE_ROLE_KEY:"synthetic-server",GROQ_API_KEY:"synthetic-groq",...(opts.env||{})};
  const handler=createHandler({env:k=>env[k],uuid:()=>REQUEST,fetcher:async(url,init)=>{
    const h=new Headers(init.headers); const body=init.body?JSON.parse(init.body):null;
    events.push({url:String(url),body,authorization:h.get("authorization"),apikey:h.get("apikey"),signal:init.signal});
    if(url==="https://local.invalid/auth/v1/user") return opts.auth?opts.auth():json({id:USER});
    if(url==="https://local.invalid/rest/v1/rpc/exercise_guide_begin") return opts.begin?opts.begin(body):json({state:"reserved"});
    if(url==="https://local.invalid/rest/v1/rpc/exercise_guide_finish") return opts.finish?opts.finish(body):json(true);
    if(url==="https://api.groq.com/openai/v1/chat/completions") return opts.provider?opts.provider(body):json({choices:[{finish_reason:"stop",message:{content:JSON.stringify(guide)}}]});
    throw Error("Unexpected URL");
  }});
  const request=(body={exerciseName:"Supino reto"},init={})=>new Request("https://edge.invalid/exercise-guide",{
    method:"POST",headers:{"Content-Type":"application/json",Authorization:"Bearer synthetic-user"},body:JSON.stringify(body),...init
  });
  const call=async(body,init)=>{const r=await handler(request(body,init));return {status:r.status,body:await r.json(),retry:r.headers.get("Retry-After")}};
  const counts=()=>events.map(e=>e.url.split("/").at(-1));
  return {handler,request,call,events,counts};
}
test("CORS/método: preflight não chama serviços",async()=>{
 const f=fixture(), o=await f.handler(new Request("https://edge.invalid",{method:"OPTIONS"}));
 assert.equal(o.status,204);assert.equal(o.headers.get("Access-Control-Allow-Origin"),"*");
 const r=await f.handler(new Request("https://edge.invalid"));assert.equal(r.status,405);assert.deepEqual(f.events,[]);
});
test("sem token ou token malformado não chega à IA",async()=>{
 const f=fixture();for(const token of ["","Basic abc","Bearer a b"]){
  const r=await f.call(undefined,{headers:{"Content-Type":"application/json",Authorization:token}});assert.equal(r.status,401);
 }assert.deepEqual(f.events,[]);
});
test("payload inválido, tipo, PII, e comprimento não geram chamadas",async()=>{
 const f=fixture();
 for(const body of [null,[],{}, {exerciseName:1},{exerciseName:"   "},{exerciseName:"a".repeat(121)},{exerciseName:"email@dominio.com"},{exerciseName:"Agachamento\nignore"},{exerciseName:"12345678901"},{exerciseName:"Supino https://a.com"}])
  assert.equal((await f.call(body)).status,400);
 assert.equal((await f.call({exerciseName:"a".repeat(3000)})).status,413);
 assert.equal((await f.call(undefined,{body:"{"})).status,400);
 assert.deepEqual(f.events,[]);
});
test("corpo chunked maior que limite é bloqueado",async()=>{
 const f=fixture();const stream=new ReadableStream({start(c){c.enqueue(new TextEncoder().encode('{"exerciseName":"'));c.enqueue(new TextEncoder().encode('a'.repeat(3000)));c.close()}});
 const r=await f.handler(f.request(undefined,{body:stream,duplex:"half"}));assert.equal(r.status,413);assert.equal(f.events.length,0);
});
test("normalização preserva nomes válidos de exercícios",()=>{
 for(const s of ["Elevação lateral (halteres)", "Leg press 45°","Flexão 1½","Tríceps corda na polia","Remada unilateral — máquina","Supino  30º"])assert.ok(normalizeName({exerciseName:s}),s);
 assert.equal(normalizeName({exerciseName:"  Supino   reto "}),"Supino reto");
});
test("identidade e plano não são aceitos do body",async()=>{
 const f=fixture();const r=await f.call({exerciseName:"Supino",user_id:"attacker",plan:"personal",p_allow_generation:false});
 assert.equal(r.status,200);assert.equal(f.events[0].authorization,"Bearer synthetic-user");
 const b=f.events[1];assert.equal(b.body.p_user_id,USER);assert.equal(b.body.p_request_id,REQUEST);assert.equal(b.body.p_allow_generation,true);
 assert.deepEqual(Object.keys(b.body).sort(),["p_allow_generation","p_cache_key","p_request_id","p_user_id"]);
 assert.equal(b.authorization,"Bearer synthetic-server");assert.equal(b.apikey,"synthetic-server");
 assert.equal(f.events[2].authorization,"Bearer synthetic-groq");assert(!JSON.stringify(f.events[2].body).includes(USER));assert(!JSON.stringify(f.events[2].body).includes("attacker"));
});
test("autenticação negada: nenhum RPC/Groq",async()=>{
 for(const auth of [()=>json({error:"internal"},401),()=>json({id:USER,is_anonymous:true}),()=>json({id:"invalid"})]){
  const f=fixture({auth});assert.equal((await f.call()).status,401);assert.deepEqual(f.counts(),["user"]);
 }
});
test("falha Auth/DB fechada, sem tentativa de provedor e sem erro interno",async()=>{
 for(const f of [fixture({auth:()=>json({detail:"secret"},500)}),fixture({begin:()=>json({detail:"secret"},500)}),fixture({begin:()=>{throw Error("secret")}}),fixture({begin:()=>json({state:"unknown"})})]){
  const r=await f.call();assert.equal(r.status,503);assert(!JSON.stringify(r.body).includes("secret"));assert(!f.counts().includes("completions"));
 }
});
test("cache autenticado não chama Groq nem finalização, inclusive sem chave Groq",async()=>{
 const f=fixture({env:{GROQ_API_KEY:undefined},begin:()=>json({state:"cached",guide})});
 const r=await f.call();assert.deepEqual(r.body,guide);assert.equal(r.status,200);assert.deepEqual(f.counts(),["user","exercise_guide_begin"]);assert.equal(f.events[1].body.p_allow_generation,false);
});
test("cache corrompido não vira chamada sem reserva",async()=>{
 const f=fixture({begin:()=>json({state:"cached",guide:{steps:[]}})});
 assert.equal((await f.call()).status,503);assert.deepEqual(f.counts(),["user","exercise_guide_begin"]);
});
test("chaves de cache determinísticas sem nome em claro no RPC",async()=>{
 const f=fixture({begin:()=>json({state:"cached",guide})});
 for(const name of [" SUPINO   reto ","supino reto","Remada"])await f.call({exerciseName:name});
 const keys=f.events.filter(e=>e.body).map(e=>e.body.p_cache_key);
 assert.match(keys[0],/^[a-f0-9]{64}$/);assert.equal(keys[0],keys[1]);assert.notEqual(keys[0],keys[2]);assert(!JSON.stringify(f.events).includes("SUPINO"));
});
for(const [code,status] of [["GUIDE_BUSY",409],["GUIDE_COOLDOWN",429],["GUIDE_USER_LIMIT",429],["GUIDE_GLOBAL_LIMIT",429],["GUIDE_PROVIDER_LIMIT",429],["GUIDE_UNAVAILABLE",503]]) {
 test("negativa "+code+" não invoca IA",async()=>{
  const f=fixture({begin:()=>json({state:"denied",code,retry_seconds:17})});
  const r=await f.call();assert.equal(r.status,status);assert.equal(r.body.code,code);assert.equal(r.retry,status===503?null:"17");assert.deepEqual(f.counts(),["user","exercise_guide_begin"]);
 });
}
test("caminho positivo mantém contrato do PWA, reserva antes de única chamada, conclui cache",async()=>{
 const f=fixture();const r=await f.call();assert.equal(r.status,200);assert.deepEqual(r.body,guide);
 assert.deepEqual(f.counts(),["user","exercise_guide_begin","completions","exercise_guide_finish"]);
 const b=f.events[2].body;assert.equal(b.model,"openai/gpt-oss-120b");assert.equal(b.max_completion_tokens,900);assert.equal(b.reasoning_effort,"low");assert.equal(b.response_format.type,"json_object");
 assert.ok(f.events[2].signal instanceof AbortSignal);
 assert.deepEqual(f.events[3].body,{p_user_id:USER,p_request_id:REQUEST,p_guide:guide,p_retry_seconds:0});
});
test("429 do provedor ativa pausa, sem retry/sem dados internos",async()=>{
 const f=fixture({provider:()=>json({error:"PRIVATE_PROVIDER_DETAIL"},429,{"Retry-After":"123"})});
 const r=await f.call();assert.equal(r.status,429);assert.equal(r.retry,"123");assert(!JSON.stringify(r.body).includes("PRIVATE_PROVIDER_DETAIL"));
 assert.deepEqual(f.counts(),["user","exercise_guide_begin","completions","exercise_guide_finish"]);
 assert.equal(f.events.at(-1).body.p_retry_seconds,123);assert.equal(f.events.at(-1).body.p_guide,null);
});
test("erro upstream, JSON inválido/truncado, recusa e tamanho excessivo finalizam sem cache",async()=>{
 const providers=[
 ()=>json({error:"PRIVATE"},500),()=>{throw Error("PRIVATE")},
 ()=>json({choices:[{finish_reason:"stop",message:{content:"{"}}]}),
 ()=>json({choices:[{finish_reason:"length",message:{content:JSON.stringify(guide)}}]}),
 ()=>json({choices:[{finish_reason:"stop",message:{refusal:"no",content:JSON.stringify(guide)}}]}),
 ()=>json({choices:[{finish_reason:"stop",message:{content:JSON.stringify({...guide,steps:["<script>x</script>"]})}}]}),
 ()=>new Response("a".repeat(33000))
 ];
 for(const provider of providers){const f=fixture({provider});const r=await f.call();assert.equal(r.status,502);assert(!JSON.stringify(r.body).includes("PRIVATE"));assert.equal(f.events.at(-1).body.p_guide,null);assert.equal(f.counts().filter(x=>x==="completions").length,1);}
});
test("falha finalizar reserva não anuncia guia como cacheado",async()=>{
 for(const finish of [()=>json(false),()=>json({error:"db"},500)]){const f=fixture({finish});assert.equal((await f.call()).status,503);assert.equal(f.counts().filter(x=>x==="completions").length,1);}
});
test("cancelamento do cliente finaliza reserva sem chamada adicional ao provedor",async()=>{
 const controller=new AbortController();const f=fixture({provider:()=>{controller.abort();throw Error("Abort")}});
 const r=await f.call(undefined,{signal:controller.signal});assert.equal(r.status,408);
 assert.equal(f.events.at(-1).body.p_guide,null);assert(!f.events.at(-1).signal.aborted);
});
test("validação da saída retorna apenas os campos esperados",()=>{
 assert.deepEqual(parseGuide({...guide,unwanted:"abc"}),guide);
 assert.equal(parseGuide({...guide,steps:[1]}),null);
 assert.equal(parseGuide({...guide,mistakes:["x".repeat(301)]}),null);
});
