create extension if not exists pgcrypto;
create table public.profiles (id uuid primary key references auth.users(id) on delete cascade, username text not null unique check(username ~ '^[a-z0-9_.-]{3,30}$'), class_name text not null default '', role text not null default 'student' check(role in ('admin','student')), created_at timestamptz not null default now());
create table public.settings (id int primary key default 1 check(id=1), site_title text not null default 'Bilgi Arenası', welcome_text text not null default 'Her hafta yeni bir keşif.', leaderboard_visible boolean not null default true);
insert into public.settings(id) values (1);
create table public.quizzes (id bigint generated always as identity primary key, title text not null, description text not null default '', starts_at timestamptz not null, ends_at timestamptz not null, visible boolean not null default false, results_visible boolean not null default false, check(ends_at > starts_at));
create table public.questions (id bigint generated always as identity primary key, quiz_id bigint not null references public.quizzes(id) on delete cascade, sort_order int not null default 1, question_text text not null, options jsonb not null check(jsonb_typeof(options)='array' and jsonb_array_length(options)=4), correct_option int not null check(correct_option between 0 and 3));
create table public.submissions (id bigint generated always as identity primary key, quiz_id bigint not null references public.quizzes(id) on delete cascade, user_id uuid not null references public.profiles(id) on delete cascade, score int not null, total int not null, created_at timestamptz not null default now(), unique(quiz_id,user_id));
create table public.setup_guard (id int primary key default 1 check(id=1), token_hash text not null, used boolean not null default false);
insert into public.setup_guard (id,token_hash) values (1,'SETUP_HASH');
create function public.is_admin() returns boolean language sql stable security definer set search_path = public as $$select exists(select 1 from public.profiles where id=auth.uid() and role='admin')$$;
revoke all on function public.is_admin() from public; grant execute on function public.is_admin() to authenticated;
alter table public.profiles enable row level security; alter table public.settings enable row level security; alter table public.quizzes enable row level security; alter table public.questions enable row level security; alter table public.submissions enable row level security; alter table public.setup_guard enable row level security;
create policy profiles_read on public.profiles for select to authenticated using (id=auth.uid() or public.is_admin());
create policy settings_read on public.settings for select to authenticated using (exists(select 1 from public.profiles where id=auth.uid()));
create policy settings_admin on public.settings for update to authenticated using(public.is_admin()) with check(public.is_admin());
create policy quizzes_read on public.quizzes for select to authenticated using(public.is_admin() or (visible and exists(select 1 from public.profiles where id=auth.uid())));
create policy quizzes_admin_insert on public.quizzes for insert to authenticated with check(public.is_admin());
create policy quizzes_admin_update on public.quizzes for update to authenticated using(public.is_admin()) with check(public.is_admin());
create policy quizzes_admin_delete on public.quizzes for delete to authenticated using(public.is_admin());
create policy questions_admin on public.questions for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy submissions_read on public.submissions for select to authenticated using(user_id=auth.uid() or public.is_admin());
revoke all on public.setup_guard from anon,authenticated;
create function public.claim_setup(token text) returns boolean language plpgsql security definer set search_path = public as $$declare ok boolean; begin update public.setup_guard set used=true where id=1 and not used and token_hash=encode(sha256(convert_to(token,'UTF8')),'hex') returning true into ok; return coalesce(ok,false); end$$;
revoke all on function public.claim_setup(text) from public,anon,authenticated; grant execute on function public.claim_setup(text) to service_role;
create function public.get_quiz_questions(qid bigint) returns table(id bigint,sort_order int,question_text text,options jsonb) language plpgsql security definer set search_path = public as $$begin
if not exists(select 1 from profiles where profiles.id=auth.uid()) then raise exception 'Yetkiniz yok'; end if;
if not exists(select 1 from quizzes where quizzes.id=qid and visible and now()>=starts_at and now()<ends_at) then raise exception 'Yarışma açık değil'; end if;
if exists(select 1 from submissions where quiz_id=qid and user_id=auth.uid()) then raise exception 'Bu yarışmayı tamamladınız'; end if;
return query select q.id,q.sort_order,q.question_text,q.options from questions q where q.quiz_id=qid order by q.sort_order,q.id; end$$;
create function public.submit_quiz(qid bigint, answers jsonb) returns jsonb language plpgsql security definer set search_path = public as $$declare n int; s int; sid bigint; begin
if not exists(select 1 from profiles where id=auth.uid()) then raise exception 'Yetkiniz yok'; end if;
if jsonb_typeof(answers)<>'object' then raise exception 'Geçersiz cevaplar'; end if;
perform 1 from quizzes where id=qid and visible and now()>=starts_at and now()<ends_at for share;
if not found then raise exception 'Yarışma açık değil'; end if;
select count(*),count(*) filter(where answers->>id::text=correct_option::text) into n,s from questions where quiz_id=qid;
if n=0 then raise exception 'Bu yarışmada soru yok'; end if;
insert into submissions(quiz_id,user_id,score,total) values(qid,auth.uid(),s,n) returning id into sid;
return jsonb_build_object('submitted',true); exception when unique_violation then raise exception 'Bu yarışmayı zaten tamamladınız'; end$$;
create function public.get_leaderboard(qid bigint) returns table(username text,class_name text,score int,total int,submitted_at timestamptz) language sql stable security definer set search_path=public as $$select p.username,p.class_name,s.score,s.total,s.created_at from submissions s join profiles p on p.id=s.user_id join quizzes q on q.id=s.quiz_id cross join settings st where s.quiz_id=qid and st.id=1 and st.leaderboard_visible and q.visible and q.results_visible and now()>=q.ends_at and exists(select 1 from profiles me where me.id=auth.uid()) order by s.score desc,s.created_at asc limit 100$$;
revoke all on function public.get_quiz_questions(bigint),public.submit_quiz(bigint,jsonb),public.get_leaderboard(bigint) from public,anon;
grant execute on function public.get_quiz_questions(bigint),public.submit_quiz(bigint,jsonb),public.get_leaderboard(bigint) to authenticated;
-- Restrict early access to scores; students can only see participation until results are published.
revoke select on public.submissions from authenticated;
grant select (quiz_id,user_id) on public.submissions to authenticated;
revoke execute on function public.is_admin() from anon;

create function public.get_admin_results(qid bigint) returns table(username text,class_name text,score int,total int,submitted_at timestamptz) language sql stable security definer set search_path=public as $$ select p.username,p.class_name,s.score,s.total,s.created_at from submissions s join profiles p on p.id=s.user_id where s.quiz_id=qid and public.is_admin() order by s.score desc,s.created_at asc $$;
revoke all on function public.get_admin_results(bigint) from public,anon; grant execute on function public.get_admin_results(bigint) to authenticated;
