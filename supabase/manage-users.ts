import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
const cors={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Content-Type':'application/json'};
const reply=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:cors});
const norm=(s:string)=>s.trim().toLocaleLowerCase('tr-TR');
const valid=(s:string)=>/^[\p{L}\p{M}\p{N}_. -]{3,30}$/u.test(s);
async function emailFor(username:string){if(/^[a-z0-9_.-]{3,30}$/.test(username))return `${username}@quiz.invalid`;const hash=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(username));return Array.from(new Uint8Array(hash),b=>b.toString(16).padStart(2,'0')).join('')+'@quiz.invalid'}
Deno.serve(async(req:Request)=>{
 if(req.method==='OPTIONS')return new Response(null,{headers:cors});
 if(req.method!=='POST')return reply({error:'Yöntem desteklenmiyor'},405);
 try{
  const url=Deno.env.get('SUPABASE_URL')!,service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,anon=Deno.env.get('SUPABASE_ANON_KEY')!;
  const db=createClient(url,service,{auth:{persistSession:false}}), data=await req.json(),action=String(data.action||'');
  const jwt=(req.headers.get('Authorization')||'').replace(/^Bearer\s+/i,'');if(!jwt)return reply({error:'Giriş gerekli.'},401);
  const {data:auth,error:authError}=await db.auth.getUser(jwt);if(authError||!auth.user)return reply({error:'Oturum geçersiz.'},401);
  const actorId=auth.user.id;const {data:actor}=await db.from('profiles').select('id,username,role,is_owner').eq('id',actorId).maybeSingle();if(!actor)return reply({error:'Hesap bulunamadı.'},403);
  async function rename(id:string,username:string){
   if(!valid(username))return 'Kullanıcı adı 3–30 karakter olmalı.';
   const {data:p}=await db.from('profiles').select('username').eq('id',id).maybeSingle();if(!p)return 'Hesap bulunamadı.';
   if(username===p.username)return null;
   const {data:existing}=await db.from('profiles').select('id').eq('username',username).maybeSingle();if(existing)return 'Bu kullanıcı adı zaten kullanılıyor.';
   const oldEmail=await emailFor(p.username),newEmail=await emailFor(username);
   const {error:a}=await db.auth.admin.updateUserById(id,{email:newEmail,email_confirm:true});if(a)return 'Kullanıcı adı değiştirilemedi veya kullanılıyor.';
   const {error:b}=await db.from('profiles').update({username}).eq('id',id);
   if(b){const {error:restore}=await db.auth.admin.updateUserById(id,{email:oldEmail,email_confirm:true});return restore?'İşlem tamamlanamadı. Supabase yönetiminden destek alın.':'Kullanıcı adı değiştirilemedi.'}
   return null;
  }
  if(action==='self-password'||action==='self-rename'){
   if(action==='self-rename'&&actor.role==='student')return reply({error:'Öğrenciler kullanıcı adlarını değiştiremez.'},403);
   const current=String(data.current_password||'');if(!current)return reply({error:'Mevcut şifreni gir.'},400);
   const verifier=createClient(url,anon,{auth:{persistSession:false,autoRefreshToken:false}});const {error:verifyError}=await verifier.auth.signInWithPassword({email:await emailFor(actor.username),password:current});
   if(verifyError)return reply({error:'Mevcut şifre yanlış.'},403);
   if(action==='self-rename'){const problem=await rename(actorId,norm(String(data.username||'')));return problem?reply({error:problem},400):reply({success:true})}
   const password=String(data.password||'');if(password.length<(actor.role==='admin'?10:6))return reply({error:actor.role==='admin'?'Yönetici şifresi en az 10 karakter olmalı.':'Öğrenci şifresi en az 6 karakter olmalı.'},400);
   const {error}=await db.auth.admin.updateUserById(actorId,{password});if(error)return reply({error:'Şifre güncellenemedi.'},400);if(actor.role==='student'||(actor.role==='admin'&&!actor.is_owner)){const {error:saveError}=await db.rpc(actor.role==='student'?'store_student_password':'store_admin_password',{target:actorId,secret_value:password});if(saveError)return reply({error:'Şifre değiştirildi ama yönetici görünümüne kaydedilemedi; yöneticiden tekrar sıfırlamasını iste.'},500)}return reply({success:true});
  }
  if(!actor.is_owner||actor.role!=='admin'){
   if(actor.role!=='admin')return reply({error:'Bu işlem için yetkiniz yok.'},403);
   const {data:permissions,error:permError}=await db.from('admin_permissions').select('can_create_students,can_edit_students,can_delete_students,can_view_student_passwords').eq('admin_id',actorId).maybeSingle();
   if(permError||!permissions)return reply({error:'Bu işlem için yetkiniz yok.'},403);
   if(action==='create'){
    if(!permissions.can_create_students||data.role!=='student')return reply({error:'Yalnızca yetkili yöneticiler öğrenci ekleyebilir.'},403);
   }else if(['rename','reset','class','delete','view-password'].includes(action)){
    const allowed=action==='delete'?permissions.can_delete_students:action==='view-password'?permissions.can_view_student_passwords:permissions.can_edit_students;
    const {data:target,error:targetError}=await db.from('profiles').select('role,is_owner').eq('id',String(data.id||'')).maybeSingle();
    if(!allowed||targetError||target?.role!=='student'||target?.is_owner)return reply({error:'Bu öğrenci işlemi için yetkiniz yok.'},403);
   }else return reply({error:'Bu işlem yalnızca ana yöneticiye açıktır.'},403);
  }
  if(action==='view-password'){const id=String(data.id||'');const {data:target}=await db.from('profiles').select('role,is_owner').eq('id',id).maybeSingle();const adminTarget=target?.role==='admin'&&!target.is_owner;if(target?.is_owner||(!adminTarget&&target?.role!=='student')||(adminTarget&&(!actor.is_owner||actor.role!=='admin')))return reply({error:'Bu hesap görüntülenemez.'},403);const {data:password,error}=await db.rpc(adminTarget?'read_admin_password':'read_student_password',{target:id});if(error)return reply({error:'Şifre görüntülenemedi.'},500);if(password===null)return reply({error:'Şifre kayıtlı değil veya dışarıdan değiştirilmiş; tekrar belirleyin.'},404);return reply({password});}
  if(action==='recovery-setup'){
   const current=String(data.current_password||''),hash=String(data.token_hash||'');
   if(!/^[a-f0-9]{64}$/.test(hash))return reply({error:'Geçersiz kurtarma isteği.'},400);
   const verifier=createClient(url,anon,{auth:{persistSession:false,autoRefreshToken:false}});const {error:verifyError}=await verifier.auth.signInWithPassword({email:await emailFor(actor.username),password:current});
   if(verifyError)return reply({error:'Mevcut şifre yanlış.'},403);
   const {error}=await db.from('owner_recovery').upsert({owner_id:actorId,token_hash:hash,lease_id:null,lease_until:null,created_at:new Date().toISOString()},{onConflict:'owner_id'});
   return error?reply({error:'Kurtarma bağlantısı oluşturulamadı.'},500):reply({success:true});
  }
  if(action==='class'){
   const id=String(data.id||''),class_name=String(data.class_name||'').trim();
   const {data:student}=await db.from('profiles').select('role').eq('id',id).maybeSingle();
   const {data:category}=await db.from('class_categories').select('name').eq('name',class_name).maybeSingle();
   if(student?.role!=='student'||!category)return reply({error:'Öğrenci ve sınıf seç.'},400);
   const {error}=await db.from('profiles').update({class_name}).eq('id',id);return error?reply({error:'Sınıf değiştirilemedi.'},400):reply({success:true});
  }
  if(action==='create'){
   const username=norm(String(data.username||'')),password=String(data.password||''),class_name=String(data.class_name||'').trim().slice(0,40),role=data.role==='admin'?'admin':'student';
   if(role==='student'){const {data:category}=await db.from('class_categories').select('name').eq('name',class_name).maybeSingle();if(!category)return reply({error:'Öğrenci için bir sınıf seç.'},400)}
   if(!valid(username))return reply({error:'Kullanıcı adı 3–30 harf veya rakam içermeli.'},400);
   if(password.length<(role==='admin'?10:6))return reply({error:role==='admin'?'Yönetici şifresi en az 10 karakter olmalı.':'Öğrenci şifresi en az 6 karakter olmalı.'},400);
   const {data:existing}=await db.from('profiles').select('id').eq('username',username).maybeSingle();if(existing)return reply({error:'Bu kullanıcı adı zaten kullanılıyor.'},400);
   const {data:u,error}=await db.auth.admin.createUser({email:await emailFor(username),password,email_confirm:true});if(error||!u.user)return reply({error:'Hesap oluşturulamadı. Kullanıcı adı kullanımda olabilir.'},400);
   const {error:pe}=await db.from('profiles').insert({id:u.user.id,username,class_name,role});if(pe){await db.auth.admin.deleteUser(u.user.id);return reply({error:'Profil oluşturulamadı.'},400)}{const {error:saveError}=await db.rpc(role==='student'?'store_student_password':'store_admin_password',{target:u.user.id,secret_value:password});if(saveError){const {error:cleanup}=await db.auth.admin.deleteUser(u.user.id);return reply({error:cleanup?'Hesap oluşturuldu ancak şifre kaydedilemedi; hesabı silip yeniden oluşturun.':'Şifre kaydedilemedi, hesap oluşturulmadı.'},500)}}return reply({success:true});
  }
  if(action==='delete'){
   const id=String(data.id||'');const {data:p}=await db.from('profiles').select('role,is_owner').eq('id',id).maybeSingle();if(!p||p.is_owner||(p.role!=='student'&&!actor.is_owner))return reply({error:'Bu hesap silinemez.'},403);
   const {error}=await db.auth.admin.deleteUser(id);return error?reply({error:'Hesap silinemedi.'},400):reply({success:true});
  }
  if(action==='reset'){
   const id=String(data.id||''),password=String(data.password||'');const {data:p}=await db.from('profiles').select('role,is_owner').eq('id',id).maybeSingle();if(!p)return reply({error:'Hesap bulunamadı.'},404);
   if(password.length<(p.role==='admin'?10:6))return reply({error:p.role==='admin'?'Yönetici şifresi en az 10 karakter olmalı.':'Öğrenci şifresi en az 6 karakter olmalı.'},400);
   const {error}=await db.auth.admin.updateUserById(id,{password});if(error)return reply({error:'Şifre güncellenemedi.'},400);if(p.role==='student'||(p.role==='admin'&&!p.is_owner)){const {error:saveError}=await db.rpc(p.role==='student'?'store_student_password':'store_admin_password',{target:id,secret_value:password});if(saveError)return reply({error:'Şifre değiştirildi ama yönetici görünümüne kaydedilemedi; tekrar sıfırla.'},500)}return reply({success:true});
  }
  if(action==='rename'){const problem=await rename(String(data.id||''),norm(String(data.username||'')));return problem?reply({error:problem},400):reply({success:true})}
  return reply({error:'Geçersiz işlem'},400);
 }catch(_){return reply({error:'İşlem başarısız.'},500)}
});
