-- Live mode uses the database clock and never exposes future questions or answers.
alter table public.profiles drop constraint profiles_username_check;
alter table public.profiles add constraint profiles_username_check check(char_length(username) between 3 and 30);
alter table public.questions add column duration_seconds int not null default 20 check(duration_seconds between 1 and 3600);
alter table public.questions add column reveal_seconds int not null default 5 check(reveal_seconds between 1 and 3600);
create table public.live_participants (quiz_id bigint not null references public.quizzes(id) on delete cascade, user_id uuid not null references public.profiles(id) on delete cascade, joined_at timestamptz not null default now(), primary key(quiz_id,user_id));
create table public.live_answers (quiz_id bigint not null references public.quizzes(id) on delete cascade, question_id bigint not null references public.questions(id) on delete cascade, user_id uuid not null references public.profiles(id) on delete cascade, selected_option int not null check(selected_option between 0 and 3), is_correct boolean not null, answered_at timestamptz not null default now(), primary key(question_id,user_id));
alter table public.live_participants enable row level security; alter table public.live_answers enable row level security;
revoke all on public.live_participants,public.live_answers from anon,authenticated;
revoke all on function public.get_quiz_questions(bigint),public.submit_quiz(bigint,jsonb),public.get_leaderboard(bigint) from public,anon,authenticated;
create function public.refresh_quiz_end() returns trigger language plpgsql security definer set search_path=public as $$declare target bigint; begin target=coalesce(new.quiz_id,old.quiz_id);update public.quizzes set ends_at=starts_at+make_interval(secs=>greatest(1,coalesce((select sum(duration_seconds+reveal_seconds)::int from public.questions where quiz_id=target),0))) where id=target; return coalesce(new,old);end$$;
create trigger quiz_end_after_question after insert or update or delete on public.questions for each row execute function public.refresh_quiz_end();
create function public.quiz_start_changed() returns trigger language plpgsql security definer set search_path=public as $$begin new.ends_at=new.starts_at+make_interval(secs=>greatest(1,coalesce((select sum(duration_seconds+reveal_seconds)::int from public.questions where quiz_id=new.id),0)));return new;end$$;
create trigger quiz_end_from_start before update of starts_at on public.quizzes for each row execute function public.quiz_start_changed();
create function public.live_state(qid bigint) returns jsonb language plpgsql security definer set search_path=public as $$
declare qz public.quizzes%rowtype; item record; t timestamptz:=clock_timestamp(); cursor_at timestamptz; q_end timestamptz; reveal_end timestamptz; n int; idx int:=0; answer_count int; board jsonb; mine int;
begin
 if not exists(select 1 from profiles where id=auth.uid()) then raise exception 'Hesap bulunamadı'; end if;
 select * into qz from quizzes where id=qid and visible; if not found then raise exception 'Yarışma bulunamadı'; end if;
 insert into live_participants(quiz_id,user_id) values(qid,auth.uid()) on conflict do nothing;
 select count(*) into n from questions where quiz_id=qid;
 if n=0 then return jsonb_build_object('phase','empty','server_time',t,'title',qz.title);end if;
 if t<qz.starts_at then return jsonb_build_object('phase','waiting','server_time',t,'phase_ends_at',qz.starts_at,'title',qz.title,'question_count',n); end if;
 cursor_at:=qz.starts_at;
 for item in select * from questions where quiz_id=qid order by sort_order,id loop
  idx:=idx+1; q_end:=cursor_at+make_interval(secs=>item.duration_seconds); reveal_end:=q_end+make_interval(secs=>item.reveal_seconds);
  if t<q_end then
   select selected_option into mine from live_answers where question_id=item.id and user_id=auth.uid();
   return jsonb_build_object('phase','question','server_time',t,'phase_ends_at',q_end,'title',qz.title,'question_count',n,'number',idx,'question_id',item.id,'question_text',item.question_text,'options',item.options,'answered',found,'selected',mine);
  elsif t<reveal_end then
   select selected_option into mine from live_answers where question_id=item.id and user_id=auth.uid();
   return jsonb_build_object('phase','reveal','server_time',t,'phase_ends_at',reveal_end,'title',qz.title,'question_count',n,'number',idx,'question_id',item.id,'question_text',item.question_text,'options',item.options,'correct_option',item.correct_option,'answered',found,'selected',mine);
  end if;
  cursor_at:=reveal_end;
 end loop;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.score desc,x.last_answer asc nulls last,x.username),'[]'::jsonb) into board from (select p.username,p.class_name,count(a.question_id) filter(where a.is_correct)::int as score,max(a.answered_at) as last_answer from live_participants lp join profiles p on p.id=lp.user_id left join live_answers a on a.quiz_id=lp.quiz_id and a.user_id=lp.user_id where lp.quiz_id=qid group by p.id,p.username,p.class_name order by score desc,last_answer asc nulls last,p.username limit 100) x;
 return jsonb_build_object('phase','finished','server_time',t,'title',qz.title,'question_count',n,'leaderboard',board);
