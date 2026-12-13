alter table public.admin_permissions add column if not exists can_view_student_passwords boolean not null default false;
create policy profiles_password_viewer on public.profiles for select to authenticated using (role='student' and exists(select 1 from public.admin_permissions a where a.admin_id=auth.uid() and a.can_view_student_passwords));
create table public.student_password_secrets(user_id uuid primary key references public.profiles(id) on delete cascade, secret_id uuid not null unique);
alter table public.student_password_secrets enable row level security;
revoke all on public.student_password_secrets from public, anon, authenticated;
create function public.set_admin_permissions_v2(target uuid, student_create boolean, student_edit boolean, student_delete boolean, own_start boolean, student_password_view boolean) returns void language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 perform public.set_admin_permissions(target,student_create,student_edit,student_delete,own_start);
 update public.admin_permissions set can_view_student_passwords=coalesce(student_password_view,false) where admin_id=target;
end $$;
revoke all on function public.set_admin_permissions_v2(uuid,boolean,boolean,boolean,boolean,boolean) from public,anon;
grant execute on function public.set_admin_permissions_v2(uuid,boolean,boolean,boolean,boolean,boolean) to authenticated;
create function public.store_student_password(target uuid, secret_value text) returns void language plpgsql security definer set search_path=pg_catalog,public,vault,extensions as $$
declare stored_hash text; secret uuid;
begin
 select u.encrypted_password into stored_hash from auth.users u join public.profiles p on p.id=u.id where u.id=target and p.role='student' for update of u;
 if stored_hash is null or extensions.crypt(secret_value,stored_hash) is distinct from stored_hash then raise exception 'Password verification failed'; end if;
 select secret_id into secret from public.student_password_secrets where user_id=target;
 if secret is null then
  secret:=vault.create_secret(secret_value);
  insert into public.student_password_secrets(user_id,secret_id) values(target,secret);
 else
  perform vault.update_secret(secret,secret_value);
 end if;
end $$;
create function public.read_student_password(target uuid) returns text language plpgsql security definer set search_path=pg_catalog,public,vault,extensions as $$
declare value text; stored_hash text;
begin
 select v.decrypted_secret,u.encrypted_password into value,stored_hash from public.student_password_secrets m join vault.decrypted_secrets v on v.id=m.secret_id join public.profiles p on p.id=m.user_id and p.role='student' join auth.users u on u.id=p.id where m.user_id=target;
 if stored_hash is null or value is null or extensions.crypt(value,stored_hash) is distinct from stored_hash then return null; end if;
 return value;
end $$;
create function public.cleanup_student_password_secret() returns trigger language plpgsql security definer set search_path=pg_catalog,public,vault as $$
begin delete from vault.secrets where id=old.secret_id; return old; end $$;
create trigger cleanup_student_password_secret after delete on public.student_password_secrets for each row execute function public.cleanup_student_password_secret();
revoke all on function public.store_student_password(uuid,text),public.read_student_password(uuid),public.cleanup_student_password_secret() from public,anon,authenticated;
grant execute on function public.store_student_password(uuid,text),public.read_student_password(uuid) to service_role;
