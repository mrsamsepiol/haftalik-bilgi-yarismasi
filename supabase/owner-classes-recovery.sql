-- Preserve the original administrator, then distinguish it from subsequent admins.
alter table public.profiles add column if not exists is_owner boolean not null default false;
do $$ begin
 if not exists (select 1 from public.profiles where is_owner) then
   if (select count(*) from public.profiles where role='admin')<>1 then raise exception 'Ana yönetici otomatik olarak belirlenemedi'; end if;
   update public.profiles set is_owner=true where role='admin';
 end if;
end $$;
create unique index if not exists exactly_one_owner on public.profiles(is_owner) where is_owner;
alter table public.profiles add constraint owner_is_admin check(not is_owner or role='admin');
create or replace function public.is_owner() returns boolean language sql stable security definer set search_path=public as $$select exists(select 1 from public.profiles where id=auth.uid() and is_owner and role='admin')$$;
revoke all on function public.is_owner() from public,anon; grant execute on function public.is_owner() to authenticated;
drop policy if exists profiles_read on public.profiles;
create policy profiles_read on public.profiles for select to authenticated using(id=auth.uid() or public.is_owner());
drop policy if exists settings_admin on public.settings;
create policy settings_admin on public.settings for update to authenticated using(public.is_owner()) with check(public.is_owner());
create table if not exists public.class_categories(name text primary key check(char_length(name) between 1 and 40),sort_order integer not null default 100);
insert into public.class_categories(name,sort_order) select i::text||'. sınıf',i from generate_series(1,12) i on conflict do nothing;
insert into public.class_categories(name) select distinct class_name from public.profiles where role='student' and char_length(trim(class_name)) between 1 and 40 on conflict do nothing;
alter table public.class_categories enable row level security;
create policy class_read on public.class_categories for select to authenticated using(true);
create policy class_add on public.class_categories for insert to authenticated with check(public.is_owner());
grant select,insert on public.class_categories to authenticated;
alter table public.quizzes add column if not exists allowed_classes text[] not null default '{}'::text[];
create or replace function public.can_enter_quiz(qid bigint) returns boolean language sql stable security definer set search_path=public as $$
 select exists(select 1 from public.quizzes q join public.profiles p on p.id=auth.uid() where q.id=qid and q.visible and (p.role='admin' or (p.role='student' and (cardinality(q.allowed_classes)=0 or p.class_name=any(q.allowed_classes)))))
$$;
revoke all on function public.can_enter_quiz(bigint) from public,anon; grant execute on function public.can_enter_quiz(bigint) to authenticated;
drop policy if exists quizzes_read on public.quizzes;
create policy quizzes_read on public.quizzes for select to authenticated using(public.is_admin() or public.can_enter_quiz(id));
-- Recovery tokens are private hashes; the browser alone sees the secret.
create table if not exists public.owner_recovery(owner_id uuid primary key references public.profiles(id) on delete cascade, token_hash text not null unique check(token_hash ~ '^[a-f0-9]{64}$'), lease_id uuid, lease_until timestamptz, created_at timestamptz not null default now());
alter table public.owner_recovery enable row level security;
revoke all on public.owner_recovery from public,anon,authenticated;
create or replace function public.claim_owner_recovery(h text, lease uuid) returns uuid language plpgsql security definer set search_path=public as $$declare uid uuid; begin
 update public.owner_recovery r set lease_id=lease,lease_until=clock_timestamp()+interval '2 minutes' where r.token_hash=h and (r.lease_until is null or r.lease_until<clock_timestamp()) and exists(select 1 from public.profiles p where p.id=r.owner_id and p.is_owner) returning r.owner_id into uid; return uid; end $$;
revoke all on function public.claim_owner_recovery(text,uuid) from public,anon,authenticated;
grant execute on function public.claim_owner_recovery(text,uuid) to service_role;

