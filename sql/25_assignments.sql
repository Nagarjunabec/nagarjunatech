-- =====================================================================================
-- 25_assignments.sql   (v53)   Run ONCE in Supabase > SQL Editor > Run.  Keeps ALL data.  Safe to run again.
-- Run it AFTER file 24.  Old SQL files and old tables are NOT changed. Nothing is deleted.
--
-- ASSIGNMENTS:  the admin posts an assignment in a subject (title, details, optional question link, last date, marks).
--               every student of that subject submits his / her Google Drive link (can be changed until the admin grades it).
--               the admin sees, in the same place, who submitted, who did not, opens the links and gives marks / remark.
-- Only 2 NEW tables + 7 NEW functions are created.
-- =====================================================================================

create table if not exists public.assignments(
  id uuid primary key default gen_random_uuid(),
  subject_id uuid not null references subjects(id) on delete cascade,
  title text not null,
  details text,
  link text,                         -- optional link of the question paper / material
  due_date date,
  max_marks int,
  created_at timestamptz default now());

create table if not exists public.assignment_subs(
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null references assignments(id) on delete cascade,
  student_id uuid not null references students(id) on delete cascade,
  link text not null,                -- the student's Google Drive link
  note text,
  marks text, remark text,           -- given by the admin
  submitted_at timestamptz default now(),
  updated_at timestamptz default now(),
  unique(assignment_id, student_id));

alter table public.assignments enable row level security;
alter table public.assignment_subs enable row level security;

-- admin: post an assignment (every student of the subject gets a bell notification)
create or replace function assign_add(t text, sid uuid, ti text, dt text, lk text, due date, mx int) returns void language plpgsql security definer set search_path=public as $$
declare n text; cd text; begin perform _admin(t);
  n:=nullif(trim(coalesce(ti,'')),'');
  if n is null then raise exception 'Enter the title'; end if;
  if length(n)>150 then raise exception 'The title is too long'; end if;
  if length(coalesce(dt,''))>20000 then raise exception 'The details are too long'; end if;
  if coalesce(trim(lk),'')<>'' and trim(lk) !~* '^https?://[^[:space:]]+$' then raise exception 'The link must start with https://'; end if;
  if mx is not null and (mx<1 or mx>1000) then raise exception 'Marks must be between 1 and 1000'; end if;
  insert into assignments(subject_id,title,details,link,due_date,max_marks)
    values(sid,n,nullif(trim(coalesce(dt,'')),''),nullif(trim(coalesce(lk,'')),''),due,mx);
  select code into cd from subjects where id=sid;
  insert into activity(msg) values('Assignment posted in '||cd);
  perform _notify_subject(sid,'assignment',cd||' · New assignment: '||n,null,'subject/'||cd||'/assign'); end $$;

-- admin: delete an assignment (and its submissions)
create or replace function assign_del(t text, i uuid) returns void language plpgsql security definer set search_path=public as $$
begin perform _admin(t); delete from assignments where id=i; end $$;

-- admin + students: the assignments of a subject.
--   admin   : each with  submitted (count) and total (students in the subject)
--   student : each with  my submission (link, note, marks, remark) or null
create or replace function assign_list(t text, sid uuid) returns json language plpgsql security definer set search_path=public as $$
declare r text; k sessions; begin r:=_access(t,sid); k:=_s(t);
  if r='admin' then
    return (select coalesce(json_agg(x order by x.created_at desc),'[]') from (
      select a.id,a.title,a.details,a.link,a.due_date,a.max_marks,a.created_at,
             (select count(*) from assignment_subs s where s.assignment_id=a.id and s.student_id in (select student_id from enrollments where subject_id=sid)) as submitted,
             (select count(*) from enrollments where subject_id=sid) as total
        from assignments a where a.subject_id=sid) x);
  end if;
  return (select coalesce(json_agg(x order by x.created_at desc),'[]') from (
    select a.id,a.title,a.details,a.link,a.due_date,a.max_marks,a.created_at,
           (select json_build_object('link',s.link,'note',s.note,'marks',s.marks,'remark',s.remark,'submitted_at',s.submitted_at)
              from assignment_subs s where s.assignment_id=a.id and s.student_id=k.user_id) as mine
      from assignments a where a.subject_id=sid) x);
end $$;

-- student: submit (or change) the Drive link.  Not allowed after the admin has given marks.
create or replace function assign_submit(t text, aid uuid, lk text, nt text) returns void language plpgsql security definer set search_path=public as $$
declare k sessions; sid uuid; l text; old assignment_subs; begin k:=_s(t);
  if k.role<>'student' then raise exception 'Only students can submit'; end if;
  select subject_id into sid from assignments where id=aid;
  if sid is null then raise exception 'Assignment not found'; end if;
  if not exists(select 1 from enrollments where student_id=k.user_id and subject_id=sid) then raise exception 'Not allowed'; end if;
  l:=trim(coalesce(lk,''));
  if l !~* '^https?://[^[:space:]]+$' then raise exception 'Paste your Google Drive link (it must start with https://)'; end if;
  if length(l)>500 then raise exception 'The link is too long'; end if;
  if length(coalesce(nt,''))>300 then raise exception 'The note is too long (300 characters)'; end if;
  select * into old from assignment_subs where assignment_id=aid and student_id=k.user_id;
  if old.id is not null and coalesce(old.marks,'')<>'' then raise exception 'Marks are already given; you cannot change the link now'; end if;
  insert into assignment_subs(assignment_id,student_id,link,note) values(aid,k.user_id,l,nullif(trim(coalesce(nt,'')),''))
    on conflict (assignment_id,student_id) do update set link=excluded.link, note=excluded.note, updated_at=now(); end $$;

-- student: take the submission back (only before marks are given)
create or replace function assign_unsubmit(t text, aid uuid) returns void language plpgsql security definer set search_path=public as $$
declare k sessions; begin k:=_s(t);
  delete from assignment_subs where assignment_id=aid and student_id=k.user_id and coalesce(marks,'')=''; end $$;

-- admin: every student of the subject with his / her submission (or null = not submitted)
create or replace function assign_subs(t text, aid uuid) returns json language plpgsql security definer set search_path=public as $$
declare sid uuid; begin perform _admin(t);
  select subject_id into sid from assignments where id=aid;
  return (select coalesce(json_agg(x order by x.regno),'[]') from (
    select st.id as student_id, st.regno, st.name, e.section, s.id as sub_id, s.link, s.note, s.marks, s.remark, s.submitted_at, s.updated_at
      from enrollments e join students st on st.id=e.student_id
      left join assignment_subs s on s.student_id=st.id and s.assignment_id=aid
     where e.subject_id=sid) x);
end $$;

-- admin: marks and remark for one submission
create or replace function assign_grade(t text, subid uuid, mk text, rm text) returns void language plpgsql security definer set search_path=public as $$
begin perform _admin(t);
  if length(coalesce(mk,''))>10 then raise exception 'Marks: at most 10 characters'; end if;
  if length(coalesce(rm,''))>300 then raise exception 'Remark: at most 300 characters'; end if;
  update assignment_subs set marks=nullif(trim(coalesce(mk,'')),''), remark=nullif(trim(coalesce(rm,'')),'') where id=subid; end $$;

grant execute on function assign_add(text,uuid,text,text,text,date,int), assign_del(text,uuid), assign_list(text,uuid),
  assign_submit(text,uuid,text,text), assign_unsubmit(text,uuid), assign_subs(text,uuid), assign_grade(text,uuid,text,text) to anon, authenticated;
notify pgrst, 'reload schema';
