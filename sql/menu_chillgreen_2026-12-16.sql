-- 2026-12-16 チルグリーンメガをオプション方式に統一（森さん指摘）
-- チルグリーン 650円、チルグリーンメガ 1,200円 → メガ加算 +550円
update menu set options_json='[{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":550},{"label":"ノーマル","price":0}]}]' where id=321;
update menu set active=false where id=320;
