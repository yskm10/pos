-- メニューの二重登録対策(2026-12-14)  ※Supabase(pos-system)で実行済み
-- 1) 有効なまま重なっていた同名・同カテゴリ・同価格の5組を、片方だけ無効化(削除と同じ扱い。過去の売上は名前・価格を保存しているため影響なし)
--    残した方: JJメガ=278 / おにぎり=75 / カルピス=88 / カレーライス=702 / 日本酒飲み比べ=281(売上での使用回数が多い方、同数なら古い方)
--    無効にした方: 279, 496, 654, 629, 712(戻すときは active=true)
update public.menu set active=false, updated_at=now()
 where id in (279,496,654,629,712) and active is not false;

-- 2) 有効なメニューでは「同じカテゴリー・同じ名前・同じ価格」を2つ登録できない
--    名前は全角/半角・大文字小文字・空白の違いを無視して比べる。削除済み(active=false)は対象外なので、日替わりの再登録はできる。
--    同名で価格が違うものは登録できる(例: コース3,000円と5,000円)。その場合は画面側で確認を出す。
create unique index if not exists menu_active_unique
  on public.menu (category, lower(regexp_replace(normalize(name, NFKC), '[\s　]', '', 'g')), price)
  where active is not false;
