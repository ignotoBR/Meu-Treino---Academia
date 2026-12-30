// node --test tests/etapa33-edge.test.mjs (Node 22.13+). No network.
import {test} from 'node:test';
import {strict as assert} from 'node:assert';
import {readFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {runInNewContext} from 'node:vm';

const source=readFileSync(new URL('../supabase/functions/generate-workout/index.ts',import.meta.url),'utf8')
  .replace(/^import .*$/gm,'');
const handler=stripTypeScriptTypes(source);
async function invoke(mode,patch={}) {
  let serve, calls=[], fetches=0;
  const client={
    auth:{getUser:async()=>({data:{user:mode==='bad'?null:{id:'verified'}}})},
    rpc(name,args){
      calls.push([name,args]);
      if(name==='record_workout_ai_usage')return {abortSignal:async()=>({})};
      if(mode==='limit')return {data:{allowed:false,code:'PLAN_LIMIT'}};
      return {data:{allowed:true,is_pro:false,kept:0,received:0}};
    },
    from(){
      const q={select:()=>q,eq:()=>q,abortSignal:()=>q,
        single:async()=>({data:{primary_provider:'groq',primary_model:'mock'}})};
      return q;
    }
  };
  runInNewContext(handler,{
    Deno:{serve:f=>serve=f,env:{get:()=> 'synthetic'}},
    createClient:()=>client,Response,crypto,performance,AbortSignal,AbortController,
    TextEncoder,setTimeout,clearTimeout,console,
    fetch:async()=>{
      fetches++;
      if(mode==='fail')return new Response('',{status:503});
      const workouts=[{name:'QA',exercises:[{name:'QA',setsCount:2,targetReps:'8',rest:30}]}];
      return Response.json({choices:[{message:{content:JSON.stringify({workouts})}}]});
    }
  });
  const res=await serve(new Request('http://localhost/',{
    method:'POST',headers:mode==='missing'?{}:{Authorization:'Bearer simulated'},
    body:JSON.stringify({user_id:'forged',is_pro:true,trainingDays:2,workoutCount:1,
      retainedCount:0,receivedCount:0,goal:'qa',level:'qa',equipment:'qa',duration:30,...patch})
  }));
  return {status:res.status,calls,fetches};
}
test('missing or invalid identity',async()=>{
  for(const mode of ['missing','bad']){
    const r=await invoke(mode);assert.equal(r.status,401);assert.equal(r.calls.length,0);
  }
});
test('malformed replacement and counts',async()=>{
  for(const patch of [{replaceOwn:true},{workoutCount:'2'},{receivedCount:-1},{existingIds:[null]}]){
    const r=await invoke('ok',patch);assert.equal(r.status,400);assert.equal(r.calls.length,0);
  }
});
test('server denies before provider',async()=>{
  const r=await invoke('limit');assert.equal(r.status,403);assert.equal(r.fetches,0);
  assert.equal(r.calls[0][1].p_user_id,'verified');
});
test('one verified reservation, settlement or cancellation',async()=>{
  for(const mode of ['ok','fail']){
    const r=await invoke(mode,{replaceOwn:true,existingIds:['a']});
    assert.equal(r.fetches,1);assert.equal(r.status,mode==='ok'?200:502);
    const pairs=r.calls.filter(([,a])=>a.p_action);
    assert.equal(pairs.length,2);assert.equal(pairs[0][0],'workout_ai_checked');
    assert.equal(pairs[0][1].p_replace,true);assert.equal(pairs[0][1].p_ids[0],'a');
    assert.equal(pairs[0][1].p_request_id,pairs[1][1].p_request_id);
    assert.equal(pairs[1][1].p_action,mode==='ok'?'complete':'cancel');
  }
});
