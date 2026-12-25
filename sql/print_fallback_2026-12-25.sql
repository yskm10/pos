create table if not exists public.print_fallback_events (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  kind text not null,
  reason text not null,
  result text not null,
  printjobid text,
  detail text,
  created_by uuid
);
alter table public.print_fallback_events enable row level security;
create or replace function public.log_print_fallback(p_kind text, p_reason text, p_result text, p_printjobid text default null, p_detail text default null)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_role text := public.staff_role();
begin
  if v_role is null or v_role not in ('owner','manager','staff','register') then raise exception 'forbidden'; end if;
  insert into public.print_fallback_events(kind, reason, result, printjobid, detail, created_by)
  values (left(p_kind,20), left(p_reason,40), left(p_result,20), p_printjobid, left(p_detail,500), auth.uid());
end $$;
create or replace function public.cancel_print_job(p_printjobid text)
returns boolean language plpgsql security definer set search_path = public, pg_temp as $$
declare v_role text := public.staff_role(); v_n integer;
begin
  if v_role is null or v_role not in ('owner','manager','staff','register') then raise exception 'forbidden'; end if;
  update public.print_jobs set status='cancelled' where printjobid=p_printjobid and status='queued';
  get diagnostics v_n = row_count;
  return v_n > 0;
end $$;
create or replace function public.print_fallback_summary(p_days integer default 7)
returns table(reason text, result text, cnt bigint) language plpgsql security definer set search_path = public, pg_temp as $$
declare v_role text := public.staff_role();
begin
  if v_role is null or v_role not in ('owner','manager') then raise exception 'forbidden'; end if;
  return query select e.reason, e.result, count(*) from public.print_fallback_events e
   where e.created_at >= now() - make_interval(days => greatest(p_days,1))
   group by e.reason, e.result order by 3 desc;
end $$;
revoke execute on function public.log_print_fallback(text,text,text,text,text) from public, anon;
grant execute on function public.log_print_fallback(text,text,text,text,text) to authenticated;
revoke execute on function public.cancel_print_job(text) from public, anon;
grant execute on function public.cancel_print_job(text) to authenticated;
revoke execute on function public.print_fallback_summary(integer) from public, anon;
grant execute on function public.print_fallback_summary(integer) to authenticated;