end$$;
create function public.live_answer(qid bigint, question_id bigint, choice int) returns jsonb language plpgsql security definer set search_path=public as $$
declare t timestamptz:=clock_timestamp(); q_start timestamptz; q_duration int; correct int;
begin
 if not exists(select 1 from profiles where id=auth.uid()) then raise exception 'Hesap bulunamadı';end if;
 if choice is null or choice not between 0 and 3 then raise exception 'Geçersiz seçenek';end if;
 select qz.starts_at+make_interval(secs=>coalesce((select sum(prior.duration_seconds+prior.reveal_seconds)::int from questions prior where prior.quiz_id=qid and (prior.sort_order,prior.id)<(q.sort_order,q.id)),0)), q.duration_seconds,q.correct_option into q_start,q_duration,correct from questions q join quizzes qz on qz.id=q.quiz_id where q.id=question_id and q.quiz_id=qid and qz.visible;
 if q_start is null or t<q_start or t>=q_start+make_interval(secs=>q_duration) then raise exception 'Bu sorunun süresi doldu veya henüz başlamadı';end if;
 insert into live_participants(quiz_id,user_id) values(qid,auth.uid()) on conflict do nothing;
 insert into live_answers(quiz_id,question_id,user_id,selected_option,is_correct,answered_at) values(qid,question_id,auth.uid(),choice,choice=correct,t);
 return jsonb_build_object('accepted',true);
 exception when unique_violation then raise exception 'Bu soruya zaten cevap verdin';end$$;
