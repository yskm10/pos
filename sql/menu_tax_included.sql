-- メニューの税込フラグ(2026-12-15 森さん決定「税込フラグ方式」)
-- tax_included=true の商品は price が税込価格、false は従来どおり税別価格。
-- 既存行は default false のため、追加直後の会計金額は一切変わらない。
-- 店レジの旧版pos.htmlはこの列を無視する。税込ONの運用は2026-12-16のPOS切替後。
alter table public.menu add column if not exists tax_included boolean not null default false;
