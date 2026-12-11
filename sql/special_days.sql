-- 2026-12-11 特別日(誕生日・貸切など)を売上管理の平均から除くためのテーブル(Issue #4)
-- ・date は営業日基準(会計時刻-7時間)の日付。pos.html の dailyMap のキーと一致させる
-- ・閲覧・登録・変更・削除はオーナー・経理のみ(売上管理を見られる役割と同じ。can_use_expense は sql/expense_access.sql で定義済み)
create table if not exists public.special_days (
  date date primary key,
  reason text,
  created_by uuid default auth.uid(),
  created_at timestamptz default now()
);
alter table public.special_days enable row level security;

drop policy if exists "特別日:オーナー・経理のみ" on public.special_days;
create policy "特別日:オーナー・経理のみ" on public.special_days for all to authenticated
  using (can_use_expense()) with check (can_use_expense());

-- 初期登録: 森さんの誕生日(売上285,725円で月曜の平均が跳ね上がっていた日)
insert into public.special_days (date, reason) values ('2026-10-26', '誕生日')
on conflict (date) do nothing;
