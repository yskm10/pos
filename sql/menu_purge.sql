-- メニューの自動削除(2026-12-14)
-- 削除(active=false)から3か月たったメニュー行を完全に消す。売上は items_json に名前・価格が残るため影響しない。
-- menu.updated_at は更新時に自動では変わらないため、削除日時用の deleted_at を別に持つ。

alter table public.menu add column if not exists deleted_at timestamptz;

-- 既存の削除済み行: 実際の削除日が不明なので、今日から3か月数える(突然消えないように)
update public.menu set deleted_at = now() where active is false and deleted_at is null;

create or replace function public.menu_set_deleted_at() returns trigger
language plpgsql as $$
begin
  if new.active is false and (old.active is distinct from false) then
    new.deleted_at := now();
  elsif new.active is not false then
    new.deleted_at := null;
  end if;
  return new;
end $$;

drop trigger if exists trg_menu_deleted_at on public.menu;
create trigger trg_menu_deleted_at before update on public.menu
  for each row execute function public.menu_set_deleted_at();

-- 新規に active=false で入れた行にも日時を付ける
create or replace function public.menu_set_deleted_at_ins() returns trigger
language plpgsql as $$
begin
  if new.active is false and new.deleted_at is null then new.deleted_at := now(); end if;
  return new;
end $$;
drop trigger if exists trg_menu_deleted_at_ins on public.menu;
create trigger trg_menu_deleted_at_ins before insert on public.menu
  for each row execute function public.menu_set_deleted_at_ins();

-- 3か月(既定90日)より前に削除されたメニューを消す。消した件数を返す。
create or replace function public.purge_old_menu(p_days int default 90) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  delete from public.menu
   where active is false and deleted_at is not null
     and deleted_at < now() - make_interval(days => p_days);
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.purge_old_menu(int) from public, anon;
grant execute on function public.purge_old_menu(int) to authenticated;

-- 毎日 04:00(JST)=19:00(UTC) に自動実行(pg_cron)
create extension if not exists pg_cron;
select cron.unschedule(jobid) from cron.job where jobname='purge_old_menu';
select cron.schedule('purge_old_menu','0 19 * * *','select public.purge_old_menu(90)');
