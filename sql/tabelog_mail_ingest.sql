-- 2026-12-02 食べログネット予約メールの取込み（新規・変更・キャンセル）
-- 流れ: Gmail の Apps Script(tools/gmail-tabelog-forward.gs) → rpc ingest_tabelog_mail(秘密鍵つき) → reservations
-- 読み取りは決まった書式の正規表現のみ(AIは使わない)。予約番号(net:XXXX)を reservations.external_id に入れて二重登録を防ぐ。

alter table public.reservations add column if not exists external_id text;
create unique index if not exists reservations_external_id_uq on public.reservations(external_id) where external_id is not null;
alter table public.reservations drop constraint if exists reservations_channel_check;
alter table public.reservations add constraint reservations_channel_check check (channel = any (array['phone','line','walkin','other','tabelog']));

create table if not exists public.app_secrets (name text primary key, hash text not null);
alter table public.app_secrets enable row level security;  -- ポリシーなし = 誰も直接読めない

create table if not exists public.reservation_mail_log (
  id bigserial primary key,
  message_id text unique,
  received_at timestamptz,
  subject text,
  kind text,            -- new / change / cancel / other
  result text not null, -- created / updated / cancelled / duplicate / needs_review / error
  reservation_id bigint,
  external_id text,
  note text,
  body text,            -- 個人情報を含むため、要確認・エラーの時だけ原文を残す
  reviewed boolean not null default false,
  created_at timestamptz not null default now()
);
alter table public.reservation_mail_log enable row level security;
drop policy if exists "mail_log: 閲覧" on public.reservation_mail_log;
create policy "mail_log: 閲覧" on public.reservation_mail_log for select to authenticated using (can_use_reservations());

create or replace function public.review_mail_log(p_id bigint) returns json
language plpgsql security definer set search_path = public as $$
begin
  if not can_use_reservations() then return json_build_object('ok', false, 'code', 'forbidden'); end if;
  update reservation_mail_log set reviewed = true, body = null where id = p_id;
  return json_build_object('ok', true);
end $$;
revoke all on function public.review_mail_log(bigint) from public;
grant execute on function public.review_mail_log(bigint) to authenticated;

create or replace function public._tb_field(p_body text, p_label text) returns text
language sql immutable as $$
  select btrim(coalesce((regexp_match(p_body, '^' || p_label || '\s*：([^\r\n]*)', 'n'))[1], ''))
$$;
-- 「18名 → 16名」のように変更前→変更後の時は、変更後(右側)を返す
create or replace function public._tb_new(p_val text) returns text
language sql immutable as $$
  select btrim(case when position('→' in p_val) > 0 then split_part(p_val, '→', 2) else p_val end)
$$;

-- ラベルの「：」以降を、次の項目名(変更時のメッセージ/キャンセル理由/キャンセルポリシー)の手前まで返す(複数行の項目用)
create or replace function public._tb_section(p_body text, p_label text) returns text
language sql immutable as $$
  select regexp_replace(
    split_part(split_part(split_part(
      case when position(p_label in p_body) = 0 then '' else substr(substr(p_body, position(p_label in p_body)), position('：' in substr(p_body, position(p_label in p_body))) + 1) end,
      'キャンセルポリシー', 1), '変更時のメッセージ', 1), 'キャンセル理由', 1),
    '^\s+|\s+$', '', 'g')
$$;

create or replace function public.ingest_tabelog_mail(p_secret text, p_message_id text, p_subject text, p_body text, p_received_at timestamptz default now())
returns json
language plpgsql security definer set search_path = public as $$
declare
  v_kind text; v_ext text; v_id bigint; v_res record; v_note text := '';
  v_nm text; v_last text; v_kana text; v_phone text; v_cid bigint; c customers%rowtype;
  v_date date; v_hm text; v_h int; v_m int; v_s int; v_e int; v_stay text; v_dur int;
  v_party int; v_course text; v_ckind text; v_price int; v_amount int;
  v_req text; v_chg text; v_memo text; v_tbl_raw text; v_names text[]; v_ids text[]; v_unmatched text;
  v_urld date; v_md text; v_conf text; v_reason text; v_result text; v_old record;