create or replace function public.live_state(qid bigint) returns jsonb language plpgsql security definer set search_path=public as $$
declare qz public.quizzes%rowtype; item record; t timestamptz:=clock_timestamp(); cursor_at timestamptz; q_end timestamptz; reveal_end timestamptz; n int; total_points int; idx int:=0; answer_count int; board jsonb; mine int;
begin
 if not exists(select 1 from profiles where id=auth.uid()) then raise exception 'Hesap bulunamadı'; end if;
 if not public.can_enter_quiz(qid) then raise exception 'Bu yarışmaya erişimin yok'; end if;
 select * into qz from quizzes where id=qid and visible; if not found then raise exception 'Yarışma bulunamadı'; end if;
 if exists(select 1 from profiles where id=auth.uid() and role='student') then insert into live_participants(quiz_id,user_id) values(qid,auth.uid()) on conflict do nothing; end if;
 select count(*),coalesce(sum(points),0)::int into n,total_points from questions where quiz_id=qid;
 if n=0 then return jsonb_build_object('phase','empty','server_time',t,'title',qz.title,'theme_bg',qz.theme_bg,'theme_card',qz.theme_card,'theme_text',qz.theme_text,'theme_accent',qz.theme_accent);end if;
 if t<qz.starts_at then return jsonb_build_object('phase','waiting','server_time',t,'phase_ends_at',qz.starts_at,'title',qz.title,'question_count',n,'total_points',total_points,'theme_bg',qz.theme_bg,'theme_card',qz.theme_card,'theme_text',qz.theme_text,'theme_accent',qz.theme_accent); end if;
 cursor_at:=qz.starts_at;
 for item in select * from questions where quiz_id=qid order by sort_order,id loop
  idx:=idx+1; q_end:=cursor_at+make_interval(secs=>item.duration_seconds); reveal_end:=q_end+make_interval(secs=>item.reveal_seconds);
  if t<q_end then
   select selected_option into mine from live_answers where question_id=item.id and user_id=auth.uid();
   return jsonb_build_object('phase','question','server_time',t,'phase_ends_at',q_end,'title',qz.title,'question_count',n,'total_points',total_points,'theme_bg',qz.theme_bg,'theme_card',qz.theme_card,'theme_text',qz.theme_text,'theme_accent',qz.theme_accent,'number',idx,'question_id',item.id,'question_text',item.question_text,'text_color',item.text_color,'background_color',item.background_color,'points',item.points,'options',item.options,'answered',found,'selected',mine);
  elsif t<reveal_end then
   select selected_option into mine from live_answers where question_id=item.id and user_id=auth.uid();
   return jsonb_build_object('phase','reveal','server_time',t,'phase_ends_at',reveal_end,'title',qz.title,'question_count',n,'total_points',total_points,'theme_bg',qz.theme_bg,'theme_card',qz.theme_card,'theme_text',qz.theme_text,'theme_accent',qz.theme_accent,'number',idx,'question_id',item.id,'question_text',item.question_text,'text_color',item.text_color,'background_color',item.background_color,'points',item.points,'options',item.options,'correct_option',item.correct_option,'answered',found,'selected',mine);
  end if;
  cursor_at:=reveal_end;
 end loop;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.score desc,x.last_answer asc nulls last,x.username),'[]'::jsonb) into board from (select p.username,p.class_name,coalesce(sum(a.awarded_points),0)::int as score,max(a.answered_at) as last_answer from live_participants lp join profiles p on p.id=lp.user_id left join live_answers a on a.quiz_id=lp.quiz_id and a.user_id=lp.user_id where lp.quiz_id=qid group by p.id,p.username,p.class_name order by score desc,last_answer asc nulls last,p.username limit 100) x;
 return jsonb_build_object('phase','finished','server_time',t,'title',qz.title,'question_count',n,'total_points',total_points,'theme_bg',qz.theme_bg,'theme_card',qz.theme_card,'theme_text',qz.theme_text,'theme_accent',qz.theme_accent,'leaderboard',board);
end$$;
create or replace function public.live_answer(qid bigint, question_id bigint, choice int) returns jsonb language plpgsql security definer set search_path=public as $$
declare t timestamptz:=clock_timestamp(); q_start timestamptz; q_duration int; correct int; option_count int; q_points int;
begin
 if not exists(select 1 from profiles where id=auth.uid() and role='student') then raise exception 'Yalnız öğrenciler yanıt verebilir';end if;
 if not public.can_enter_quiz(qid) then raise exception 'Bu yarışmaya erişimin yok'; end if;
 if choice is null or choice not between 0 and 7 then raise exception 'Geçersiz seçenek';end if;
 select qz.starts_at+make_interval(secs=>coalesce((select sum(prior.duration_seconds+prior.reveal_seconds)::int from questions prior where prior.quiz_id=qid and (prior.sort_order,prior.id)<(q.sort_order,q.id)),0)), q.duration_seconds,q.correct_option,jsonb_array_length(q.options),q.points into q_start,q_duration,correct,option_count,q_points from questions q join quizzes qz on qz.id=q.quiz_id where q.id=question_id and q.quiz_id=qid and qz.visible;
 if q_start is null or t<q_start or t>=q_start+make_interval(secs=>q_duration) then raise exception 'Bu sorunun süresi doldu veya henüz başlamadı';end if;
 if choice>=option_count then raise exception 'Geçersiz seçenek';end if;
 insert into live_participants(quiz_id,user_id) values(qid,auth.uid()) on conflict do nothing;
 insert into live_answers(quiz_id,question_id,user_id,selected_option,is_correct,answered_at,awarded_points) values(qid,question_id,auth.uid(),choice,choice=correct,t,case when choice=correct then q_points else 0 end) on conflict on constraint live_answers_pkey do update set selected_option=excluded.selected_option,is_correct=excluded.is_correct,answered_at=excluded.answered_at,awarded_points=excluded.awarded_points;
 return jsonb_build_object('accepted',true);
end$$;


grant all on public.owner_recovery to service_role;
