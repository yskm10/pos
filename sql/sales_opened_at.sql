-- 2026-11-30 来店時刻・滞在時間の分析用。会計確定時に tables.opened_at(最初の入力時刻)を保存する
alter table public.sales add column if not exists opened_at timestamptz;
-- 滞在時間 = created_at(会計確定) - opened_at。過去分は null(取得不可)
