import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
const cors={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Content-Type':'application/json','Cache-Control':'no-store'};
const reply=(x:unknown,status=200)=>new Response(JSON.stringify(x),{status,headers:cors});
const norm=(s:string)=>s.trim().toLocaleLowerCase('tr-TR');
const valid=(s:string)=>/^[\p{L}\p{M}\p{N}_. -]{3,30}$/u.test(s);
async function hash(s:string){return Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(s))),b=>b.toString(16).padStart(2,'0')).join('')}
async function emailFor(s:string){return (/^[a-z0-9_.-]{3,30}$/.test(s)?s:await hash(s))+'@quiz.invalid'}
Deno.serve(async(req:Request)=>{
 if(req.method==='OPTIONS')return new Response(null,{headers:cors});if(req.method!=='POST')return reply({error:'Geçersiz istek.'},405);
 let db:any=null,ownerId:string|null=null,lease:string|null=null;
 try{
  const data=await req.json(),token=String(data.token||''),username=norm(String(data.username||'')),password=String(data.password||'');
  if(!/^[a-f0-9]{64}$/.test(token)||(!username&&!password)||(username&&!valid(username))||(password&&password.length<10))return reply({error:'Bağlantıyı ve yeni bilgileri kontrol et. Şifre en az 10 karakter olmalı.'},400);
  db=createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false}});lease=crypto.randomUUID();
  const claimed=await db.rpc('claim_owner_recovery',{h:await hash(token),lease});ownerId=claimed.data;if(claimed.error||!ownerId)return reply({error:'Kurtarma bağlantısı geçersiz, kullanılmış veya şu anda kullanımda.'},403);
  const {data:owner}=await db.from('profiles').select('username,is_owner').eq('id',ownerId).maybeSingle();if(!owner?.is_owner)throw Error('owner');
  if(username&&username!==owner.username){const {data:used}=await db.from('profiles').select('id').eq('username',username).maybeSingle();if(used)return reply({error:'Bu kullanıcı adı kullanılıyor.'},400);
   const {error:a}=await db.auth.admin.updateUserById(ownerId,{email:await emailFor(username),email_confirm:true});if(a)throw Error('update auth');
   const {error:b}=await db.from('profiles').update({username}).eq('id',ownerId);if(b){await db.auth.admin.updateUserById(ownerId,{email:await emailFor(owner.username),email_confirm:true});throw Error('profile')}
  }
  if(password){const {error}=await db.auth.admin.updateUserById(ownerId,{password});if(error)throw Error('password')}
  const {error:del}=await db.from('owner_recovery').delete().eq('owner_id',ownerId).eq('lease_id',lease);if(del)throw Error('consume');
  ownerId=null;return reply({success:true});
 }catch(_){return reply({error:'İşlem tamamlanamadı. Bilgilerini kontrol edip tekrar dene.'},500)}
 finally{if(db&&ownerId&&lease)await db.from('owner_recovery').update({lease_id:null,lease_until:null}).eq('owner_id',ownerId).eq('lease_id',lease)}
});
