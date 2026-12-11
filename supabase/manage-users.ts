import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
const cors={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Content-Type':'application/json'};
const reply=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:cors});
const norm=(s:string)=>s.trim().toLocaleLowerCase('tr-TR');
async function emailFor(username:string){if(/^[a-z0-9_.-]{3,30}$/.test(username))return `${username}@quiz.invalid`;const data=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(username));const hex=Array.from(new Uint8Array(data),b=>b.toString(16).padStart(2,'0')).join('');return `${hex}@quiz.invalid`;}
Deno.serve(async(req:Request)=>{
 if(req.method==='OPTIONS') return new Response(null,{headers:cors});
 if(req.method!=='POST') return reply({error:'Yöntem desteklenmiyor'},405);
 try{
  const url=Deno.env.get('SUPABASE_URL')!, service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
  const db=createClient(url,service,{auth:{persistSession:false}});
  const data=await req.json(); const action=String(data.action||'');
  const bearer=req.headers.get('Authorization')||''; const jwt=bearer.replace(/^Bearer\s+/i,'');
  if(!jwt) return reply({error:'Giriş gerekli.'},401);
  const {data:auth,error:authError}=await db.auth.getUser(jwt);
  if(authError||!auth.user) return reply({error:'Oturum geçersiz.'},401);
  const {data:profile}=await db.from('profiles').select('role').eq('id',auth.user.id).maybeSingle();
  if(profile?.role!=='admin') return reply({error:'Yönetici yetkisi gerekli.'},403);
  if(action==='create'){
    const username=norm(String(data.username||'')),password=String(data.password||''),class_name=String(data.class_name||'').trim().slice(0,40);
    if(!/^[\p{L}\p{M}\p{N}_. -]{3,30}$/u.test(username)) return reply({error:'Kullanıcı adı 3–30 harf veya rakam içermeli.'},400); if(password.length<8) return reply({error:'Şifre en az 8 karakter olmalı.'},400);
    const {data:existing}=await db.from('profiles').select('id').eq('username',username).maybeSingle();if(existing)return reply({error:'Bu kullanıcı adı zaten kullanılıyor.'},400);
    const {data:u,error}=await db.auth.admin.createUser({email:await emailFor(username),password,email_confirm:true});
    if(error||!u.user) return reply({error:'Hesap oluşturulamadı. Kullanıcı adı kullanımda olabilir.'},400);
    const {error:pe}=await db.from('profiles').insert({id:u.user.id,username,class_name,role:'student'});
    if(pe){await db.auth.admin.deleteUser(u.user.id);return reply({error:'Profil oluşturulamadı.'},400)}
    return reply({success:true});
  }
  if(action==='delete'){
    const id=String(data.id||''); const {data:p}=await db.from('profiles').select('role').eq('id',id).maybeSingle();
    if(p?.role!=='student') return reply({error:'Öğrenci bulunamadı.'},404);
    const {error}=await db.auth.admin.deleteUser(id); if(error) return reply({error:'Hesap silinemedi.'},400);
    return reply({success:true});
  }
  if(action==='reset'){
    const password=String(data.password||''),id=String(data.id||''); if(password.length<8) return reply({error:'Şifre en az 8 karakter olmalı.'},400);
    const {data:p}=await db.from('profiles').select('role').eq('id',id).maybeSingle();
    if(p?.role!=='student') return reply({error:'Öğrenci bulunamadı.'},404);
    const {error}=await db.auth.admin.updateUserById(id,{password});if(error) return reply({error:'Şifre güncellenemedi.'},400);return reply({success:true});
  }
  return reply({error:'Geçersiz işlem'},400);
 }catch(_){return reply({error:'İşlem başarısız.'},500)}
});
