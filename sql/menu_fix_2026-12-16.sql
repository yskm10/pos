update menu set options_json='[{"name":"割り方","type":"multi","choices":[{"label":"ジャスミン割（JJ）","price":0},{"label":"緑茶割（JR）","price":0},{"label":"ウーロン割（JO）","price":0}]},{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":400},{"label":"ノーマル","price":0}]}]' where id=112;
update menu set options_json='[{"name":"割り方","type":"multi","choices":[{"label":"ジャスミン割（JJ）","price":0},{"label":"緑茶割（JR）","price":0},{"label":"ウーロン割（JO）","price":0}]},{"name":"サイズ","type":"single","choices":[{"label":"メガ","price":0},{"label":"ノーマル","price":0}]}]' where id=758;
update menu set active=false where id in (120,759,742,750,148,749);
select id, category, name, price, active, options_json from menu where id in (112,758,120,759,742,750,148,749,27,757) order by category, id;
