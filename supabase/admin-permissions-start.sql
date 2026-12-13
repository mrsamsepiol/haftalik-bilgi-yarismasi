-- Access flags are opt-in. Nothing is granted merely by being an admin.
create table public.admin_permissions (
  admin_id uuid primary key references public.profiles(id) on delete cascade,
  can_create_students boolean not null default false,
  can_edit_students boolean not null default false,
  can_delete_students boolean not null default false,
  can_start_own_quizzes boolean not null default false
);
alter table public.admin_permissions enable row level security;
revoke all on public.admin_permissions from public, anon, authenticated;
grant select on public.admin_permissions to authenticated;
grant all on public.admin_permissions to service_role;
create policy admin_permissions_read on public.admin_permissions for select to authenticated
 using (admin_id=auth.uid() or public.is_owner());

create function public.set_admin_permissions(target uuid, student_create boolean, student_edit boolean, student_delete boolean, own_start boolean)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_owner() then raise exception 'Yalnızca ana yönetici izin verebilir' using errcode='42501'; end if;
 if not exists (select 1 from public.profiles p where p.id=target and p.role='admin' and not p.is_owner) then
  raise exception 'Geçerli bir yönetici seçin';
 end if;
 insert into public.admin_permissions(admin_id,can_create_students,can_edit_students,can_delete_students,can_start_own_quizzes)
 values(target,coalesce(student_create,false),coalesce(student_edit,false),coalesce(student_delete,false),coalesce(own_start,false))
 on conflict(admin_id) do update set can_create_students=excluded.can_create_students,can_edit_students=excluded.can_edit_students,
 can_delete_students=excluded.can_delete_students,can_start_own_quizzes=excluded.can_start_own_quizzes;
end $$;
revoke all on function public.set_admin_permissions(uuid,boolean,boolean,boolean,boolean) from public,anon;
grant execute on function public.set_admin_permissions(uuid,boolean,boolean,boolean,boolean) to authenticated;

-- Delegates see students only, never other administrators' account details.
create policy profiles_delegated_students on public.profiles for select to authenticated
 using (role='student' and exists(select 1 from public.admin_permissions a where a.admin_id=auth.uid() and
 (a.can_create_students or a.can_edit_students or a.can_delete_students)));

alter table public.quizzes add column created_by uuid references public.profiles(id) on delete set null;
create function public.quiz_guard_creation_and_start() returns trigger language plpgsql security definer set search_path=public as $$
declare allowed boolean;
begin
 if tg_op='INSERT' then
  if auth.uid() is not null then new.created_by:=auth.uid(); end if;
  if auth.uid() is not null and new.starts_at<=clock_timestamp() then
   allowed:=public.is_owner() or exists(select 1 from public.admin_permissions a where a.admin_id=auth.uid() and a.can_start_own_quizzes);
   if not allowed then raise exception 'Yarışmayı hemen başlatma yetkiniz yok' using errcode='42501'; end if;
  end if;
 else
  if auth.uid() is not null and new.created_by is distinct from old.created_by then raise exception 'Yarışmayı oluşturan değiştirilemez' using errcode='42501'; end if;
  if auth.uid() is not null and new.starts_at<old.starts_at then
   allowed:=public.is_owner() or (old.created_by=auth.uid() and exists(select 1 from public.admin_permissions a where a.admin_id=auth.uid() and a.can_start_own_quizzes));
   if not allowed then raise exception 'Bu yarışmanın başlangıcını öne alma yetkiniz yok' using errcode='42501'; end if;
  end if;
 end if;
 return new;
end $$;
create trigger quiz_creation_and_start_guard before insert or update on public.quizzes
 for each row execute function public.quiz_guard_creation_and_start();

create function public.start_quiz_now(qid bigint) returns void language plpgsql security definer set search_path=public as $$
declare q public.quizzes%rowtype;
begin
 select * into q from public.quizzes where id=qid for update;
 if not found then raise exception 'Yarışma bulunamadı'; end if;
 if not (public.is_owner() or (q.created_by=auth.uid() and exists(select 1 from public.profiles p join public.admin_permissions a on a.admin_id=p.id where p.id=auth.uid() and p.role='admin' and a.can_start_own_quizzes))) then
  raise exception 'Bu yarışmayı başlatma yetkiniz yok' using errcode='42501'; end if;
 if not q.visible then raise exception 'Önce yarışmayı görünür yapın'; end if;
 if q.starts_at<=clock_timestamp() then raise exception 'Yarışma zaten başlamış veya tamamlanmış'; end if;
 if not exists(select 1 from public.questions where quiz_id=qid) then raise exception 'Önce yarışmaya soru ekleyin'; end if;
 update public.quizzes set starts_at=clock_timestamp() where id=qid;
end $$;
revoke all on function public.start_quiz_now(bigint) from public,anon;
grant execute on function public.start_quiz_now(bigint) to authenticated;
