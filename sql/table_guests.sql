-- 卓ごとの人数(2026-12-16、注文画面の人数入力用)
-- 注文画面・会計画面で入力した人数を卓に保持し、会計時に sales.guests へ入れる。
-- 実行済み: 2026-12-16 (pos-system hxrycxlcsetpjfbwqybv)
alter table public.tables add column if not exists guests integer;
