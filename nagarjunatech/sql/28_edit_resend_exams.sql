-- =====================================================================================
-- 28_edit_resend_exams.sql   (v56)   Run ONCE in Supabase > SQL Editor > Run.  Keeps ALL data.  Safe to run again.
-- Run it AFTER file 27.  Existing tables and functions are NOT changed.
--   1. EDIT a notice            -> notice_edit
--   2. EDIT a lab program       -> lab_edit
--   3. EXAMS (new feature)      -> table exams + exam_add / exam_edit / exam_del / exam_list
--      The admin posts an exam link (Google Form / any link) with date, time, duration and instructions;
--      every student of the subject sees it and opens it; students get the bell notification.
-- (RESEND of an e-mail needs no SQL.)
-- =====================================================================================

create or replace function notice_edit(t text, i uuid, ti text, msg text, d text) returns void language plpgsql security definer set search_path=public as $$
declare n text; begin perform _admin(t);
  n:=nullif(trim(coalesce(ti,'')),''); if n is null then raise exception 'Enter a title'; end if;
  if length(n)>150 then raise exception 'The title is too long'; end if;
  if length(coalesce(msg,''))>30000 then raise exception 'The notice is too long'; end if;
  update notices set title=n, message=nullif(trim(coalesce(msg,'')),''), due_date=nullif(trim(coalesce(d,'')),'')::date where id=i; end $$;

create or replace function lab_edit(t text, i uuid, ti text, lk text, pu text) returns void language plpgsql security definer set search_path=public as $$
declare n text; begin perform _admin(t);
  n:=nullif(trim(coalesce(ti,'')),''); if n is null then raise exception 'Enter the title'; end if;
  if length(n)>120 then raise exception 'The title is too long'; end if;
  if coalesce(trim(lk),'')<>'' and trim(lk) !~* '^https?://[^[:space:]]+$' then raise exception 'The Drive link must start with https://'; end if;
  if length(coalesce(pu,''))>30000 then raise exception 'The purpose is too long'; end if;
  if coalesce(trim(lk),'')='' and trim(regexp_replace(coalesce(pu,''),'<[^>]*>|&nbsp;',' ','g'))='' then raise exception 'Give a Drive link or a purpose (at least one of them)'; end if;
  update labs set title=n, link=nullif(trim(coalesce(lk,'')),''), task=nullif(trim(coalesce(pu,'')),'') where id=i; end $$;

create table if not exists public.exams(
  id uuid primary key default gen_random_uuid(),
  subject_id uuid not null references subjects(id) on delete cascade,
  title text not null,
  link text not null,                 -- the exam link (Google Form / any website)
  details text,                       -- instructions (rich text)
  exam_date date, exam_time time, duration int,   -- optional; duration in minutes
  created_at timestamptz default now());
alter table public.exams enable row level security;

create or replace function exam_add(t text, sid uuid, ti text, lk text, ds text, d text, tm text, du int) returns void language plpgsql security definer set search_path=public as $$
declare n text; cd text; begin perform _admin(t);
  n:=nullif(trim(coalesce(ti,'')),''); if n is null then raise exception 'Enter the exam title'; end if;
  if length(n)>150 then raise exception 'The title is too long'; end if;
  if trim(coalesce(lk,'')) !~* '^https?://[^[:space:]]+$' then raise exception 'Paste the exam link (it must start with https://)'; end if;
  if du is not null and (du<1 or du>600) then raise exception 'Duration must be 1 to 600 minutes'; end if;
  if length(coalesce(ds,''))>30000 then raise exception 'The instructions are too long'; end if;
  insert into exams(subject_id,title,link,details,exam_date,exam_time,duration)
    values(sid,n,trim(lk),nullif(trim(coalesce(ds,'')),''),nullif(trim(coalesce(d,'')),'')::date,nullif(trim(coalesce(tm,'')),'')::time,du);
  select code into cd from subjects where id=sid;
  insert into activity(msg) values('Exam link posted in '||cd);
  perform _notify_subject(sid,'exam',cd||' · Exam: '||n,null,'subject/'||cd||'/exams'); end $$;

create or replace function exam_edit(t text, i uuid, ti text, lk text, ds text, d text, tm text, du int) returns void language plpgsql security definer set search_path=public as $$
declare n text; begin perform _admin(t);
  n:=nullif(trim(coalesce(ti,'')),''); if n is null then raise exception 'Enter the exam title'; end if;
  if length(n)>150 then raise exception 'The title is too long'; end if;
  if trim(coalesce(lk,'')) !~* '^https?://[^[:space:]]+$' then raise exception 'Paste the exam link (it must start with https://)'; end if;
  if du is not null and (du<1 or du>600) then raise exception 'Duration must be 1 to 600 minutes'; end if;
  update exams set title=n, link=trim(lk), details=nullif(trim(coalesce(ds,'')),''), exam_date=nullif(trim(coalesce(d,'')),'')::date,
    exam_time=nullif(trim(coalesce(tm,'')),'')::time, duration=du where id=i; end $$;

create or replace function exam_del(t text, i uuid) returns void language plpgsql security definer set search_path=public as $$
begin perform _admin(t); delete from exams where id=i; end $$;

-- admin, CR and the students of the subject can read
create or replace function exam_list(t text, sid uuid) returns json language plpgsql security definer set search_path=public as $$
declare r text; begin r:=_access(t,sid);
  return (select coalesce(json_agg(x order by x.exam_date desc nulls last, x.created_at desc),'[]') from (
    select id,title,link,details,exam_date,exam_time,duration,created_at from exams where subject_id=sid) x); end $$;

grant execute on function notice_edit(text,uuid,text,text,text), lab_edit(text,uuid,text,text,text),
  exam_add(text,uuid,text,text,text,text,text,int), exam_edit(text,uuid,text,text,text,text,text,int), exam_del(text,uuid), exam_list(text,uuid) to anon, authenticated;
notify pgrst, 'reload schema';
