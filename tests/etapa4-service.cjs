'use strict';
// Private test worker. Only receives the disposable runner's fixed adapters.
const {createHmac,timingSafeEqual}=require('node:crypto');
const uuid=x=>{if(!/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(x))throw Error('id');return "'"+x+"'"};
const requireOK=res=>{if(res.status<200||res.status>=300)throw Error('rejected '+res.status);return res.data};
module.exports=function({sql,auth,rest,secret,admin}){
 const track=(owner,id)=>createHmac('sha256',secret).update('track/'+owner+'/'+id).digest('hex');
 function status({subject,requestId,cap}){
  const expected=track(subject,requestId);
  if(!cap||!timingSafeEqual(Buffer.from(expected),Buffer.from(cap)))throw Error('tracking');
  const phase=sql('select phase from delqa.jobs where who='+uuid(subject)+' and id='+uuid(requestId));
  return {subject,requestId,status:phase||'unconfirmed'};
 }
 function identity(token){
  const user=requireOK(auth('/user','GET',token));
  const sid=JSON.parse(Buffer.from(token.split('.')[1],'base64url')).session_id;
  if(sql('select count(*) from auth.sessions where user_id='+uuid(user.id)+' and id='+uuid(sid))!=='1')throw Error('session');
  return {user,sid};
 }
 function handle(action,token,input={}){
  if(action==='status')return status(input);
  const {user,sid}=identity(token),subject=user.id;
  if(action==='impact')return requireOK(rest('/rpc/treinelo_account_review','POST',token,{}));
  if(action==='proof'){
   if(sql('select enabled from delqa.control')!=='t')throw Error('paused');
   const fresh=requireOK(auth('/token?grant_type=password','POST',null,{email:user.email,password:input.password}));
   requireOK(auth('/logout?scope=local','POST',fresh.access_token));
   if(fresh.user.id!==subject)throw Error('reauth');
   const requestId=sql('insert into delqa.proof(who,sid) values('+uuid(subject)+','+uuid(sid)+') returning id');
   return {subject,requestId,cap:track(subject,requestId)};
  }
  if(action!=='confirm'||input.confirmation!=='EXCLUIR'||Object.keys(input).some(k=>!['requestId','confirmation'].includes(k)))throw Error('confirmation');
  const requestId=sql('select delqa.enqueue('+[subject,sid,input.requestId].map(uuid).join(',')+')');
  return {subject,requestId,cap:track(subject,requestId)};
 }
 function resume(id,stop='',token){
  const p=uuid(id), [owner,phase]=sql("select who,phase from delqa.jobs where id="+p).split('|');
  uuid(owner);
  if(phase==='completed')return;
  const path='/admin/users/'+owner;
  if(phase==='queued'){
   if(sql('select count(*) from auth.sessions where user_id='+uuid(owner))!=='0'){
    if(identity(token).user.id!==owner)throw Error('owner');
    requireOK(auth('/logout?scope=global','POST',token));
   }
   requireOK(auth(path,'PUT',admin,{ban_duration:'87600h'}));
   if(stop==='ban')return;
   sql('select delqa.prepare('+p+')');
  }
  const exists=auth(path,'GET',admin);
  if(exists.status===200)requireOK(auth(path,'DELETE',admin));
  else if(exists.status!==404)throw Error('unknown');
  if(stop==='lost')return;
  if(auth(path,'GET',admin).status!==404)throw Error('inconclusive');
  if(sql("update delqa.jobs set phase='completed' where phase='prepared' and id="+p+
   ' and not exists(select from auth.users where id=who) and not exists(select from auth.sessions where user_id=who) returning id')!==id)throw Error('pending');
 }
 return {handle,resume};
};
