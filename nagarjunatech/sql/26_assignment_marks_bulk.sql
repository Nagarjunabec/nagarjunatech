-- =====================================================================================
-- 26_assignment_marks_bulk.sql   (v54)   Run ONCE in Supabase > SQL Editor > Run.  Keeps ALL data.  Safe to run again.
-- Run it AFTER file 25.  Nothing existing is changed; ONE new function is added.
--
-- Upload assignment marks from Excel: the admin uploads an Excel file (RegNo, Marks, Remark) for one assignment.
-- Only students who SUBMITTED get marks. Marks above the assignment's maximum (when numbers) are refused. AB (absent) is allowed.
-- An empty Marks and empty Remark cell leaves that student's current values unchanged.
-- =====================================================================================
create or replace function assign_grade_bulk(t text, aid uuid, rw jsonb) returns json language plpgsql security definer set search_path=public as $$
declare x jsonb; rg text; mk text; rm text; mx int; sid uuid; sb uuid; ok int:=0; bad jsonb:='[]';
begin perform _admin(t);
  select subject_id, max_marks into sid, mx from assignments where id=aid;
  if sid is null then raise exception 'Assignment not found'; end if;
  for x in select * from jsonb_array_elements(rw) loop
    rg:=upper(trim(coalesce(x->>'regno','')));
    mk:=nullif(trim(coalesce(x->>'marks','')),''); rm:=nullif(trim(coalesce(x->>'remark','')),'');
    begin
      if mk is null and rm is null then continue; end if;
      select s.id into sb from assignment_subs s join students st on st.id=s.student_id where s.assignment_id=aid and st.regno=rg;
      if sb is null then raise exception 'has not submitted (or is not in this subject)'; end if;
      if length(coalesce(mk,''))>10 then raise exception 'marks: at most 10 characters'; end if;
      if length(coalesce(rm,''))>300 then raise exception 'remark: at most 300 characters'; end if;
      if mk ~ '^[0-9]+(\.[0-9]+)?$' and mx is not null and mk::numeric>mx then raise exception 'marks are above the maximum (%)', mx; end if;
      update assignment_subs set marks=coalesce(mk,marks), remark=coalesce(rm,remark) where id=sb;
      ok:=ok+1;
    exception when others then bad:=bad||jsonb_build_array(jsonb_build_object('regno',rg,'why',sqlerrm)); end;
  end loop;
  return json_build_object('updated',ok,'skipped',bad); end $$;

grant execute on function assign_grade_bulk(text,uuid,jsonb) to anon, authenticated;
notify pgrst, 'reload schema';
