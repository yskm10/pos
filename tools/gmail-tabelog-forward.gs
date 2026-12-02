/**
 * 食べログのネット予約メール → POS(Supabase)へ自動取込み
 * Gmail で「Apps Script」に貼り付けて使う。5分ごとに実行する(トリガー設定は PROJECT_NOTES.md 参照)。
 *
 * 使い方:
 *   1. 下の SECRET に、店主から受け取った「合言葉」を貼る(このファイルをGitHubに戻さないこと)
 *   2. 関数 run を一度手動で実行して権限を許可する
 *   3. トリガー: run を「時間主導型・5分おき」に設定する
 * 取り込めなかったメールは、予約画面(日別)の「📧 食べログのメール 要確認」に出る。
 * 同じメールを何度送っても、POS側で二重登録されない(メールIDと予約番号で判定)。
 */
const SUPABASE_URL = 'https://hxrycxlcsetpjfbwqybv.supabase.co';
const ANON_KEY = 'ここに anon キー(checklist.html の SUPABASE_ANON_KEY と同じもの)';
const SECRET = 'ここに合言葉';
const QUERY = 'from:tabelog.com (subject:"【新規予約】" OR subject:"【予約変更】" OR subject:"【予約キャンセル】") newer_than:3d';

function run() {
  const threads = GmailApp.search(QUERY, 0, 50);
  let n = 0;
  threads.forEach(function (th) {
    th.getMessages().forEach(function (m) {
      const subj = m.getSubject();
      if (!/【(新規予約|予約変更|予約キャンセル)】/.test(subj)) return;
      const res = UrlFetchApp.fetch(SUPABASE_URL + '/rest/v1/rpc/ingest_tabelog_mail', {
        method: 'post',
        contentType: 'application/json',
        headers: { apikey: ANON_KEY, Authorization: 'Bearer ' + ANON_KEY },
        payload: JSON.stringify({
          p_secret: SECRET,
          p_message_id: m.getId(),
          p_subject: subj,
          p_body: m.getPlainBody(),
          p_received_at: m.getDate().toISOString()
        }),
        muteHttpExceptions: true
      });
      const code = res.getResponseCode();
      const out = res.getContentText();
      // 失敗したら例外を投げる → Google から実行失敗のメールが届く
      if (code !== 200) throw new Error('POS取込み失敗 HTTP ' + code + ' ' + out);
      const j = JSON.parse(out);
      if (!j.ok) throw new Error('POS取込み拒否: ' + out);
      n++;
    });
  });
  console.log('処理したメール: ' + n + '件');
}
