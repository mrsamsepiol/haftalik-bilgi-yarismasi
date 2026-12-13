create table public.admin_password_secrets(user_id uuid primary key references public.profiles(id) on delete cascade, secret_id uuid not null unique);
alter table public.admin_password_secrets enable row level security;
revoke all on public.admin_password_secrets from public, anon, authenticated;
create function public.store_admin_password(target uuid, secret_value text) returns void language plpgsql security definer set search_path=pg_catalog,public,vault,extensions as $$
declare stored_hash text; secret uuid;
begin
 select u.encrypted_password into stored_hash from auth.users u join public.profiles p on p.id=u.id where u.id=target and p.role='admin' and p.is_owner is not true for update of u;
 if stored_hash is null or extensions.crypt(secret_value,stored_hash) is distinct from stored_hash then raise exception 'Password verification failed'; end if;
 select secret_id into secret from public.admin_password_secrets where user_id=target;
 if secret is null then
  secret:=vault.create_secret(secret_value);
  insert into public.admin_password_secrets(user_id,secret_id) values(target,secret);
 else
  perform vault.update_secret(secret,secret_value);
 end if;
end $$;
create function public.read_admin_password(target uuid) returns text language plpgsql security definer set search_path=pg_catalog,public,vault,extensions as $$
declare value text; stored_hash text;
begin
 select v.decrypted_secret,u.encrypted_password into value,stored_hash from public.admin_password_secrets m join vault.decrypted_secrets v on v.id=m.secret_id join public.profiles p on p.id=m.user_id and p.role='admin' and p.is_owner is not true join auth.users u on u.id=p.id where m.user_id=target;
 if stored_hash is null or value is null or extensions.crypt(value,stored_hash) is distinct from stored_hash then return null; end if;
 return value;
end $$;
create function public.cleanup_admin_password_secret() returns trigger language plpgsql security definer set search_path=pg_catalog,public,vault as $$
begin delete from vault.secrets where id=old.secret_id; return old; end $$;
create trigger cleanup_admin_password_secret after delete on public.admin_password_secrets for each row execute function public.cleanup_admin_password_secret();
revoke all on function public.store_admin_password(uuid,text),public.read_admin_password(uuid),public.cleanup_admin_password_secret() from public,anon,authenticated;
grant execute on function public.store_admin_password(uuid,text),public.read_admin_password(uuid) to service_role;
