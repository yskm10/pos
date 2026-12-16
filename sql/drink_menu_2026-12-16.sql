-- ドリンクメニュー登録（2026-12-16 POS切替時、森さん決定2026-12-14〜15）
-- 仕様: workspace/system-dev/drink-inventory-plan-2026-12-14.md「12/16実施チェックリスト」1〜4
-- 1. 緑ハイ新規登録 / 2. 生ビール2種分割 / 3. メガ別品目の無効化とオプション統一
-- 4. カテゴリー「飲み放題」に0円メニュー登録（メガはサイズオプション、オプション価格0円）

-- サイズオプション（通常・メガ加算あり）
-- [{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":400},{"label":"ノーマル","price":0}]}]
-- サイズオプション（飲み放題・0円）
-- [{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]

-- 1. 緑ハイ（500円、ドリンク末尾。ウーロンハイにオプションが無いためオプションなしで揃える）
insert into public.menu (category, name, price, sort_order, active, options_json, tax_included)
select 'ドリンク', '緑ハイ', 500,
       (select coalesce(max(sort_order),0)+1 from public.menu where category='ドリンク' and deleted_at is null),
       true, '[]', false
where not exists (select 1 from public.menu where category='ドリンク' and name='緑ハイ' and price=500 and active=true and deleted_at is null);

-- 2. 生ビール分割: 既存「生ビール」を「生ビール（サントリー生）」に改名しサイズオプション付与
--    （売上記録はitems_jsonに当時の名前が入っているため改名で壊れない）
update public.menu
set name='生ビール（サントリー生）',
    options_json='[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":400},{"label":"ノーマル","price":0}]}]'
where category='ドリンク' and name='生ビール' and price=500 and active=true and deleted_at is null;

--    「生ビール（PSB）」新規登録（500円、ドリンク末尾、同じサイズオプション）
insert into public.menu (category, name, price, sort_order, active, options_json, tax_included)
select 'ドリンク', '生ビール（PSB）', 500,
       (select coalesce(max(sort_order),0)+1 from public.menu where category='ドリンク' and deleted_at is null),
       true,
       '[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":400},{"label":"ノーマル","price":0}]}]',
       false
where not exists (select 1 from public.menu where category='ドリンク' and name='生ビール（PSB）' and price=500 and active=true and deleted_at is null);

-- 3. メガ別品目の元ドリンクにサイズオプション追加
--    加算額は現行メガ価格−通常価格（JJ 950-550=400 / トマトチューハイ 900-500=400 / カルピスチューハイ 900-500=400）
update public.menu
set options_json='[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":400},{"label":"ノーマル","price":0}]}]'
where category='ドリンク' and name in ('ＪＪ','トマトチューハイ','カルピスチューハイ')
  and active=true and deleted_at is null
  and (options_json is null or options_json in ('','[]'));

--    メガ別品目を無効化（チルグリーンメガは飲み放題除外品目のため今回は触らない）
update public.menu set active=false
where category='ドリンク' and name in ('生メガ','JJメガ','トマトチューハイメガ','カルピスサワーメガ')
  and active=true and deleted_at is null;

-- 4. カテゴリー「飲み放題」を末尾に作成
insert into public.categories (name, sort_order)
select '飲み放題', (select coalesce(max(sort_order),0)+1 from public.categories)
where not exists (select 1 from public.categories where name='飲み放題');

--    飲み放題0円メニュー登録
--    アルコール類はサイズオプション（メガ/ノーマル、価格0円）付き。
--    二階堂・黒霧島・キンミヤは通常メニューの割り方オプションもコピーし価格を0円にした。
--    除外: 梅酒・黒豆マッコリ・だいやめ・チルグリーン・バリピ・ガリチュウ・日本酒・瓶ビール
insert into public.menu (category, name, price, sort_order, active, options_json, tax_included)
select '飲み放題', v.name, 0, v.sort_order, true, v.options_json, false
from (values
  (1,  '生ビール（サントリー生）', '[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (2,  '生ビール（PSB）',          '[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (3,  '飲み放題ハイボール（トリス）','[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (4,  'レモンサワー',             '[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (5,  'プレーンサワー',           '[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (6,  'ウーロンハイ',             '[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (7,  '緑ハイ',                   '[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (8,  'トマトチューハイ',         '[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (9,  'カルピスチューハイ',       '[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (10, '梅酒サワー',               '[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (11, 'ブラックティーサワー',     '[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (12, '二階堂',                   '[{"name":"割り方","type":"multi","choices":[{"label":"ソーダ割","price":0},{"label":"水割り","price":0},{"label":"お湯割り","price":0},{"label":"緑茶割","price":0},{"label":"ウーロン割","price":0},{"label":"ロック","price":0},{"label":"レモン","price":0}]},{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (13, '黒霧島',                   '[{"name":"割り方","type":"multi","choices":[{"label":"ソーダ割","price":0},{"label":"水割り","price":0},{"label":"お湯割り","price":0},{"label":"緑茶割","price":0},{"label":"ウーロン割","price":0},{"label":"ロック","price":0},{"label":"レモン","price":0}]},{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (14, 'キンミヤ',                 '[{"name":"割り方","type":"multi","choices":[{"label":"ソーダ割","price":0},{"label":"水割り","price":0},{"label":"お湯割り","price":0},{"label":"緑茶割","price":0},{"label":"ウーロン割","price":0},{"label":"ロック","price":0},{"label":"レモン","price":0}]},{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (15, '茉莉花',                   '[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (16, 'ＪＪ',                     '[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (17, 'ジンソーダ',               '[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]'),
  (18, 'ウーロン茶',               '[]'),
  (19, '緑茶',                     '[]'),
  (20, 'ジャスミン茶',             '[]'),
  (21, 'コーラ',                   '[]'),
  (22, 'ジンジャーエール',         '[]'),
  (23, 'トマトジュース',           '[]'),
  (24, 'カルピス',                 '[]'),
  (25, 'ノンアル',                 '[]')
) as v(sort_order, name, options_json)
where not exists (
  select 1 from public.menu m
  where m.category='飲み放題' and m.name=v.name and m.price=0 and m.active=true and m.deleted_at is null
);
