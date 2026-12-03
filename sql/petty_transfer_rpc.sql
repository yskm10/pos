-- 2026-12-03 レジ金の「小口へ移動」が小口現金(petty_cash)に反映されなかった問題の修正
-- 原因: 2026-10-19 に petty_cash を「店主・経理のみ」(RLS: can_use_expense())にしたため、
--       店長・スタッフ・レジのアカウントでの「小口へ移動」の自動登録が拒否されていた(pos.html側は画面に警告を出すだけ)。
-- 対策: 店員でも「レジから移動」の入金だけを登録・取消できる専用の関数を用意し、pos.htmlはこれを使う。

create or replace function public.pos_petty_in(p_date date, p_amount numeric, p_memo text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if coalesce(staff_role(), '') not in ('owner','manager','staff','register') then raise exception 'forbidden'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'bad amount'; end if;
  insert into petty_cash(date, type, amount, memo) values (p_date, '入金', p_amount, left(coalesce(p_memo, 'レジから移動'), 200)) returning id into v_id;
  return v_id;
end $$;

create or replace function public.pos_petty_in_cancel(p_id uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if coalesce(staff_role(), '') not in ('owner','manager','staff','register') then raise exception 'forbidden'; end if;
  delete from petty_cash where id = p_id and type = '入金' and memo like 'レジから移動%';
  get diagnostics n = row_count;
  return n > 0;
end $$;

revoke all on function public.pos_petty_in(date, numeric, text) from public;
revoke all on function public.pos_petty_in_cancel(uuid) from public;
grant execute on function public.pos_petty_in(date, numeric, text) to authenticated;
grant execute on function public.pos_petty_in_cancel(uuid) to authenticated;

-- 取りこぼし分のバックフィル(2026-10-19以降の「小口へ移動」でpettyCashId未設定のもの)。実行済み。
-- 登録した入金のidを、レジ金側の記録(cash_logs)のpettyCashIdにも書き戻す(後でレジ金側を取消すと小口側も消えるように)。
do $bf$
declare r record; col text; arr jsonb; i int; e jsonb; nid uuid;
begin
  for r in select id, date, transfers_json, open_transfers_json from cash_logs where date >= '2026-10-19' and date < '2026-12-03' order by date loop
    foreach col in array array['transfers_json','open_transfers_json'] loop
      arr := coalesce(nullif(case col when 'transfers_json' then r.transfers_json else r.open_transfers_json end, ''), '[]')::jsonb;
      for i in 0 .. jsonb_array_length(arr) - 1 loop
        e := arr -> i;
        if e->>'purpose' = 'petty' and e->>'type' = 'out' and coalesce(e->>'pettyCashId','') = '' then
          insert into petty_cash(date, type, amount, memo)
          values (r.date::date, '入金', (e->>'amount')::numeric,
                  'レジから移動(バックフィル: 小口側の権限不足で自動登録に失敗していた分)' || case when coalesce(e->>'note','') <> '' then ' - ' || (e->>'note') else '' end)
          returning id into nid;
          arr := jsonb_set(arr, array[i::text, 'pettyCashId'], to_jsonb(nid::text));
        end if;
      end loop;
      if col = 'transfers_json' then update cash_logs set transfers_json = arr::text where id = r.id;
      else update cash_logs set open_transfers_json = arr::text where id = r.id; end if;
    end loop;
  end loop;
end $bf$;
