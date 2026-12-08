-- 2026-12-08 予約の「未処理」対策: 売上と照合した自動「来店済」、過去分の一括処理、同日時・同名の重複受付の禁止
-- (1) 売上に同じお客様が記録されている予約を「来店済」にする関数。POS/予約画面の読み込み時に呼ぶ(何度呼んでも二重に処理しない)
create or replace function public.reservation_auto_arrive() returns integer
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if not can_use_reservations() then return 0; end if;
  update reservations r set status = 'seated', updated_at = now(),
    memo = coalesce(r.memo || E'\n', '') || '[売上の客名から来店済に自動更新]'
  where r.status = 'reserved' and r.customer_id is not null
    and r.business_date <= ((now() at time zone 'Asia/Tokyo') - interval '7 hours')::date
    and exists (select 1 from sales s where s.customer_id = r.customer_id
                and ((s.created_at at time zone 'Asia/Tokyo') - interval '7 hours')::date = r.business_date);
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.reservation_auto_arrive() from public;
grant execute on function public.reservation_auto_arrive() to authenticated;

-- (2) 2026-11-30より前の「予約中」のまま残っていた予約を、記録が無いため「来店済」として一括処理(店主の指示 2026-12-08。実行済み)
update public.reservations set status = 'seated', updated_at = now(),
  memo = coalesce(memo || E'\n', '') || '[2026-12-08 来店の記録が無いため、来店済として一括処理]'
where status = 'reserved' and business_date < '2026-11-30';

-- (3) 同じ日時(営業日+開始時刻)・同じお客様(同名または同じ顧客)の予約が、予約中/来店済で既にあれば受け付けない(code='duplicate')
do $p$
declare d text;
begin
  d := pg_get_functiondef('public.save_reservation(bigint,jsonb,boolean,text)'::regprocedure);
  d := replace(d, 'if not p_force then', $x$if exists (select 1 from reservations r where r.business_date = v_date and r.start_min = v_s and r.status in ('reserved','seated') and r.id is distinct from p_id and (r.guest_name = v_name or (v_cid is not null and r.customer_id = v_cid))) then
    return json_build_object('ok', false, 'code', 'duplicate');
  end if;

  if not p_force then$x$);
  if d not like '%code'', ''duplicate''%' then raise exception 'patch failed'; end if;
  execute d;
end $p$;

-- (4) 食べログの新規予約メールの取込みでも、同じ日時・同じ名前の予約が既にあれば自動登録せず「要確認」に回す
do $p$
declare d text;
begin
  d := pg_get_functiondef('public.ingest_tabelog_mail(text,text,text,text,timestamptz)'::regprocedure);
  d := replace(d, 'if v_old.id is null then', $x$if v_old.id is null and exists (select 1 from reservations r where r.business_date = v_date and r.start_min = v_s and r.status in ('reserved','seated') and (r.customer_id = v_cid or r.guest_name = v_last)) then
      insert into reservation_mail_log(message_id, received_at, subject, kind, result, external_id, note, body) values (p_message_id, p_received_at, p_subject, v_kind, 'needs_review', v_ext, '同じ日時に同じ名前の予約が既にあります(電話などで受付済みの可能性)。二重なら登録不要です', p_body);
      return json_build_object('ok', true, 'result', 'needs_review');
    end if;

    if v_old.id is null then$x$);
  if d not like '%同じ日時に同じ名前%' then raise exception 'patch failed'; end if;
  execute d;
end $p$;
