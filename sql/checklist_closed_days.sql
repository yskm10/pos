-- 2026-12-02 チェックリスト(ログイン不要・anon)に定休日を反映するための取得関数。
-- shop_closed_days 自体はanonに開放せず、日付だけをこの関数で返す。
create or replace function public.checklist_closed_days(p_from date, p_to date)
returns table(closed_date date)
language sql
stable
security definer
set search_path = public
as $$
  select date from public.shop_closed_days where date between p_from and p_to order by date;
$$;
revoke all on function public.checklist_closed_days(date,date) from public;
grant execute on function public.checklist_closed_days(date,date) to anon, authenticated;