revoke all on function public.live_state(bigint),public.live_answer(bigint,bigint,int) from public,anon;
grant execute on function public.live_state(bigint),public.live_answer(bigint,bigint,int) to authenticated;
create or replace function public.get_admin_results(qid bigint) returns table(username text,class_name text,score int,total int,submitted_at timestamptz) language sql stable security definer set search_path=public as $$ select p.username,p.class_name,count(a.question_id) filter(where a.is_correct)::int,(select count(*)::int from questions q where q.quiz_id=qid),max(a.answered_at) from live_participants lp join profiles p on p.id=lp.user_id left join live_answers a on a.quiz_id=lp.quiz_id and a.user_id=lp.user_id where lp.quiz_id=qid and public.is_admin() group by p.id,p.username,p.class_name order by 3 desc,5 asc nulls last $$;
create or replace function public.live_state(qid bigint) returns jsonb language plpgsql security definer set search_path=public as $$
declare qz public.quizzes%rowtype; item record; t timestamptz:=clock_timestamp(); cursor_at timestamptz; q_end timestamptz; reveal_end timestamptz; n int; idx int:=0; answer_count int; board jsonb; mine int;
begin
 if not exists(select 1 from profiles where id=auth.uid()) then raise exception 'Hesap bulunamadı'; end if;
 select * into qz from quizzes where id=qid and visible; if not found then raise exception 'Yarışma bulunamadı'; end if;
 if exists(select 1 from profiles where id=auth.uid() and role='student') then insert into live_participants(quiz_id,user_id) values(qid,auth.uid()) on conflict do nothing; end if;
 select count(*) into n from questions where quiz_id=qid;
 if n=0 then return jsonb_build_object('phase','empty','server_time',t,'title',qz.title);end if;
 if t<qz.starts_at then return jsonb_build_object('phase','waiting','server_time',t,'phase_ends_at',qz.starts_at,'title',qz.title,'question_count',n); end if;
 cursor_at:=qz.starts_at;
 for item in select * from questions where quiz_id=qid order by sort_order,id loop
  idx:=idx+1; q_end:=cursor_at+make_interval(secs=>item.duration_seconds); reveal_end:=q_end+make_interval(secs=>item.reveal_seconds);
  if t<q_end then
   select selected_option into mine from live_answers where question_id=item.id and user_id=auth.uid();
   return jsonb_build_object('phase','question','server_time',t,'phase_ends_at',q_end,'title',qz.title,'question_count',n,'number',idx,'question_id',item.id,'question_text',item.question_text,'options',item.options,'answered',found,'selected',mine);
  elsif t<reveal_end then
   select selected_option into mine from live_answers where question_id=item.id and user_id=auth.uid();
   return jsonb_build_object('phase','reveal','server_time',t,'phase_ends_at',reveal_end,'title',qz.title,'question_count',n,'number',idx,'question_id',item.id,'question_text',item.question_text,'options',item.options,'correct_option',item.correct_option,'answered',found,'selected',mine);
  end if;
  cursor_at:=reveal_end;
 end loop;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.score desc,x.last_answer asc nulls last,x.username),'[]'::jsonb) into board from (select p.username,p.class_name,count(a.question_id) filter(where a.is_correct)::int as score,max(a.answered_at) as last_answer from live_participants lp join profiles p on p.id=lp.user_id left join live_answers a on a.quiz_id=lp.quiz_id and a.user_id=lp.user_id where lp.quiz_id=qid group by p.id,p.username,p.class_name order by score desc,last_answer asc nulls last,p.username limit 100) x;
 return jsonb_build_object('phase','finished','server_time',t,'title',qz.title,'question_count',n,'leaderboard',board);
end$$;
create or replace function public.live_answer(qid bigint, question_id bigint, choice int) returns jsonb language plpgsql security definer set search_path=public as $$
declare t timestamptz:=clock_timestamp(); q_start timestamptz; q_duration int; correct int;
begin
 if not exists(select 1 from profiles where id=auth.uid() and role='student') then raise exception 'Yalnız öğrenciler yanıt verebilir';end if;
 if choice is null or choice not between 0 and 3 then raise exception 'Geçersiz seçenek';end if;
 select qz.starts_at+make_interval(secs=>coalesce((select sum(prior.duration_seconds+prior.reveal_seconds)::int from questions prior where prior.quiz_id=qid and (prior.sort_order,prior.id)<(q.sort_order,q.id)),0)), q.duration_seconds,q.correct_option into q_start,q_duration,correct from questions q join quizzes qz on qz.id=q.quiz_id where q.id=question_id and q.quiz_id=qid and qz.visible;
 if q_start is null or t<q_start or t>=q_start+make_interval(secs=>q_duration) then raise exception 'Bu sorunun süresi doldu veya henüz başlamadı';end if;
 insert into live_participants(quiz_id,user_id) values(qid,auth.uid()) on conflict do nothing;
 insert into live_answers(quiz_id,question_id,user_id,selected_option,is_correct,answered_at) values(qid,question_id,auth.uid(),choice,choice=correct,t);
 return jsonb_build_object('accepted',true);
 exception when unique_violation then raise exception 'Bu soruya zaten cevap verdin';end$$;
