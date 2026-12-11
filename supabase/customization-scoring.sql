alter table public.questions drop constraint if exists questions_options_check;
alter table public.questions drop constraint if exists questions_correct_option_check;
alter table public.questions add constraint questions_options_check check(jsonb_typeof(options)='array' and jsonb_array_length(options) between 2 and 8);
alter table public.questions add constraint questions_correct_option_check check(correct_option>=0 and correct_option<jsonb_array_length(options));
alter table public.live_answers drop constraint if exists live_answers_selected_option_check;
alter table public.live_answers add constraint live_answers_selected_option_check check(selected_option between 0 and 7);
alter table public.questions add column if not exists points integer not null default 1 check(points between 1 and 10000);
alter table public.questions add column if not exists text_color text check(text_color is null or text_color ~ '^#[0-9A-Fa-f]{6}$');
alter table public.questions add column if not exists background_color text check(background_color is null or background_color ~ '^#[0-9A-Fa-f]{6}$');
do $$ begin
 if not exists (select 1 from information_schema.columns where table_schema='public' and table_name='live_answers' and column_name='awarded_points') then
  alter table public.live_answers add column awarded_points integer not null default 0 check(awarded_points>=0);
  update public.live_answers a set awarded_points=case when a.is_correct then q.points else 0 end from public.questions q where q.id=a.question_id;
 end if;
end $$;
alter table public.quizzes add column if not exists theme_bg text not null default '#101319' check(theme_bg ~ '^#[0-9A-Fa-f]{6}$');
alter table public.quizzes add column if not exists theme_card text not null default '#191e27' check(theme_card ~ '^#[0-9A-Fa-f]{6}$');
alter table public.quizzes add column if not exists theme_text text not null default '#f2f4f8' check(theme_text ~ '^#[0-9A-Fa-f]{6}$');
alter table public.quizzes add column if not exists theme_accent text not null default '#a9c3ff' check(theme_accent ~ '^#[0-9A-Fa-f]{6}$');
alter table public.settings add column if not exists ui_text jsonb not null default '{}'::jsonb check(jsonb_typeof(ui_text)='object');
do $$ begin if not exists(select 1 from pg_policies where schemaname='public' and tablename='settings' and policyname='settings_public') then create policy settings_public on public.settings for select to anon using(true); end if; end $$;
grant select on public.settings to anon;

create or replace function public.live_state(qid bigint) returns jsonb language plpgsql security definer set search_path=public as $$
declare qz public.quizzes%rowtype; item record; t timestamptz:=clock_timestamp(); cursor_at timestamptz; q_end timestamptz; reveal_end timestamptz; n int; total_points int; idx int:=0; answer_count int; board jsonb; mine int;
begin
 if not exists(select 1 from profiles where id=auth.uid()) then raise exception 'Hesap bulunamadı'; end if;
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
 if choice is null or choice not between 0 and 7 then raise exception 'Geçersiz seçenek';end if;
 select qz.starts_at+make_interval(secs=>coalesce((select sum(prior.duration_seconds+prior.reveal_seconds)::int from questions prior where prior.quiz_id=qid and (prior.sort_order,prior.id)<(q.sort_order,q.id)),0)), q.duration_seconds,q.correct_option,jsonb_array_length(q.options),q.points into q_start,q_duration,correct,option_count,q_points from questions q join quizzes qz on qz.id=q.quiz_id where q.id=question_id and q.quiz_id=qid and qz.visible;
 if q_start is null or t<q_start or t>=q_start+make_interval(secs=>q_duration) then raise exception 'Bu sorunun süresi doldu veya henüz başlamadı';end if;
 if choice>=option_count then raise exception 'Geçersiz seçenek';end if;
 insert into live_participants(quiz_id,user_id) values(qid,auth.uid()) on conflict do nothing;
 insert into live_answers(quiz_id,question_id,user_id,selected_option,is_correct,answered_at,awarded_points) values(qid,question_id,auth.uid(),choice,choice=correct,t,case when choice=correct then q_points else 0 end) on conflict on constraint live_answers_pkey do update set selected_option=excluded.selected_option,is_correct=excluded.is_correct,answered_at=excluded.answered_at,awarded_points=excluded.awarded_points;
 return jsonb_build_object('accepted',true);
end$$;

create or replace function public.get_admin_results(qid bigint) returns table(username text,class_name text,score int,total int,submitted_at timestamptz) language sql stable security definer set search_path=public as $$ select p.username,p.class_name,coalesce(sum(a.awarded_points),0)::int,(select coalesce(sum(points),0)::int from questions q where q.quiz_id=qid),max(a.answered_at) from live_participants lp join profiles p on p.id=lp.user_id left join live_answers a on a.quiz_id=lp.quiz_id and a.user_id=lp.user_id where lp.quiz_id=qid and public.is_admin() group by p.id,p.username,p.class_name order by 3 desc,5 asc nulls last $$;
