-- =====================================================================================
-- 27_marks_notes.sql   (v55)   Run ONCE in Supabase > SQL Editor > Run.  Keeps ALL data.  Safe to run again.
-- Run it AFTER file 26.  Old tables and functions are NOT changed.  ONE new table + 2 new functions.
--
-- NOTE of a marks sheet (Lab Marks / Theory Marks, also per section):  the admin types a message / note once;
-- every student of the subject (and the CR) sees it above the marks table; ONLY the admin can add, edit or remove it.
-- (The DETAIN LIST button needs no SQL: it creates an ordinary formula column.)
-- =====================================================================================
create table if not exists public.mark_notes(
  subject_id uuid not null references subjects(id) on delete cascade,
  kd text not null,                          -- 'lab', 'theory', or with a section: 'lab-A'
  note text not null,
  updated_at timestamptz default now(),
  primary key(subject_id, kd));
alter table public.mark_notes enable row level security;

-- everybody who belongs to the subject (admin, CR, students) can READ the note
create or replace function marks_note_get(t text, sid uuid, kd text) returns text language plpgsql security definer set search_path=public as $$
declare r text; begin r:=_access(t,sid);
  return (select n.note from mark_notes n where n.subject_id=sid and n.kd=marks_note_get.kd); end $$;

-- ONLY the admin can save / change / remove it (empty text removes it)
create or replace function marks_note_set(t text, sid uuid, kd text, nt text) returns void language plpgsql security definer set search_path=public as $$
declare x text; begin perform _admin(t);
  if kd !~ '^(lab|theory)(-[A-Za-z0-9]{1,3})?$' then raise exception 'Wrong sheet'; end if;
  x:=btrim(coalesce(nt,''));
  if length(x)>1500 then raise exception 'The note is too long (maximum 1500 characters)'; end if;
  if x='' then delete from mark_notes where subject_id=sid and mark_notes.kd=marks_note_set.kd;
  else insert into mark_notes(subject_id,kd,note) values(sid,kd,x)
       on conflict (subject_id,kd) do update set note=excluded.note, updated_at=now(); end if; end $$;

grant execute on function marks_note_get(text,uuid,text), marks_note_set(text,uuid,text,text) to anon, authenticated;
notify pgrst, 'reload schema';
