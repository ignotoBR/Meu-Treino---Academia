'use strict';
// Modelo contratual em memória. Sem rota, credenciais ou API administrativa.
// A prova representa a saída de um verificador de reautenticação no servidor.
const assert=require('node:assert/strict');
const requests=new Map();
function request(session, proof, confirmation) {
 if (!session?.id || !session.subject || proof?.sid!==session.id ||
     proof.subject!==session.subject || proof.action!=='delete-account' ||
     !proof.recent || confirmation!=='EXCLUIR') throw Error('denied');
 const key=session.subject;
 if(!requests.has(key))requests.set(key,{id:requests.size+1,subject:key,status:'blocked'});
 return requests.get(key);
}
function preview(job,original,fail=false){
 if(requests.get(job.subject)!==job)throw Error('denied');
 const copy=structuredClone(original);
 const me=job.subject;
 for(const link of copy.links){
  if(link.trainer!==me && link.member!==me)continue;
  if(link.status==='active')link.status='ended';
  if(link.status==='pending')link.status='cancelled';
 }
 if(fail)throw Error('interrupted');
 for(const account of copy.accounts){
  if(account.id===me)continue;
  for(const workout of account.workouts){
   if(workout.sender!==me)continue;
   if(!copy.receipts.some(r=>r.member===account.id&&r.workout===workout.id&&r.accepted))
    throw Error('unresolved');
   delete workout.sender;
   delete workout.senderName;
  }
 }
 copy.accounts=copy.accounts.filter(a=>a.id!==me);
 // Recibos, mensagens e outros registros não são liberados para eliminação.
 return copy;
}
const session={id:'session-A',subject:'A'};
const proof={sid:session.id,subject:'A',action:'delete-account',recent:true};
const start=()=>request(session,proof,'EXCLUIR');
assert.throws(()=>request(null,proof,'EXCLUIR'),/denied/);
for(const change of [{subject:'B'},{recent:false},{sid:'old'},{action:'login'}])
 assert.throws(()=>request(session,{...proof,...change},'EXCLUIR'),/denied/);
assert.throws(()=>request(session,proof,''),/denied/);
const job=start();
assert.equal(start(),job);
assert.equal(requests.size,1);
const original={accounts:[{id:'A'},{id:'B',history:[1,2],workouts:[
 {id:1,sender:'A',senderName:'QA',classification:'received'},{id:2,classification:'own'}]}],
 links:[{trainer:'A',status:'active'},{trainer:'A',status:'pending'},{trainer:'C',status:'active'}],
 receipts:[{member:'B',workout:1,accepted:true}]};
const before=structuredClone(original);
assert.throws(()=>preview(job,original,true),/interrupted/);
assert.throws(()=>preview(job,{...original,receipts:[]}),/unresolved/);
const result=preview(start(),original);
assert.deepEqual(result,preview(job,original));
assert.deepEqual(result.links.map(x=>x.status),['ended','cancelled','active']);
assert.deepEqual(result.accounts,[{id:'B',history:[1,2],workouts:[
 {id:1,classification:'received'},{id:2,classification:'own'}]}]);
assert.deepEqual(original,before);
assert.equal(job.status,'blocked');
console.log('PASS deletion contract simulation only, no destructive operation');