begin
  if not exists (select 1 from app_secrets where name = 'mail_ingest' and hash = encode(sha256(convert_to(coalesce(p_secret,''), 'utf8')), 'hex')) then
    return json_build_object('ok', false, 'code', 'forbidden');
  end if;
  if p_message_id is not null and exists (select 1 from reservation_mail_log where message_id = p_message_id) then
    return json_build_object('ok', true, 'result', 'duplicate');
  end if;

  v_kind := case when p_subject like '%【新規予約】%' then 'new'
                 when p_subject like '%【予約変更】%' then 'change'
                 when p_subject like '%【予約キャンセル】%' then 'cancel' else 'other' end;
  begin
    if v_kind = 'other' or p_body not like '%食べログ%' then
      insert into reservation_mail_log(message_id, received_at, subject, kind, result, note, body) values (p_message_id, p_received_at, p_subject, v_kind, 'needs_review', '予約通知として判別できないメール', p_body);
      return json_build_object('ok', true, 'result', 'needs_review');
    end if;

    v_ext := (regexp_match(p_body, 'bookingId=(net:[0-9]+)'))[1];
    v_urld := ((regexp_match(p_body, 'time-schedule/([0-9]{4}-[0-9]{2}-[0-9]{2})'))[1])::date;
    if v_ext is null then
      insert into reservation_mail_log(message_id, received_at, subject, kind, result, note, body) values (p_message_id, p_received_at, p_subject, v_kind, 'needs_review', '予約番号が読み取れません', p_body);
      return json_build_object('ok', true, 'result', 'needs_review');
    end if;

    -- ---- キャンセル ----
    if v_kind = 'cancel' then
      select * into v_old from reservations where external_id = v_ext;
      if not found then
        insert into reservation_mail_log(message_id, received_at, subject, kind, result, external_id, note, body) values (p_message_id, p_received_at, p_subject, v_kind, 'needs_review', v_ext, '取消対象の予約がPOS側にありません(取込み前の予約の可能性)', p_body);
        return json_build_object('ok', true, 'result', 'needs_review');
      end if;
      if v_old.status = 'cancelled' then
        insert into reservation_mail_log(message_id, received_at, subject, kind, result, reservation_id, external_id, note) values (p_message_id, p_received_at, p_subject, v_kind, 'duplicate', v_old.id, v_ext, '取消済み');
        return json_build_object('ok', true, 'result', 'duplicate');
      end if;
      if v_old.status <> 'reserved' then
        insert into reservation_mail_log(message_id, received_at, subject, kind, result, reservation_id, external_id, note, body) values (p_message_id, p_received_at, p_subject, v_kind, 'needs_review', v_old.id, v_ext, '予約の状態が「予約中」ではないため、自動では取消していません', p_body);
        return json_build_object('ok', true, 'result', 'needs_review');
      end if;
      v_reason := btrim(regexp_replace(coalesce((regexp_match(p_body, 'キャンセル理由\s*：(.*?)キャンセルポリシー'))[1], ''), '\s+', ' ', 'g'));
      update reservations set status = 'cancelled', cancelled_at = now(), updated_at = now(),
        memo = coalesce(memo || E'\n', '') || '[食べログ取消' || case when v_reason <> '' then ': ' || v_reason else '' end || ']'
      where id = v_old.id;
      insert into reservation_mail_log(message_id, received_at, subject, kind, result, reservation_id, external_id, note) values (p_message_id, p_received_at, p_subject, v_kind, 'cancelled', v_old.id, v_ext, v_reason);
      return json_build_object('ok', true, 'result', 'cancelled', 'reservation_id', v_old.id);
    end if;

    -- ---- 新規 / 変更 ----
    v_nm := regexp_replace(_tb_field(p_body, 'お名前'), '\s*様\s*$', '');
    v_last := btrim(regexp_replace(v_nm, '\s*[\(（].*$', ''));
    v_kana := nullif(btrim(coalesce((regexp_match(v_nm, '[\(（]([^\)）]*)[\)）]'))[1], '')), '');
    v_phone := norm_phone(_tb_field(p_body, '電話番号'));
    v_hm := _tb_new(_tb_field(p_body, '来店時刻'));
    v_h := (regexp_match(v_hm, '^([0-9]{1,2}):([0-9]{2})'))[1]::int;
    v_m := (regexp_match(v_hm, '^([0-9]{1,2}):([0-9]{2})'))[2]::int;
    v_md := _tb_new(_tb_field(p_body, '日付'));
    if v_urld is not null and position('→' in _tb_field(p_body, '日付')) = 0 then
      v_date := v_urld;
    elsif v_md ~ '^[0-9]{1,2}/[0-9]{1,2}$' then
      v_date := make_date(extract(year from coalesce(v_urld, (p_received_at at time zone 'Asia/Tokyo')::date))::int, split_part(v_md,'/',1)::int, split_part(v_md,'/',2)::int);
      if v_date < coalesce(v_urld, (p_received_at at time zone 'Asia/Tokyo')::date) - 180 then v_date := v_date + interval '1 year'; end if;
    end if;
    v_party := (regexp_match(_tb_new(_tb_field(p_body, '人数')), '([0-9]+)'))[1]::int;
    v_stay := _tb_new(_tb_field(p_body, '滞在可能時間'));
    v_dur := coalesce((regexp_match(v_stay, '([0-9]+)時間'))[1]::int, 0) * 60 + coalesce((regexp_match(v_stay, '([0-9]+)分'))[1]::int, 0);
    if v_dur <= 0 then v_dur := 120; end if;
    v_course := _tb_new(_tb_field(p_body, 'コース'));

    if v_last = '' or v_date is null or v_h is null or v_party is null or v_party <= 0 then
      insert into reservation_mail_log(message_id, received_at, subject, kind, result, external_id, note, body) values (p_message_id, p_received_at, p_subject, v_kind, 'needs_review', v_ext, '名前・日時・人数のいずれかが読み取れません', p_body);
      return json_build_object('ok', true, 'result', 'needs_review');
    end if;
    if v_h < 7 then
      insert into reservation_mail_log(message_id, received_at, subject, kind, result, external_id, note, body) values (p_message_id, p_received_at, p_subject, v_kind, 'needs_review', v_ext, '来店時刻が7時前です。営業日の扱いを確認して手で登録してください', p_body);
      return json_build_object('ok', true, 'result', 'needs_review');
    end if;
    v_s := v_h * 60 + v_m; v_e := v_s + v_dur;

    if v_course like '%お席のみ%' or v_course = '' then
      v_ckind := 'normal'; v_course := null;
    else
      v_ckind := 'course';
      v_price := nullif(replace((regexp_match(v_course, '([0-9][0-9,]*)円'))[1], ',', ''), '')::int;
      if v_price is not null then v_amount := v_price * v_party; end if;
    end if;

    v_tbl_raw := _tb_new(_tb_field(p_body, '卓'));
    select coalesce(array_agg(btrim(regexp_replace(x, '\s*[\(（].*$', ''))), '{}') into v_names from unnest(string_to_array(v_tbl_raw, '、')) x where btrim(x) <> '';
    select coalesce(array_agg(t.id), '{}') into v_ids from tables t where t.name = any(v_names);
    select string_agg(n, '、') into v_unmatched from unnest(v_names) n where n not in (select name from tables);

    v_req := _tb_section(p_body, 'ご要望');
    v_chg := _tb_section(p_body, '変更時のメッセージ');
    v_memo := '[食べログ予約]' || case when v_req <> '' then E'\n' || v_req else '' end || case when v_chg <> '' then E'\n[変更時のメッセージ] ' || v_chg else '' end;
    if v_amount is not null then v_memo := v_memo || E'\n[金額は食べログのコース単価' || v_price || '円×' || v_party || '名で自動計算。要確認]'; end if;
    if v_unmatched is not null then v_memo := v_memo || E'\n[席未割当: ' || v_unmatched || ']'; end if;
    if array_length(v_ids,1) is null then v_memo := v_memo || E'\n[席が割り当てられていません。予約画面で席を決めてください]'; end if;

    select * into v_old from reservations where external_id = v_ext;

    -- 席・時間の重なり(警告のみ。登録は止めない)
    select string_agg(r.guest_name || '様 ' || (r.start_min/60) || ':' || lpad((r.start_min%60)::text,2,'0'), '、') into v_conf
    from reservations r
    where r.business_date = v_date and r.status in ('reserved','seated') and r.id is distinct from v_old.id
      and r.start_min < v_e and r.end_min > v_s
      and (r.all_tables or exists (select 1 from reservation_tables rt where rt.reservation_id = r.id and rt.table_id = any(v_ids)));
    if v_conf is not null then v_memo := v_memo || E'\n[⚠席・時間が他の予約と重なっています: ' || v_conf || ']'; v_note := '席重複: ' || v_conf; end if;

    -- 顧客
    if length(v_phone) >= 8 then
      select * into c from customers where phone = v_phone;
      if not found then insert into customers(name, last_name, kana, phone) values (v_last, v_last, v_kana, v_phone) returning * into c; end if;
      if c.status = 'stopped' then
        insert into reservation_mail_log(message_id, received_at, subject, kind, result, external_id, note, body) values (p_message_id, p_received_at, p_subject, v_kind, 'needs_review', v_ext, '受付停止中のお客様の予約です。自動登録していません', p_body);
        return json_build_object('ok', true, 'result', 'needs_review');
      end if;
    else
      select * into c from customers where phone is null and name = v_last order by id limit 1;
      if not found then insert into customers(name, last_name, kana) values (v_last, v_last, v_kana) returning * into c; end if;
    end if;
    v_cid := c.id;

    if v_old.id is null then
      insert into reservations(customer_id, guest_name, last_name, guest_phone, business_date, start_min, end_min, party_size, kind, course_name, amount, all_tables, channel, memo, external_id)
      values (v_cid, v_last, v_last, nullif(v_phone,''), v_date, v_s, v_e, v_party, v_ckind, v_course, v_amount, false, 'tabelog', v_memo, v_ext)
      returning id into v_id;
      v_result := 'created';
    else
      if v_old.status <> 'reserved' then
        insert into reservation_mail_log(message_id, received_at, subject, kind, result, reservation_id, external_id, note, body) values (p_message_id, p_received_at, p_subject, v_kind, 'needs_review', v_old.id, v_ext, '予約の状態が「予約中」ではないため、自動では変更していません', p_body);
        return json_build_object('ok', true, 'result', 'needs_review');
      end if;
      v_id := v_old.id;
      update reservations set business_date = v_date, start_min = v_s, end_min = v_e, party_size = v_party, kind = v_ckind, course_name = v_course,
        amount = coalesce(v_amount, amount), updated_at = now(),
        memo = coalesce(v_old.memo || E'\n', '') || '[食べログ変更 ' || to_char(p_received_at at time zone 'Asia/Tokyo', 'MM/DD HH24:MI') || ']'
               || case when v_req <> '' and coalesce(v_old.memo,'') not like '%' || v_req || '%' then ' ' || v_req else '' end
               || case when v_chg <> '' then ' ' || v_chg else '' end
               || case when v_conf is not null then ' [⚠席・時間が他の予約と重なっています: ' || v_conf || ']' else '' end
      where id = v_id;
      if array_length(v_ids,1) is not null then delete from reservation_tables where reservation_id = v_id; end if;
      v_result := 'updated';
    end if;
    if array_length(v_ids,1) is not null then
      insert into reservation_tables(reservation_id, table_id, table_name) select v_id, t.id, t.name from tables t where t.id = any(v_ids) on conflict do nothing;
    end if;
    insert into reservation_mail_log(message_id, received_at, subject, kind, result, reservation_id, external_id, note) values (p_message_id, p_received_at, p_subject, v_kind, v_result, v_id, v_ext, nullif(v_note,''));
    return json_build_object('ok', true, 'result', v_result, 'reservation_id', v_id);
  exception when others then
    insert into reservation_mail_log(message_id, received_at, subject, kind, result, note, body) values (p_message_id, p_received_at, p_subject, v_kind, 'error', sqlerrm, p_body);
    return json_build_object('ok', true, 'result', 'error');
  end;
end $$;
revoke all on function public.ingest_tabelog_mail(text,text,text,text,timestamptz) from public;
grant execute on function public.ingest_tabelog_mail(text,text,text,text,timestamptz) to anon, authenticated;

-- 合言葉(秘密鍵)の登録: 平文はDBに置かず、sha256のハッシュだけを入れる(平文は店主のGoogle Apps Scriptにのみ置く)。
-- insert into public.app_secrets(name, hash) values ('mail_ingest', '<合言葉のsha256(16進)>') on conflict (name) do update set hash = excluded.hash;
